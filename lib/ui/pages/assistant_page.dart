import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../config/app_config.dart';
import '../../core/l10n.dart';
import '../../core/theme.dart';
import '../../data/assistant_backend.dart';
import '../../data/assistant_usage_store.dart';
import '../../data/error_reporting.dart';
import '../../domain/assistant_context.dart';
import '../../domain/assistant_conversation.dart';
import '../../domain/assistant_quota.dart';
import '../../domain/assistant_settings.dart';
import '../../domain/contact_categories.dart';
import '../../domain/custom_content.dart';
import '../../domain/cairo_time.dart';
import '../../domain/error_privacy.dart';
import '../../domain/features.dart';
import '../../domain/models.dart' show Season;
import '../../domain/schedule.dart' show isSeasonActiveAt;
import '../../domain/simple_markdown.dart' show arabicScriptRe, formatAssistantReply;
import '../../domain/time_format.dart';
import '../../domain/today.dart' show SynaxariumData;
import '../../state/providers.dart';
import '../widgets/assistant_gate.dart';
import '../widgets/common.dart';
import '../widgets/safe_markdown.dart';

const Map<String, List<String>> _assistantStrings = {
  'askHint': ['اكتب سؤالك… مثل: متى قداس الجمعة؟', 'Type your question… e.g. When is the Friday liturgy?'],
  'askDisclaimer': ['إجابات آلية قد تحتوي أخطاء — تأكد بالاتصال بالكنيسة.', 'Automated answers may contain mistakes — confirm by calling the church.'],
  'askError': ['تعذّر الحصول على إجابة الآن. حاول مرة أخرى.', 'Could not get an answer right now. Please try again.'],
  'askSlowDown': [
    'أرسلت أسئلة كثيرة في وقت قصير. انتظر دقيقة ثم حاول مرة أخرى.',
    'You sent several questions in a short time. Please wait a minute and try again.',
  ],
  'askDayLimit': [
    'وصلت إلى حد الأسئلة اليومي ({n}) على هذا الجهاز. يتجدد بعد منتصف الليل. وللاستفسار يسعدنا تواصلك عبر [صفحة تواصل معنا](/contact).',
    "You've reached today's limit of {n} questions on this device. It resets at midnight. Meanwhile, we're happy to help via the [contact page](/contact).",
  ],
  'askTooLong': ['السؤال طويل جدًا (الحد الأقصى {n} حرفًا).', 'The question is too long (at most {n} characters).'],
  'askQuotaLeft': [
    'متبقي {left} من {limit} أسئلة اليوم · يتجدد منتصف الليل',
    '{left} of {limit} questions left today · Resets at Cairo midnight',
  ],
  'askQuotaReset': [
    'انتهى الحد اليومي ({limit}) · يتجدد عند منتصف ليل القاهرة',
    'Daily limit reached ({limit}) · Resets at Cairo midnight',
  ],
};

class _Msg {
  final bool user;
  final String text;
  final LocalizedMessage? localizedText;
  final bool error;
  final String? retryQuestion;
  final AssistantFailureKind? failureKind;
  const _Msg(
    this.user,
    this.text, {
    this.localizedText,
    this.error = false,
    this.retryQuestion,
    this.failureKind,
  });

  String resolveText(BuildContext context) => localizedText?.resolve(context) ?? text;
}

/// The model behind the assistant. Web: Firebase AI Logic. Android: the
/// Cloudflare Worker. Overridden in tests with a fake. Declared here, in the
/// deferred /ask chunk, so `firebase_ai` stays out of the main bundle.
final assistantModelProvider = Provider<AssistantModel>((ref) => createAssistantModel());

/// This device's daily question counter (ADR-031): shared_preferences
/// (localStorage on web). Overridden in tests with a [MemoryUsageStore].
final assistantUsageStoreProvider = FutureProvider<AssistantUsageStore>((ref) => PrefsUsageStore.load());

/// "Ask the church" assistant — Gemini via Firebase AI Logic (ADR-014,
/// ADR-029), grounded on the live portal content through the system
/// instruction, limited to church topics (out-of-scope questions get the
/// admin's refusal message) and rate-limited per visit.
class AssistantPage extends ConsumerStatefulWidget {
  const AssistantPage({super.key});

  @override
  ConsumerState<AssistantPage> createState() => _AssistantPageState();
}

class _AssistantPageState extends ConsumerState<AssistantPage> with WidgetsBindingObserver {
  final _input = TextEditingController();
  final _scroll = ScrollController();
  final List<_Msg> _messages = [];
  bool _busy = false;
  bool _inBackground = false;
  bool _backgroundedDuringAsk = false;
  bool _scrollOnResume = false;
  late final AssistantConversation _conversation = AssistantConversation(
    ref.read(assistantModelProvider),
    defaultModel: AppConfig.geminiModel,
    isBackgrounded: () => _inBackground,
    onError: (failure, st) {
      if (failure.isTimeout && (_inBackground || _backgroundedDuringAsk)) return;
      ErrorReporting.capture(failure, st, section: 'assistant');
    },
  );

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    ref.read(assistantUsageStoreProvider.future).then(
      (u) => _conversation.limiter.usage ??= u,
      onError: (Object _) {
        _conversation.limiter.usage ??= MemoryUsageStore();
        if (mounted) setState(() {});
      },
    );
    // Mint the App Check token while the visitor reads the welcome, so the
    // first question does not race it (the model also retries once).
    if (ref.read(firebaseStatusProvider).appCheckActive) {
      ref.read(assistantModelProvider).warmUp();
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.hidden || state == AppLifecycleState.paused) {
      _inBackground = true;
      if (_busy) _backgroundedDuringAsk = true;
    } else if (state == AppLifecycleState.resumed) {
      _inBackground = false;
      if (_scrollOnResume) {
        _scrollOnResume = false;
        _scrollDown();
      }
    }
  }

  /// Keeps every provider the instruction is built from subscribed while the
  /// page is open. Riverpod 3 pauses a provider nobody listens to, so a
  /// stream the page only `read` (liturgies, meetings, priests…) never
  /// delivered on a direct visit to /ask: `_awaitContent` timed out and the
  /// first prompt had empty sections ("no mass schedule data"). Watching them
  /// also starts loading them as soon as the page opens. Contact types and
  /// custom sections / pages only while their section is on.
  void _watchGrounding() {
    final f = ref.watch(featuresProvider);
    ref
      ..watch(connectivityProvider)
      ..watch(featuresStreamProvider)
      ..watch(liturgiesProvider)
      ..watch(seasonsProvider)
      ..watch(meetingsProvider)
      ..watch(activitiesProvider)
      ..watch(facilitiesProvider)
      ..watch(alertsProvider)
      ..watch(priestsProvider)
      ..watch(saintsProvider);
    if (f.enabled(Sections.milestones)) ref.watch(milestonesProvider);
    if (f.enabled(Sections.contactForm)) ref.watch(contactSettingsProvider);
    if (f.enabled(Sections.customSections)) {
      ref
        ..watch(categoriesProvider)
        ..watch(entriesProvider);
    }
    if (f.enabled(Sections.customPages)) ref.watch(customPagesProvider);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _input.dispose();
    _scroll.dispose();
    super.dispose();
  }

  /// Waits (briefly) for every content stream the instruction is built from,
  /// so the first question is not answered from a partial context. Sections
  /// switched on while waiting are picked up: the section flags are re-read
  /// after each round until they stop changing (within the 10 s budget).
  Future<void> _awaitContent() async {
    final deadline = DateTime.now().add(const Duration(seconds: 10));
    final done = <String>{};
    try {
      await Future.wait<Object?>([
        ref.read(settingsProvider.future),
        ref.read(featuresStreamProvider.future),
        ref.read(assistantSettingsProvider.future),
        ref.read(liturgiesProvider.future),
        ref.read(seasonsProvider.future),
        ref.read(meetingsProvider.future),
        ref.read(activitiesProvider.future),
        ref.read(facilitiesProvider.future),
        ref.read(alertsProvider.future),
        ref.read(priestsProvider.future),
        ref.read(saintsProvider.future),
      ]).timeout(deadline.difference(DateTime.now()));
      while (true) {
        final f = ref.read(featuresProvider);
        // Grounded only while their section is on.
        final pending = {
          if (f.enabled(Sections.milestones)) Sections.milestones,
          if (f.enabled(Sections.contactForm)) Sections.contactForm,
          if (f.enabled(Sections.customSections)) Sections.customSections,
          if (f.enabled(Sections.customPages)) Sections.customPages,
        }.difference(done);
        if (pending.isEmpty) break;
        final left = deadline.difference(DateTime.now());
        if (left <= Duration.zero) break;
        await Future.wait<Object?>([
          if (pending.contains(Sections.milestones)) ref.read(milestonesProvider.future),
          if (pending.contains(Sections.contactForm)) ref.read(contactSettingsProvider.future),
          if (pending.contains(Sections.customSections)) ref.read(rawCategoriesProvider.future),
          if (pending.contains(Sections.customSections)) ref.read(entriesProvider.future),
          if (pending.contains(Sections.customPages)) ref.read(rawPagesProvider.future),
        ]).timeout(left);
        done.addAll(pending);
      }
    } catch (e) {
      debugPrint('Assistant: content not fully loaded: $e');
    }
  }

  /// The admin settings, with the daily limit of an active exceptional
  /// season (ADR-042: 6 instead of 3 by default) when one is on.
  AssistantSettings get _settings {
    final s = ref.read(assistantSettingsProvider).value ?? AssistantSettings.defaults;
    // The app's clock (real time in production; pinned in tests and the
    // simulations, ADR-045) like every other page.
    final now = ref.read(nowProvider).value ?? DateTime.now();
    return s.withSeasonLimit([
      for (final season in ref.read(seasonsProvider).value ?? const <Season>[])
        if (isSeasonActiveAt(season, now)) season.key,
    ]);
  }

  /// Contact types / custom sections / custom pages, read only while their
  /// section is on (a switched-off section's provider is never subscribed).
  ({ContactSettings contact, List<CustomCategory> categories, List<CategoryEntry> entries, List<CustomPage> pages})
      _customInputs(FeatureSettings f) => (
            contact: f.enabled(Sections.contactForm)
                ? _withoutWeddingIf(f.weddingBookingOff, ref.read(contactSettingsProvider).value ?? ContactSettings.defaults)
                : ContactSettings.defaults,
            categories: f.enabled(Sections.customSections) ? (ref.read(categoriesProvider).value ?? const []) : const [],
            entries: f.enabled(Sections.customSections) ? (ref.read(entriesProvider).value ?? const []) : const [],
            pages: f.enabled(Sections.customPages) ? (ref.read(customPagesProvider).value ?? const []) : const [],
          );

  static ContactSettings _withoutWeddingIf(bool off, ContactSettings c) => off ? c.withoutWedding() : c;

  String _buildInstruction() {
    final f = ref.read(featuresProvider);
    final c = _customInputs(f);
    return buildAssistantInstruction(AssistantPromptData(
      settings: ref.read(settingsProvider).requireValue,
      liturgies: ref.read(liturgiesProvider).value ?? const [],
      seasons: ref.read(seasonsProvider).value ?? const [],
      meetings: ref.read(meetingsProvider).value ?? const [],
      activities: ref.read(activitiesProvider).value ?? const [],
      facilities: ref.read(facilitiesProvider).value ?? const [],
      now: ref.read(nowProvider).value ?? CairoTime.now(),
      features: f,
      alerts: ref.read(alertsProvider).value ?? const [],
      priests: ref.read(priestsProvider).value ?? const [],
      saints: ref.read(saintsProvider).value ?? const [],
      milestones: ref.read(milestonesProvider).value ?? const [],
      assistant: _settings,
      categories: c.categories,
      entries: c.entries,
      pages: c.pages,
      contact: c.contact,
      // The Katameros day only when the home page already loaded it (no new
      // read; ADR-051): else the computed feast list.
      synaxarium: ref.exists(synaxariumProvider)
          ? (ref.read(synaxariumProvider).value ?? SynaxariumData.empty)
          : SynaxariumData.empty,
    ));
  }

  /// Enabled sections + detail grounding + contact types / custom sections /
  /// pages grounding: when any of them changes, earlier turns (possibly
  /// quoting content an admin withdrew) are not replayed.
  String _historyKey() {
    final f = ref.read(featuresProvider);
    final sections = [for (final s in Sections.all) if (f.enabled(s)) s].join(',');
    final details = assistantDetailSignature(
      features: f,
      meetings: ref.read(meetingsProvider).value ?? const [],
      activities: ref.read(activitiesProvider).value ?? const [],
      facilities: ref.read(facilitiesProvider).value ?? const [],
      priests: ref.read(priestsProvider).value ?? const [],
      saints: ref.read(saintsProvider).value ?? const [],
      milestones: ref.read(milestonesProvider).value ?? const [],
    );
    final c = _customInputs(f);
    final custom = assistantCustomSignature(
      features: f,
      contact: c.contact,
      categories: c.categories,
      entries: c.entries,
      pages: c.pages,
      now: ref.read(nowProvider).value ?? DateTime.now(),
    );
    // The allowed topics too: answers about a topic an admin removed are not
    // replayed.
    final topics = _settings.topicsFor(f.enabled).join('\n');
    // Live link, church events and service programmes (ADR-045).
    final programme = assistantProgrammeSignature(
        features: f,
        now: ref.read(nowProvider).value ?? DateTime.now(),
        liturgies: ref.read(liturgiesProvider).value ?? const []);
    return '$sections\u0000$details\u0000$custom\u0000$topics\u0000$programme';
  }

  static String _cairoStamp() {
    final n = CairoTime.now();
    String two(int v) => v.toString().padLeft(2, '0');
    return '${n.year}-${two(n.month)}-${two(n.day)} ${two(n.hour)}:${two(n.minute)} (${weekdayNamesEn[n.weekday]})';
  }

  bool _isOnline() =>
      ref.read(connectivityProvider).value ?? ref.read(connectivityEnvProvider).isOnline;

  static String _failureKey(AssistantFailureKind kind) => switch (kind) {
        AssistantFailureKind.offline => 'askErrorOffline',
        AssistantFailureKind.overloaded => 'askErrorOverloaded',
        AssistantFailureKind.timeout => 'askErrorTimeout',
        AssistantFailureKind.throttled => 'askErrorThrottled',
        AssistantFailureKind.unconfigured => 'askErrorUnconfigured',
        AssistantFailureKind.generic => 'askErrorGeneric',
      };

  _Msg _failureMsg(AssistantFailureKind kind, String question) => _Msg(
        false,
        '',
        localizedText: LocalizedMessage(_failureKey(kind)),
        error: true,
        retryQuestion: kind.retryable ? question : null,
        failureKind: kind,
      );

  Future<bool> _ensurePrecheckReady() async {
    // The season decides the daily limit (ADR-042): wait briefly for the
    // seasons so an exceptional season's higher limit is not missed.
    if (!ref.read(seasonsProvider).hasValue) {
      try {
        await ref.read(seasonsProvider.future).timeout(const Duration(seconds: 5));
      } catch (_) {}
      if (!mounted) return false;
    }
    if (_conversation.limiter.usage == null) {
      try {
        _conversation.limiter.usage ??= await ref.read(assistantUsageStoreProvider.future);
      } catch (_) {
        _conversation.limiter.usage ??= MemoryUsageStore();
      }
      if (!mounted) return false;
    }
    return true;
  }

  _Msg _replyToMsg(AssistantReply r, String q, AssistantSettings s) => switch (r.outcome) {
        AssistantOutcome.answer || AssistantOutcome.refused => _Msg(false, r.text),
        AssistantOutcome.sourceSearch => _Msg(false, _sourceSearchText(q, s)),
        AssistantOutcome.error => _failureMsg(r.failureKind ?? AssistantFailureKind.generic, q),
        final o => _Msg(false, '', localizedText: _blockedMessage(o, s), error: true),
      };

  Future<void> _send([String? preset]) async {
    final q = (preset ?? _input.text).trim();
    if (q.isEmpty || _busy) return;
    if (!_isOnline()) {
      setState(() {
        _messages.add(_Msg(true, q));
        if (preset == null) _input.clear();
        _messages.add(_failureMsg(AssistantFailureKind.offline, q));
      });
      _scrollDown();
      return;
    }
    _backgroundedDuringAsk = _inBackground;
    setState(() => _busy = true);
    _scrollDown();
    try {
      if (!await _ensurePrecheckReady()) return;
      final s = _settings;
      final now = ref.read(nowProvider).value ?? DateTime.now();
      final blocked = _conversation.precheck(q, s, now);
      if (blocked != null) {
        setState(() => _messages.add(_Msg(false, '', localizedText: _blockedMessage(blocked, s), error: true)));
        return;
      }
      setState(() {
        _messages.add(_Msg(true, q));
        if (preset == null) _input.clear();
      });
      _scrollDown();
      await _awaitContent();
      if (!mounted) return;
      final askNow = ref.read(nowProvider).value ?? DateTime.now();
      final r = await _conversation.ask(
        q,
        settings: _settings,
        instruction: _buildInstruction(),
        historyKey: _historyKey(),
        now: askNow,
        stamp: '[Current Cairo time: ${_cairoStamp()}]',
      );
      if (!mounted) return;
      setState(() => _messages.add(_replyToMsg(r, q, s)));
    } catch (e, st) {
      debugPrint('Assistant error: ${e.runtimeType}');
      final bgTimeout = isTimeoutAssistantError(e) && (_inBackground || _backgroundedDuringAsk);
      if (!isUserFacingAssistantError(e) && !bgTimeout) {
        ErrorReporting.capture(AssistantFailure.from(e, [q]), st, section: 'assistant');
      }
      if (!mounted) return;
      setState(() => _messages.add(_failureMsg(classifyAssistantFailure(e), q)));
    } finally {
      if (mounted) {
        setState(() => _busy = false);
        _scrollDown();
      }
    }
  }

  LocalizedMessage _blockedMessage(AssistantOutcome o, AssistantSettings s) => switch (o) {
        AssistantOutcome.rateLimitedMinute => const LocalizedMessage('askSlowDown'),
        // Arabic-Indic digits in the Arabic text (ADR-051, issue 6).
        AssistantOutcome.rateLimitedDay => LocalizedMessage('askDayLimit', numericArgs: {'n': s.perDay}),
        AssistantOutcome.invalid => LocalizedMessage('askTooLong', numericArgs: {'n': s.maxChars}),
        _ => const LocalizedMessage('askError'),
      };

  /// Faith / church question not in the data (ADR-031): the admin's faith
  /// reply, a search restricted to the source domains, and the contact page.
  String _sourceSearchText(String question, AssistantSettings s) {
    final ar = looksArabic(question);
    final domains = s.effectiveSourceDomains;
    final searchLabel = ar ? 'ابحث في ${domains.join('، ')}' : 'Search ${domains.join(', ')}';
    final contactLabel = ar ? 'صفحة تواصل معنا' : 'Contact page';
    return '${s.faithReply(ar)}\n'
        '- [$searchLabel](${sourceSearchUrl(domains, question)})\n'
        '- [$contactLabel](/contact)';
  }

  void _scrollDown() {
    if (_inBackground) {
      _scrollOnResume = true;
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!_scroll.hasClients) return;
      final target = _scroll.position.maxScrollExtent;
      if (_inBackground) {
        _scroll.jumpTo(target);
      } else {
        _scroll.animateTo(target, duration: const Duration(milliseconds: 250), curve: Curves.easeOut);
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    registerStrings(_assistantStrings);
    final visible = ref.watch(assistantVisibleProvider);
    final settings = ref.watch(settingsProvider);
    if (visible) _watchGrounding();
    if (settings.hasError && !settings.hasValue) {
      return PageBody(
        header: CustomizablePageHeader(
            pageKey: CustomizablePages.ask, title: context.tr('askTitle'), icon: Icons.auto_awesome_rounded),
        children: [ErrorState(onRetry: () => ref.invalidate(settingsProvider))],
      );
    }
    if (!settings.hasValue && settings.isLoading) {
      return Column(children: [
        CustomizablePageHeader(
            pageKey: CustomizablePages.ask, title: context.tr('askTitle'), icon: Icons.auto_awesome_rounded),
        const Expanded(child: Center(child: CircularProgressIndicator())),
      ]);
    }
    if (!visible) return const AssistantUnavailablePage();
    final cfg = ref.watch(assistantSettingsProvider).value ?? AssistantSettings.defaults;
    final seasons = ref.watch(seasonsProvider).value ?? const <Season>[];
    final now = ref.watch(nowProvider).value ?? DateTime.now();
    final usageStore = ref.watch(assistantUsageStoreProvider).value ?? _conversation.limiter.usage;
    final effectiveLimit = cfg.withSeasonLimit([
      for (final season in seasons)
        if (isSeasonActiveAt(season, now)) season.key,
    ]).perDay;
    final remaining = usageStore?.read().remaining(cairoDayKey(now), effectiveLimit);
    // No chips unless the admin turned "Show suggested questions" on; no
    // built-in fallbacks.
    // ADR-051 (issue 7): no chip and no built-in welcome topic for a
    // section switched off in settings/features.sections.
    final features = ref.watch(featuresProvider);
    final suggestions = cfg.visibleSuggestions(context.isAr, features.enabled);
    final welcome = cfg.welcome(context.isAr);
    return Column(children: [
      CustomizablePageHeader(
          pageKey: CustomizablePages.ask,
          title: context.tr('askTitle'),
          subtitle: context.tr('askDisclaimer'),
          icon: Icons.auto_awesome_rounded),
      Expanded(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 800),
            child: ListView(controller: _scroll, padding: const EdgeInsets.all(16), children: [
              const PageIntro(pageKey: CustomizablePages.ask),
              _bubble(_Msg(false,
                  welcome.isNotEmpty ? welcome : askIntroText(arabic: context.isAr, enabled: features.enabled))),
              if (_messages.isEmpty && suggestions.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Wrap(spacing: 8, runSpacing: 8, children: [
                    for (final s in suggestions)
                      ActionChip(
                        label: Text(s),
                        avatar: Icon(Icons.lightbulb_outline, size: 18, color: context.pal.goldText),
                        onPressed: _busy ? null : () => _send(s),
                      ),
                  ]),
                ),
              for (final m in _messages) _bubble(m),
              if (_busy) _statusBubble(context),
            ]),
          ),
        ),
      ),
      SafeArea(
        top: false,
        child: Container(
          decoration: BoxDecoration(
            color: context.pal.surface,
            border: Border(top: BorderSide(color: context.pal.ornament.withValues(alpha: 0.4))),
          ),
          padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 800),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (remaining != null)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 6),
                      child: Text(
                        remaining > 0
                            ? context.tr('askQuotaLeft', {
                                'left': localDigits(context, '$remaining'),
                                'limit': localDigits(context, '$effectiveLimit'),
                              })
                            : context.tr('askQuotaReset', {
                                'limit': localDigits(context, '$effectiveLimit'),
                              }),
                        key: const Key('askQuotaCaption'),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        textAlign: TextAlign.center,
                        style: Theme.of(context).textTheme.bodySmall?.copyWith(color: context.pal.muted),
                      ),
                    ),
                  Row(children: [
                    Expanded(
                      child: TextField(
                        controller: _input,
                        key: const Key('askInput'),
                        enabled: !_busy,
                        maxLength: cfg.maxChars,
                        minLines: 1,
                        maxLines: 4,
                        textInputAction: TextInputAction.send,
                        onSubmitted: _busy ? null : (_) => _send(),
                        decoration: InputDecoration(hintText: context.tr('askHint'), counterText: ''),
                      ),
                    ),
                    const SizedBox(width: 8),
                    IconButton.filled(
                      tooltip: context.tr('send'),
                      onPressed: _busy ? null : _send,
                      icon: const Icon(Icons.send_rounded),
                    ),
                  ]),
                ],
              ),
            ),
          ),
        ),
      ),
    ]);
  }

  Widget _statusBubble(BuildContext context) {
    final statusText = context.tr('sending');
    return Align(
      alignment: AlignmentDirectional.centerStart,
      child: Semantics(
        liveRegion: true,
        container: true,
        label: statusText,
        excludeSemantics: true,
        child: Container(
          key: const Key('askStatusBubble'),
          constraints: const BoxConstraints(maxWidth: 620),
          margin: const EdgeInsets.symmetric(vertical: 5),
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
          decoration: BoxDecoration(
            color: context.pal.surface,
            borderRadius: BorderRadius.circular(4),
            border: Border.all(color: context.pal.ornament.withValues(alpha: 0.4)),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              const SizedBox.square(
                dimension: 18,
                child: CircularProgressIndicator(strokeWidth: 2.2),
              ),
              const SizedBox(width: 10),
              Flexible(
                child: Text(
                  statusText,
                  style: TextStyle(color: context.pal.muted, height: 1.4),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _bubble(_Msg m) {
    final displayText = m.resolveText(context);
    return Align(
      alignment: m.user ? AlignmentDirectional.centerEnd : AlignmentDirectional.centerStart,
      child: Container(
        constraints: const BoxConstraints(maxWidth: 620),
        margin: const EdgeInsets.symmetric(vertical: 5),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        decoration: BoxDecoration(
          color: m.user
              ? context.pal.bar
              : m.error
                  ? context.pal.alertGround
                  : context.pal.surface,
          borderRadius: BorderRadius.circular(4),
          border: m.user ? null : Border.all(color: context.pal.ornament.withValues(alpha: 0.4)),
        ),
        child: m.user
            ? SelectableText(displayText, style: TextStyle(color: context.pal.onBar, height: 1.6))
            // Replies and notices are Markdown: render the safe subset (ADR-030).
            : Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  SafeMarkdown(
                      formatAssistantReply(
                          displayText, arabic: arabicScriptRe.hasMatch(displayText) || (context.isAr && m.error)),
                      style: TextStyle(color: m.error ? context.pal.ink : context.pal.ink, height: 1.6)),
                  if (_failureActions(m) case final actions when actions.isNotEmpty) ...[
                    const SizedBox(height: 8),
                    Wrap(spacing: 8, runSpacing: 6, crossAxisAlignment: WrapCrossAlignment.center, children: actions),
                  ],
                ],
              ),
      ),
    );
  }

  List<Widget> _failureActions(_Msg m) {
    final showContact = m.failureKind != null && ref.watch(featuresProvider).routeEnabled('/contact');
    return [
      if (m.retryQuestion != null)
        TextButton.icon(
          key: const Key('askRetryButton'),
          onPressed: _busy ? null : () => _send(m.retryQuestion),
          icon: const Icon(Icons.refresh_rounded, size: 18),
          label: Text(context.tr('retry')),
        ),
      if (showContact)
        ActionChip(
          key: const Key('askFailureContactChip'),
          avatar: const Icon(Icons.mail_outline_rounded, size: 18),
          label: Text(context.tr('contact')),
          onPressed: () => context.go('/contact'),
        ),
    ];
  }
}
