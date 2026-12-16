import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/l10n.dart';
import '../../core/theme.dart';
import '../../data/admin_repository.dart';
import '../../domain/features.dart';
import 'admin_schema.dart';
import 'admin_screens.dart';
import 'admin_stream_error.dart';
import 'admin_strings.dart';
import 'admin_validators.dart';
import 'state_switch.dart';
import 'unsaved_guard.dart';

/// /admin → AI assistant (ADR-029, ADR-217): 3-gate live readiness strip
/// (`sections.assistant`, `church.assistantEnabled`, `appCheckActive`) and a
/// direct `/ask` verification link on top of the `settings/assistant` form.
class AssistantAdminScreen extends StatelessWidget {
  final AdminBackend repo;
  final bool isOwner;
  final bool appCheckActive;
  final VoidCallback? onOpenAsk;
  const AssistantAdminScreen({
    super.key,
    required this.repo,
    this.isOwner = true,
    this.appCheckActive = true,
    this.onOpenAsk,
  });

  @override
  Widget build(BuildContext context) {
    registerAdminStrings();
    return ChurchInfoScreen(
      repo: repo,
      doc: assistantSettingsDoc,
      isOwner: isOwner,
      header: AssistantSwitches(
        repo: repo,
        appCheckActive: appCheckActive,
        onOpenAsk: onOpenAsk,
      ),
    );
  }
}

/// The three gates the public assistant needs (all active), with the two
/// admin-controlled toggles written as single-field merges and live App Check
/// protection shown alongside a direct `/ask` verification link.
class AssistantSwitches extends StatefulWidget {
  final AdminBackend repo;
  final bool appCheckActive;
  final VoidCallback? onOpenAsk;
  const AssistantSwitches({
    super.key,
    required this.repo,
    this.appCheckActive = true,
    this.onOpenAsk,
  });

  @override
  State<AssistantSwitches> createState() => _AssistantSwitchesState();
}

class _AssistantSwitchesState extends State<AssistantSwitches> {
  late Stream<AdminDoc?> _church = widget.repo.watchDoc('settings/church');
  late Stream<AdminDoc?> _features = widget.repo.watchDoc('settings/features');
  bool _saving = false;

  @override
  void didUpdateWidget(covariant AssistantSwitches oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.repo != oldWidget.repo) {
      _church = widget.repo.watchDoc('settings/church');
      _features = widget.repo.watchDoc('settings/features');
    }
  }

  Future<void> _save(String path, Map<String, dynamic> data) async {
    final messenger = ScaffoldMessenger.of(context);
    String failed(Object e) => context.tr('saveFailed', {'e': formatAdminError(e, isAr: context.isAr)});
    setState(() => _saving = true);
    try {
      await widget.repo.saveDoc(path, data);
    } catch (e) {
      if (mounted) messenger.showSnackBar(SnackBar(content: Text(failed(e))));
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _update(String collection, String id, Map<String, dynamic> data) async {
    final messenger = ScaffoldMessenger.of(context);
    String failed(Object e) => context.tr('saveFailed', {'e': formatAdminError(e, isAr: context.isAr)});
    setState(() => _saving = true);
    try {
      await widget.repo.update(collection, id, data);
    } catch (e) {
      if (mounted) messenger.showSnackBar(SnackBar(content: Text(failed(e))));
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  void _retry() {
    setState(() {
      _church = widget.repo.watchDoc('settings/church');
      _features = widget.repo.watchDoc('settings/features');
    });
  }

  Future<void> _openAsk(BuildContext context) async {
    final unsaved = UnsavedGuardScope.registryOf(context);
    if (unsaved?.isDirty == true) {
      final discard = await confirmDiscardChanges(context);
      if (!discard || !context.mounted) return;
    }
    if (widget.onOpenAsk != null) {
      widget.onOpenAsk!();
      return;
    }
    GoRouter.maybeOf(context)?.go('/ask');
  }

  @override
  Widget build(BuildContext context) {
    registerAdminStrings();
    return StreamBuilder<AdminDoc?>(
      key: ObjectKey(_church),
      stream: _church,
      builder: (context, church) => StreamBuilder<AdminDoc?>(
        key: ObjectKey(_features),
        stream: _features,
        builder: (context, features) {
          if (church.hasError || features.hasError) {
            final err = (church.error ?? features.error)!;
            final st = church.hasError ? church.stackTrace : features.stackTrace;
            return AdminStreamErrorView(
              error: err,
              stackTrace: st,
              section: 'admin_assistant_switches',
              source: church.hasError ? 'church_stream' : 'features_stream',
              onRetry: _retry,
              compact: true,
              cardKey: const Key('assistantSwitchesError'),
              retryButtonKey: const Key('assistantSwitchesRetry'),
            );
          }
          final enabled = church.data?.data['assistantEnabled'] == true;
          final rawSections = features.data?.data['sections'];
          // A missing key = on (FeatureSettings.enabled).
          final sectionOn = rawSections is! Map || rawSections[Sections.assistant] != false;
          final ready = church.hasData && features.hasData && !_saving;
          final allLive = sectionOn && enabled && widget.appCheckActive;
          return Card(
            margin: const EdgeInsets.fromLTRB(12, 12, 12, 0),
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 4),
              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                _AssistantReadinessHeader(
                  allLive: allLive,
                  appCheckActive: widget.appCheckActive,
                  onOpenAsk: () => _openAsk(context),
                ),
                const Divider(height: 1, indent: 16, endIndent: 16),
                AdminStateSwitch(
                  key: const Key('assistantSectionSwitch'),
                  title: Text(context.tr('assistantSectionSwitch')),
                  subtitle: Text(context.tr('assistantSectionSwitchHint')),
                  value: sectionOn,
                  onLabel: context.tr('switch_visible'),
                  offLabel: context.tr('switch_hidden'),
                  // Only `sections.assistant` is written (a field-path update),
                  // so another admin's concurrent change to a different section
                  // is never reverted by a stale map.
                  onChanged: ready
                      ? (v) => features.data == null
                          ? _save('settings/features', {
                              'sections': {Sections.assistant: v},
                            })
                          : _update('settings', 'features', {'sections.${Sections.assistant}': v})
                      : null,
                ),
                const Divider(height: 1, indent: 16, endIndent: 16),
                AdminStateSwitch(
                  key: const Key('assistantEnabledSwitch'),
                  title: Text(context.tr('assistantEnabledSwitch')),
                  subtitle: Text(context.tr('assistantEnabledSwitchHint')),
                  value: enabled,
                  onLabel: context.tr('switch_enabled'),
                  offLabel: context.tr('switch_disabled'),
                  onChanged: church.data == null || !ready
                      ? null
                      : (v) => _save('settings/church', {'assistantEnabled': v}),
                ),
                const Divider(height: 1, indent: 16, endIndent: 16),
                _AppCheckGateRow(active: widget.appCheckActive),
              ]),
            ),
          );
        },
      ),
    );
  }
}

class _AssistantReadinessHeader extends StatelessWidget {
  final bool allLive;
  final bool appCheckActive;
  final VoidCallback onOpenAsk;
  const _AssistantReadinessHeader({
    required this.allLive,
    required this.appCheckActive,
    required this.onOpenAsk,
  });

  @override
  Widget build(BuildContext context) {
    final pal = context.pal;
    final statusKey = allLive
        ? 'assistantReadinessLive'
        : (appCheckActive ? 'assistantReadinessHidden' : 'assistantReadinessHiddenAppCheck');
    final statusColor = allLive ? pal.success : pal.alert;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
      child: Wrap(
        alignment: WrapAlignment.spaceBetween,
        crossAxisAlignment: WrapCrossAlignment.center,
        spacing: 12,
        runSpacing: 10,
        children: [
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                context.tr('assistantReadinessTitle'),
                style: Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w800),
              ),
              const SizedBox(height: 4),
              Text(
                context.tr(statusKey),
                key: const Key('assistantReadinessStatus'),
                style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600, color: statusColor),
              ),
            ],
          ),
          OutlinedButton.icon(
            key: const Key('assistantOpenAskButton'),
            style: OutlinedButton.styleFrom(
              minimumSize: const Size(48, 48),
              foregroundColor: pal.primary,
              side: BorderSide(color: pal.primary.withValues(alpha: 0.45)),
            ),
            onPressed: onOpenAsk,
            icon: const Icon(Icons.open_in_new_rounded, size: 18),
            label: Text(context.tr('assistantOpenAskButton')),
          ),
        ],
      ),
    );
  }
}

class _AppCheckGateRow extends StatelessWidget {
  final bool active;
  const _AppCheckGateRow({required this.active});

  @override
  Widget build(BuildContext context) {
    final pal = context.pal;
    final color = active ? pal.success : pal.alert;
    final badge = Container(
      key: const Key('assistantAppCheckBadge'),
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: color.withValues(alpha: 0.35)),
      ),
      child: Text(
        context.tr(active ? 'assistantAppCheckOn' : 'assistantAppCheckOff'),
        style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: color),
      ),
    );
    return Padding(
      key: const Key('assistantAppCheckGate'),
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.only(top: 2),
            child: Icon(
              active ? Icons.verified_user_outlined : Icons.gpp_maybe_outlined,
              color: color,
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Wrap(
                  crossAxisAlignment: WrapCrossAlignment.center,
                  spacing: 8,
                  runSpacing: 4,
                  children: [
                    Text(
                      context.tr('assistantAppCheckGate'),
                      style: Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w600),
                    ),
                    badge,
                  ],
                ),
                const SizedBox(height: 4),
                Text(
                  context.tr(active ? 'assistantAppCheckActiveHint' : 'assistantAppCheckInactiveHint'),
                  style: Theme.of(context).textTheme.bodySmall?.copyWith(color: pal.muted),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
