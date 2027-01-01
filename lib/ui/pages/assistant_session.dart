// Session-scoped Riverpod state for `/ask` (ADR-196).
// Kept inside the deferred `/ask` library boundary (imported only by
// `assistant_page.dart` and tests) so `firebase_ai` and `assistant_context`
// never enter `main.dart.js`.

import 'dart:math' as math;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show ProviderListenable;
import 'package:material_ui/material_ui.dart';

import '../../config/app_config.dart';
import '../../core/l10n.dart';
import '../../data/assistant_backend.dart';
import '../../data/assistant_usage_store.dart';
import '../../data/error_reporting.dart';
import '../../domain/assistant_context.dart';
import '../../domain/assistant_conversation.dart';
import '../../domain/assistant_quota.dart';
import '../../domain/assistant_settings.dart';
import '../../domain/booking_policy.dart';
import '../../domain/cairo_time.dart';
import '../../domain/contact_categories.dart';
import '../../domain/custom_content.dart';
import '../../domain/error_privacy.dart';
import '../../domain/features.dart';
import '../../domain/models.dart' show Season;
import '../../domain/schedule.dart' show isSeasonActiveAt;
import '../../domain/time_format.dart';
import '../../domain/today.dart' show SynaxariumData;
import '../../state/assistant_providers.dart';
import '../../state/contact_providers.dart';
import '../../state/providers.dart';

/// The model behind the assistant. Web: Firebase AI Logic. Android: the
/// Cloudflare Worker. Overridden in tests with a fake. Declared here, in the
/// deferred /ask chunk, so `firebase_ai` stays out of the main bundle.
final assistantModelProvider = Provider<AssistantModel>((ref) => createAssistantModel());

/// Whether `/ask` builds church grounding client-side from live Firestore
/// streams (web / Firebase AI Logic). False for server-grounded backends such
/// as Android's [WorkerAssistantModel] (ADR-202).
final assistantClientGroundingProvider = Provider<bool>(
  (ref) => ref.watch(assistantModelProvider) is! AssistantServerGrounded,
);

/// This device's daily question counter (ADR-031): shared_preferences
/// (localStorage on web). Overridden in tests with a [MemoryUsageStore].
final assistantUsageStoreProvider = FutureProvider<AssistantUsageStore>((ref) => PrefsUsageStore.load());

class AssistantMessage {
  final bool user;
  final String text;
  final LocalizedMessage? localizedText;
  final bool error;
  final String? retryQuestion;
  final AssistantFailureKind? failureKind;
  final AssistantOutcome? outcome;
  final bool retrying;

  const AssistantMessage(
    this.user,
    this.text, {
    this.localizedText,
    this.error = false,
    this.retryQuestion,
    this.failureKind,
    this.outcome,
    this.retrying = false,
  });

  String resolveText(BuildContext context) => localizedText?.resolve(context) ?? text;

  bool get showContactActions =>
      failureKind != null ||
      outcome == AssistantOutcome.serverRateLimitedDay ||
      outcome == AssistantOutcome.serverBusyOrQuota ||
      outcome == AssistantOutcome.safetyBlocked;
}

class AssistantSessionState {
  final List<AssistantMessage> messages;
  final bool busy;
  final ServerQuotaSnapshot? serverQuota;
  final String? serverQuotaDay;
  final AssistantOutcome? serverLimitOutcome;
  final int usageVersion;
  final bool authUnconfigured;

  const AssistantSessionState({
    this.messages = const [],
    this.busy = false,
    this.serverQuota,
    this.serverQuotaDay,
    this.serverLimitOutcome,
    this.usageVersion = 0,
    this.authUnconfigured = false,
  });

  bool get hasInPlaceRetry => messages.any((m) => m.retrying);

  bool _isServerStateValidForDay(String cairoDay) => serverQuotaDay == null || serverQuotaDay == cairoDay;

  ServerQuotaSnapshot? serverQuotaForDay(String cairoDay) =>
      _isServerStateValidForDay(cairoDay) ? serverQuota : null;

  AssistantOutcome? serverLimitOutcomeForDay(String cairoDay) =>
      _isServerStateValidForDay(cairoDay) ? serverLimitOutcome : null;

  AssistantSessionState copyWith({
    List<AssistantMessage>? messages,
    bool? busy,
    ServerQuotaSnapshot? serverQuota,
    bool clearServerQuota = false,
    String? serverQuotaDay,
    bool clearServerQuotaDay = false,
    AssistantOutcome? serverLimitOutcome,
    bool clearServerLimit = false,
    int? usageVersion,
    bool? authUnconfigured,
  }) =>
      AssistantSessionState(
        messages: messages ?? this.messages,
        busy: busy ?? this.busy,
        serverQuota: clearServerQuota ? null : (serverQuota ?? this.serverQuota),
        serverQuotaDay: clearServerQuotaDay ? null : (serverQuotaDay ?? this.serverQuotaDay),
        serverLimitOutcome: clearServerLimit ? null : (serverLimitOutcome ?? this.serverLimitOutcome),
        usageVersion: usageVersion ?? this.usageVersion,
        authUnconfigured: authUnconfigured ?? this.authUnconfigured,
      );
}

/// Reconciles local device remaining quota with server quota headers so
/// `askQuotaCaption` never shows a higher count than the binding server cap.
/// Daily server locks and snapshots expire once [todayCairoDay] advances past
/// [serverQuotaDay].
int? computeEffectiveRemaining({
  required int? localRemaining,
  required ServerQuotaSnapshot? serverQuota,
  AssistantOutcome? serverLimitOutcome,
  String? serverQuotaDay,
  String? todayCairoDay,
}) {
  if (localRemaining == null) return null;
  if (todayCairoDay != null && serverQuotaDay != null && serverQuotaDay != todayCairoDay) {
    return localRemaining;
  }
  if (serverLimitOutcome == AssistantOutcome.serverRateLimitedDay ||
      serverLimitOutcome == AssistantOutcome.serverBusyOrQuota) {
    return 0;
  }
  if (serverQuota == null || serverQuota.scope == ServerQuotaScope.ipMinute) {
    return localRemaining;
  }
  return math.min(localRemaining, serverQuota.remaining);
}

final assistantSessionProvider =
    NotifierProvider<AssistantSessionNotifier, AssistantSessionState>(AssistantSessionNotifier.new);

class AssistantSessionNotifier extends Notifier<AssistantSessionState> {
  late final AssistantConversation conversation;
  bool _inBackground = false;
  bool _backgroundedDuringAsk = false;
  bool _warmedUp = false;
  bool _disposed = false;
  bool _authDisabledLatched = false;
  bool _authDisabledReported = false;
  final Map<String, ProviderSubscription<Object?>> _groundingSubs = {};
  ProviderSubscription<FeatureSettings>? _featuresSub;
  bool _groundingActive = false;

  @visibleForTesting
  Future<void>? debugWarmUpFuture;

  @override
  AssistantSessionState build() {
    ref.onDispose(() {
      _disposed = true;
      _closeGroundingSubscriptions();
    });
    // Keep local platform/browser connectivity signal active without rebuilding AssistantPage.
    ref.listen(connectivityProvider, (_, _) {});
    conversation = AssistantConversation(
      ref.read(assistantModelProvider),
      defaultModel: AppConfig.geminiModel,
      fallbackModel: AppConfig.geminiFallbackModel,
      isBackgrounded: () => _inBackground,
      onError: _onConversationError,
    );
    _attachUsageStore();
    return const AssistantSessionState();
  }

  void _activateGroundingSubscriptions() {
    if (_disposed || _groundingActive) return;
    _groundingActive = true;
    _featuresSub = ref.listen(featuresProvider, (_, next) {
      if (!_disposed) _syncGroundingSubscriptions(next);
    });
    _syncGroundingSubscriptions(ref.read(featuresProvider));
  }

  void _syncSub(String key, bool enabled, ProviderListenable<Object?> provider) {
    if (enabled) {
      _groundingSubs.putIfAbsent(key, () => ref.listen(provider, (_, _) {}));
    } else {
      _groundingSubs.remove(key)?.close();
    }
  }

  void _syncGroundingSubscriptions(FeatureSettings f) {
    final scheduleOn = f.enabled(Sections.schedule);
    final contactOn = f.enabled(Sections.contactForm);
    final priestsOn = f.enabled(Sections.priests) || f.enabled(Sections.departedPriests);
    final customSectionsOn = f.enabled(Sections.customSections);
    final customPagesOn = f.enabled(Sections.customPages);
    _syncSub(Sections.schedule, scheduleOn, liturgiesProvider);
    _syncSub('seasons', scheduleOn || contactOn, seasonsProvider);
    _syncSub(Sections.meetings, f.enabled(Sections.meetings), meetingsProvider);
    _syncSub(Sections.activities, f.enabled(Sections.activities), activitiesProvider);
    _syncSub(Sections.services, f.enabled(Sections.services), facilitiesProvider);
    _syncSub(Sections.alerts, f.enabled(Sections.alerts), alertsProvider);
    _syncSub(Sections.priests, priestsOn, priestsProvider);
    _syncSub(Sections.saints, f.enabled(Sections.saints), saintsProvider);
    _syncSub('synaxarium', f.today.commemoration, synaxariumProvider);
    _syncSub(Sections.milestones, f.enabled(Sections.milestones), milestonesProvider);
    _syncSub(Sections.contactForm, contactOn, contactSettingsProvider);
    _syncSub('rawCategories', customSectionsOn, rawCategoriesProvider);
    _syncSub('categories', customSectionsOn, categoriesProvider);
    _syncSub('entries', customSectionsOn, entriesProvider);
    _syncSub('rawPages', customPagesOn, rawPagesProvider);
    _syncSub('customPages', customPagesOn, customPagesProvider);
  }

  void _closeGroundingSubscriptions() {
    _featuresSub?.close();
    _featuresSub = null;
    for (final sub in _groundingSubs.values) {
      sub.close();
    }
    _groundingSubs.clear();
    _groundingActive = false;
  }

  void _onConversationError(AssistantFailure failure, StackTrace st) {
    if (failure.isTimeout && (_inBackground || _backgroundedDuringAsk)) return;
    if (isAnonymousAuthDisabledError(failure)) {
      _authDisabledLatched = true;
      if (_authDisabledReported) return;
      _authDisabledReported = true;
    }
    ErrorReporting.capture(failure, st, section: 'assistant');
  }

  void _reportAuthDisabledOnce(Object error, StackTrace st, {Iterable<String> secrets = const []}) {
    if (_authDisabledReported) return;
    _authDisabledReported = true;
    ErrorReporting.capture(AssistantFailure.from(error, secrets), st, section: 'assistant');
  }

  void _latchAuthUnconfigured(Object error, StackTrace st, {Iterable<String> secrets = const []}) {
    _authDisabledLatched = true;
    _reportAuthDisabledOnce(error, st, secrets: secrets);
    if (_disposed) return;
    final hasNotice = state.messages.any((m) => m.failureKind == AssistantFailureKind.unconfigured);
    state = state.copyWith(
      authUnconfigured: true,
      messages: hasNotice || state.busy ? null : [...state.messages, _failureMsg(AssistantFailureKind.unconfigured, '')],
    );
  }

  void _attachUsageStore() {
    ref.read(assistantUsageStoreProvider.future).then(
      (u) {
        if (_disposed) return;
        conversation.limiter.usage ??= u;
        state = state.copyWith(usageVersion: state.usageVersion + 1);
      },
      onError: (Object _) {
        if (_disposed) return;
        conversation.limiter.usage ??= MemoryUsageStore();
        state = state.copyWith(usageVersion: state.usageVersion + 1);
      },
    );
  }

  void warmUpIfNeeded() {
    if (_warmedUp) return;
    _warmedUp = true;
    if (!ref.read(firebaseStatusProvider).appCheckActive) return;
    final model = ref.read(assistantModelProvider);
    debugWarmUpFuture = Future.microtask(() => _runWarmUp(model));
  }

  Future<void> _runWarmUp(AssistantModel model) async {
    try {
      await model.warmUp();
    } catch (e, st) {
      if (!_disposed && isAnonymousAuthDisabledError(e)) {
        _latchAuthUnconfigured(e, st);
      }
      return;
    }
    if (_disposed) return;
    final latched = model is AssistantAuthHealthAware ? (model as AssistantAuthHealthAware).latchedAuthError : null;
    if (latched != null && isAnonymousAuthDisabledError(latched.$1)) {
      _latchAuthUnconfigured(latched.$1, latched.$2);
    }
  }

  void setBackgrounded(bool bg) {
    _inBackground = bg;
    if (bg && state.busy) _backgroundedDuringAsk = true;
  }

  /// Clears visible transcript and replayed multi-turn history without resetting
  /// daily quota or rolling 1-minute rate-limit timestamps.
  void resetConversation() {
    if (state.busy) return;
    conversation.clearHistory();
    final contactEnabled = ref.read(featuresProvider).routeEnabled('/contact');
    state = state.copyWith(
      messages: state.authUnconfigured
          ? [_failureMsg(AssistantFailureKind.unconfigured, '', contactEnabled: contactEnabled)]
          : const [],
    );
  }

  bool _isOnline() =>
      ref.read(connectivityProvider).value ?? ref.read(connectivityEnvProvider).isOnline;

  List<String> _activeSeasonKeys(DateTime now) {
    if (ref.read(assistantClientGroundingProvider)) {
      return [
        for (final season in ref.read(seasonsProvider).value ?? const <Season>[])
          if (isSeasonActiveAt(season, now)) season.key,
      ];
    }
    final preset = ref.read(featuresStreamProvider).value?.seasonPreset;
    if (preset != null && preset.seasonKey.isNotEmpty && preset.seasonRunningAt(now)) {
      return [preset.seasonKey];
    }
    return const [];
  }

  AssistantSettings get _settings {
    final s = ref.read(assistantSettingsProvider).value ?? AssistantSettings.defaults;
    final now = ref.read(nowProvider).value ?? DateTime.now();
    return s.withSeasonLimit(_activeSeasonKeys(now));
  }

  ({ContactSettings contact, List<CustomCategory> categories, List<CategoryEntry> entries, List<CustomPage> pages})
      _customInputs(FeatureSettings f, DateTime now) => (
            contact: f.enabled(Sections.contactForm)
                ? effectiveContactSettings(
                    stored: ref.read(contactSettingsProvider).value,
                    weddingBookingOff: f.weddingBookingOff,
                    seasons: ref.read(seasonsProvider).value ?? const <Season>[],
                    now: now,
                  )
                : ContactSettings.defaults,
            categories: f.enabled(Sections.customSections) ? (ref.read(categoriesProvider).value ?? const []) : const [],
            entries: f.enabled(Sections.customSections) ? (ref.read(entriesProvider).value ?? const []) : const [],
            pages: f.enabled(Sections.customPages) ? (ref.read(customPagesProvider).value ?? const []) : const [],
          );

  List<Future<Object?>> _enabledSectionFutures(FeatureSettings f, Set<String> done, Set<String> pending) {
    final futures = <Future<Object?>>[];
    void addIf(String key, bool on, Future<Object?> Function() load) {
      if (!on || done.contains(key)) return;
      pending.add(key);
      futures.add(load());
    }

    addIf(Sections.schedule, f.enabled(Sections.schedule), () => ref.read(liturgiesProvider.future));
    addIf('seasons', f.enabled(Sections.schedule) || f.enabled(Sections.contactForm), () => ref.read(seasonsProvider.future));
    addIf(Sections.meetings, f.enabled(Sections.meetings), () => ref.read(meetingsProvider.future));
    addIf(Sections.activities, f.enabled(Sections.activities), () => ref.read(activitiesProvider.future));
    addIf(Sections.services, f.enabled(Sections.services), () => ref.read(facilitiesProvider.future));
    addIf(Sections.alerts, f.enabled(Sections.alerts), () => ref.read(alertsProvider.future));
    final priestsOn = f.enabled(Sections.priests) || f.enabled(Sections.departedPriests);
    addIf(Sections.priests, priestsOn, () => ref.read(priestsProvider.future));
    addIf(Sections.saints, f.enabled(Sections.saints), () => ref.read(saintsProvider.future));
    addIf(Sections.milestones, f.enabled(Sections.milestones), () => ref.read(milestonesProvider.future));
    addIf(Sections.contactForm, f.enabled(Sections.contactForm), () => ref.read(contactSettingsProvider.future));
    addIf(Sections.customSections, f.enabled(Sections.customSections), () => ref.read(rawCategoriesProvider.future));
    addIf('entries', f.enabled(Sections.customSections), () => ref.read(entriesProvider.future));
    addIf(Sections.customPages, f.enabled(Sections.customPages), () => ref.read(rawPagesProvider.future));
    addIf(
      'synaxarium',
      f.today.commemoration,
      () => ref
          .read(synaxariumProvider.future)
          .timeout(const Duration(seconds: 3))
          .catchError((Object _) => SynaxariumData.empty),
    );
    return futures;
  }

  Future<void> _awaitContent() async {
    final deadline = DateTime.now().add(const Duration(seconds: 10));
    final done = <String>{};
    try {
      await Future.wait<Object?>([
        waitForAsyncProvider(ref, settingsProvider),
        waitForAsyncProvider(ref, featuresStreamProvider),
        ref.read(assistantSettingsProvider.future),
      ]).timeout(deadline.difference(DateTime.now()));
      while (true) {
        final pending = <String>{};
        final futures = _enabledSectionFutures(ref.read(featuresProvider), done, pending);
        if (futures.isEmpty) break;
        final left = deadline.difference(DateTime.now());
        if (left <= Duration.zero) break;
        await Future.wait<Object?>(futures).timeout(left);
        done.addAll(pending);
      }
    } catch (e) {
      debugPrint('Assistant: content not fully loaded: $e');
    }
  }

  List<T> _readListIf<T>(bool on, ProviderListenable<AsyncValue<List<T>>> provider) =>
      on ? (ref.read(provider).value ?? const []) : const [];

  String _buildInstruction(DateTime now) {
    final f = ref.read(featuresProvider).effectiveAt(now);
    final c = _customInputs(f, now);
    final scheduleOn = f.enabled(Sections.schedule);
    final priestsOn = f.enabled(Sections.priests) || f.enabled(Sections.departedPriests);
    return buildAssistantInstruction(AssistantPromptData(
      settings: ref.read(settingsProvider).requireValue,
      liturgies: _readListIf(scheduleOn, liturgiesProvider),
      seasons: _readListIf(scheduleOn || f.enabled(Sections.contactForm), seasonsProvider),
      meetings: _readListIf(f.enabled(Sections.meetings), meetingsProvider),
      activities: _readListIf(f.enabled(Sections.activities), activitiesProvider),
      facilities: _readListIf(f.enabled(Sections.services), facilitiesProvider),
      now: now,
      features: f,
      alerts: _readListIf(f.enabled(Sections.alerts), alertsProvider),
      priests: _readListIf(priestsOn, priestsProvider),
      saints: _readListIf(f.enabled(Sections.saints), saintsProvider),
      milestones: _readListIf(f.enabled(Sections.milestones), milestonesProvider),
      assistant: _settings,
      categories: c.categories,
      entries: c.entries,
      pages: c.pages,
      contact: c.contact,
      synaxarium: f.today.commemoration ? (ref.read(synaxariumProvider).value ?? SynaxariumData.empty) : SynaxariumData.empty,
    ));
  }

  /// Derives history invalidation from the full built instruction plus enabled
  /// sections (ADR-197): any change to seasons, programmes, alerts, regular
  /// liturgies, contacts, Synaxarium, banners, preset phase, or Cairo/Coptic
  /// day clears replayed history automatically.
  String _historyKey(String instruction, DateTime now) {
    final f = ref.read(featuresProvider).effectiveAt(now);
    final sections = [for (final s in Sections.all) if (f.enabled(s)) s].join(',');
    return '$sections\u0000$instruction';
  }

  String _serverGroundedHistoryKey(FeatureSettings f, DateTime now) {
    final sections = [for (final s in Sections.all) if (f.enabled(s)) s].join(',');
    final seasonKey = _activeSeasonKeys(now).join(',');
    return '$sections\u0000${cairoDayKey(now)}\u0000$seasonKey';
  }

  static String _cairoStamp(DateTime now) {
    final n = CairoTime.fromInstant(now);
    String two(int v) => v.toString().padLeft(2, '0');
    return '${n.year}-${two(n.month)}-${two(n.day)} ${two(n.hour)}:${two(n.minute)} (${weekdayNamesEn[n.weekday]})';
  }

  static String _promptStamp(DateTime now) => '[Current Cairo time: ${_cairoStamp(now)}]';

  Future<void> _ensurePrecheckReady() async {
    if (!ref.read(assistantSettingsProvider).hasValue) {
      final sub = ref.container.listen(assistantSettingsProvider, (_, _) {});
      try {
        await ref.read(assistantSettingsProvider.future).timeout(const Duration(seconds: 5));
      } catch (_) {} finally {
        sub.close();
      }
    }
    if (ref.read(assistantClientGroundingProvider) && !ref.read(seasonsProvider).hasValue) {
      try {
        await ref.read(seasonsProvider.future).timeout(const Duration(seconds: 5));
      } catch (_) {}
    }
    if (conversation.limiter.usage == null) {
      try {
        conversation.limiter.usage ??= await ref.read(assistantUsageStoreProvider.future);
      } catch (_) {
        conversation.limiter.usage ??= MemoryUsageStore();
      }
    }
  }

  static String _failureKey(AssistantFailureKind kind, {bool contactEnabled = true}) => switch (kind) {
        AssistantFailureKind.offline => contactEnabled ? 'askErrorOffline' : 'askErrorOfflineNoContact',
        AssistantFailureKind.overloaded => contactEnabled ? 'askErrorOverloaded' : 'askErrorOverloadedNoContact',
        AssistantFailureKind.timeout => contactEnabled ? 'askErrorTimeout' : 'askErrorTimeoutNoContact',
        AssistantFailureKind.throttled => contactEnabled ? 'askErrorThrottled' : 'askErrorThrottledNoContact',
        AssistantFailureKind.unconfigured => contactEnabled ? 'askErrorUnconfigured' : 'askErrorUnconfiguredNoContact',
        AssistantFailureKind.generic => contactEnabled ? 'askErrorGeneric' : 'askErrorGenericNoContact',
      };

  static AssistantMessage _failureMsg(
    AssistantFailureKind kind,
    String question, {
    bool contactEnabled = true,
  }) =>
      AssistantMessage(
        false,
        '',
        localizedText: LocalizedMessage(_failureKey(kind, contactEnabled: contactEnabled)),
        error: true,
        retryQuestion: kind.retryable ? question : null,
        failureKind: kind,
      );

  static LocalizedMessage _blockedMessage(
    AssistantOutcome o,
    AssistantSettings s, {
    bool contactEnabled = true,
  }) =>
      switch (o) {
        AssistantOutcome.rateLimitedMinute => const LocalizedMessage('askSlowDown'),
        AssistantOutcome.rateLimitedDay => LocalizedMessage(
            contactEnabled ? 'askDayLimit' : 'askDayLimitNoContact',
            numericArgs: {'n': s.perDay},
          ),
        AssistantOutcome.serverRateLimitedMinute => const LocalizedMessage('askServerMinuteLimit'),
        AssistantOutcome.serverRateLimitedDay => const LocalizedMessage('askServerDayLimit'),
        AssistantOutcome.serverBusyOrQuota => const LocalizedMessage('askServerBusyOrQuota'),
        AssistantOutcome.safetyBlocked => const LocalizedMessage('askSafetyBlocked'),
        AssistantOutcome.invalid => LocalizedMessage('askTooLong', numericArgs: {'n': s.maxChars}),
        _ => const LocalizedMessage('askError'),
      };

  static String _sourceSearchText(
    String question,
    AssistantSettings s, {
    required bool contactEnabled,
  }) {
    final ar = looksArabic(question);
    final domains = s.effectiveSourceDomains;
    final searchLabel = ar ? 'ابحث في ${domains.join('، ')}' : 'Search ${domains.join(', ')}';
    final contactLabel = ar ? 'صفحة تواصل معنا' : 'Contact page';
    final lines = [
      s.faithReply(ar),
      '- [$searchLabel](${sourceSearchUrl(domains, question)})',
      if (contactEnabled) '- [$contactLabel](/contact)',
    ];
    return lines.join('\n');
  }

  static AssistantMessage _replyToMsg(
    AssistantReply r,
    String q,
    AssistantSettings s, {
    required bool contactEnabled,
  }) =>
      switch (r.outcome) {
        AssistantOutcome.answer || AssistantOutcome.refused => AssistantMessage(false, r.text, outcome: r.outcome),
        AssistantOutcome.sourceSearch => AssistantMessage(
            false,
            _sourceSearchText(q, s, contactEnabled: contactEnabled),
            outcome: r.outcome,
          ),
        AssistantOutcome.error => _failureMsg(
            r.failureKind ?? AssistantFailureKind.generic,
            q,
            contactEnabled: contactEnabled,
          ),
        AssistantOutcome.serverRateLimitedMinute => AssistantMessage(
            false,
            '',
            localizedText: _blockedMessage(
              AssistantOutcome.serverRateLimitedMinute,
              s,
              contactEnabled: contactEnabled,
            ),
            error: true,
            retryQuestion: q,
            outcome: AssistantOutcome.serverRateLimitedMinute,
          ),
        final o => AssistantMessage(
            false,
            '',
            localizedText: _blockedMessage(o, s, contactEnabled: contactEnabled),
            error: true,
            outcome: o,
          ),
      };

  void _applyOutcomeMessage(
    AssistantMessage msg, {
    required String cairoDay,
    int? replaceIndex,
    AssistantOutcome? replyOutcome,
  }) {
    final next = List<AssistantMessage>.of(state.messages);
    if (replaceIndex != null && replaceIndex >= 0 && replaceIndex < next.length) {
      next[replaceIndex] = msg;
    } else {
      next.add(msg);
    }
    final dayChanged = state.serverQuotaDay != null && state.serverQuotaDay != cairoDay;
    final isServerLimit = replyOutcome == AssistantOutcome.serverRateLimitedDay ||
        replyOutcome == AssistantOutcome.serverBusyOrQuota;
    final freshQuota = conversation.serverQuotaForDay(cairoDay);
    final clearLimit = dayChanged ||
        replyOutcome == AssistantOutcome.answer ||
        replyOutcome == AssistantOutcome.refused ||
        replyOutcome == AssistantOutcome.sourceSearch;
    final nextQuota = freshQuota ?? (dayChanged ? null : state.serverQuota);
    final nextLimitOutcome = isServerLimit ? replyOutcome : (clearLimit ? null : state.serverLimitOutcome);
    final hasServerState = nextQuota != null || nextLimitOutcome != null;
    final nextServerDay = isServerLimit || freshQuota != null
        ? cairoDay
        : (hasServerState ? state.serverQuotaDay : null);
    state = state.copyWith(
      messages: next,
      serverQuota: nextQuota,
      clearServerQuota: nextQuota == null,
      serverQuotaDay: nextServerDay,
      clearServerQuotaDay: nextServerDay == null,
      serverLimitOutcome: nextLimitOutcome,
      clearServerLimit: nextLimitOutcome == null,
      usageVersion: state.usageVersion + 1,
    );
  }

  bool _shortCircuitFailure(
    AssistantFailureKind kind,
    String q, {
    int? replaceIndex,
    VoidCallback? onAccepted,
  }) {
    final isRetry = replaceIndex != null && replaceIndex >= 0 && replaceIndex < state.messages.length;
    final contactEnabled = ref.read(featuresProvider).routeEnabled('/contact');
    final next = List<AssistantMessage>.of(state.messages);
    if (isRetry) {
      next[replaceIndex] = _failureMsg(kind, q, contactEnabled: contactEnabled);
    } else {
      onAccepted?.call();
      next
        ..add(AssistantMessage(true, q))
        ..add(_failureMsg(kind, q, contactEnabled: contactEnabled));
    }
    state = state.copyWith(
      messages: next,
      authUnconfigured: _authDisabledLatched ? true : null,
    );
    return !isRetry;
  }

  /// Sends [rawQuestion]. When [replaceIndex] is set (tapping Retry on a failed
  /// bubble), replaces that bubble in-place without adding a duplicate user
  /// message bubble. Calls [onAccepted] only once precheck passes.
  Future<bool> send(String rawQuestion, {int? replaceIndex, VoidCallback? onAccepted}) async {
    final q = rawQuestion.trim();
    if (q.isEmpty || state.busy) return false;
    if (_authDisabledLatched) {
      return _shortCircuitFailure(
        AssistantFailureKind.unconfigured,
        q,
        replaceIndex: replaceIndex,
        onAccepted: onAccepted,
      );
    }
    if (!_isOnline()) {
      return _shortCircuitFailure(
        AssistantFailureKind.offline,
        q,
        replaceIndex: replaceIndex,
        onAccepted: onAccepted,
      );
    }
    final isRetry = replaceIndex != null && replaceIndex >= 0 && replaceIndex < state.messages.length;

    _backgroundedDuringAsk = _inBackground;
    if (isRetry) {
      final next = List<AssistantMessage>.of(state.messages);
      next[replaceIndex] = const AssistantMessage(false, '', retrying: true);
      state = state.copyWith(messages: next, busy: true);
    } else {
      state = state.copyWith(busy: true);
    }

    var shouldClearInput = false;
    var activeNow = ref.read(nowProvider).value ?? DateTime.now();
    final seasonsSub = ref.read(assistantClientGroundingProvider) ? ref.listen(seasonsProvider, (_, _) {}) : null;
    try {
      await _ensurePrecheckReady();
      final s = _settings;
      final now = ref.read(nowProvider).value ?? DateTime.now();
      activeNow = now;
      final blocked = conversation.precheck(q, s, now, stamp: _promptStamp(now));
      if (blocked != null) {
        final contactEnabled = ref.read(featuresProvider).routeEnabled('/contact');
        _applyOutcomeMessage(
          AssistantMessage(
            false,
            '',
            localizedText: _blockedMessage(blocked, s, contactEnabled: contactEnabled),
            error: true,
            retryQuestion: isRetry && blocked == AssistantOutcome.rateLimitedMinute ? q : null,
            outcome: blocked,
          ),
          cairoDay: cairoDayKey(now),
          replaceIndex: isRetry ? replaceIndex : null,
          replyOutcome: blocked,
        );
        return false;
      }
      if (!isRetry) {
        shouldClearInput = true;
        onAccepted?.call();
        state = state.copyWith(messages: [...state.messages, AssistantMessage(true, q)]);
      }
      final clientGrounding = ref.read(assistantClientGroundingProvider);
      if (clientGrounding) {
        _activateGroundingSubscriptions();
        await _awaitContent();
      }
      final askNow = ref.read(nowProvider).value ?? DateTime.now();
      activeNow = askNow;
      final f = ref.read(featuresProvider).effectiveAt(askNow);
      final instruction = clientGrounding ? _buildInstruction(askNow) : '';
      final historyKey = clientGrounding ? _historyKey(instruction, askNow) : _serverGroundedHistoryKey(f, askNow);
      final r = await conversation.ask(
        q,
        settings: _settings,
        instruction: instruction,
        historyKey: historyKey,
        now: askNow,
        stamp: _promptStamp(askNow),
        enabled: f.enabled,
      );
      final liveSettings = _settings;
      final contactEnabled = ref.read(featuresProvider).routeEnabled('/contact');
      _applyOutcomeMessage(
        _replyToMsg(r, q, liveSettings, contactEnabled: contactEnabled),
        cairoDay: cairoDayKey(askNow),
        replaceIndex: isRetry ? replaceIndex : null,
        replyOutcome: r.outcome,
      );
    } catch (e, st) {
      debugPrint('Assistant error: ${stableErrorType(e)}');
      if (isAnonymousAuthDisabledError(e)) {
        _authDisabledLatched = true;
        _reportAuthDisabledOnce(e, st, secrets: [q]);
      } else {
        final bgTimeout = isTimeoutAssistantError(e) && (_inBackground || _backgroundedDuringAsk);
        if (!isUserFacingAssistantError(e) && !bgTimeout) {
          ErrorReporting.capture(AssistantFailure.from(e, [q]), st, section: 'assistant');
        }
      }
      final typed = classifyServerOutcome(e);
      final contactEnabled = ref.read(featuresProvider).routeEnabled('/contact');
      final msg = typed != null
          ? AssistantMessage(
              false,
              '',
              localizedText: _blockedMessage(
                typed,
                _settings,
                contactEnabled: contactEnabled,
              ),
              error: true,
              retryQuestion: typed == AssistantOutcome.serverRateLimitedMinute ? q : null,
              outcome: typed,
            )
          : _failureMsg(classifyAssistantFailure(e), q, contactEnabled: contactEnabled);
      _applyOutcomeMessage(
        msg,
        cairoDay: cairoDayKey(activeNow),
        replaceIndex: isRetry ? replaceIndex : null,
        replyOutcome: typed,
      );
    } finally {
      seasonsSub?.close();
      if (!_disposed) {
        state = state.copyWith(
          busy: false,
          usageVersion: state.usageVersion + 1,
          authUnconfigured: _authDisabledLatched ? true : null,
        );
      }
    }
    return shouldClearInput;
  }
}
