// The assistant's conversation logic (ADR-029), kept free of Firebase so it
// is unit-tested with a fake model: message length and rate limits, the
// replayed history (capped, cleared when the grounding's sections / detail
// signature change), the out-of-scope refusal swap and the model fallback.

import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

// ignore: depend_on_referenced_packages
import 'package:characters/characters.dart';

import 'assistant_quota.dart';
import 'error_privacy.dart';
import 'assistant_settings.dart';

/// Conservative UTF-8 JSON body budget below the Worker's 512 KiB hard cap
/// (#123), leaving headroom for framing overhead.
const int assistantClientMaxPayloadBytes = 450 * 1024;

/// Matches `ASSISTANT_LIMITS.maxInstruction` in `tool/assistant_worker.js`.
const int assistantClientMaxInstructionChars = 150000;

/// Matches `ASSISTANT_LIMITS.maxPrompt` in `tool/assistant_worker.js`
/// (UTF-16 code units, including any timestamp prefix).
const int assistantClientMaxPromptChars = 1200;

/// One past turn sent back to the model.
class AssistantTurn {
  final bool user;
  final String text;
  const AssistantTurn(this.user, this.text);
}

/// Binding quota scope reported by the Cloudflare Worker (`X-Assistant-Quota-Scope`).
enum ServerQuotaScope {
  device,
  ipDay,
  ipMinute,
  global;

  static ServerQuotaScope? tryParse(String? raw) => switch (raw?.trim().toLowerCase()) {
        'device' => device,
        'ip_day' => ipDay,
        'ip_minute' => ipMinute,
        'global' => global,
        _ => null,
      };
}

/// Lightweight, non-PII quota snapshot parsed from Worker response headers.
class ServerQuotaSnapshot {
  final int remaining;
  final int limit;
  final ServerQuotaScope scope;
  final int? retryAfterSeconds;

  const ServerQuotaSnapshot({
    required this.remaining,
    required this.limit,
    required this.scope,
    this.retryAfterSeconds,
  });

  static ServerQuotaSnapshot? tryParseHeaders({
    String? remaining,
    String? limit,
    String? scope,
    String? retryAfter,
  }) {
    final rem = int.tryParse((remaining ?? '').trim());
    final lim = int.tryParse((limit ?? '').trim());
    final parsedScope = ServerQuotaScope.tryParse(scope);
    if (rem == null || lim == null || rem < 0 || lim <= 0 || parsedScope == null) return null;
    final retry = int.tryParse((retryAfter ?? '').trim());
    return ServerQuotaSnapshot(
      remaining: rem,
      limit: lim,
      scope: parsedScope,
      retryAfterSeconds: retry != null && retry > 0 ? retry : null,
    );
  }
}

/// Pure-Dart contract implemented by `AssistantWorkerException` so domain
/// classification reads structured codes and quota headers without `dart:io`.
abstract class AssistantStructuredError implements Exception {
  int get statusCode;
  String get code;
  ServerQuotaSnapshot? get quota;
}

/// Optional interface implemented by backends (such as [WorkerAssistantModel])
/// that expose non-PII server quota headers alongside replies.
abstract class AssistantQuotaAware {
  ServerQuotaSnapshot? get lastServerQuota;
}

/// Optional marker implemented by backends (such as [WorkerAssistantModel])
/// whose church grounding is built server-side, so the client skips opening
/// live grounding Firestore streams and building client instructions (ADR-202).
abstract class AssistantServerGrounded {}

/// Optional interface implemented by backends (such as [WorkerAssistantModel])
/// that latch a terminal anonymous-auth configuration failure during warm-up
/// or send so the session can short-circuit further attempts without `dart:io`.
abstract class AssistantAuthHealthAware {
  (Object, StackTrace)? get latchedAuthError;
}

/// The generative model behind the assistant. The app uses Firebase AI
/// Logic (`lib/data/assistant_model.dart`); tests use a fake.
abstract class AssistantModel {
  /// Sends [prompt] after [history] under [instruction]; returns the reply
  /// text (null / empty = no answer). Throws on transport / model errors.
  Future<String?> generate({
    required String model,
    required String instruction,
    required List<AssistantTurn> history,
    required String prompt,
  });

  /// Called when the assistant page opens: fetches the App Check token
  /// ahead of the first question. Never throws.
  Future<void> warmUp();

  /// Refreshes attestation / App Check credentials before retrying an invalid
  /// App Check failure (#126). Implementations must catch errors internally.
  Future<void> refreshToken() async {}
}

enum AssistantOutcome {
  /// The model answered (on topic).
  answer,

  /// The model flagged the question as out of scope: [AssistantReply.text]
  /// is the admin's refusal message.
  refused,

  /// Blank or too long; nothing was sent.
  invalid,

  /// Too many questions this minute; nothing was sent.
  rateLimitedMinute,

  /// This device used up today's questions (Cairo day); nothing was sent.
  rateLimitedDay,

  /// Server shared-network per-minute cap reached (`ip_cap_minute`).
  serverRateLimitedMinute,

  /// Server shared-network daily cap reached (`ip_cap_day` / `ip_cap`).
  serverRateLimitedDay,

  /// Server global daily cap or upstream billing/quota outage.
  serverBusyOrQuota,

  /// Model safety filter blocked the prompt or response.
  safetyBlocked,

  /// The model flagged a faith / church question the data does not answer
  /// ([sourceSearchToken]): the app shows the faith reply + search links.
  sourceSearch,

  /// The model call failed or returned nothing.
  error,
}

/// Typed classification of why an assistant call failed, used to show clear
/// visitor guidance and decide whether retrying can succeed.
enum AssistantFailureKind {
  offline,
  overloaded,
  timeout,
  throttled,
  unconfigured,
  generic;

  /// Whether retrying the same question may succeed.
  bool get retryable => this != throttled && this != unconfigured;
}

class AssistantReply {
  final AssistantOutcome outcome;
  final String text;
  final AssistantFailureKind? failureKind;
  const AssistantReply(this.outcome, [this.text = '', this.failureKind]);
  const AssistantReply.error(AssistantFailureKind kind)
      : outcome = AssistantOutcome.error,
        text = '',
        failureKind = kind;
  bool get ok =>
      outcome == AssistantOutcome.answer ||
      outcome == AssistantOutcome.refused ||
      outcome == AssistantOutcome.sourceSearch;
}

/// Arabic letters anywhere in the question → reply in Arabic. Letters only:
/// Arabic-Indic digits, tatweel and combining marks do not count.
final _arabicLetter = RegExp('[\u0621-\u063A\u0641-\u064A\u0671-\u06D3\u06D5\u06EE\u06EF\u06FA-\u06FC\u06FF'
    '\u0750-\u077F\u08A0-\u08C9]');
bool looksArabic(String s) => _arabicLetter.hasMatch(s);

/// Client-side limits: [perMinute] questions in any rolling 60 s (this page
/// session) and [perDay] per device per Cairo day (when a [usage] store is
/// set — ADR-031). Only questions actually sent count.
class AssistantRateLimiter {
  final List<DateTime> _sent = [];
  int _total = 0;

  /// The device's daily counter (null = no daily limit, e.g. before the
  /// store has loaded in tests).
  AssistantUsageStore? usage;

  int get total => _total;

  String get currentDay => usage?.read().day ?? '';

  AssistantOutcome? check(DateTime now, AssistantSettings s, {int pending = 0}) {
    final u = usage;
    if (u != null) {
      final cur = u.read();
      final usedToday = cur.day == cairoDayKey(now) ? cur.count : 0;
      if (usedToday + pending >= s.perDay) return AssistantOutcome.rateLimitedDay;
    }
    _sent.removeWhere((t) => now.difference(t) >= const Duration(minutes: 1));
    if (_sent.length + pending >= s.perMinute) return AssistantOutcome.rateLimitedMinute;
    return null;
  }

  void record(DateTime now, {bool preserveNewer = false}) {
    _sent.add(now);
    _total++;
    final u = usage;
    if (u != null) u.write(u.read().recorded(cairoDayKey(now), preserveNewer: preserveNewer));
  }
}

const _modelUnavailableCodes = {'model_not_found', 'bad_model'};

/// Whether [e] says that [model] does not exist / is not available (then
/// the default model is tried once instead). The error must name the model
/// (or "model") AND say it is missing / unsupported, so an unrelated 404 does
/// not switch models.
bool isModelUnavailableError(Object e, String model) {
  if (e is AssistantStructuredError && _modelUnavailableCodes.contains(e.code)) {
    return true;
  }
  final t = e.toString().toLowerCase();
  final aboutModel = t.contains(model.toLowerCase()) || t.contains('model');
  final unavailable = t.contains('not found') ||
      t.contains('not_found') ||
      t.contains('404') ||
      t.contains('is not supported') ||
      t.contains('unsupported') ||
      t.contains('no longer available') ||
      t.contains('deprecated');
  return aboutModel && unavailable;
}

/// Whether [e] looks like an App Check token / attestation failure (#126).
bool isAppCheckError(Object e) {
  final t = e.toString().toLowerCase();
  return t.contains('app check') || t.contains('appcheck') || t.contains('app-check');
}

bool _isStructuredTimeoutError(Object e) {
  if (e is! AssistantStructuredError) return false;
  return e.statusCode == 504 || e.code == 'timeout';
}

/// Whether [e] represents a request timeout (#125).
bool isTimeoutAssistantError(Object e) =>
    e is TimeoutException ||
    _isStructuredTimeoutError(e) ||
    e.toString().toLowerCase().contains('timeoutexception');

/// Whether [e] looks like a transient upstream 5xx / capacity spike (#124).
bool isTransientServerError(Object e) {
  final t = e.toString().toLowerCase();
  const serverTokens = ['500', '502', '503', '504', 'internal', 'unavailable', 'overloaded', 'high demand'];
  return serverTokens.any(t.contains);
}

/// Computes the backoff delay before the retry attempt (#124).
Duration retryDelayFor(Object? lastError, Duration baseDelay) =>
    lastError != null && isTransientServerError(lastError) ? baseDelay * 2 : baseDelay;

const _authDisabledTokens = ['admin-restricted-operation', 'operation-not-allowed'];
const _unconfiguredTokens = ['assistant_worker_url', 'unconfigured', ..._authDisabledTokens];

/// Whether [e] indicates Firebase Anonymous Auth is disabled in the project
/// (`admin-restricted-operation` or `operation-not-allowed`).
bool isAnonymousAuthDisabledError(Object e) {
  final t = e.toString().toLowerCase();
  return _authDisabledTokens.any(t.contains);
}
const _throttledTokens = ['app-check/throttled', 'throttled', '403', 'forbidden'];
const _offlineTokens = [
  'socketexception',
  'failed host lookup',
  'network is unreachable',
  'failed to fetch',
  'offline',
  'no internet',
  'err_internet_disconnected',
  'err_name_not_resolved',
];
const _timeoutTokens = ['timed out', 'timeout'];
const _overloadTokens = ['429', 'resource_exhausted', 'resource exhausted', 'too many requests'];

const _nonRetryableTokens = [
  'app-check/throttled',
  'throttled',
  '403',
  'forbidden',
  'unconfigured',
  'assistant_worker_url',
  ..._authDisabledTokens,
  '413',
  'too_large',
  'response_too_large',
  'payload too large',
  'request entity too large',
  'assistant worker 401',
  'unauthorized',
  'bad_model',
  'model_not_found',
  'bad_request',
  'bad_device',
  'bad_json',
  'global_cap',
  'device_cap',
  'ip_cap',
  'ip_cap_day',
  'ip_cap_minute',
  'upstream_billing',
  'upstream_rate_limit',
  'safety_blocked',
  '429',
  'quota',
  'resource_exhausted',
  'resource exhausted',
  'rate limit',
  'too many requests',
  'invalid_argument',
  'invalid argument',
  '400',
  'safety',
  'blocked',
  'billing',
];

const _safetyOutcomeTokens = [
  'safety_blocked',
  'safety',
  'blockreason',
  'block_reason',
  'blocked due to',
  'prompt was blocked',
  'response was blocked',
  'candidate was blocked',
];

/// Maps structured Worker codes (and web Firebase AI Logic quota/billing/safety
/// rejections) to a typed non-retryable [AssistantOutcome]. Returns `null` for
/// transport/generic errors handled via [classifyAssistantFailure].
AssistantOutcome? classifyServerOutcome(Object error) {
  if (error is AssistantStructuredError) {
    return switch (error.code) {
      'ip_cap_minute' => AssistantOutcome.serverRateLimitedMinute,
      'ip_cap_day' || 'ip_cap' => AssistantOutcome.serverRateLimitedDay,
      'device_cap' => AssistantOutcome.rateLimitedDay,
      'global_cap' || 'upstream_billing' => AssistantOutcome.serverBusyOrQuota,
      'safety_blocked' => AssistantOutcome.safetyBlocked,
      _ => null,
    };
  }
  final t = error.toString().toLowerCase();
  if (t.contains('ip_cap_minute')) return AssistantOutcome.serverRateLimitedMinute;
  if (t.contains('ip_cap_day') || t.contains('ip_cap')) return AssistantOutcome.serverRateLimitedDay;
  if (t.contains('device_cap')) return AssistantOutcome.rateLimitedDay;
  if (t.contains('global_cap') || t.contains('billing')) return AssistantOutcome.serverBusyOrQuota;
  if (_safetyOutcomeTokens.any(t.contains)) return AssistantOutcome.safetyBlocked;
  return null;
}

/// Classifies an assistant failure into a typed [AssistantFailureKind].
/// Checks [isTimeoutAssistantError] first so timeout durations whose microsecond
/// digits contain status codes (e.g. `403000`, `429000`) always stay [timeout].
AssistantFailureKind classifyAssistantFailure(Object error) {
  if (isTimeoutAssistantError(error)) return AssistantFailureKind.timeout;
  final t = error.toString().toLowerCase();
  if (_unconfiguredTokens.any(t.contains)) return AssistantFailureKind.unconfigured;
  if (_throttledTokens.any(t.contains)) return AssistantFailureKind.throttled;
  if (_offlineTokens.any(t.contains)) return AssistantFailureKind.offline;
  if (_timeoutTokens.any(t.contains)) return AssistantFailureKind.timeout;
  if (isTransientServerError(error) || _overloadTokens.any(t.contains)) {
    return AssistantFailureKind.overloaded;
  }
  return AssistantFailureKind.generic;
}

/// Whether one more identical call may succeed: transient App Check (token
/// refreshed), network, timeout, and 5xx server errors are; App Check throttles,
/// 403/forbidden, unconfigured worker URL, quota/rate limits, invalid requests,
/// oversized payloads (413), and safety blocks are not (#123, #124, #126).
bool isRetryableAssistantError(Object e) {
  if (isTimeoutAssistantError(e)) return true;
  final t = e.toString().toLowerCase();
  return !_nonRetryableTokens.any(t.contains);
}

/// Limits for client-side payload trimming (#123).
class AssistantPayloadLimits {
  final int maxBytes;
  final int maxInstructionChars;
  const AssistantPayloadLimits({
    this.maxBytes = assistantClientMaxPayloadBytes,
    this.maxInstructionChars = assistantClientMaxInstructionChars,
  });
}

/// Outbound assistant generation payload after trimming (#123).
class AssistantRequest {
  final String model;
  final String instruction;
  final List<AssistantTurn> history;
  final String prompt;
  const AssistantRequest({
    required this.model,
    required this.instruction,
    required this.history,
    required this.prompt,
  });

  AssistantRequest copyWith({String? instruction, List<AssistantTurn>? history}) => AssistantRequest(
        model: model,
        instruction: instruction ?? this.instruction,
        history: history ?? this.history,
        prompt: prompt,
      );

  int utf8JsonBytes() => utf8.encode(jsonEncode({
        'model': model,
        'instruction': instruction,
        'history': [for (final t in history) {'user': t.user, 'text': t.text}],
        'prompt': prompt,
      })).length;
}

int _safeCutIndex(String s, int index) {
  if (index <= 0) return 0;
  if (index >= s.length) return s.length;
  final prev = s.codeUnitAt(index - 1);
  return (prev >= 0xD800 && prev <= 0xDBFF) ? index - 1 : index;
}

String _shrinkInstructionToFit(AssistantRequest request, AssistantPayloadLimits limits) {
  final s = request.instruction;
  var lo = 0;
  var hi = s.length;
  while (lo < hi) {
    final mid = (lo + hi + 1) >> 1;
    final safe = _safeCutIndex(s, mid);
    final cut = safe <= lo ? math.min(hi, lo + 2) : safe;
    final fits = request.copyWith(instruction: s.substring(0, cut)).utf8JsonBytes() <= limits.maxBytes;
    lo = fits ? cut : lo;
    hi = fits ? hi : math.min(cut - 1, mid - 1).clamp(lo, hi);
  }
  return s.substring(0, _safeCutIndex(s, lo));
}

void _dropOldestTurnPair(List<AssistantTurn> turns) {
  if (turns.isEmpty) return;
  turns.removeAt(0);
  while (turns.isNotEmpty && !turns.first.user) {
    turns.removeAt(0);
  }
}

/// Trims oldest [request.history] user+model pairs first, then truncates
/// [request.instruction] (UTF-8 and surrogate-safe) so the JSON request fits
/// within [limits.maxBytes] (#123).
AssistantRequest trimAssistantPayload(
  AssistantRequest request, {
  AssistantPayloadLimits limits = const AssistantPayloadLimits(),
}) {
  var trimmedInstruction = request.instruction.length > limits.maxInstructionChars
      ? request.instruction.substring(0, _safeCutIndex(request.instruction, limits.maxInstructionChars))
      : request.instruction;
  final trimmedHistory = List<AssistantTurn>.from(request.history);
  var out = request.copyWith(instruction: trimmedInstruction, history: trimmedHistory);
  while (trimmedHistory.isNotEmpty && out.utf8JsonBytes() > limits.maxBytes) {
    _dropOldestTurnPair(trimmedHistory);
  }
  if (out.utf8JsonBytes() > limits.maxBytes && trimmedInstruction.isNotEmpty) {
    trimmedInstruction = _shrinkInstructionToFit(out, limits);
    out = out.copyWith(instruction: trimmedInstruction);
  }
  return out;
}

/// An assistant failure as it may be reported (ADR-034): the error's type
/// and its message with the visitor's question removed ([redact]).
class AssistantFailure implements Exception, StableErrorType {
  final String type;
  final String message;
  final bool isTimeout;
  const AssistantFailure(this.type, this.message, {this.isTimeout = false});

  /// [error] with every [secrets] (question, prompt) redacted.
  factory AssistantFailure.from(Object error, Iterable<String> secrets) => AssistantFailure(
        stableErrorType(error),
        redact(error.toString(), secrets),
        isTimeout: isTimeoutAssistantError(error),
      );

  @override
  String get stableType => 'AssistantFailure($type)';

  @override
  String toString() => 'AssistantFailure($type): $message';
}

class AssistantConversation {
  final AssistantModel backend;

  /// Receives failures worth reporting (ADR-034): never quota / rate-limit /
  /// billing / safety rejections (the visitor sees those as a message), and
  /// always as an [AssistantFailure] without the visitor's question.
  final void Function(AssistantFailure failure, StackTrace stack)? onError;

  /// Build-time default model (AppConfig.geminiModel).
  final String defaultModel;

  /// Secondary model tried once when the primary hits capacity overload
  /// (`429`/`503`/overloaded), empty when disabled.
  final String fallbackModel;

  /// How long an overloaded model stays on cooldown before trying it again.
  final Duration fallbackCooldown;

  /// Max contents replayed (user + model), oldest dropped first.
  final int maxHistory;

  /// Pause before the one automatic retry of a failed / empty call.
  final Duration retryDelay;

  /// Optional wait implementation (defaults to [Future.delayed]); injectable
  /// for deterministic backoff tests (#124).
  final Future<void> Function(Duration)? wait;

  /// Returns true when the tab / app is backgrounded so backgrounded timeouts
  /// are ignored and never sent to Sentry (#125).
  final bool Function()? isBackgrounded;

  AssistantConversation(this.backend,
      {required this.defaultModel,
      this.fallbackModel = '',
      this.fallbackCooldown = const Duration(minutes: 5),
      this.maxHistory = 20,
      this.retryDelay = const Duration(milliseconds: 700),
      this.wait,
      this.isBackgrounded,
      this.onError});

  void _report(Object e, StackTrace st, List<String> secrets, {bool wasBackgrounded = false}) {
    if (isUserFacingAssistantError(e)) return;
    if (wasBackgrounded && isTimeoutAssistantError(e)) return;
    onError?.call(AssistantFailure.from(e, secrets), st);
  }

  final List<AssistantTurn> _history = [];
  final AssistantRateLimiter limiter = AssistantRateLimiter();
  String? _historyKey;
  int _inFlight = 0;
  ServerQuotaSnapshot? _lastServerQuota;
  String? _lastServerQuotaDay;

  /// Models that failed as unavailable this session (not retried).
  final Set<String> _badModels = {};

  /// Models resting on overload cooldown until the recorded instant.
  final Map<String, DateTime> _cooldownUntil = {};

  List<AssistantTurn> get history => List.unmodifiable(_history);

  ServerQuotaSnapshot? get _backendQuota =>
      backend is AssistantQuotaAware ? (backend as AssistantQuotaAware).lastServerQuota : null;

  /// Latest non-PII server quota snapshot observed from the backend (null on web).
  ServerQuotaSnapshot? get lastServerQuota => _lastServerQuota ?? _backendQuota;

  /// Returns [lastServerQuota] only if it was observed on [cairoDay] (or has no
  /// recorded day yet, e.g. an injected initial quota in tests).
  ServerQuotaSnapshot? serverQuotaForDay(String cairoDay) {
    final q = lastServerQuota;
    if (q == null) return null;
    if (_lastServerQuotaDay != null && _lastServerQuotaDay != cairoDay) return null;
    return q;
  }

  /// Clears replayed multi-turn history without resetting daily or per-minute limits.
  void clearHistory() {
    _history.clear();
    _historyKey = null;
  }

  /// Checks [question] without sending it.
  AssistantOutcome? precheck(
    String question,
    AssistantSettings s,
    DateTime now, {
    String stamp = '',
  }) {
    final q = question.trim();
    if (q.isEmpty || q.characters.length > s.maxChars) return AssistantOutcome.invalid;
    final promptLength = stamp.isEmpty ? q.length : stamp.length + 1 + q.length;
    if (promptLength > assistantClientMaxPromptChars) return AssistantOutcome.invalid;
    return limiter.check(now, s, pending: _inFlight);
  }

  /// Asks [question] under the grounding [instruction]. [historyKey]
  /// (enabled sections + grounding instruction) clears the replayed history when
  /// it changes, so answers about content an admin withdrew are not sent
  /// again. [stamp] prefixes the question (current Cairo time).
  Future<AssistantReply> ask(
    String question, {
    required AssistantSettings settings,
    required String instruction,
    required String historyKey,
    required DateTime now,
    String stamp = '',
    bool Function(String section)? enabled,
  }) async {
    final q = question.trim();
    final blocked = precheck(q, settings, now, stamp: stamp);
    if (blocked != null) return AssistantReply(blocked);
    if (_historyKey != null && _historyKey != historyKey) _history.clear();
    _historyKey = historyKey;
    final prompt = stamp.isEmpty ? q : '$stamp\n$q';
    final arabic = looksArabic(q);
    final payload = trimAssistantPayload(AssistantRequest(
      model: settings.effectiveModel(defaultModel),
      instruction: instruction,
      history: _history,
      prompt: prompt,
    ));
    final dayBefore = limiter.currentDay;
    final todayKey = cairoDayKey(now);
    _inFlight++;
    final ({String text, AssistantOutcome? outcome, AssistantFailureKind? failureKind}) result;
    try {
      result = await _runWithRetry(settings, payload, [q, prompt], cairoDay: todayKey, now: now);
    } finally {
      _inFlight--;
    }
    if (result.outcome != null) {
      return AssistantReply(result.outcome!);
    }
    if (result.text.isEmpty) {
      return AssistantReply.error(result.failureKind ?? AssistantFailureKind.generic);
    }
    final backendQuota = _backendQuota;
    if (backendQuota != null) {
      _lastServerQuota = backendQuota;
      _lastServerQuotaDay = todayKey;
    }
    // Count only usable responses; guard newer days written while in flight without blocking clock corrections.
    limiter.record(now, preserveNewer: limiter.currentDay != dayBefore);
    return _buildSuccessfulReply(result.text, prompt, settings, arabic, enabled: enabled);
  }

  Future<({String text, AssistantOutcome? outcome, AssistantFailureKind? failureKind})> _runWithRetry(
    AssistantSettings settings,
    AssistantRequest payload,
    List<String> secrets, {
    required String cairoDay,
    required DateTime now,
  }) async {
    var text = '';
    var wasBackgrounded = isBackgrounded?.call() ?? false;
    (Object, StackTrace)? lastError;
    for (var attempt = 0; attempt < 2 && text.isEmpty; attempt++) {
      if (attempt > 0) {
        if (isBackgrounded?.call() ?? false) {
          wasBackgrounded = true;
          break;
        }
        await (wait ?? Future<void>.delayed)(retryDelayFor(lastError?.$1, retryDelay));
        if (lastError != null && isAppCheckError(lastError.$1)) await backend.refreshToken();
        if (isBackgrounded?.call() ?? false) {
          wasBackgrounded = true;
          break;
        }
      }
      try {
        text = (await _generate(settings, payload, now))?.trim() ?? '';
        lastError = null;
      } catch (e, st) {
        if (e is AssistantStructuredError && e.quota != null) {
          _lastServerQuota = e.quota;
          _lastServerQuotaDay = cairoDay;
        }
        wasBackgrounded = wasBackgrounded || (isBackgrounded?.call() ?? false);
        if (isTimeoutAssistantError(e) && wasBackgrounded) {
          return (text: '', outcome: null, failureKind: AssistantFailureKind.timeout);
        }
        if (!isRetryableAssistantError(e)) {
          _report(e, st, secrets, wasBackgrounded: wasBackgrounded);
          final typed = classifyServerOutcome(e);
          if (typed != null) return (text: '', outcome: typed, failureKind: null);
          return (text: '', outcome: null, failureKind: classifyAssistantFailure(e));
        }
        lastError = (e, st);
        text = '';
      }
    }
    if (text.isEmpty && lastError != null) {
      _report(lastError.$1, lastError.$2, secrets, wasBackgrounded: wasBackgrounded);
      return (text: '', outcome: null, failureKind: classifyAssistantFailure(lastError.$1));
    }
    return (text: text, outcome: null, failureKind: text.isEmpty ? AssistantFailureKind.generic : null);
  }

  AssistantReply _buildSuccessfulReply(
    String text,
    String prompt,
    AssistantSettings settings,
    bool arabic, {
    bool Function(String section)? enabled,
  }) {
    if (text.contains(sourceSearchToken)) {
      // Not replayed either; the page builds the reply (search + contact).
      return const AssistantReply(AssistantOutcome.sourceSearch);
    }
    if (isOutOfScopeReply(text)) {
      // Refusals are not replayed: they add nothing for later questions.
      return AssistantReply(AssistantOutcome.refused, settings.refusal(arabic, enabled: enabled));
    }
    _history
      ..add(AssistantTurn(true, prompt))
      ..add(AssistantTurn(false, text));
    if (_history.length > maxHistory) _history.removeRange(0, _history.length - maxHistory);
    return AssistantReply(AssistantOutcome.answer, text);
  }

  bool _isCoolingDown(String model, DateTime now) {
    final until = _cooldownUntil[model];
    if (until == null) return false;
    if (!now.isBefore(until)) {
      _cooldownUntil.remove(model);
      return false;
    }
    return true;
  }

  String? _overloadFallbackFor(String current, DateTime now) {
    final fb = fallbackModel.trim();
    if (fb.isEmpty || fb == current || _badModels.contains(fb) || _isCoolingDown(fb, now)) {
      return null;
    }
    return fb;
  }

  bool _isOverloadFallbackError(Object e) {
    if (e is AssistantStructuredError && e.code == 'upstream_rate_limit') {
      return false;
    }
    return classifyServerOutcome(e) == null &&
        classifyAssistantFailure(e) == AssistantFailureKind.overloaded;
  }

  Future<String?> _generateWithModel(String model, AssistantRequest payload) =>
      backend.generate(
        model: model,
        instruction: payload.instruction,
        history: payload.history,
        prompt: payload.prompt,
      );

  Future<String?> _callFallbackRecordingFailure(
    String overloadedModel,
    String fb,
    AssistantRequest payload,
    DateTime now,
  ) async {
    if (fallbackCooldown > Duration.zero) {
      _cooldownUntil[overloadedModel] = now.add(fallbackCooldown);
    }
    try {
      return await _generateWithModel(fb, payload);
    } catch (e2) {
      if (isModelUnavailableError(e2, fb)) {
        _badModels.add(fb);
      } else if (_isOverloadFallbackError(e2) && fallbackCooldown > Duration.zero) {
        _cooldownUntil[fb] = now.add(fallbackCooldown);
      }
      rethrow;
    }
  }

  Future<String?> _generateWithOverloadFallback(String model, AssistantRequest payload, DateTime now) async {
    try {
      return await _generateWithModel(model, payload);
    } catch (e) {
      if (!_isOverloadFallbackError(e)) rethrow;
      final fb = _overloadFallbackFor(model, now);
      if (fb == null) rethrow;
      return _callFallbackRecordingFailure(model, fb, payload, now);
    }
  }

  Future<String?> _generate(AssistantSettings s, AssistantRequest payload, DateTime now) async {
    final chosen = s.effectiveModel(defaultModel);
    var model = _badModels.contains(chosen) ? defaultModel : chosen;
    if (_isCoolingDown(model, now)) {
      model = _overloadFallbackFor(model, now) ?? model;
    }
    try {
      return await _generateWithModel(model, payload);
    } catch (e) {
      if (isModelUnavailableError(e, model)) {
        // The admin's model is unknown / retired: fall back to the default (or secondary).
        _badModels.add(model);
        final next = (model != defaultModel && !_badModels.contains(defaultModel))
            ? defaultModel
            : _overloadFallbackFor(model, now);
        if (next == null) rethrow;
        return _generateWithOverloadFallback(next, payload, now);
      }
      if (!_isOverloadFallbackError(e)) rethrow;
      final fb = _overloadFallbackFor(model, now);
      if (fb == null) rethrow;
      return _callFallbackRecordingFailure(model, fb, payload, now);
    }
  }
}

/// The model marked the question out of scope: the token anywhere in the
/// reply (never shown raw; the admin's refusal replaces the whole reply).
bool isOutOfScopeReply(String text) => text.contains(outOfScopeToken);

const List<List<String>> _followUpTopicBuckets = [
  ['قداس', 'القداس', 'القداسات', 'بصخة', 'تسابيح', 'سهرات', 'نهضة', 'لقان', 'عشية', 'liturgy', 'mass', 'pascha', 'vigil', 'revival', 'lakkan', 'service'],
  ['قراءات', 'القطمارس', 'قطمارس', 'سنكسار', 'إنجيل', 'آية', 'reading', 'katameros', 'synaxarium', 'gospel', 'verse'],
  ['اجتماع', 'اجتماعات', 'شباب', 'خدمة', 'مدارس', 'meeting', 'youth', 'activity', 'ministry'],
  ['تواصل', 'عنوان', 'مواصلات', 'تليفون', 'هاتف', 'واتساب', 'قاعة', 'فرح', 'أفراح', 'عزاء', 'حجز', 'contact', 'address', 'direction', 'phone', 'whatsapp', 'hall', 'booking', 'wedding', 'condolence'],
  ['صوم', 'الصوم', 'كيهك', 'الميلاد', 'القيامة', 'الخماسين', 'العذراء', 'الغطاس', 'النيروز', 'يونان', 'الرسل', 'fast', 'lent', 'kiahk', 'nativity', 'resurrection', 'epiphany', 'nayrouz'],
];

final _followUpWordRe = RegExp(r'[\p{L}\p{N}]{4,}', unicode: true);
final _asciiTopicTokenRe = RegExp(r'^[a-z]+$');
String _englishTopicRegexPattern(String token) {
  if (token.length >= 2 && token.endsWith('y') && !const {'a', 'e', 'i', 'o', 'u'}.contains(token[token.length - 2])) {
    final stem = RegExp.escape(token.substring(0, token.length - 1));
    return '(?:^|[^a-z])$stem(?:ies|y)(?:[^a-z]|\$)';
  }
  return '(?:^|[^a-z])${RegExp.escape(token)}(?:es|s)?(?:[^a-z]|\$)';
}

final List<List<bool Function(String)>> _followUpTopicMatchers = [
  for (final bucket in _followUpTopicBuckets)
    [
      for (final token in bucket)
        if (_asciiTopicTokenRe.hasMatch(token))
          RegExp(_englishTopicRegexPattern(token)).hasMatch
        else
          (String s) => s.contains(token),
    ],
];

bool _matchesTopicBucket(int bucketIndex, String textLower) =>
    _followUpTopicMatchers[bucketIndex].any((match) => match(textLower));

/// Selects up to [maxCount] unasked follow-up prompts from [candidates],
/// excluding any prompt already sent by the user (trimmed, case-insensitive)
/// and ranking remaining candidates by lightweight topic affinity with
/// [lastQuestion] and [lastReply].
List<String> rankAssistantFollowUps({
  required List<String> candidates,
  required Iterable<String> askedQuestions,
  String lastQuestion = '',
  String lastReply = '',
  int maxCount = 3,
}) {
  if (maxCount <= 0 || candidates.isEmpty) return const <String>[];
  final asked = <String>{
    for (final q in askedQuestions)
      if (q.trim().isNotEmpty) q.trim().toLowerCase(),
  };
  final seen = <String>{};
  final remaining = <String>[];
  for (final raw in candidates) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty) continue;
    final norm = trimmed.toLowerCase();
    if (asked.contains(norm) || !seen.add(norm)) continue;
    remaining.add(trimmed);
  }
  if (remaining.length <= 1) return remaining.take(maxCount).toList(growable: false);

  final contextLower = '$lastQuestion $lastReply'.toLowerCase();
  final activeBuckets = <int>{
    for (var i = 0; i < _followUpTopicMatchers.length; i++)
      if (_matchesTopicBucket(i, contextLower)) i,
  };
  final contextWords = _followUpWordRe.allMatches(contextLower).map((m) => m.group(0)!).toSet();

  final scored = <(int score, int index, String text)>[];
  for (var i = 0; i < remaining.length; i++) {
    final text = remaining[i];
    final lower = text.toLowerCase();
    var score = 0;
    for (final b in activeBuckets) {
      if (_matchesTopicBucket(b, lower)) score += 2;
    }
    if (contextWords.isNotEmpty) {
      for (final m in _followUpWordRe.allMatches(lower)) {
        if (contextWords.contains(m.group(0))) score += 1;
      }
    }
    scored.add((score, i, text));
  }
  scored.sort((a, b) {
    final byScore = b.$1.compareTo(a.$1);
    return byScore != 0 ? byScore : a.$2.compareTo(b.$2);
  });
  return [for (var i = 0; i < math.min(maxCount, scored.length); i++) scored[i].$3];
}
