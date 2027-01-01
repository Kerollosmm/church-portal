import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../core/connectivity_env.dart';
import '../../data/error_reporting.dart';
import '../../core/l10n.dart';
import 'common.dart';
import 'deferred_chunk_policy.dart' show isStaleDeferredChunkError, shouldForceReloadOnDeferredRetry;
import 'deferred_chunk_reload.dart';

/// Test seam overriding [reloadStaleDeferredChunk] on VM unit tests.
@visibleForTesting
bool Function(Object error)? debugAttemptStaleChunkReload;

/// Test seam overriding [forceReloadStaleDeferredChunk] on VM unit tests.
@visibleForTesting
bool Function()? debugForcePageReload;

/// Test seam overriding online connectivity checks on VM unit tests.
@visibleForTesting
bool Function()? debugDeferredLoaderIsOnline;

/// Loads a deferred library (`import '...' deferred as x;`) before building
/// the widget it provides, so heavy routes (the admin dashboard, the
/// Gemini-backed assistant) ship as separate web chunks fetched only when
/// visited. Shows a spinner while the chunk downloads and a retry on failure
/// (a flaky connection must not leave a blank page). On non-web platforms
/// `loadLibrary()` completes at once.
class DeferredLoader extends StatefulWidget {
  /// The deferred prefix's `loadLibrary` (e.g. `admin_page.loadLibrary`).
  final Future<void> Function() loadLibrary;

  /// Builds the page once the library is loaded.
  final WidgetBuilder builder;

  /// Wrap the placeholder in its own [Scaffold] (routes outside the shell,
  /// like `/admin`).
  final bool fullScreen;

  /// Optional telemetry source tag for error reporting.
  final String? source;

  /// When `true` (non-web platforms where code is already linked in), skips
  /// [FutureBuilder] and renders [builder] synchronously on frame 0.
  final bool immediate;

  /// Optional widget shown while [loadLibrary] is in flight. Defaults to a
  /// centered [BootSafeSpinner]; inline sections can pass their skeleton card
  /// to prevent layout shift (CLS) while the chunk downloads.
  final Widget? loadingPlaceholder;

  const DeferredLoader({
    super.key,
    required this.loadLibrary,
    required this.builder,
    this.fullScreen = false,
    this.source,
    this.immediate = false,
    this.loadingPlaceholder,
  });

  @override
  State<DeferredLoader> createState() => _DeferredLoaderState();
}

class _DeferredLoaderState extends State<DeferredLoader> {
  static const Duration _reloadTimeout = Duration(seconds: 4);

  Future<void>? _future;

  @override
  void initState() {
    super.initState();
    if (!widget.immediate) _future = _load();
  }
  Timer? _reloadTimer;
  Object? _lastError;

  Future<void> _awaitReloadOrFail(Object e, StackTrace st) {
    _reloadTimer?.cancel();
    final c = Completer<void>();
    _reloadTimer = Timer(_reloadTimeout, () {
      _lastError = e;
      ErrorReporting.capture(e, st, section: 'deferred_chunk', source: widget.source);
      if (!c.isCompleted) c.completeError(e, st);
    });
    return c.future;
  }

  Future<void> _load() {
    _lastError = null;
    final future = widget.loadLibrary().catchError((Object e, StackTrace st) {
      // Web only: the script arrived but its hash does not match ("not loaded").
      // One reload fetches a matching pair. If the reload is blocked or hangs,
      // fall through after 4 s to the retry card instead of spinning forever (#122).
      final attemptReload = debugAttemptStaleChunkReload ?? reloadStaleDeferredChunk;
      if (attemptReload(e)) return _awaitReloadOrFail(e, st);
      _lastError = e;
      ErrorReporting.capture(e, st, section: 'deferred_chunk', source: widget.source);
      throw e;
    });
    // FutureBuilder subscribes on the next frame; prevent fast offline rejections
    // from firing unhandled zone errors before build() attaches.
    future.ignore();
    return future;
  }

  void _retry() {
    final err = _lastError;
    final online = debugDeferredLoaderIsOnline?.call() ?? const PlatformConnectivityEnv().isOnline;
    if (err != null && shouldForceReloadOnDeferredRetry(err, isOnline: online)) {
      final forceReload = debugForcePageReload ?? forceReloadStaleDeferredChunk;
      if (forceReload()) {
        setState(() {
          _future = _awaitReloadOrFail(err, StackTrace.current);
        });
        return;
      }
      if (isStaleDeferredChunkError(err)) {
        final failed = Future<void>.error(err)..ignore();
        setState(() {
          _future = failed;
        });
        return;
      }
    }
    // Block body: an arrow would hand the assigned Future back to setState.
    setState(() {
      _future = _load();
    });
  }

  @override
  void didUpdateWidget(DeferredLoader oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!widget.immediate && (widget.loadLibrary != oldWidget.loadLibrary || oldWidget.immediate)) {
      _reloadTimer?.cancel();
      _future = _load();
    }
  }

  @override
  void dispose() {
    _reloadTimer?.cancel();
    super.dispose();
  }

  Widget _defaultLoading(BuildContext context) => Center(
        child: Padding(
          padding: const EdgeInsets.all(40),
          child: Semantics(
            liveRegion: true,
            label: context.tr('loadingPage'),
            child: const BootSafeSpinner(),
          ),
        ),
      );

  @override
  Widget build(BuildContext context) {
    if (widget.immediate) return widget.builder(context);
    return FutureBuilder<void>(
      future: _future,
      builder: (context, snap) {
        if (snap.connectionState == ConnectionState.done && !snap.hasError) return widget.builder(context);
        // A retry in flight keeps the previous error in the snapshot: show
        // the loading placeholder until it completes, not a second Retry button.
        final failed = snap.connectionState == ConnectionState.done && snap.hasError;
        final Widget placeholder = failed
            ? Center(child: ErrorState(onRetry: _retry))
            : widget.loadingPlaceholder ?? _defaultLoading(context);
        return widget.fullScreen ? Scaffold(body: placeholder) : placeholder;
      },
    );
  }
}
