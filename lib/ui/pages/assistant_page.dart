import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show ProviderListenable;
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/l10n.dart';
import '../../core/launch.dart';
import '../../core/theme.dart';
import '../../domain/assistant_conversation.dart';
import '../../domain/assistant_quota.dart';
import '../../domain/assistant_settings.dart';
import '../../domain/features.dart';
import '../../domain/liturgical_guidance.dart';
import '../../domain/models.dart' show ChurchSettings;
import '../../domain/reminders.dart' show isoDate;
import '../../domain/simple_markdown.dart' show arabicScriptRe, formatAssistantReply;
import '../../state/assistant_providers.dart';
import '../../state/contact_providers.dart';
import '../../state/providers.dart';
import '../widgets/assistant_gate.dart';
import '../widgets/common.dart';
import '../widgets/coptic_cross.dart';
import '../widgets/poster_system.dart';
import '../widgets/safe_markdown.dart';
import 'assistant_session.dart';

export 'assistant_session.dart'
    show
        AssistantMessage,
        AssistantSessionNotifier,
        AssistantSessionState,
        assistantClientGroundingProvider,
        assistantModelProvider,
        assistantSessionProvider,
        assistantUsageStoreProvider,
        computeEffectiveRemaining;

const Map<String, List<String>> _assistantStrings = {
  'askInputLabel': ['سؤالك', 'Your question'],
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
  'askServerMinuteLimit': [
    'أُرسلت أسئلة كثيرة من هذه الشبكة خلال دقيقة. انتظر دقيقة ثم حاول مرة أخرى.',
    'Many questions were sent from this network in the last minute. Please wait a minute and try again.',
  ],
  'askServerDayLimit': [
    'وصلت هذه الشبكة المشتركة إلى الحد اليومي للأسئلة. يمكنك التواصل مباشرة مع الكنيسة.',
    "This shared network reached today's question limit. You can reach the church directly.",
  ],
  'askServerBusyOrQuota': [
    'المساعد غير متاح مؤقتًا الآن. يمكنك التواصل مباشرة مع الكنيسة.',
    'The assistant is temporarily unavailable right now. You can reach the church directly.',
  ],
  'askSafetyBlocked': [
    'تعذّرت الإجابة على هذا السؤال بصيغته الحالية. يمكنك إعادة صياغته أو التواصل مع الكنيسة.',
    'Unable to answer this question as phrased. Please rephrase it or contact the church.',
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
  'askQuotaServerShared': [
    'متبقي {left} من {limit} اليوم (حد الشبكة المشتركة) · يتجدد منتصف الليل',
    '{left} of {limit} left today (shared network) · Resets at Cairo midnight',
  ],
  'askQuotaServerGlobal': [
    'متبقي {left} من {limit} اليوم (الحد العام) · يتجدد منتصف الليل',
    '{left} of {limit} left today (service cap) · Resets at Cairo midnight',
  ],
  'askQuotaServerLimited': [
    'انتهى حد الشبكة المشتركة اليوم · يتجدد عند منتصف ليل القاهرة',
    'Shared network daily limit reached · Resets at Cairo midnight',
  ],
  'askQuotaServerUnavailable': [
    'المساعد غير متاح مؤقتًا · تواصل مع الكنيسة مباشرة',
    'Assistant temporarily unavailable · Contact the church directly',
  ],
  'askNewConversation': ['محادثة جديدة', 'New conversation'],
  'askSuggestedQuestions': ['أسئلة مقترحة', 'Suggested questions'],
  'askCallChurch': ['اتصال', 'Call'],
};

class _AskCrossEmblem extends StatelessWidget {
  final double size;
  final double crossSize;
  const _AskCrossEmblem({this.size = 44, this.crossSize = 24});

  @override
  Widget build(BuildContext context) {
    final pal = context.pal;
    final poster = pal.poster;
    return ExcludeSemantics(
      child: Container(
        width: size,
        height: size,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          color: pal.surfaceAlt,
          border: Border.all(
            color: pal.dark ? pal.controlBorder : poster.goldBorder,
            width: 1.0,
          ),
        ),
        alignment: Alignment.center,
        child: CopticCross(size: crossSize, color: pal.primary),
      ),
    );
  }
}

/// "Ask the church" assistant — Gemini via Firebase AI Logic (ADR-014,
/// ADR-029), grounded on the live portal content through the system
/// instruction, limited to church topics, rate-limited per visit, and
/// persisted across in-app route navigation via [assistantSessionProvider]
/// (ADR-196).
class AssistantPage extends ConsumerStatefulWidget {
  const AssistantPage({super.key});

  @override
  ConsumerState<AssistantPage> createState() => _AssistantPageState();
}

class _AssistantPageState extends ConsumerState<AssistantPage> with WidgetsBindingObserver {
  final _input = TextEditingController();
  final _scroll = ScrollController();
  bool _inBackground = false;
  bool _scrollOnResume = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    ref.read(assistantSessionProvider.notifier).warmUpIfNeeded();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final notifier = ref.read(assistantSessionProvider.notifier);
    if (state == AppLifecycleState.hidden || state == AppLifecycleState.paused) {
      _inBackground = true;
      notifier.setBackgrounded(true);
    } else if (state == AppLifecycleState.resumed) {
      _inBackground = false;
      notifier.setBackgrounded(false);
      if (_scrollOnResume) {
        _scrollOnResume = false;
        if (_scroll.hasClients) _scroll.jumpTo(_scroll.position.maxScrollExtent);
        _scrollDown(jump: true);
      }
    }
  }

  /// Keeps every enabled provider the client-built instruction reads subscribed
  /// while the page is open (Riverpod 3 pauses unlistened streams). Skipped on
  /// server-grounded backends such as Android's Cloudflare Worker (ADR-202).
  void _watchGrounding() {
    final f = ref.watch(featuresProvider);
    ref
      ..watch(connectivityProvider)
      ..watch(featuresStreamProvider);
    _watchEnabledGroundingStreams(f);
  }

  void _watchIf(bool enabled, ProviderListenable<Object?> provider) {
    if (enabled) ref.watch(provider);
  }

  void _watchEnabledGroundingStreams(FeatureSettings f) {
    final scheduleOn = f.enabled(Sections.schedule);
    final priestsOn = f.enabled(Sections.priests) || f.enabled(Sections.departedPriests);
    final customSectionsOn = f.enabled(Sections.customSections);
    _watchIf(scheduleOn, liturgiesProvider);
    _watchIf(scheduleOn, seasonsProvider);
    _watchIf(f.enabled(Sections.meetings), meetingsProvider);
    _watchIf(f.enabled(Sections.activities), activitiesProvider);
    _watchIf(f.enabled(Sections.services), facilitiesProvider);
    _watchIf(f.enabled(Sections.alerts), alertsProvider);
    _watchIf(priestsOn, priestsProvider);
    _watchIf(f.enabled(Sections.saints), saintsProvider);
    _watchIf(f.today.commemoration, synaxariumProvider);
    _watchIf(f.enabled(Sections.milestones), milestonesProvider);
    _watchIf(f.enabled(Sections.contactForm), contactSettingsProvider);
    _watchIf(customSectionsOn, categoriesProvider);
    _watchIf(customSectionsOn, entriesProvider);
    _watchIf(f.enabled(Sections.customPages), customPagesProvider);
  }

  List<String> _watchActiveSeasonKeys({required bool clientGrounding, required FeatureSettings features}) {
    if (clientGrounding) {
      final raw = ref.watch(activeSeasonKeysProvider);
      return raw.isEmpty ? const <String>[] : raw.split(',');
    }
    final preset = features.seasonPreset;
    if (preset == null || preset.seasonKey.isEmpty) return const <String>[];
    final active = ref.watch(nowProvider.select((n) => preset.seasonRunningAt(n.value ?? DateTime.now())));
    return active ? [preset.seasonKey] : const <String>[];
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _input.dispose();
    _scroll.dispose();
    super.dispose();
  }

  Future<void> _send([String? preset]) async {
    final raw = (preset ?? _input.text).trim();
    if (raw.isEmpty) return;
    _scrollDown();
    await ref.read(assistantSessionProvider.notifier).send(
          raw,
          onAccepted: preset == null
              ? () {
                  if (mounted) _input.clear();
                }
              : null,
        );
    if (mounted) _scrollDown();
  }

  Future<void> _retryAt(int index, String question) async {
    await ref.read(assistantSessionProvider.notifier).send(question, replaceIndex: index);
    if (mounted) _scrollDown();
  }

  void _scrollDown({bool jump = false}) {
    if (_inBackground) _scrollOnResume = true;
    final instant = jump || _inBackground;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!_scroll.hasClients) return;
      final target = _scroll.position.maxScrollExtent;
      if (instant) {
        _scroll.jumpTo(target);
      } else {
        _scroll.animateTo(target, duration: const Duration(milliseconds: 250), curve: Curves.easeOut);
      }
    });
  }

  String _quotaCaptionText(
    BuildContext context, {
    required int effectiveRemaining,
    required int effectiveLimit,
    required int localRemaining,
    required ServerQuotaSnapshot? serverQuota,
    required AssistantOutcome? serverLimitOutcome,
  }) {
    if (serverLimitOutcome == AssistantOutcome.serverBusyOrQuota) {
      return context.tr('askQuotaServerUnavailable');
    }
    if (serverLimitOutcome == AssistantOutcome.serverRateLimitedDay) {
      return context.tr('askQuotaServerLimited');
    }
    if (effectiveRemaining <= 0) {
      return context.tr('askQuotaReset', {'limit': localDigits(context, '$effectiveLimit')});
    }
    final sq = serverQuota;
    final serverTighter = sq != null && sq.scope != ServerQuotaScope.ipMinute && sq.remaining < localRemaining;
    if (serverTighter && sq.scope == ServerQuotaScope.ipDay) {
      return context.tr('askQuotaServerShared', {
        'left': localDigits(context, '${sq.remaining}'),
        'limit': localDigits(context, '${sq.limit}'),
      });
    }
    if (serverTighter && sq.scope == ServerQuotaScope.global) {
      return context.tr('askQuotaServerGlobal', {
        'left': localDigits(context, '${sq.remaining}'),
        'limit': localDigits(context, '${sq.limit}'),
      });
    }
    return context.tr('askQuotaLeft', {
      'left': localDigits(context, '$effectiveRemaining'),
      'limit': localDigits(context, '$effectiveLimit'),
    });
  }

  @override
  Widget build(BuildContext context) {
    registerStrings(_assistantStrings);
    final visible = ref.watch(assistantVisibleProvider);
    final clientGrounding = ref.watch(assistantClientGroundingProvider);
    final settings = ref.watch(settingsProvider);
    if (visible && clientGrounding && ref.watch(featuresReadyProvider)) _watchGrounding();
    if (settings.hasError && !settings.hasValue) {
      final features = ref.watch(featuresProvider);
      return PageBody(
        header: CustomizablePageHeader(
            pageKey: CustomizablePages.ask,
            title: context.tr('askTitle'),
            emblem: const _AskCrossEmblem(size: 38, crossSize: 20),
            compact: true),
        children: [
          PosterStateCard.error(
            message: context.tr('loadError'),
            retryLabel: context.tr('retry'),
            onRetry: () => ref.invalidate(settingsProvider),
          ),
          _quickRouteShortcuts(context, features, keyPrefix: 'askError', centered: true),
        ],
      );
    }
    if (!settings.hasValue && settings.isLoading) {
      return PageBody(
        header: CustomizablePageHeader(
            pageKey: CustomizablePages.ask,
            title: context.tr('askTitle'),
            emblem: const _AskCrossEmblem(size: 38, crossSize: 20),
            compact: true),
        children: const [PosterStateCard.loading(lineCount: 3, skeletonHeight: 96)],
      );
    }
    if (!visible) return const AssistantUnavailablePage();

    final session = ref.watch(assistantSessionProvider);
    final notifier = ref.read(assistantSessionProvider.notifier);
    final church = settings.value;
    final cfg = ref.watch(assistantSettingsProvider).value ?? AssistantSettings.defaults;
    final features = ref.watch(featuresProvider);
    final today = ref.watch(cairoDateProvider);
    final todayKey = cairoDayKey(today);
    final liturgicalDate = ref.watch(liturgicalDayProvider.select((d) => d.date));
    final todayReadingsIso = isoDate(liturgicalDate);
    final activeSeasonKeys = _watchActiveSeasonKeys(clientGrounding: clientGrounding, features: features);
    final usageStore = ref.watch(assistantUsageStoreProvider).value ?? notifier.conversation.limiter.usage;
    final effectiveLimit = cfg.withSeasonLimit(activeSeasonKeys).perDay;
    final localRemaining = usageStore?.read().remaining(todayKey, effectiveLimit);
    final activeServerQuota = session.serverQuotaForDay(todayKey);
    final activeServerLimitOutcome = session.serverLimitOutcomeForDay(todayKey);
    final effectiveRemaining = computeEffectiveRemaining(
      localRemaining: localRemaining,
      serverQuota: activeServerQuota,
      serverLimitOutcome: activeServerLimitOutcome,
      serverQuotaDay: session.serverQuotaDay,
      todayCairoDay: todayKey,
    );
    final quotaExhausted = effectiveRemaining != null && effectiveRemaining <= 0;
    final configuredSuggestions = cfg.visibleSuggestions(context.isAr, features.enabled);
    final suggestions = configuredSuggestions.isNotEmpty
        ? configuredSuggestions
        : defaultAssistantSuggestions(
            arabic: context.isAr,
            enabled: features.enabled,
            activeSeasonKeys: activeSeasonKeys,
            liturgicalDate: liturgicalDate,
          );
    final welcome = cfg.welcome(context.isAr);

    final hasUserQuestion = session.messages.any((m) => m.user);
    final askHeaderCfg = features.pageHeader(CustomizablePages.ask);
    final customTitle = (context.isAr ? askHeaderCfg.titleAr : askHeaderCfg.titleEn).trim();
    final askHeading = customTitle.isNotEmpty ? customTitle : context.tr('askTitle');
    final header = CustomizablePageHeader(
      pageKey: CustomizablePages.ask,
      title: context.tr('askTitle'),
      subtitle: context.tr('askDisclaimer'),
      emblem: const _AskCrossEmblem(),
      compact: true,
      embedded: true,
    );
    final scrollHeader = MediaQuery.textScalerOf(context).scale(16) / 16 >= 1.4;
    final wide = MediaQuery.sizeOf(context).width >= 900;
    final compactHeaderBar = _compactConversationHeader(
      context,
      heading: askHeading,
      wide: wide,
      showNewButton: !session.busy,
      onNew: notifier.resetConversation,
    );
    final chatListView = ListView(
      controller: _scroll,
      padding: EdgeInsets.symmetric(
        horizontal: wide ? 28 : 16,
        vertical: wide ? 18 : 14,
      ),
      children: [
        if (scrollHeader && hasUserQuestion) compactHeaderBar,
        if (!hasUserQuestion)
          ..._buildEmptyStateContent(
            context,
            header: header,
            welcome: welcome,
            suggestions: suggestions,
            session: session,
            features: features,
            wide: wide,
            quotaExhausted: quotaExhausted,
            todayReadingsIso: todayReadingsIso,
          ),
        for (var i = 0; i < session.messages.length; i++)
          session.messages[i].retrying
              ? _statusBubble(context)
              : _bubble(
                  session.messages[i],
                  index: i,
                  session: session,
                  church: church,
                  features: features,
                  wide: wide,
                  todayReadingsIso: todayReadingsIso,
                ),
        if (session.busy && !session.hasInPlaceRetry) _statusBubble(context),
      ],
    );
    final composer = _composer(
      context,
      cfg: cfg,
      session: session,
      features: features,
      effectiveLimit: effectiveLimit,
      localRemaining: localRemaining,
      effectiveRemaining: effectiveRemaining,
      serverQuota: activeServerQuota,
      serverLimitOutcome: activeServerLimitOutcome,
      quotaExhausted: quotaExhausted,
      anchoredInCard: wide,
    );
    final surfaceCard = PosterSurfaceCard(
      key: const Key('askChatSurface'),
      variant: PosterSurfaceVariant.parchment,
      radius: 20,
      padding: EdgeInsets.zero,
      child: Column(
        children: [
          if (hasUserQuestion && !scrollHeader) compactHeaderBar,
          Expanded(child: chatListView),
          if (wide) composer,
        ],
      ),
    );
    if (wide) {
      return Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 800),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 20),
            child: surfaceCard,
          ),
        ),
      );
    }
    return Column(
      children: [
        Expanded(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
            child: surfaceCard,
          ),
        ),
        composer,
      ],
    );
  }

  List<Widget> _buildEmptyStateContent(
    BuildContext context, {
    required Widget header,
    required String welcome,
    required List<String> suggestions,
    required AssistantSessionState session,
    required FeatureSettings features,
    required bool wide,
    required bool quotaExhausted,
    required String todayReadingsIso,
  }) {
    final pal = context.pal;
    final poster = pal.poster;
    return [
      header,
      const PageIntro(pageKey: CustomizablePages.ask),
      const SizedBox(height: 12),
      SafeMarkdown(
        formatAssistantReply(
          welcome.isNotEmpty
              ? welcome
              : askIntroText(arabic: context.isAr, enabled: features.enabled),
          arabic: context.isAr,
          routeEnabled: features.routeEnabled,
          todayReadingsIso: todayReadingsIso,
        ),
        style: TextStyle(
          color: poster.parchmentInk,
          fontSize: wide ? 16 : 15,
          height: 1.7,
        ),
      ),
      if (session.messages.isEmpty)
        _quickRouteShortcuts(context, features, keyPrefix: 'askStarter'),
      if (session.messages.isEmpty && suggestions.isNotEmpty) ...[
        const SizedBox(height: 20),
        Text(
          context.tr('askSuggestedQuestions'),
          key: const Key('askSuggestedHeading'),
          style: TextStyle(
            color: poster.parchmentMuted,
            fontSize: 12.5,
            fontWeight: FontWeight.w600,
            height: 1.4,
          ),
        ),
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final s in suggestions)
              ActionChip(
                shape: const StadiumBorder(),
                materialTapTargetSize: MaterialTapTargetSize.padded,
                backgroundColor: pal.dark ? pal.surfaceAlt : pal.surface,
                side: BorderSide(
                  color: pal.dark ? pal.controlBorder : pal.hairline,
                  width: 1.0,
                ),
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
                label: Text(
                  s,
                  softWrap: true,
                  style: TextStyle(
                    color: poster.parchmentInk,
                    fontSize: 13.5,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                avatar: Icon(Icons.lightbulb_outline, size: 17, color: pal.goldText),
                onPressed: session.busy || quotaExhausted ? null : () => _send(s),
              ),
          ],
        ),
      ],
    ];
  }

  Widget _compactConversationHeader(
    BuildContext context, {
    required String heading,
    required bool wide,
    required bool showNewButton,
    required VoidCallback onNew,
  }) {
    final pal = context.pal;
    final poster = pal.poster;
    final compact = MediaQuery.sizeOf(context).width < 360 || MediaQuery.textScalerOf(context).scale(16) / 16 >= 1.4;
    final title = Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        CopticCross(size: 20, color: pal.primary),
        const SizedBox(width: 8),
        Flexible(
          child: Semantics(
            header: true,
            child: Text(
              heading,
              style: TextStyle(
                fontFamily: AppFonts.body,
                fontSize: wide ? 19 : 17,
                fontWeight: FontWeight.w700,
                color: pal.dark ? poster.parchmentInk : pal.primary,
                height: 1.35,
              ),
            ),
          ),
        ),
      ],
    );
    final newBtn = showNewButton
        ? TextButton.icon(
            key: const Key('askNewConversationButton'),
            style: TextButton.styleFrom(
              shape: const StadiumBorder(),
              foregroundColor: pal.dark ? pal.goldText : pal.primary,
              minimumSize: const Size(48, 48),
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              textStyle: const TextStyle(fontFamily: AppFonts.body, fontSize: 13.5, fontWeight: FontWeight.w700),
            ),
            onPressed: onNew,
            icon: const Icon(Icons.add_comment_outlined, size: 19),
            label: Text(context.tr('askNewConversation')),
          )
        : const SizedBox.shrink();
    return Container(
      key: const Key('askCompactHeader'),
      width: double.infinity,
      padding: EdgeInsets.symmetric(horizontal: wide ? 28 : 16, vertical: wide ? 8 : 4),
      decoration: BoxDecoration(
        border: Border(
          bottom: BorderSide(
            color: (pal.dark ? pal.controlBorder : poster.goldBorder).withValues(alpha: 0.65),
          ),
        ),
      ),
      child: compact
          ? Wrap(
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: 8,
              runSpacing: 2,
              children: [title, if (showNewButton) newBtn],
            )
          : Row(
              children: [
                Expanded(child: title),
                if (showNewButton) newBtn,
              ],
            ),
    );
  }

  Widget _composer(
    BuildContext context, {
    required AssistantSettings cfg,
    required AssistantSessionState session,
    required FeatureSettings features,
    required int effectiveLimit,
    required int? localRemaining,
    required int? effectiveRemaining,
    required ServerQuotaSnapshot? serverQuota,
    required AssistantOutcome? serverLimitOutcome,
    required bool quotaExhausted,
    required bool anchoredInCard,
  }) {
    final disabled = session.busy || quotaExhausted;
    final showQuotaBanner = effectiveRemaining != null && localRemaining != null;
    final caption = showQuotaBanner
        ? _quotaCaptionText(
            context,
            effectiveRemaining: effectiveRemaining,
            effectiveLimit: effectiveLimit,
            localRemaining: localRemaining,
            serverQuota: serverQuota,
            serverLimitOutcome: serverLimitOutcome,
          )
        : null;

    final pal = context.pal;
    final poster = pal.poster;
    final dividerCol = (pal.dark ? pal.controlBorder : poster.goldBorder).withValues(alpha: 0.65);
    final inputBorderCol = pal.dark ? pal.controlBorder : poster.espressoSurface.withValues(alpha: 0.65);
    final inputBorder = OutlineInputBorder(
      borderRadius: BorderRadius.circular(24),
      borderSide: BorderSide(color: inputBorderCol, width: 1.2),
    );
    final focusedBorder = OutlineInputBorder(
      borderRadius: BorderRadius.circular(24),
      borderSide: BorderSide(color: pal.primary, width: 1.6),
    );
    final counter = ValueListenableBuilder<TextEditingValue>(
      valueListenable: _input,
      builder: (context, value, _) => Text(
        '${localDigits(context, '${value.text.characters.length}')}/${localDigits(context, '${cfg.maxChars}')}',
        key: const Key('askCharCounter'),
        style: TextStyle(
          color: poster.parchmentMuted,
          fontSize: 12,
          fontWeight: FontWeight.w600,
          height: 1.3,
          fontFeatures: const [FontFeature.tabularFigures()],
        ),
      ),
    );
    final content = Container(
      decoration: BoxDecoration(
        color: anchoredInCard ? Colors.transparent : (pal.dark ? pal.background : poster.parchmentSurface),
        border: Border(top: BorderSide(color: dividerCol)),
      ),
      padding: anchoredInCard
          ? const EdgeInsets.fromLTRB(24, 12, 24, 16)
          : const EdgeInsets.fromLTRB(12, 8, 12, 10),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (caption != null && quotaExhausted)
            Padding(
              padding: const EdgeInsets.only(bottom: 6),
              child: Semantics(
                liveRegion: true,
                child: _limitReachedBanner(context, caption, features),
              ),
            )
          else
            Padding(
              padding: const EdgeInsets.only(bottom: 6),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  if (caption != null) ...[
                    Expanded(
                      child: Semantics(
                        liveRegion: true,
                        child: Text(
                          caption,
                          key: const Key('askQuotaCaption'),
                          softWrap: true,
                          style: TextStyle(
                            color: poster.parchmentMuted,
                            fontSize: 12.5,
                            fontWeight: FontWeight.w600,
                            height: 1.35,
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                  ] else
                    const Spacer(),
                  counter,
                ],
              ),
            ),
          Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Expanded(
                child: TextField(
                  controller: _input,
                  key: const Key('askInput'),
                  enabled: !disabled,
                  maxLength: cfg.maxChars,
                  minLines: 1,
                  maxLines: 3,
                  textInputAction: TextInputAction.send,
                  onSubmitted: disabled ? null : (_) => _send(),
                  buildCounter: (
                    context, {
                    required currentLength,
                    required isFocused,
                    required maxLength,
                  }) =>
                      const SizedBox.shrink(),
                  decoration: InputDecoration(
                    isDense: true,
                    labelText: context.tr('askInputLabel'),
                    floatingLabelBehavior: FloatingLabelBehavior.never,
                    hintText: context.tr('askHint'),
                    filled: true,
                    fillColor: pal.surface,
                    enabledBorder: inputBorder,
                    focusedBorder: focusedBorder,
                    disabledBorder: inputBorder,
                    contentPadding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              IconButton.filled(
                key: const Key('askSendButton'),
                tooltip: context.tr('send'),
                style: IconButton.styleFrom(
                  minimumSize: const Size(48, 48),
                  backgroundColor: pal.barEdge ?? pal.bar,
                  foregroundColor: pal.onBar,
                  disabledBackgroundColor: pal.disabledControl.withValues(alpha: 0.25),
                  disabledForegroundColor: pal.muted,
                ),
                onPressed: disabled ? null : _send,
                icon: const Icon(Icons.send_rounded),
              ),
            ],
          ),
        ],
      ),
    );
    return anchoredInCard ? content : SafeArea(top: false, child: content);
  }

  ButtonStyle _outlinedActionStyle(BuildContext context, {FontWeight weight = FontWeight.w600, double hPad = 14}) {
    final pal = context.pal;
    final poster = pal.poster;
    return OutlinedButton.styleFrom(
      shape: const StadiumBorder(),
      foregroundColor: pal.primary,
      backgroundColor: pal.dark ? pal.surfaceAlt : pal.surface,
      side: BorderSide(color: pal.dark ? pal.controlBorder : poster.goldBorder, width: 1.1),
      minimumSize: const Size(48, 48),
      tapTargetSize: MaterialTapTargetSize.padded,
      padding: EdgeInsets.symmetric(horizontal: hPad, vertical: 10),
      textStyle: TextStyle(fontFamily: AppFonts.body, fontSize: 13.5, fontWeight: weight),
    );
  }

  Widget _quickRouteShortcuts(
    BuildContext context,
    FeatureSettings features, {
    required String keyPrefix,
    bool centered = false,
  }) {
    final showMass = features.routeEnabled('/mass-schedule');
    final showReadings = features.routeEnabled('/readings');
    if (!showMass && !showReadings) return const SizedBox.shrink();
    final style = _outlinedActionStyle(context, hPad: 14);
    return Padding(
      padding: const EdgeInsets.only(top: 10),
      child: Wrap(
        key: Key('${keyPrefix}Shortcuts'),
        alignment: centered ? WrapAlignment.center : WrapAlignment.start,
        spacing: 8,
        runSpacing: 8,
        children: [
          if (showMass)
            OutlinedButton.icon(
              key: Key('${keyPrefix}MassScheduleButton'),
              style: style,
              onPressed: () => context.go('/mass-schedule'),
              icon: const Icon(Icons.access_time_filled_rounded, size: 17),
              label: Text(context.tr('massSchedule')),
            ),
          if (showReadings)
            OutlinedButton.icon(
              key: Key('${keyPrefix}ReadingsButton'),
              style: style,
              onPressed: () => context.go('/readings'),
              icon: const Icon(Icons.menu_book_rounded, size: 17),
              label: Text(context.tr('readings')),
            ),
        ],
      ),
    );
  }

  Widget _limitReachedBanner(BuildContext context, String caption, FeatureSettings features) {
    final pal = context.pal;
    final poster = pal.poster;
    final bannerButtonStyle = _outlinedActionStyle(context, hPad: 12);
    return Container(
      key: const Key('askQuotaExhaustedBanner'),
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      decoration: BoxDecoration(
        color: pal.surface,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: (pal.dark ? pal.controlBorder : poster.goldBorder).withValues(alpha: 0.7)),
      ),
      child: Wrap(
        alignment: WrapAlignment.center,
        crossAxisAlignment: WrapCrossAlignment.center,
        spacing: 8,
        runSpacing: 8,
        children: [
          Text(
            caption,
            key: const Key('askQuotaCaption'),
            softWrap: true,
            textAlign: TextAlign.center,
            style: TextStyle(color: poster.parchmentInk, fontSize: 13, fontWeight: FontWeight.w600, height: 1.4),
          ),
          if (features.routeEnabled('/mass-schedule'))
            OutlinedButton.icon(
              key: const Key('askQuotaMassScheduleButton'),
              style: bannerButtonStyle,
              onPressed: () => context.go('/mass-schedule'),
              icon: const Icon(Icons.access_time_filled_rounded, size: 16),
              label: Text(context.tr('massSchedule')),
            ),
          if (features.routeEnabled('/readings'))
            OutlinedButton.icon(
              key: const Key('askQuotaReadingsButton'),
              style: bannerButtonStyle,
              onPressed: () => context.go('/readings'),
              icon: const Icon(Icons.menu_book_rounded, size: 16),
              label: Text(context.tr('readings')),
            ),
          if (features.routeEnabled('/contact'))
            OutlinedButton.icon(
              key: const Key('askQuotaContactButton'),
              style: bannerButtonStyle,
              onPressed: () => context.go('/contact'),
              icon: const Icon(Icons.mail_outline_rounded, size: 16),
              label: Text(context.tr('contact')),
            ),
        ],
      ),
    );
  }

  Widget _statusBubble(BuildContext context) {
    final statusText = context.pick('جارٍ البحث في بيانات الكنيسة…', 'Searching parish information…');
    return Align(
      alignment: AlignmentDirectional.centerStart,
      child: Semantics(
        liveRegion: true,
        container: true,
        label: statusText,
        excludeSemantics: true,
        child: Padding(
          key: const Key('askStatusBubble'),
          padding: const EdgeInsetsDirectional.fromSTEB(12, 8, 4, 8),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              const SizedBox.square(
                dimension: 16,
                child: CircularProgressIndicator(strokeWidth: 2), // poster-guard-exempt: inline chat status busy indicator
              ),
              const SizedBox(width: 10),
              Flexible(
                child: Text(
                  statusText,
                  style: TextStyle(color: context.pal.poster.parchmentInk, fontWeight: FontWeight.w600, height: 1.4),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _bubble(
    AssistantMessage m, {
    required int index,
    required AssistantSessionState session,
    required ChurchSettings? church,
    required FeatureSettings features,
    required bool wide,
    required String todayReadingsIso,
  }) {
    final pal = context.pal;
    final poster = pal.poster;
    final displayText = m.resolveText(context);
    final actions = m.user
        ? const <Widget>[]
        : _failureActions(m, index: index, session: session, church: church, features: features);
    final Widget content;
    if (m.user) {
      content = ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 580),
        child: Container(
          margin: const EdgeInsets.only(top: 10, bottom: 10),
          padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 10),
          decoration: BoxDecoration(
            color: pal.dark ? pal.surfaceAlt : poster.espressoSurface,
            borderRadius: BorderRadius.circular(24),
            border: Border.all(
              color: pal.dark ? pal.controlBorder : poster.gold.withValues(alpha: 0.35),
              width: 1.0,
            ),
          ),
          child: SelectableText(
            displayText,
            style: TextStyle(
              color: pal.dark ? poster.parchmentInk : poster.espressoInk,
              fontSize: wide ? 16 : 15,
              fontWeight: FontWeight.w500,
              height: 1.55,
            ),
          ),
        ),
      );
    } else {
      final accent = m.error ? pal.alert : (pal.dark ? pal.controlBorder : poster.gold);
      content = ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 680),
        child: Container(
          margin: const EdgeInsets.only(top: 2, bottom: 16),
          padding: EdgeInsetsDirectional.fromSTEB(wide ? 18 : 14, 4, 6, 8),
          decoration: BoxDecoration(
            color: m.error ? pal.alertGround : null,
            borderRadius: m.error ? BorderRadius.circular(12) : null,
            border: BorderDirectional(start: BorderSide(color: accent, width: 3.0)),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              SafeMarkdown(
                formatAssistantReply(
                  displayText,
                  arabic: arabicScriptRe.hasMatch(displayText) || (context.isAr && m.error),
                  routeEnabled: features.routeEnabled,
                  todayReadingsIso: todayReadingsIso,
                ),
                style: TextStyle(
                  color: m.error ? pal.alert : poster.parchmentInk,
                  fontSize: wide ? 16 : 15,
                  height: 1.7,
                ),
              ),
              if (actions.isNotEmpty) ...[
                const SizedBox(height: 10),
                Wrap(spacing: 8, runSpacing: 8, crossAxisAlignment: WrapCrossAlignment.center, children: actions),
              ],
            ],
          ),
        ),
      );
    }
    final liveReply = !m.user && index >= 0;
    return Align(
      alignment: AlignmentDirectional.centerStart,
      child: liveReply ? Semantics(liveRegion: true, container: true, child: content) : content,
    );
  }

  List<Widget> _failureActions(
    AssistantMessage m, {
    required int index,
    required AssistantSessionState session,
    required ChurchSettings? church,
    required FeatureSettings features,
  }) {
    if (!m.showContactActions && m.retryQuestion == null) return const [];
    final pal = context.pal;
    final quietStyle = _outlinedActionStyle(context, weight: FontWeight.w500, hPad: 12);
    final phone = church != null && church.phones.isNotEmpty ? church.phones.first.number.trim() : '';
    final whatsapp = church?.whatsapp.trim() ?? '';

    return [
      if (m.retryQuestion != null)
        FilledButton.icon(
          key: const Key('askRetryButton'),
          style: FilledButton.styleFrom(
            backgroundColor: pal.barEdge ?? pal.bar,
            foregroundColor: pal.onBar,
            minimumSize: const Size(48, 48),
            tapTargetSize: MaterialTapTargetSize.padded,
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
            textStyle: const TextStyle(fontFamily: AppFonts.body, fontSize: 13, fontWeight: FontWeight.w600),
          ),
          onPressed: session.busy ? null : () => _retryAt(index, m.retryQuestion!),
          icon: const Icon(Icons.refresh_rounded, size: 17),
          label: Text(context.tr('retry')),
        ),
      if (features.routeEnabled('/mass-schedule'))
        OutlinedButton.icon(
          key: const Key('askFailureMassScheduleButton'),
          style: quietStyle,
          onPressed: () => context.go('/mass-schedule'),
          icon: const Icon(Icons.access_time_filled_rounded, size: 16),
          label: Text(context.tr('massSchedule')),
        ),
      if (features.routeEnabled('/readings'))
        OutlinedButton.icon(
          key: const Key('askFailureReadingsButton'),
          style: quietStyle,
          onPressed: () => context.go('/readings'),
          icon: const Icon(Icons.menu_book_rounded, size: 16),
          label: Text(context.tr('readings')),
        ),
      if (m.showContactActions && features.routeEnabled('/contact'))
        OutlinedButton.icon(
          key: const Key('askFailureContactChip'),
          style: quietStyle,
          onPressed: () => context.go('/contact'),
          icon: const Icon(Icons.mail_outline_rounded, size: 16),
          label: Text(context.tr('contact')),
        ),
      if (m.showContactActions && phone.isNotEmpty)
        OutlinedButton.icon(
          key: const Key('askFailureCallButton'),
          style: quietStyle,
          onPressed: () => callPhone(phone),
          icon: const Icon(Icons.phone_outlined, size: 16),
          label: Text(context.tr('askCallChurch')),
        ),
      if (m.showContactActions && whatsapp.isNotEmpty)
        OutlinedButton.icon(
          key: const Key('askFailureWhatsAppButton'),
          style: quietStyle,
          onPressed: () => openWhatsApp(whatsapp),
          icon: const Icon(Icons.chat_rounded, size: 16),
          label: Text(context.tr('whatsapp')),
        ),
    ];
  }
}
