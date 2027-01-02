import 'dart:math' as math;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/l10n.dart';
import '../../core/launch.dart';
import '../../core/theme.dart';
import '../../domain/assistant_conversation.dart';
import '../../domain/assistant_quota.dart';
import '../../domain/assistant_settings.dart';
import '../../domain/bidi.dart' show formatWesternBidi;
import '../../domain/features.dart';
import '../../domain/liturgical_guidance.dart';
import '../../domain/models.dart' show ChurchSettings;
import '../../domain/reminders.dart' show isoDate;
import '../../domain/simple_markdown.dart'
    show arabicScriptRe, boundWhatsAppShareText, formatAssistantPlainText, formatAssistantReply;
import '../../state/assistant_providers.dart';
import '../../state/providers.dart';
import '../widgets/assistant_gate.dart';
import '../widgets/common.dart';
import '../widgets/coptic_cross.dart' show CopticCross;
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

const double _askMaxContentWidth = 928;

bool Function(String path) _askRouteEnabled(FeatureSettings features, DateTime now) {
  final allowPausedEducation = features.isMeetingsPausedByPresetAt(now);
  return (path) {
    if (allowPausedEducation && path == '/church-education') return true;
    return features.routeEnabled(path);
  };
}

const Map<String, List<String>> assistantPageStrings = {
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
  'askDayLimitNoContact': [
    'وصلت إلى حد الأسئلة اليومي ({n}) على هذا الجهاز. يتجدد بعد منتصف الليل.',
    "You've reached today's limit of {n} questions on this device. It resets at midnight.",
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
  'askFollowUpHeading': ['أسئلة أخرى', 'More questions'],
  'askCallChurch': ['اتصال', 'Call'],
  'askCopyFailed': [
    'تعذّر النسخ تلقائيًا. يمكنك تحديد النص ونسخه يدويًا.',
    'Could not copy automatically. You can select and copy the text manually.',
  ],
  'askWhatsappFallbackCopied': [
    'تعذّر فتح واتساب. تم نسخ الإجابة لمشاركتها يدويًا.',
    'Could not open WhatsApp. Reply copied so you can paste it manually.',
  ],
  'askCopyReplySemantics': ['نسخ الإجابة', 'Copy reply'],
  'askShareWhatsappSemantics': ['مشاركة الإجابة على واتساب', 'Share reply on WhatsApp'],
  'askErrorOffline': ['لا يوجد اتصال بالإنترنت حاليًا. يُرجى التحقق من الاتصال والمحاولة مرة أخرى، أو التواصل معنا.', 'You appear to be offline right now. Check your connection and try again, or contact us.'],
  'askErrorOfflineNoContact': ['لا يوجد اتصال بالإنترنت حاليًا. يُرجى التحقق من الاتصال والمحاولة مرة أخرى.', 'You appear to be offline right now. Check your connection and try again.'],
  'askErrorOverloaded': ['المساعد مشغول حاليًا بسبب كثرة الطلبات. يُرجى الانتظار قليلًا والمحاولة مرة أخرى، أو التواصل معنا.', 'The assistant is busy right now due to high demand. Please wait a moment and try again, or contact us.'],
  'askErrorOverloadedNoContact': ['المساعد مشغول حاليًا بسبب كثرة الطلبات. يُرجى الانتظار قليلًا والمحاولة مرة أخرى.', 'The assistant is busy right now due to high demand. Please wait a moment and try again.'],
  'askErrorTimeout': ['استغرق الرد وقتًا أطول من المعتاد بسبب بطء الاتصال. يُرجى المحاولة مرة أخرى، أو التواصل معنا مباشرة.', 'The reply took too long on a slow connection. Please try again, or contact us directly.'],
  'askErrorTimeoutNoContact': ['استغرق الرد وقتًا أطول من المعتاد بسبب بطء الاتصال. يُرجى المحاولة مرة أخرى.', 'The reply took too long on a slow connection. Please try again.'],
  'askErrorThrottled': ['الخدمة غير متاحة مؤقتًا على هذا الجهاز. يمكنك التواصل مع الكنيسة مباشرة عبر صفحة التواصل.', 'The assistant is temporarily unavailable on this device. You can reach the church directly via the contact page.'],
  'askErrorThrottledNoContact': ['الخدمة غير متاحة مؤقتًا على هذا الجهاز. يُرجى المحاولة مرة أخرى لاحقًا.', 'The assistant is temporarily unavailable on this device. Please try again later.'],
  'askErrorUnconfigured': ['المساعد غير مُفعَّل في هذا الإصدار من التطبيق. يمكنك التواصل مع الكنيسة مباشرة عبر صفحة التواصل.', 'The assistant is not configured in this build. You can reach the church directly via the contact page.'],
  'askErrorUnconfiguredNoContact': ['المساعد غير مُفعَّل في هذا الإصدار من التطبيق.', 'The assistant is not configured in this build.'],
  'askErrorGeneric': ['حدث خطأ وتعذّر الرد حاليًا. يُرجى المحاولة مرة أخرى، أو التواصل معنا.', 'Something went wrong and we could not answer right now. Please try again, or contact us.'],
  'askErrorGenericNoContact': ['حدث خطأ وتعذّر الرد حاليًا. يُرجى المحاولة مرة أخرى.', 'Something went wrong and we could not answer right now. Please try again.'],
};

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

  List<String> _watchActiveSeasonKeys(FeatureSettings features) {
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

  String _fmtNum(BuildContext context, int n) => context.isAr ? formatWesternBidi('$n') : '$n';

  String _quotaCaptionText(
    BuildContext context, {
    required int effectiveRemaining,
    required int effectiveLimit,
    required int localRemaining,
    required ServerQuotaSnapshot? serverQuota,
    required AssistantOutcome? serverLimitOutcome,
  }) {
    if (serverLimitOutcome == AssistantOutcome.serverBusyOrQuota) return context.tr('askQuotaServerUnavailable');
    if (serverLimitOutcome == AssistantOutcome.serverRateLimitedDay) return context.tr('askQuotaServerLimited');
    if (effectiveRemaining <= 0) return context.tr('askQuotaReset', {'limit': _fmtNum(context, effectiveLimit)});
    final sq = serverQuota;
    final serverTighter = sq != null && sq.scope != ServerQuotaScope.ipMinute && sq.remaining < localRemaining;
    if (serverTighter && (sq.scope == ServerQuotaScope.ipDay || sq.scope == ServerQuotaScope.global)) {
      final key = sq.scope == ServerQuotaScope.ipDay ? 'askQuotaServerShared' : 'askQuotaServerGlobal';
      return context.tr(key, {'left': _fmtNum(context, sq.remaining), 'limit': _fmtNum(context, sq.limit)});
    }
    return context.tr('askQuotaLeft', {'left': _fmtNum(context, effectiveRemaining), 'limit': _fmtNum(context, effectiveLimit)});
  }

  @override
  Widget build(BuildContext context) {
    registerStrings(assistantPageStrings);
    final visible = ref.watch(assistantVisibleProvider);
    final settings = ref.watch(settingsProvider);
    if (settings.hasError && !settings.hasValue) {
      final features = ref.watch(featuresProvider);
      return PageBody(
        maxContentWidth: _askMaxContentWidth,
        header: CustomizablePageHeader(
          pageKey: CustomizablePages.ask,
          title: context.tr('askTitle'),
          emblem: const CopticCross(size: 28),
          compact: true,
        ),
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
        maxContentWidth: _askMaxContentWidth,
        header: CustomizablePageHeader(
          pageKey: CustomizablePages.ask,
          title: context.tr('askTitle'),
          emblem: const CopticCross(size: 28),
          compact: true,
        ),
        children: [
          PosterStateCard.loading(
            lineCount: 3,
            skeletonHeight: 96,
            semanticLabel: context.tr('loadingPage'),
          ),
        ],
      );
    }
    if (!visible) return const AssistantUnavailablePage();

    final session = ref.watch(assistantSessionProvider);
    final notifier = ref.read(assistantSessionProvider.notifier);
    final church = settings.value;
    final cfg = ref.watch(assistantSettingsProvider).value ?? AssistantSettings.defaults;
    final features = ref.watch(featuresProvider);
    final allowPausedEducation =
        ref.watch(nowProvider.select((n) => features.isMeetingsPausedByPresetAt(n.value ?? DateTime.now())));
    final routeEnabled = _askRouteEnabled(features, ref.read(nowProvider).value ?? DateTime.now());
    final today = ref.watch(cairoDateProvider);
    final todayKey = cairoDayKey(today);
    final liturgicalDate = ref.watch(liturgicalDayProvider.select((d) => d.date));
    final todayReadingsIso = isoDate(liturgicalDate);
    final activeSeasonKeys = _watchActiveSeasonKeys(features);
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
    final suggestions = !cfg.showSuggestions
        ? const <String>[]
        : configuredSuggestions.isNotEmpty
            ? configuredSuggestions
            : defaultAssistantSuggestions(
                arabic: context.isAr,
                enabled: features.enabled,
                activeSeasonKeys: activeSeasonKeys,
                liturgicalDate: liturgicalDate,
              );
    final welcome = cfg.welcome(context.isAr);

    final hasUserQuestion = session.messages.any((m) => m.user);
    final lastMessage = session.messages.isNotEmpty ? session.messages.last : null;
    final showFollowUps = hasUserQuestion &&
        !session.busy &&
        !quotaExhausted &&
        lastMessage != null &&
        !lastMessage.user &&
        !lastMessage.error &&
        !lastMessage.retrying &&
        !lastMessage.showContactActions;
    final followUps = showFollowUps
        ? rankAssistantFollowUps(
            candidates: suggestions,
            askedQuestions: [for (final m in session.messages) if (m.user) m.text],
            lastQuestion: session.messages.lastWhere((m) => m.user).text,
            lastReply: lastMessage.resolveText(context),
          )
        : const <String>[];
    final wide = MediaQuery.sizeOf(context).width >= 900;
    final msgCount = session.messages.length;
    final showTrailingBusy = session.busy && !session.hasInPlaceRetry;
    final totalItems = 1 + msgCount + (showTrailingBusy ? 1 : 0) + (followUps.isNotEmpty ? 1 : 0);
    final chatListView = ListView.builder(
      key: const Key('askChatList'),
      controller: _scroll,
      keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
      padding: EdgeInsets.symmetric(horizontal: wide ? 24 : 16, vertical: wide ? 20 : 14),
      itemCount: totalItems,
      itemBuilder: (context, itemIndex) {
        final Widget child;
        if (itemIndex == 0) {
          child = !hasUserQuestion
              ? Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  mainAxisSize: MainAxisSize.min,
                  children: _buildEmptyStateContent(
                    context,
                    welcome: welcome,
                    suggestions: suggestions,
                    session: session,
                    features: features,
                    routeEnabled: routeEnabled,
                    wide: wide,
                    quotaExhausted: quotaExhausted,
                    todayReadingsIso: todayReadingsIso,
                  ),
                )
              : (session.busy
                  ? const SizedBox.shrink()
                  : Align(
                      alignment: AlignmentDirectional.centerEnd,
                      child: _newConversationButton(context, notifier.resetConversation),
                    ));
        } else if (itemIndex <= msgCount) {
          final msgIdx = itemIndex - 1;
          final msg = session.messages[msgIdx];
          child = msg.retrying
              ? _statusBubble(context)
              : _bubble(
                  msg,
                  index: msgIdx,
                  session: session,
                  church: church,
                  features: features,
                  allowPausedEducation: allowPausedEducation,
                  wide: wide,
                  todayReadingsIso: todayReadingsIso,
                );
        } else {
          final tailIdx = itemIndex - 1 - msgCount;
          child = (showTrailingBusy && tailIdx == 0)
              ? _statusBubble(context)
              : _followUpStrip(context, followUps);
        }
        return Center(
          child: ConstrainedBox(
            key: itemIndex == 0 ? const Key('askChatContent') : null,
            constraints: const BoxConstraints(maxWidth: _askMaxContentWidth),
            child: SizedBox(width: double.infinity, child: child),
          ),
        );
      },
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
      wide: wide,
    );
    return Column(
      children: [
        Expanded(child: chatListView),
        composer,
      ],
    );
  }

  List<Widget> _buildEmptyStateContent(
    BuildContext context, {
    required String welcome,
    required List<String> suggestions,
    required AssistantSessionState session,
    required FeatureSettings features,
    required bool Function(String path) routeEnabled,
    required bool wide,
    required bool quotaExhausted,
    required String todayReadingsIso,
  }) {
    final pal = context.pal;
    final poster = pal.poster;
    return [
      const PageIntro(pageKey: CustomizablePages.ask),
      SafeMarkdown(
        formatAssistantReply(
          welcome.isNotEmpty
              ? welcome
              : askIntroText(arabic: context.isAr, enabled: features.enabled),
          arabic: context.isAr,
          routeEnabled: routeEnabled,
          todayReadingsIso: todayReadingsIso,
        ),
        westernBidi: true,
        style: TextStyle(color: poster.parchmentInk, fontSize: wide ? 16 : 15, height: 1.7),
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

  Widget _followUpStrip(BuildContext context, List<String> followUps) {
    final pal = context.pal;
    final poster = pal.poster;
    return Padding(
      key: const Key('askFollowUpStrip'),
      padding: const EdgeInsets.only(top: 4, bottom: 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            context.tr('askFollowUpHeading'),
            key: const Key('askFollowUpHeading'),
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
              for (final s in followUps)
                ActionChip(
                  shape: const StadiumBorder(),
                  materialTapTargetSize: MaterialTapTargetSize.padded,
                  backgroundColor: pal.dark ? pal.surfaceAlt : pal.surface,
                  side: BorderSide(
                    color: pal.dark ? pal.controlBorder : poster.goldBorder,
                    width: 1.0,
                  ),
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                  label: Text(
                    s,
                    softWrap: true,
                    style: TextStyle(
                      color: poster.parchmentInk,
                      fontSize: 13.5,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  onPressed: () => _send(s),
                ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _newConversationButton(BuildContext context, VoidCallback onNew) {
    final pal = context.pal;
    return Padding(
      padding: const EdgeInsets.only(bottom: 4),
      child: TextButton.icon(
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
    required bool wide,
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
    final counterThreshold = (cfg.maxChars * 0.8).ceil();
    final counter = ValueListenableBuilder<TextEditingValue>(
      valueListenable: _input,
      builder: (context, value, _) {
        final count = value.text.characters.length;
        if (count < counterThreshold) return const SizedBox.shrink();
        return Text(
          formatWesternBidi('$count/${cfg.maxChars}'),
          key: const Key('askCharCounter'),
          style: TextStyle(
            color: poster.parchmentMuted,
            fontSize: 12,
            fontWeight: FontWeight.w600,
            height: 1.3,
            fontFeatures: const [FontFeature.tabularFigures()],
          ),
        );
      },
    );
    return Container(
      key: const Key('askComposer'),
      decoration: BoxDecoration(
        color: pal.background,
        border: Border(top: BorderSide(color: dividerCol)),
      ),
      child: SafeArea(
        top: false,
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: _askMaxContentWidth),
            child: Padding(
              padding: EdgeInsets.fromLTRB(wide ? 24 : 16, wide ? 12 : 8, wide ? 24 : 16, wide ? 12 : 8),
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
              ValueListenableBuilder<TextEditingValue>(
                valueListenable: _input,
                builder: (context, value, _) {
                  final canSend = !disabled && value.text.trim().isNotEmpty;
                  return IconButton.filled(
                    key: const Key('askSendButton'),
                    tooltip: context.tr('send'),
                    style: IconButton.styleFrom(
                      minimumSize: const Size(48, 48),
                      backgroundColor: pal.barEdge ?? pal.bar,
                      foregroundColor: pal.onBar,
                      disabledBackgroundColor: pal.disabledControl.withValues(alpha: 0.25),
                      disabledForegroundColor: pal.muted,
                    ),
                    onPressed: canSend ? _send : null,
                    icon: const Icon(Icons.send_rounded),
                  );
                },
              ),
            ],
          ),
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Text(
              context.tr('askDisclaimer'),
              key: const Key('askDisclaimerCaption'),
              softWrap: true,
              textAlign: TextAlign.start,
              style: TextStyle(
                color: poster.parchmentMuted,
                fontSize: 12,
                height: 1.35,
              ),
            ),
          ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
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

  Widget _actionBtn(Key key, ButtonStyle style, (IconData, String) item, VoidCallback onPressed) =>
      OutlinedButton.icon(key: key, style: style, onPressed: onPressed, icon: Icon(item.$1, size: 16), label: Text(item.$2));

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
            _actionBtn(Key('${keyPrefix}MassScheduleButton'), style,
                (Icons.access_time_filled_rounded, context.tr('massSchedule')), () => context.go('/mass-schedule')),
          if (showReadings)
            _actionBtn(Key('${keyPrefix}ReadingsButton'), style, (Icons.menu_book_rounded, context.tr('readings')),
                () => context.go('/readings')),
        ],
      ),
    );
  }

  Widget _limitReachedBanner(BuildContext context, String caption, FeatureSettings features) {
    final pal = context.pal;
    final style = _outlinedActionStyle(context, hPad: 12);
    return SizedBox(
      width: double.infinity,
      child: PosterSurfaceCard(
        key: const Key('askQuotaExhaustedBanner'),
        variant: PosterSurfaceVariant.parchment,
        elevated: false,
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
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
              style: TextStyle(color: pal.poster.parchmentInk, fontSize: 13, fontWeight: FontWeight.w600, height: 1.4),
            ),
            if (features.routeEnabled('/mass-schedule'))
              _actionBtn(const Key('askQuotaMassScheduleButton'), style,
                  (Icons.access_time_filled_rounded, context.tr('massSchedule')), () => context.go('/mass-schedule')),
            if (features.routeEnabled('/readings'))
              _actionBtn(const Key('askQuotaReadingsButton'), style, (Icons.menu_book_rounded, context.tr('readings')),
                  () => context.go('/readings')),
            if (features.routeEnabled('/contact'))
              _actionBtn(const Key('askQuotaContactButton'), style, (Icons.mail_outline_rounded, context.tr('contact')),
                  () => context.go('/contact')),
          ],
        ),
      ),
    );
  }

  Widget _statusBubble(BuildContext context) {
    final statusText = context.pick('جارٍ تجهيز الإجابة', 'Searching parish information…');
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
              const ExcludeSemantics(child: _WarmTypingDots(key: Key('askTypingDots'))),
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

  static const _noContactMessageKeys = <String, String>{
    'askDayLimit': 'askDayLimitNoContact',
    'askErrorOffline': 'askErrorOfflineNoContact',
    'askErrorOverloaded': 'askErrorOverloadedNoContact',
    'askErrorTimeout': 'askErrorTimeoutNoContact',
    'askErrorThrottled': 'askErrorThrottledNoContact',
    'askErrorUnconfigured': 'askErrorUnconfiguredNoContact',
    'askErrorGeneric': 'askErrorGenericNoContact',
  };

  static const _withContactMessageKeys = <String, String>{
    'askDayLimitNoContact': 'askDayLimit',
    'askErrorOfflineNoContact': 'askErrorOffline',
    'askErrorOverloadedNoContact': 'askErrorOverloaded',
    'askErrorTimeoutNoContact': 'askErrorTimeout',
    'askErrorThrottledNoContact': 'askErrorThrottled',
    'askErrorUnconfiguredNoContact': 'askErrorUnconfigured',
    'askErrorGenericNoContact': 'askErrorGeneric',
  };

  Widget _bubble(
    AssistantMessage m, {
    required int index,
    required AssistantSessionState session,
    required ChurchSettings? church,
    required FeatureSettings features,
    required bool allowPausedEducation,
    required bool wide,
    required String todayReadingsIso,
  }) {
    final pal = context.pal;
    final poster = pal.poster;
    final localized = m.localizedText;
    final contactEnabled = features.routeEnabled('/contact');
    final mappedKey = localized == null
        ? null
        : (contactEnabled
            ? (_withContactMessageKeys[localized.key] ?? localized.key)
            : (_noContactMessageKeys[localized.key] ?? localized.key));
    final displayText = (localized != null && mappedKey != null && mappedKey != localized.key)
        ? LocalizedMessage(mappedKey, numericArgs: localized.numericArgs).resolve(context)
        : m.resolveText(context);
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
      final failureActions = _failureActions(m, index: index, session: session, church: church, features: features);
      final canShareReply = m.outcome == AssistantOutcome.answer &&
          !m.error &&
          !m.showContactActions &&
          !m.retrying &&
          m.retryQuestion == null &&
          index >= 0 &&
          displayText.trim().isNotEmpty;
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
          child: _AssistantReplyBubble(
            input: (
              displayText: displayText,
              isAr: context.isAr,
              isError: m.error,
              features: features,
              allowPausedEducation: allowPausedEducation,
              todayReadingsIso: todayReadingsIso,
            ),
            style: TextStyle(color: m.error ? pal.alert : poster.parchmentInk, fontSize: wide ? 16 : 15, height: 1.7),
            actionsBuilder: (ctx, formatted) => failureActions.isNotEmpty
                ? failureActions
                : (canShareReply ? _replyActions(ctx, index: index, formattedReply: formatted) : const <Widget>[]),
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

  List<Widget> _replyActions(BuildContext context, {required int index, required String formattedReply}) {
    if (formattedReply.trim().isEmpty) return const [];
    final style = _outlinedActionStyle(context, weight: FontWeight.w500, hPad: 12);
    return [
      Semantics(
        label: context.tr('askCopyReplySemantics'),
        child: _actionBtn(
          Key('askCopyButton_$index'),
          style,
          (Icons.copy_rounded, context.tr('copy')),
          () {
            final plainText = formatAssistantPlainText(formattedReply);
            if (plainText.isEmpty) return;
            copyTextWithFeedback(
              context,
              text: plainText,
              copiedMessage: context.tr('copied'),
              copyFailedMessage: context.tr('askCopyFailed'),
            );
          },
        ),
      ),
      Semantics(
        label: context.tr('askShareWhatsappSemantics'),
        child: _actionBtn(
          Key('askWhatsAppShareButton_$index'),
          style,
          (Icons.chat_rounded, context.tr('shareWhatsapp')),
          () async {
            final plainText = formatAssistantPlainText(formattedReply);
            if (plainText.isEmpty) return;
            final launched = await openWhatsApp('', text: boundWhatsAppShareText(plainText));
            if (!launched && context.mounted) {
              await copyTextWithFeedback(
                context,
                text: plainText,
                copiedMessage: context.tr('askWhatsappFallbackCopied'),
                copyFailedMessage: context.tr('askCopyFailed'),
              );
            }
          },
        ),
      ),
    ];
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
    final phone = features.enabled(Sections.contactInfo) && church != null
        ? church.phones.map((p) => p.number.trim()).firstWhere((n) => n.isNotEmpty, orElse: () => '')
        : '';
    final whatsapp = features.enabled(Sections.socials) && church != null ? church.whatsapp.trim() : '';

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
        _actionBtn(const Key('askFailureMassScheduleButton'), quietStyle,
            (Icons.access_time_filled_rounded, context.tr('massSchedule')), () => context.go('/mass-schedule')),
      if (features.routeEnabled('/readings'))
        _actionBtn(const Key('askFailureReadingsButton'), quietStyle,
            (Icons.menu_book_rounded, context.tr('readings')), () => context.go('/readings')),
      if (m.showContactActions && features.routeEnabled('/contact'))
        _actionBtn(const Key('askFailureContactChip'), quietStyle,
            (Icons.mail_outline_rounded, context.tr('contact')), () => context.go('/contact')),
      if (m.showContactActions && phone.isNotEmpty)
        _actionBtn(const Key('askFailureCallButton'), quietStyle,
            (Icons.phone_outlined, context.tr('askCallChurch')), () => callPhone(phone)),
      if (m.showContactActions && whatsapp.isNotEmpty)
        _actionBtn(const Key('askFailureWhatsAppButton'), quietStyle,
            (Icons.chat_rounded, context.tr('whatsapp')), () => openWhatsApp(whatsapp)),
    ];
  }
}

class _AssistantReplyBubble extends StatefulWidget {
  final _ReplyFormatInput input;
  final TextStyle style;
  final List<Widget> Function(BuildContext context, String formattedReply) actionsBuilder;

  const _AssistantReplyBubble({
    required this.input,
    required this.style,
    required this.actionsBuilder,
  });

  @override
  State<_AssistantReplyBubble> createState() => _AssistantReplyBubbleState();
}

typedef _ReplyFormatInput = ({
  String displayText,
  bool isAr,
  bool isError,
  FeatureSettings features,
  bool allowPausedEducation,
  String todayReadingsIso,
});

class _AssistantReplyBubbleState extends State<_AssistantReplyBubble> {
  late String _formatted;

  @override
  void initState() {
    super.initState();
    _formatted = _computeFormatted(widget.input);
  }

  @override
  void didUpdateWidget(covariant _AssistantReplyBubble oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.input != widget.input) {
      _formatted = _computeFormatted(widget.input);
    }
  }

  static String _computeFormatted(_ReplyFormatInput input) {
    final arabic = arabicScriptRe.hasMatch(input.displayText) || (input.isAr && input.isError);
    return formatAssistantReply(
      input.displayText,
      arabic: arabic,
      routeEnabled: (path) =>
          (input.allowPausedEducation && path == '/church-education') || input.features.routeEnabled(path),
      todayReadingsIso: input.todayReadingsIso,
    );
  }

  @override
  Widget build(BuildContext context) {
    final actions = widget.actionsBuilder(context, _formatted);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        SafeMarkdown(_formatted, westernBidi: true, style: widget.style),
        if (actions.isNotEmpty) ...[
          const SizedBox(height: 10),
          Wrap(spacing: 8, runSpacing: 8, crossAxisAlignment: WrapCrossAlignment.center, children: actions),
        ],
      ],
    );
  }
}

class _WarmTypingDots extends StatefulWidget {
  const _WarmTypingDots({super.key});

  @override
  State<_WarmTypingDots> createState() => _WarmTypingDotsState();
}

class _WarmTypingDotsState extends State<_WarmTypingDots> with TickerProviderStateMixin {
  AnimationController? _ctrl;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final disableAnimations = MediaQuery.disableAnimationsOf(context);
    if (disableAnimations) {
      _ctrl?.dispose();
      _ctrl = null;
    } else {
      _ctrl ??= AnimationController(vsync: this, duration: const Duration(milliseconds: 1200))..repeat();
    }
  }

  @override
  void dispose() {
    _ctrl?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final dotColor = context.pal.poster.gold;
    return SizedBox(
      width: 28,
      height: 14,
      child: CustomPaint(
        painter: _WarmTypingDotsPainter(color: dotColor, animation: _ctrl),
      ),
    );
  }
}

class _WarmTypingDotsPainter extends CustomPainter {
  final Color color;
  final Animation<double>? animation;

  _WarmTypingDotsPainter({required this.color, required this.animation}) : super(repaint: animation);

  @override
  void paint(Canvas canvas, Size size) {
    const double radius = 3.0;
    const double gap = 5.0;
    const staticAlphas = [1.0, 0.72, 0.48];
    final centerY = size.height / 2;
    final progress = animation?.value;
    for (var i = 0; i < 3; i++) {
      final dx = radius + i * (radius * 2 + gap);
      double alpha;
      double dy = centerY;
      if (progress == null) {
        alpha = staticAlphas[i];
      } else {
        final phase = ((progress - i * 0.18) % 1.0 + 1.0) % 1.0;
        final wave = 0.5 - 0.5 * math.cos(phase * 2 * math.pi);
        alpha = 0.35 + 0.65 * wave;
        dy = centerY - 1.5 * wave;
      }
      canvas.drawCircle(Offset(dx, dy), radius, Paint()..color = color.withValues(alpha: alpha));
    }
  }

  @override
  bool shouldRepaint(covariant _WarmTypingDotsPainter oldDelegate) =>
      oldDelegate.color != color || oldDelegate.animation != animation;
}
