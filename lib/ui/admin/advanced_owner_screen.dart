import 'package:material_ui/material_ui.dart';

import '../../core/l10n.dart';
import '../../core/theme.dart';
import '../../data/admin_repository.dart';
import '../../data/app_release_source.dart';
import '../../data/error_reporting.dart';
import '../../domain/app_update.dart';
import '../widgets/app_latest_release_card.dart';
import 'admin_env_guard.dart';
import 'admin_schema.dart';
import 'admin_screens.dart';
import 'admin_stream_error.dart';
import 'admin_strings.dart';
import 'admin_validators.dart';
import 'media_sweep_card.dart';
import 'screen_header.dart';
import 'state_switch.dart';
import 'unsaved_guard.dart';
import 'web_push_health.dart';

/// Owner-only «متقدم» screen (P2-21): Sentry error reporting switch & test,
/// App Check status, VAPID push key + Web Push queue drain health, and
/// Android APK / install banner settings.
class AdvancedOwnerScreen extends StatefulWidget {
  final AdminBackend repo;
  final bool appCheckActive;
  final Future<bool> Function() onSendTestError;
  final DateTime Function()? clock;

  /// Optional test hook overriding the `/app/android/version.json` fetch.
  final Future<UpdateManifest> Function()? loadRelease;

  /// Optional test hook overriding APK download link launching.
  final ReleaseDownloadHandler? onDownloadRelease;

  const AdvancedOwnerScreen({
    super.key,
    required this.repo,
    this.appCheckActive = false,
    this.onSendTestError = ErrorReporting.sendTestEvent,
    this.clock,
    this.loadRelease,
    this.onDownloadRelease,
  });

  @override
  State<AdvancedOwnerScreen> createState() => _AdvancedOwnerScreenState();
}

class _AdvancedOwnerScreenState extends State<AdvancedOwnerScreen> with SingleTickerProviderStateMixin {
  late final TabController _tabs = TabController(length: 2, vsync: this);
  late Stream<AdminDoc?> _featuresStream = widget.repo.watchDoc('settings/features');

  final TextEditingController _vapidCtrl = TextEditingController();
  AdminDoc? _shownFeatures;
  String _storedVapid = '';
  bool _vapidInitialized = false;
  bool _vapidDirty = false;
  bool _vapidStale = false;
  bool _savingSentry = false;
  bool _savingVapid = false;
  String? _vapidError;

  bool _releaseFetched = false;
  bool _releaseLoading = false;
  UpdateManifest? _releaseManifest;
  Object? _releaseError;
  int _releaseGeneration = 0;

  @override
  void initState() {
    super.initState();
    _tabs.addListener(_onTabChanged);
  }

  void _onTabChanged() {
    if (_tabs.index == 1 && !_releaseFetched && !_releaseLoading) {
      _fetchRelease();
    }
  }

  Future<void> _fetchRelease() async {
    _releaseFetched = true;
    final gen = ++_releaseGeneration;
    setState(() {
      _releaseLoading = true;
      _releaseError = null;
    });
    try {
      final loader = widget.loadRelease ?? () => AppReleaseSource().fetchLatest();
      final result = await loader();
      if (!mounted || gen != _releaseGeneration) return;
      setState(() {
        _releaseManifest = result;
        _releaseError = null;
        _releaseLoading = false;
      });
    } catch (e) {
      if (!mounted || gen != _releaseGeneration) return;
      setState(() {
        _releaseManifest = null;
        _releaseError = e;
        _releaseLoading = false;
      });
    }
  }

  @override
  void didUpdateWidget(covariant AdvancedOwnerScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.repo != oldWidget.repo) {
      _featuresStream = widget.repo.watchDoc('settings/features');
      _shownFeatures = null;
      _storedVapid = '';
      _vapidInitialized = false;
      _vapidDirty = false;
      _vapidStale = false;
      _vapidError = null;
    }
    if (widget.loadRelease != oldWidget.loadRelease) {
      _releaseFetched = false;
      if (_tabs.index == 1) _fetchRelease();
    }
  }

  @override
  void dispose() {
    _tabs.removeListener(_onTabChanged);
    _tabs.dispose();
    _vapidCtrl.dispose();
    super.dispose();
  }

  Future<DateTime?> _saveFeaturesFresh(Map<String, dynamic> patch) async {
    final shown = _shownFeatures;
    final nextUpdatedAt = await widget.repo.saveDocFresh(
      'settings/features',
      patch,
      expectedUpdatedAt: shown?.updatedAt,
      allowCreate: shown == null,
    );
    if (mounted && nextUpdatedAt != null) {
      _shownFeatures = AdminDoc(
        shown?.id ?? 'features',
        {...?shown?.data, ...patch, 'updatedAt': nextUpdatedAt},
      );
    }
    return nextUpdatedAt;
  }

  Future<void> _toggleErrorReporting(bool value) async {
    final messenger = ScaffoldMessenger.maybeOf(context);
    final savedText = context.tr('saved');
    final failed = context.tr('saveFailed', {'e': '{e}'});
    final isAr = context.isAr;
    setState(() => _savingSentry = true);
    try {
      await _saveFeaturesFresh({'errorReporting': value});
      messenger
        ?..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(content: Text(savedText)));
    } catch (e) {
      if (mounted && e is StaleDocumentException && _vapidDirty) {
        setState(() => _vapidStale = true);
      }
      messenger
        ?..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(content: Text(failed.replaceAll('{e}', formatAdminError(e, isAr: isAr)))));
    } finally {
      if (mounted) setState(() => _savingSentry = false);
    }
  }

  Future<void> _sendTestError() async {
    final messenger = ScaffoldMessenger.maybeOf(context);
    final sentText = context.tr('testErrorSent');
    final offText = context.tr('testErrorInactive');
    bool ok;
    try {
      ok = await widget.onSendTestError();
    } catch (_) {
      ok = false;
    }
    messenger
      ?..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(ok ? sentText : offText)));
  }

  Future<void> _saveVapid() async {
    if (isBlockedNonProdWrite('settings/features', const ['pushVapidKey'])) {
      setState(() => _vapidError = context.tr('admin_nonProdWriteBlocked'));
      return;
    }
    final key = _vapidCtrl.text.trim();
    if (!isValidVapidKey(key)) {
      setState(() => _vapidError = context.tr('nm_errVapid'));
      return;
    }
    final messenger = ScaffoldMessenger.maybeOf(context);
    final savedText = context.tr('adv_vapidSaved');
    final failed = context.tr('saveFailed', {'e': '{e}'});
    final isAr = context.isAr;
    setState(() {
      _savingVapid = true;
      _vapidError = null;
      _vapidStale = false;
    });
    try {
      await _saveFeaturesFresh({'pushVapidKey': key});
      if (mounted) {
        final stillMatches = _vapidCtrl.text.trim() == key;
        setState(() {
          _storedVapid = key;
          _vapidStale = false;
          if (stillMatches) {
            if (_vapidCtrl.text != key) _vapidCtrl.text = key;
            _vapidDirty = false;
          } else {
            _vapidDirty = true;
          }
        });
        messenger
          ?..hideCurrentSnackBar()
          ..showSnackBar(SnackBar(content: Text(savedText)));
      }
    } catch (e) {
      final msg = formatAdminError(e, isAr: isAr);
      if (mounted && e is StaleDocumentException) {
        setState(() {
          _vapidStale = true;
          _vapidError = msg;
        });
      }
      messenger
        ?..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(content: Text(failed.replaceAll('{e}', msg))));
    } finally {
      if (mounted) setState(() => _savingVapid = false);
    }
  }

  Future<void> _discardAndReloadVapid() async {
    final discard = await confirmDiscardChanges(context);
    if (!discard || !mounted) return;
    setState(() {
      _vapidDirty = false;
      _vapidStale = false;
      _vapidError = null;
      _vapidInitialized = false;
      _vapidCtrl.text = _storedVapid;
    });
  }

  Widget _card(BuildContext context, IconData icon, String title, List<Widget> children) => Card(
        margin: const EdgeInsets.only(bottom: 14),
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(children: [
                Icon(icon, color: context.pal.primary),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    title,
                    style: TextStyle(fontWeight: FontWeight.w800, fontSize: 16, color: context.pal.primary),
                  ),
                ),
              ]),
              const SizedBox(height: 10),
              ...children,
            ],
          ),
        ),
      );

  void _resetVapid() {
    setState(() {
      _vapidCtrl.text = _storedVapid;
      _vapidDirty = false;
      _vapidError = null;
    });
  }

  @override
  Widget build(BuildContext context) {
    registerAdminStrings();
    return UnsavedGuard(
      dirty: _vapidDirty,
      handlePop: false,
      onBrowserBackDiscard: _resetVapid,
      child: NestedScrollView(
        headerSliverBuilder: (context, _) => [
          SliverToBoxAdapter(
            child: AdminScreenHeader(
              title: context.tr('advancedGroup'),
              help: context.tr('help_advanced'),
              padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
            ),
          ),
          SliverToBoxAdapter(
            child: Material(
              color: context.pal.background,
              child: TabBar(
                controller: _tabs,
                labelColor: context.pal.primary,
                unselectedLabelColor: context.pal.muted,
                indicatorColor: context.pal.primary,
                tabs: [
                  Tab(
                    key: const ValueKey('adv-tab-system'),
                    icon: const Icon(Icons.tune_outlined),
                    text: context.tr('adv_tabSystem'),
                  ),
                  Tab(
                    key: const ValueKey('adv-tab-apk'),
                    icon: const Icon(Icons.install_mobile_outlined),
                    text: context.tr('adv_tabApk'),
                  ),
                ],
              ),
            ),
          ),
        ],
        body: TabBarView(
          controller: _tabs,
          children: [
            _KeepAliveTab(child: _buildSystemTab(context)),
            _KeepAliveTab(
              child: ChurchInfoScreen(
                key: const ValueKey('app-install-doc'),
                repo: widget.repo,
                doc: appInstallDoc,
                showHeader: false,
                header: AppLatestReleaseCard(
                  loading: _releaseLoading || (!_releaseFetched && _releaseError == null && _releaseManifest == null),
                  error: _releaseError,
                  manifest: _releaseManifest,
                  showTitle: true,
                  readOnlyNote: true,
                  onRetry: _fetchRelease,
                  onRefresh: _fetchRelease,
                  onDownload: widget.onDownloadRelease,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  void _retryFeatures() {
    setState(() {
      _featuresStream = widget.repo.watchDoc('settings/features');
      _shownFeatures = null;
      _storedVapid = '';
      _vapidInitialized = false;
      _vapidDirty = false;
      _vapidStale = false;
      _vapidError = null;
    });
  }

  Widget _buildSystemTab(BuildContext context) {
    return StreamBuilder<AdminDoc?>(
      key: ObjectKey(_featuresStream),
      stream: _featuresStream,
      builder: (context, snap) {
        if (snap.hasError) {
          return AdminStreamErrorView(
            error: snap.error!,
            stackTrace: snap.stackTrace,
            section: 'admin_advanced',
            source: 'features_stream',
            onRetry: _retryFeatures,
          );
        }
        if (snap.connectionState == ConnectionState.waiting && !snap.hasData) {
          return const Center(child: CircularProgressIndicator());
        }
        if (!_vapidDirty && !_savingSentry && !_savingVapid) {
          _shownFeatures = snap.data;
        }
        final data = snap.data?.data ?? const <String, dynamic>{};
        final errorReporting = data['errorReporting'] != false;
        final storedVapid = data['pushVapidKey'] is String ? (data['pushVapidKey'] as String).trim() : '';
        _storedVapid = storedVapid;
        if (!_vapidInitialized || !_vapidDirty) {
          if (_vapidCtrl.text != storedVapid) _vapidCtrl.text = storedVapid;
          _vapidInitialized = true;
        }

        return Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 760),
            child: ListView(
              padding: const EdgeInsets.all(16),
              children: [
                _card(context, Icons.bug_report_outlined, context.tr('errorReportingTitle'), [
                  AdminStateSwitch(
                    key: const ValueKey('features-errorReporting'),
                    contentPadding: EdgeInsets.zero,
                    title: Text(context.tr('errorReporting')),
                    subtitle: Text(context.tr('errorReportingHint')),
                    value: errorReporting,
                    onLabel: context.tr('switch_enabled'),
                    offLabel: context.tr('switch_disabled'),
                    onChanged: _savingSentry ? null : _toggleErrorReporting,
                  ),
                  const SizedBox(height: 8),
                  Align(
                    alignment: AlignmentDirectional.centerStart,
                    child: OutlinedButton.icon(
                      key: const ValueKey('features-sendTestError'),
                      icon: const Icon(Icons.send_outlined),
                      label: Text(context.tr('sendTestError')),
                      onPressed: _sendTestError,
                    ),
                  ),
                ]),
                Card(
                  key: const ValueKey('adv-app-check'),
                  margin: const EdgeInsets.only(bottom: 14),
                  child: Padding(
                    padding: const EdgeInsets.all(16),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Row(children: [
                          Icon(
                            widget.appCheckActive ? Icons.verified_user_outlined : Icons.shield_outlined,
                            color: widget.appCheckActive ? context.pal.success : context.pal.muted,
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              context.tr('adv_appCheckTitle'),
                              style: TextStyle(fontWeight: FontWeight.w800, fontSize: 16, color: context.pal.primary),
                            ),
                          ),
                        ]),
                        const SizedBox(height: 8),
                        Text(
                          context.tr(widget.appCheckActive ? 'adv_appCheckActive' : 'adv_appCheckInactive'),
                          style: TextStyle(
                            color: widget.appCheckActive ? context.pal.success : context.pal.muted,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                Card(
                  key: const ValueKey('adv-vapid-queues'),
                  margin: const EdgeInsets.only(bottom: 14),
                  child: Padding(
                    padding: const EdgeInsets.all(16),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Row(children: [
                          Icon(Icons.key_outlined, color: context.pal.primary),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              context.tr('adv_vapidTitle'),
                              style: TextStyle(fontWeight: FontWeight.w800, fontSize: 16, color: context.pal.primary),
                            ),
                          ),
                        ]),
                        const SizedBox(height: 10),
                        TextField(
                          key: const ValueKey('vapid'),
                          controller: _vapidCtrl,
                          enabled: !_savingVapid,
                          textDirection: TextDirection.ltr,
                          onChanged: (v) => setState(() {
                            _vapidDirty = v.trim() != _storedVapid;
                            if (!_vapidDirty) _vapidStale = false;
                            _vapidError = null;
                          }),
                          decoration: InputDecoration(
                            labelText: context.tr('nm_vapidLabel'),
                            helperText: context.tr('nm_vapidHint'),
                            helperMaxLines: 4,
                            errorText: _vapidError,
                            errorMaxLines: 3,
                          ),
                        ),
                        const SizedBox(height: 10),
                        Wrap(
                          spacing: 8,
                          runSpacing: 8,
                          children: [
                            FilledButton.icon(
                              key: const ValueKey('adv-save-vapid'),
                              onPressed: (_savingVapid ||
                                      isBlockedNonProdWrite('settings/features', const ['pushVapidKey']))
                                  ? null
                                  : _saveVapid,
                              icon: const Icon(Icons.save_outlined),
                              label: Text(context.tr('adv_saveVapid')),
                            ),
                            if (_vapidDirty && _vapidStale)
                              OutlinedButton.icon(
                                key: const ValueKey('adv-reload-vapid'),
                                onPressed: _savingVapid ? null : _discardAndReloadVapid,
                                icon: const Icon(Icons.refresh),
                                label: Text(context.tr('reload')),
                              ),
                          ],
                        ),
                        if (!isProdAdminEnvironment()) ...[
                          const SizedBox(height: 8),
                          Text(
                            context.tr('admin_nonProdWriteBlocked'),
                            style: TextStyle(color: context.pal.alert, fontSize: 12),
                          ),
                        ],
                        const Divider(height: 24),
                        Text(
                          context.tr('adv_queuesTitle'),
                          style: TextStyle(fontWeight: FontWeight.bold, fontSize: 14, color: context.pal.primaryDeep),
                        ),
                        const SizedBox(height: 8),
                        WebPushHealthRows(repo: widget.repo),
                      ],
                    ),
                  ),
                ),
                MediaSweepCard(repo: widget.repo, clock: widget.clock),
              ],
            ),
          ),
        );
      },
    );
  }
}

class _KeepAliveTab extends StatefulWidget {
  final Widget child;
  const _KeepAliveTab({required this.child});

  @override
  State<_KeepAliveTab> createState() => _KeepAliveTabState();
}

class _KeepAliveTabState extends State<_KeepAliveTab> with AutomaticKeepAliveClientMixin {
  @override
  bool get wantKeepAlive => true;

  @override
  Widget build(BuildContext context) {
    super.build(context);
    return widget.child;
  }
}
