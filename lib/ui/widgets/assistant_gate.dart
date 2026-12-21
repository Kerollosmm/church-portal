import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/document_lang.dart';
import '../../core/document_title.dart';
import '../../core/l10n.dart';
import '../../core/launch.dart';
import '../../domain/features.dart';
import '../../state/providers.dart';
import 'common.dart';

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
    final actions = _buildUnavailableActions(context, ref);
    return PageBody(
      header: CustomizablePageHeader(
          pageKey: CustomizablePages.ask,
          title: context.tr('askTitle'),
          icon: Icons.auto_awesome_rounded,
          compact: true),
      children: [
        const PageIntro(pageKey: CustomizablePages.ask),
        EmptyState(message: context.tr('askUnavailable'), icon: Icons.smart_toy_outlined),
        if (actions.isNotEmpty)
          Center(
            child: Padding(
              padding: const EdgeInsets.only(bottom: 16),
              child: Wrap(
                alignment: WrapAlignment.center,
                spacing: 10,
                runSpacing: 10,
                children: actions,
              ),
            ),
          ),
      ],
    );
  }
}

List<Widget> _buildUnavailableActions(BuildContext context, WidgetRef ref) {
  final features = ref.watch(featuresProvider);
  final s = ref.watch(settingsProvider).value;
  final phone = features.enabled(Sections.contactInfo) && s != null
      ? s.phones.map((p) => p.number.trim()).firstWhere((n) => n.isNotEmpty, orElse: () => '')
      : '';
  final waNumber = features.enabled(Sections.socials) && s != null ? s.whatsapp.trim() : '';
  final waChannel =
      features.enabled(Sections.socials) && s != null && waNumber.isEmpty ? s.whatsappChannel.trim() : '';

  return [
    if (phone.isNotEmpty)
      FilledButton.icon(
        key: const Key('askUnavailableCall'),
        onPressed: () => callPhone(phone),
        icon: const Icon(Icons.call_rounded, size: 18),
        label: Text(context.tr('call')),
      ),
    if (waNumber.isNotEmpty)
      OutlinedButton.icon(
        key: const Key('askUnavailableWhatsapp'),
        onPressed: () => openWhatsApp(waNumber),
        icon: const Icon(Icons.chat_rounded, size: 18),
        label: Text(context.tr('whatsapp')),
      )
    else if (waChannel.isNotEmpty)
      OutlinedButton.icon(
        key: const Key('askUnavailableWhatsapp'),
        onPressed: () => openUrl(waChannel),
        icon: const Icon(Icons.campaign_rounded, size: 18),
        label: Text(context.tr('whatsappChannel')),
      ),
    if (features.routeEnabled('/contact'))
      OutlinedButton.icon(
        key: const Key('askUnavailableContact'),
        onPressed: () => context.go('/contact'),
        icon: const Icon(Icons.mail_outline_rounded, size: 18),
        label: Text(context.tr('contact')),
      ),
  ];
}
