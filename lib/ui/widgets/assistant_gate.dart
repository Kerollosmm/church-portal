import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/document_lang.dart';
import '../../core/document_title.dart';
import '../../core/l10n.dart';
import '../../core/launch.dart';
import '../../core/theme.dart';
import '../../domain/bidi.dart' show formatWesternBidi;
import '../../domain/features.dart';
import '../../state/providers.dart';
import 'common.dart';
import 'poster_system.dart' show PosterSurfaceCard, PosterSurfaceVariant;

const double _askMaxContentWidth = 928;

/// Decides whether `/ask` may download the deferred assistant chunk: waits
/// for `settings/church` (until it arrives `assistantVisibleProvider` reads
/// false, which is not final), then shows "not available" without fetching
/// the AI SDK when the assistant is off (no App Check, kill switch, section
/// off), and builds [builder] (the [DeferredLoader]) only when it is on.
class AssistantGate extends ConsumerWidget {
  final WidgetBuilder builder;
  const AssistantGate({super.key, required this.builder});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final settings = ref.watch(settingsProvider);
    if (settings.hasError && !settings.hasValue) {
      setDocumentRouteMeta(path: '/ask', indexable: false, title: context.documentTitle(context.tr('ask')));
      return PageBody(
        maxContentWidth: _askMaxContentWidth,
        header: CustomizablePageHeader(
            pageKey: CustomizablePages.ask,
            title: context.tr('askTitle'),
            icon: Icons.auto_awesome_rounded,
            compact: true),
        children: [ErrorState(onRetry: () => ref.invalidate(settingsProvider))],
      );
    }
    if (!settings.hasValue && settings.isLoading) {
      return Column(children: [
        CustomizablePageHeader(
            pageKey: CustomizablePages.ask,
            title: context.tr('askTitle'),
            icon: Icons.auto_awesome_rounded,
            compact: true),
        const Expanded(child: Center(child: CircularProgressIndicator())),
      ]);
    }
    final visible = ref.watch(assistantVisibleProvider);
    setDocumentRouteMeta(
      path: '/ask',
      indexable: visible,
      title: context.documentTitle(context.tr(visible ? 'ask' : 'sectionUnavailable')),
    );
    if (!visible) return const AssistantUnavailablePage();
    return builder(context);
  }
}

/// Unavailable state for `/ask` with fallback contact actions (#117) shared
/// between [AssistantGate] and [AssistantPage].
class AssistantUnavailablePage extends ConsumerWidget {
  const AssistantUnavailablePage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final pal = context.pal;
    final actions = _buildUnavailableActions(context, ref);
    return PageBody(
      maxContentWidth: _askMaxContentWidth,
      header: CustomizablePageHeader(
          pageKey: CustomizablePages.ask,
          title: context.tr('askTitle'),
          icon: Icons.auto_awesome_rounded,
          compact: true),
      children: [
        const PageIntro(pageKey: CustomizablePages.ask),
        PosterSurfaceCard(
          key: const Key('askUnavailableCard'),
          variant: PosterSurfaceVariant.parchment,
          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.smart_toy_outlined, size: 36, color: pal.dark ? pal.goldText : pal.primary),
              const SizedBox(height: 12),
              Text(
                context.tr('askUnavailable'),
                textAlign: TextAlign.center,
                style: TextStyle(color: pal.poster.parchmentInk, fontSize: 16, fontWeight: FontWeight.w600, height: 1.5),
              ),
              if (actions.isNotEmpty) ...[
                const SizedBox(height: 16),
                Wrap(alignment: WrapAlignment.center, spacing: 10, runSpacing: 10, children: actions),
              ],
            ],
          ),
        ),
      ],
    );
  }
}

List<Widget> _buildUnavailableActions(BuildContext context, WidgetRef ref) {
  final pal = context.pal;
  final features = ref.watch(featuresProvider);
  final s = ref.watch(settingsProvider).value;
  final phone = features.enabled(Sections.contactInfo) && s != null
      ? s.phones.map((p) => p.number.trim()).firstWhere((n) => n.isNotEmpty, orElse: () => '')
      : '';
  final waNumber = features.enabled(Sections.socials) && s != null ? s.whatsapp.trim() : '';
  final waChannel =
      features.enabled(Sections.socials) && s != null && waNumber.isEmpty ? s.whatsappChannel.trim() : '';
  final filledStyle = FilledButton.styleFrom(
    shape: const StadiumBorder(),
    backgroundColor: pal.barEdge ?? pal.bar,
    foregroundColor: pal.onBar,
    minimumSize: const Size(48, 48),
    tapTargetSize: MaterialTapTargetSize.padded,
    padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
  );
  final outlinedStyle = OutlinedButton.styleFrom(
    shape: const StadiumBorder(),
    foregroundColor: pal.primary,
    backgroundColor: pal.dark ? pal.surfaceAlt : pal.surface,
    side: BorderSide(color: pal.dark ? pal.controlBorder : pal.poster.goldBorder, width: 1.1),
    minimumSize: const Size(48, 48),
    tapTargetSize: MaterialTapTargetSize.padded,
    padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
  );

  return [
    if (phone.isNotEmpty)
      FilledButton.icon(
        key: const Key('askUnavailableCall'),
        style: filledStyle,
        onPressed: () => callPhone(phone),
        icon: const Icon(Icons.call_rounded, size: 18),
        label: Wrap(spacing: 6, crossAxisAlignment: WrapCrossAlignment.center, children: [
          Text(context.tr('call')),
          Text(formatWesternBidi(phone)),
        ]),
      ),
    if (waNumber.isNotEmpty)
      OutlinedButton.icon(
        key: const Key('askUnavailableWhatsapp'),
        style: outlinedStyle,
        onPressed: () => openWhatsApp(waNumber),
        icon: const Icon(Icons.chat_rounded, size: 18),
        label: Text(context.tr('whatsapp')),
      )
    else if (waChannel.isNotEmpty)
      OutlinedButton.icon(
        key: const Key('askUnavailableWhatsapp'),
        style: outlinedStyle,
        onPressed: () => openUrl(waChannel),
        icon: const Icon(Icons.campaign_rounded, size: 18),
        label: Text(context.tr('whatsappChannel')),
      ),
    if (features.routeEnabled('/contact'))
      OutlinedButton.icon(
        key: const Key('askUnavailableContact'),
        style: outlinedStyle,
        onPressed: () => context.go('/contact'),
        icon: const Icon(Icons.mail_outline_rounded, size: 18),
        label: Text(context.tr('contact')),
      ),
  ];
}
