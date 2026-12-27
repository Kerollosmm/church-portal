// Privacy helpers for error reports (Sentry, ADR-034). Pure Dart: no
// Flutter / Firebase / Sentry imports, so the rules are unit-tested.
//
// A public church site under Egypt's PDPL: error reports carry no visitor
// identity (no user id, e-mail, IP, phone), no form text (contact messages,
// assistant questions) and no URL query strings.
import 'dart:async';

final RegExp _urlWithUserinfo = RegExp(r'([A-Za-z][A-Za-z0-9+.\-]*://)[^\s/?#"]*@');

/// The URL without its userinfo, query string, and fragment (`?lang=en`,
/// credentials, tokens, …). Not a URL (or empty) → returned with any
/// `scheme://userinfo@` stripped and anything after `?` / `#` cut.
String stripQuery(String url) {
  var cut = url.length;
  final q = url.indexOf('?');
  final h = url.indexOf('#');
  if (q >= 0 && q < cut) cut = q;
  if (h >= 0 && h < cut) cut = h;
  return url.substring(0, cut).replaceAllMapped(_urlWithUserinfo, (m) => m.group(1)!);
}

final RegExp _email = RegExp(r'[A-Za-z0-9._%+\-]+@[A-Za-z0-9.\-]+\.[A-Za-z]{2,}');
// 7+ digits, optionally separated by spaces / dashes / dots, with an optional
// leading +: phone numbers (Egyptian mobiles are 11 digits) and other ids.
// Arabic-Indic digits too (٠-٩, ۰-۹).
final RegExp _longNumber = RegExp(r'\+?[0-9٠-٩۰-۹](?:[ \-.]?[0-9٠-٩۰-۹]){6,}');
final RegExp _urlWithQuery = RegExp(r'(https?://[^\s?#"]+)[?#][^\s"]*');
final RegExp _bearerToken = RegExp(r'Bearer\s+[A-Za-z0-9\-._~+/]+=*', caseSensitive: false);
final RegExp _fcmToken = RegExp(r'\b[A-Za-z0-9_-]{8,}:APA91b[A-Za-z0-9_-]+\b');
final RegExp _labeledSecret = RegExp(
  r'(?:"|\b)(token|fcm_token|registration_token|uid|secret|api_?key|authorization)"?\s*[:=]\s*"?(?!\[(?:token|redacted)\])[^\s,;\]\)}"]+"?',
  caseSensitive: false,
);
final RegExp _opaqueToken = RegExp(r'\b(?:fcm_[A-Za-z0-9_-]{8,}|[A-Za-z0-9_-]{28,})\b');

/// Removes personal data and tokens that can hide in free text (an exception
/// message, a log line): URL userinfo, URL query strings/fragments, e-mail
/// addresses, bearer/FCM/API tokens, and phone numbers / long digit runs.
/// Short numbers (times, counts, HTTP codes) are kept.
String scrubText(String text) => text
    .replaceAllMapped(_urlWithUserinfo, (m) => m.group(1)!)
    .replaceAllMapped(_urlWithQuery, (m) => m.group(1)!)
    .replaceAll(_email, '[email]')
    .replaceAll(_bearerToken, 'Bearer [token]')
    .replaceAll(_fcmToken, '[token]')
    .replaceAllMapped(_labeledSecret, (m) => '${m.group(1)}=[token]')
    .replaceAll(_opaqueToken, '[token]')
    .replaceAll(_longNumber, '[number]');

List<(int, int)> _collectSecretSpans(String text, Iterable<String> secrets) {
  final unique = secrets.map((s) => s.trim()).where((s) => s.length >= 3).toSet();
  final spans = <(int, int)>[];
  for (final s in unique) {
    for (final m in RegExp.escape(s).allMatches(text)) {
      spans.add((m.start, m.end));
    }
  }
  spans.sort((a, b) => a.$1 != b.$1 ? a.$1.compareTo(b.$1) : b.$2.compareTo(a.$2));
  return spans;
}

String _replaceMergedSpans(String text, List<(int, int)> spans) {
  if (spans.isEmpty) return text;
  final buf = StringBuffer();
  var cursor = 0;
  var curStart = spans.first.$1;
  var curEnd = spans.first.$2;
  for (final (start, end) in spans.skip(1)) {
    if (start <= curEnd) {
      curEnd = end > curEnd ? end : curEnd;
      continue;
    }
    buf
      ..write(text.substring(cursor, curStart))
      ..write('[redacted]');
    cursor = curEnd;
    curStart = start;
    curEnd = end;
  }
  buf
    ..write(text.substring(cursor, curStart))
    ..write('[redacted]')
    ..write(text.substring(curEnd));
  return buf.toString();
}

/// [text] with every occurrence of each non-trivial [secret] (a visitor's
/// question, a contact message) replaced by `[redacted]`, then [scrubText].
/// Matches all secret spans on the original [text] and merges overlaps.
String redact(String text, Iterable<String> secrets) {
  final spans = _collectSecretSpans(text, secrets);
  return scrubText(_replaceMergedSpans(text, spans));
}

const _expectedAssistantErrors = [
  'device_cap',
  'ip_cap_minute',
  'safety_blocked',
  'safety',
  // Model safety / prompt blocks only (not "blocked by the client" network errors).
  'blockreason',
  'block_reason',
  'blocked due to',
  'prompt was blocked',
  'response was blocked',
  'candidate was blocked',
];

bool _matchesExpectedAssistantError(Object e) {
  final t = e.toString().toLowerCase();
  return _expectedAssistantErrors.any(t.contains);
}

/// Assistant failures caused by expected per-visitor limits (`device_cap`,
/// `ip_cap_minute`) or model safety blocks. Outages such as `billing`,
/// `global_cap`, and upstream `429` / `resource_exhausted` are NOT suppressed
/// so maintainers detect production incidents immediately (ADR-034, ADR-196).
bool isUserFacingAssistantError(Object e) => e is! TimeoutException && _matchesExpectedAssistantError(e);

/// Keys of form / free-text data that are never sent, wherever they appear
/// (extra, contexts, breadcrumb data). Compared lower-case.
const Set<String> sensitiveKeys = {
  'message', 'text', 'body', 'question', 'prompt', 'answer', 'name', 'phone', 'email', 'mail',
  'password', 'token', 'cookie', 'cookies', 'authorization', 'payload', 'input', 'query', 'value',
  'user', 'uid', 'ip', 'ip_address',
};

bool isSensitiveKey(String key) {
  final k = key.toLowerCase();
  return sensitiveKeys.contains(k) || k.contains('password') || k.contains('token') || k.contains('email');
}

/// The tags an error report may carry (anything else is dropped).
const Set<String> allowedTags = {'route', 'section', 'source', 'test'};

/// Sentry release name: `church-portal@<version>+<short sha>`; the SHA is
/// cut to 7 characters. Null without a SHA (the SDK then derives one from
/// the package info).
String? buildSentryRelease(String version, String sha) {
  final v = version.trim();
  final s = sha.trim();
  if (s.isEmpty) return null;
  final short = s.length > 7 ? s.substring(0, 7) : s;
  return 'church-portal@${v.isEmpty ? '0.0.0' : v}+$short';
}

final RegExp _ipv4Loopback = RegExp(r'^127(?:\.(?:25[0-5]|2[0-4]\d|1?\d?\d)){3}$');

/// True when [host] is a loopback web origin (`localhost`, `*.localhost`,
/// `127.0.0.0/8`, `::1`, or `0.0.0.0`) where Sentry reporting is suppressed.
bool isLoopbackWebHost(String? host) {
  if (host == null) return false;
  var h = host.trim().toLowerCase();
  if (h.startsWith('[') && h.endsWith(']') && h.length >= 2) {
    h = h.substring(1, h.length - 1).trim();
  }
  if (h.endsWith('.')) {
    h = h.substring(0, h.length - 1);
  }
  if (h.isEmpty) return false;
  return h == 'localhost' ||
      (h.endsWith('.localhost') && h.length > '.localhost'.length) ||
      h == '::1' ||
      h == '0.0.0.0' ||
      _ipv4Loopback.hasMatch(h);
}

/// Which Sentry DSN a build uses (ADR-034):
/// - loopback web hosts (`localhost`, `*.localhost`, `127.0.0.0/8`, `::1`,
///   `0.0.0.0`): off (null), so local release checks and CI headless runs never
///   send synthetic events to production Sentry;
/// - `--dart-define=SENTRY_DSN=…` wins; an empty value switches reporting off;
/// - otherwise release builds use the project's public [fallback] DSN (a
///   GitHub repository variable could not be created from the agent's tools,
///   and a DSN is public by design);
/// - debug / profile builds and tests without the define: off (null).
String? resolveSentryDsn({
  required bool hasDefine,
  required String define,
  required bool release,
  required String fallback,
  String? webHost,
}) {
  if (isLoopbackWebHost(webHost)) return null;
  if (hasDefine) return define.trim().isEmpty ? null : define.trim();
  return release && fallback.trim().isNotEmpty ? fallback.trim() : null;
}

/// `--dart-define=SENTRY_ENVIRONMENT` (CI: `production` on main, `preview`
/// on PR previews) or, without it, `production` for release builds and
/// `debug` otherwise.
String resolveSentryEnvironment({required String define, required bool release}) {
  final d = define.trim();
  if (d.isNotEmpty) return d;
  return release ? 'production' : 'debug';
}

/// Implemented by domain failures that carry a stable, non-minified error
/// type name for Sentry grouping (ADR-034, ADR-203).
abstract interface class StableErrorType {
  String get stableType;
}

const List<(String, String)> _errorTextTypeRules = [
  ('[firebase_auth/', 'FirebaseAuthException'),
  ('[cloud_firestore/', 'FirebaseException'),
  ('[firebase_ai/', 'FirebaseAiException'),
  ('[firebase_', 'FirebaseException'),
  ('firebaseauthexception', 'FirebaseAuthException'),
  ('firebaseaiexception', 'FirebaseAiException'),
  ('firebaseaisdkexception', 'FirebaseAiException'),
  ('firebase ai logic', 'FirebaseAiException'),
  ('firebaseexception', 'FirebaseException'),
  ('clientexception', 'ClientException'),
  ('socketexception', 'SocketException'),
  ('httpexception', 'HttpException'),
  ('platformexception', 'PlatformException'),
  ('assistant worker', 'AssistantServerException'),
  ('timeoutexception', 'TimeoutException'),
  ('formatexception', 'FormatException'),
  ('bad state:', 'StateError'),
  ('invalid argument', 'ArgumentError'),
  ('rangeerror', 'RangeError'),
  ('unsupported operation:', 'UnsupportedError'),
];

const Map<String, String> _privateTypeAliases = {
  '_Exception': 'Exception',
  '_TypeError': 'TypeError',
  '_CastError': 'TypeError',
  '_AssertionError': 'AssertionError',
  '_ClientSocketException': 'SocketException',
  '_SocketException': 'SocketException',
};

final RegExp _wrapperFailureRe = RegExp(r'^(AssistantFailure|ContactSubmitFailure)\(([A-Za-z0-9_]+)\):');
final RegExp _obfuscatedTypeRe = RegExp(r'^(?:minified:.+|[a-zA-Z0-9_]{1,2}(?:\.[a-zA-Z0-9_]{1,2})*)$');

String? _inferErrorTypeFromText(String text) {
  final lower = text.toLowerCase();
  for (final (marker, name) in _errorTextTypeRules) {
    if (lower.contains(marker)) return name;
  }
  return null;
}

String? _coreExceptionType(Object error) => switch (error) {
      TimeoutException() => 'TimeoutException',
      FormatException() => 'FormatException',
      _ => null,
    };

String? _coreErrorType(Object error) => switch (error) {
      StateError() => 'StateError',
      RangeError() => 'RangeError',
      ArgumentError() => 'ArgumentError',
      UnsupportedError() => 'UnsupportedError',
      ConcurrentModificationError() => 'ConcurrentModificationError',
      TypeError() => 'TypeError',
      AssertionError() => 'AssertionError',
      _ => null,
    };

/// Returns a stable, non-minified error type name for Sentry reporting
/// without calling `runtimeType.toString()` (ADR-203).
String stableErrorType(Object error) {
  if (error is StableErrorType) return error.stableType;
  final core = _coreExceptionType(error) ?? _coreErrorType(error);
  if (core != null) return core;
  final inferred = _inferErrorTypeFromText(error.toString());
  if (inferred != null) return inferred;
  if (error is Exception) return 'Exception';
  return error is Error ? 'Error' : 'UnknownError';
}

String? _extractWrapperFailureType(String? value) {
  if (value == null || value.isEmpty) return null;
  final m = _wrapperFailureRe.firstMatch(value);
  return m == null ? null : '${m.group(1)}(${m.group(2)})';
}

/// Normalizes a Sentry exception type so minified / obfuscated release names
/// (`minified:aB`, `_Exception`, `ab`) map to stable, non-minified types
/// without leaking PII (ADR-034, ADR-203).
String normalizeErrorTypeName(String? rawType, {String? value}) {
  final wrapped = _extractWrapperFailureType(value);
  if (wrapped != null) return wrapped;
  final trimmed = (rawType ?? '').trim();
  final base = trimmed.contains('<') ? trimmed.substring(0, trimmed.indexOf('<')) : trimmed;
  final alias = _privateTypeAliases[base];
  if (alias != null) return alias;
  if (base.isEmpty || _obfuscatedTypeRe.hasMatch(base)) {
    return (value != null ? _inferErrorTypeFromText(value) : null) ?? 'MinifiedError';
  }
  return base;
}

/// A contact-form submit failure as it may be reported: the error's type and
/// its scrubbed message — never the form's fields.
class ContactSubmitFailure implements Exception, StableErrorType {
  final String type;
  final String message;
  const ContactSubmitFailure(this.type, this.message);

  /// Creates a scrubbed [ContactSubmitFailure] with a stable non-minified type.
  factory ContactSubmitFailure.from(Object error) =>
      ContactSubmitFailure(stableErrorType(error), scrubText('$error'));

  @override
  String get stableType => 'ContactSubmitFailure($type)';

  @override
  String toString() => 'ContactSubmitFailure($type): $message';
}

/// Context keys the SDKs set themselves; custom ones (form state) are dropped.
const Set<String> sdkContextKeys = {
  'device', 'os', 'app', 'browser', 'runtime', 'gpu', 'culture', 'flutter_context', 'trace', 'response',
};

/// One breadcrumb as JSON (Sentry JS shape) scrubbed like the Dart ones; null = drop.
Map<String, dynamic>? scrubBreadcrumbJson(Map<String, dynamic> b) {
  final cat = '${b['category'] ?? ''}';
  if (cat.startsWith('ui.')) return null;
  final out = Map<String, dynamic>.of(b);
  if (out['message'] is String) out['message'] = scrubText(out['message'] as String);
  final data = out['data'];
  if (data is Map) {
    out['data'] = <String, dynamic>{
      for (final e in data.entries)
        if (!isSensitiveKey('${e.key}')) '${e.key}': ?_scrubValue('${e.key}', e.value),
    };
  } else {
    out.remove('data');
  }
  return out;
}

Object? _scrubValue(String key, Object? v) => switch (v) {
      final String s when key == 'url' || key == 'from' || key == 'to' => stripQuery(s),
      final String s => scrubText(s),
      final num n => n,
      final bool b => b,
      _ => null,
    };

/// A whole Sentry event as JSON (the shape the Sentry **JS** SDK hands to its
/// `beforeSend`), scrubbed with the same rules as `scrubEvent` (ADR-034): no
/// user / server name / extra / custom contexts, request without cookies, body
/// or headers but the User-Agent, no query strings, scrubbed messages,
/// exception values and breadcrumbs, only the allowed tags.
Map<String, dynamic> scrubEventJson(Map<String, dynamic> event) {
  final e = Map<String, dynamic>.of(event)
    ..remove('user')
    ..remove('extra')
    ..remove('server_name');
  final req = e['request'];
  if (req is Map) {
    String? ua;
    final headers = req['headers'];
    if (headers is Map) {
      for (final h in headers.entries) {
        if ('${h.key}'.toLowerCase() == 'user-agent' && h.value is String) ua = h.value as String;
      }
    }
    e['request'] = <String, dynamic>{
      if (req['url'] is String) 'url': stripQuery(req['url'] as String),
      if (req['method'] is String) 'method': req['method'],
      if (ua != null) 'headers': {'User-Agent': ua},
    };
  }
  final msg = e['message'];
  if (msg is String) {
    e['message'] = scrubText(msg);
  } else if (msg is Map) {
    e['message'] = <String, dynamic>{
      for (final k in ['formatted', 'message'])
        if (msg[k] is String) k: scrubText(msg[k] as String),
    };
  }
  final ex = e['exception'];
  if (ex is Map && ex['values'] is List) {
    e['exception'] = <String, dynamic>{
      ...ex.map((k, v) => MapEntry('$k', v)),
      'values': [
        for (final v in ex['values'] as List)
          if (v is Map) _scrubExceptionJsonItem(v),
      ],
    };
  }
  List<Map<String, dynamic>> crumbs(List l) => [
        for (final b in l)
          if (b is Map) ?scrubBreadcrumbJson(b.map((k, v) => MapEntry('$k', v))),
      ];
  final bc = e['breadcrumbs'];
  if (bc is List) {
    e['breadcrumbs'] = crumbs(bc);
  } else if (bc is Map && bc['values'] is List) {
    e['breadcrumbs'] = {'values': crumbs(bc['values'] as List)};
  }
  final tags = e['tags'];
  if (tags is Map) {
    e['tags'] = <String, dynamic>{
      for (final t in tags.entries)
        if (allowedTags.contains('${t.key}')) '${t.key}': t.key == 'route' && t.value is String ? stripQuery(t.value as String) : t.value,
    };
  }
  if (e['transaction'] is String) e['transaction'] = stripQuery(e['transaction'] as String);
  if (e['culprit'] is String) e['culprit'] = scrubText(e['culprit'] as String);
  final ctx = e['contexts'];
  if (ctx is Map) {
    e['contexts'] = <String, dynamic>{
      for (final c in ctx.entries)
        if (sdkContextKeys.contains('${c.key}')) '${c.key}': c.value,
    };
  }
  return e;
}

Map<String, dynamic> _scrubExceptionJsonItem(Map<dynamic, dynamic> raw) {
  final out = <String, dynamic>{
    for (final entry in raw.entries) '${entry.key}': entry.value,
  };
  final scrubbedValue = out['value'] is String ? scrubText(out['value'] as String) : null;
  if (scrubbedValue != null) out['value'] = scrubbedValue;
  final rawType = out['type'] is String ? out['type'] as String : null;
  if (rawType != null || scrubbedValue != null) {
    out['type'] = normalizeErrorTypeName(rawType, value: scrubbedValue);
  }
  return out;
}
