import 'dart:async';

import 'package:flutter/foundation.dart' show kIsWeb, visibleForTesting;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/install_env.dart';
import '../../core/theme.dart';
import '../../domain/features.dart';
import '../../state/providers.dart';
import 'deferred_action.dart';
import 'install_banner.dart' deferred as install_banner;

/// Test seam overriding `kIsWeb` for [DeferredInstallBannerHost].
@visibleForTesting
bool? debugInstallBannerIsWeb;

/// Lightweight eager host that gates `install_banner.dart`'s deferred chunk
/// behind `contentReadyProvider` and [shouldShowInstallBanner].
class DeferredInstallBannerHost extends ConsumerStatefulWidget {
  final String currentPath;
  final bool hidden;
  const DeferredInstallBannerHost({
    super.key,
    required this.currentPath,
    required this.hidden,
  });

  /// Preloads the deferred install-banner library outside `FakeAsync` test zones.
  @visibleForTesting
  static Future<void> preloadForTest() => install_banner.loadLibrary();

  @override
  ConsumerState<DeferredInstallBannerHost> createState() => _DeferredInstallBannerHostState();
}

class _DeferredInstallBannerHostState extends ConsumerState<DeferredInstallBannerHost> {
  static const _delay = Duration(seconds: 4);
  final DeferredActionHandle _handle = DeferredActionHandle();
  Timer? _timer;
  bool _loadStarted = false, _loaded = false, _delayElapsed = false, _mountedBanner = false;
  void Function()? _unlistenInstall;

  @override
  void initState() {
    super.initState();
    if (debugInstallBannerIsWeb ?? kIsWeb) {
      _unlistenInstall = ref.read(installEnvProvider).listenInstallChanges(() {
        if (mounted) setState(() {});
      });
    }
  }

  @override
  void didUpdateWidget(covariant DeferredInstallBannerHost oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.hidden && !oldWidget.hidden) setInstallBannerBottomInset(0);
  }

  @override
  void dispose() {
    setInstallBannerBottomInset(0);
    _timer?.cancel();
    _handle.dispose();
    _unlistenInstall?.call();
    super.dispose();
  }

  DateTime? _readDismissedUntil(InstallEnv env) {
    final untilStr = env.readJson(installStorageKey)?['until'];
    return untilStr is String ? DateTime.tryParse(untilStr) : null;
  }

  bool _isEligible(BuildContext context) {
    final isWeb = debugInstallBannerIsWeb ?? kIsWeb;
    if (!isWeb || widget.hidden) return false;
    if (MediaQuery.sizeOf(context).height < kLandscapeShortHeight) return false;
    if (!ref.watch(contentReadyProvider)) return false;
    final env = ref.watch(installEnvProvider);
    final osInfo = detectInstallOs(
      userAgent: env.userAgent,
      platform: env.platform,
      maxTouchPoints: env.maxTouchPoints,
    );
    return shouldShowInstallBanner(
      settings: ref.watch(installSettingsProvider),
      os: osInfo.os,
      isStandalone: env.isStandalone,
      installedEventReceived: env.installedEventReceived,
      dismissedUntil: _readDismissedUntil(env),
      now: DateTime.now().toUtc(),
      path: widget.currentPath,
      isWeb: isWeb,
      isOnline: ref.watch(connectivityProvider).value ?? true,
      keyboardOpen: MediaQuery.viewInsetsOf(context).bottom > 0,
    );
  }

  void _startDeferredLoad() {
    _loadStarted = true;
    _timer = Timer(_delay, () {
      if (mounted) setState(() => _delayElapsed = true);
    });
    unawaited(_loadBannerLibrary());
  }

  Future<void> _loadBannerLibrary() async {
    final ok = await loadDeferredLibraryWithStaleReload(
      loadLibrary: install_banner.loadLibrary,
      section: 'deferred_chunk',
      source: 'install_banner',
      handle: _handle,
    );
    if (mounted && ok) setState(() => _loaded = true);
  }

  Widget _buildBanner() => install_banner.InstallBanner(
        currentPath: widget.currentPath,
        delay: Duration.zero,
        isWeb: debugInstallBannerIsWeb,
        hidden: widget.hidden,
      );

  @override
  Widget build(BuildContext context) {
    if (_mountedBanner) return _buildBanner();
    if (!_isEligible(context)) return const SizedBox.shrink();
    if (!_loadStarted) _startDeferredLoad();
    if (!_loaded || !_delayElapsed) return const SizedBox.shrink();
    _mountedBanner = true;
    return _buildBanner();
  }
}
