import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../core/connectivity_env.dart';
import '../../core/l10n.dart';
import '../../data/error_reporting.dart';
import 'deferred_chunk_policy.dart' show isStaleDeferredChunkError, shouldForceReloadOnDeferredRetry;
import 'deferred_chunk_reload.dart';

/// Test seam overriding deferred `loadLibrary()` calls in [runDeferredAction].
@visibleForTesting
Future<void> Function(String source, Future<void> Function() load)? debugDeferredActionLoader;

/// Test seam overriding [reloadStaleDeferredChunk] in [runDeferredAction].
@visibleForTesting
bool Function(Object error)? debugDeferredActionAttemptReload;

/// Test seam overriding [forceReloadStaleDeferredChunk] in [runDeferredAction].
@visibleForTesting
bool Function()? debugDeferredActionForceReload;

/// Test seam overriding online connectivity checks in [runDeferredAction].
@visibleForTesting
bool Function()? debugDeferredActionIsOnline;

const Duration _kDeferredReloadTimeout = Duration(seconds: 4);

/// Tracks active reload-fallback timers for a stateful caller so [dispose]
/// cancels pending timers cleanly when the widget leaves the tree.
class DeferredActionHandle {
  Timer? _timer;
  Completer<bool>? _completer;
  bool _disposed = false;

  bool get isDisposed => _disposed;

  Future<bool> waitReloadFallback(Duration duration) {
    _cancelTimer();
    if (_disposed) return Future<bool>.value(false);
    final c = Completer<bool>();
    _completer = c;
    _timer = Timer(duration, () {
      _timer = null;
      _completer = null;
      if (!c.isCompleted) c.complete(true);
    });
    return c.future;
  }

  void _cancelTimer() {
    _timer?.cancel();
    _timer = null;
    final c = _completer;
    _completer = null;
    if (c != null && !c.isCompleted) c.complete(false);
  }

  void dispose() {
    _disposed = true;
    _cancelTimer();
  }
}

/// Compact inline spinner used inside buttons while a deferred chunk downloads.
class DeferredActionSpinner extends StatelessWidget {
  final Color? color;
  final double size;

  const DeferredActionSpinner({
    super.key,
    this.color,
    this.size = 16,
  });

  @override
  Widget build(BuildContext context) => ExcludeSemantics(
        child: SizedBox(
          width: size,
          height: size,
          child: CircularProgressIndicator(
            strokeWidth: 2,
            color: color,
          ),
        ),
      );
}

final Set<Object> _inFlightDeferredActions = <Object>{};

Future<bool> _waitReloadFallback(DeferredActionHandle? handle) {
  if (handle != null) return handle.waitReloadFallback(_kDeferredReloadTimeout);
  return Future<bool>.delayed(_kDeferredReloadTimeout, () => true);
}

void _showDeferredRetrySnackBar({
  required BuildContext? context,
  required Object error,
  required StackTrace stackTrace,
  required Future<void> Function() loadLibrary,
  required String source,
  required Future<void> Function() onLoaded,
  void Function(bool loading)? onLoadingChanged,
  DeferredActionHandle? handle,
  required Object guardKey,
}) {
  if (context == null || !context.mounted) return;
  final messenger = ScaffoldMessenger.maybeOf(context);
  if (messenger == null) return;

  final scheme = Theme.of(context).colorScheme;
  final message = context.tr('loadError');
  final retryLabel = context.tr('retry');

  messenger
    ..hideCurrentSnackBar()
    ..showSnackBar(
      SnackBar(
        behavior: SnackBarBehavior.floating,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
        backgroundColor: scheme.inverseSurface,
        content: Text(
          message,
          style: TextStyle(color: scheme.onInverseSurface),
        ),
        action: SnackBarAction(
          label: retryLabel,
          textColor: scheme.inversePrimary,
          onPressed: () {
            unawaited(
              _handleDeferredRetry(
                context: context,
                error: error,
                stackTrace: stackTrace,
                loadLibrary: loadLibrary,
                source: source,
                onLoaded: onLoaded,
                onLoadingChanged: onLoadingChanged,
                handle: handle,
                guardKey: guardKey,
              ),
            );
          },
        ),
      ),
    );
}

Future<void> _handleDeferredRetry({
  required BuildContext? context,
  required Object error,
  required StackTrace stackTrace,
  required Future<void> Function() loadLibrary,
  required String source,
  required Future<void> Function() onLoaded,
  void Function(bool loading)? onLoadingChanged,
  DeferredActionHandle? handle,
  required Object guardKey,
}) async {
  if (context != null && !context.mounted) return;

  final online = debugDeferredActionIsOnline?.call() ?? const PlatformConnectivityEnv().isOnline;
  if (shouldForceReloadOnDeferredRetry(error, isOnline: online)) {
    if (!_inFlightDeferredActions.add(guardKey)) return;
    var loadingStarted = false;
    try {
      final forceReload = debugDeferredActionForceReload ?? forceReloadStaleDeferredChunk;
      if (forceReload()) {
        loadingStarted = true;
        onLoadingChanged?.call(true);
        final timedOut = await _waitReloadFallback(handle);
        if (!timedOut) return;
        ErrorReporting.capture(error, stackTrace, section: 'deferred_chunk', source: source);
        loadingStarted = false;
        onLoadingChanged?.call(false);
        if (context != null && context.mounted) {
          _showDeferredRetrySnackBar(
            context: context,
            error: error,
            stackTrace: stackTrace,
            loadLibrary: loadLibrary,
            source: source,
            onLoaded: onLoaded,
            onLoadingChanged: onLoadingChanged,
            handle: handle,
            guardKey: guardKey,
          );
        }
        return;
      }
      if (isStaleDeferredChunkError(error)) {
        _showDeferredRetrySnackBar(
          context: context,
          error: error,
          stackTrace: stackTrace,
          loadLibrary: loadLibrary,
          source: source,
          onLoaded: onLoaded,
          onLoadingChanged: onLoadingChanged,
          handle: handle,
          guardKey: guardKey,
        );
        return;
      }
    } finally {
      if (loadingStarted) onLoadingChanged?.call(false);
      _inFlightDeferredActions.remove(guardKey);
    }
  }

  await runDeferredAction(
    context: context,
    loadLibrary: loadLibrary,
    source: source,
    onLoaded: onLoaded,
    onLoadingChanged: onLoadingChanged,
    handle: handle,
    guardKey: guardKey,
  );
}

/// Shared loader for tap-triggered deferred UI chunks (`reminder_sheet`,
/// `apk_install_guide`, etc.).
///
/// Guards against concurrent taps, drives button loading state, triggers one
/// automatic page reload on stale deploy chunks (with a 4-second fallback),
/// reports PII-free failures to [ErrorReporting.capture], and surfaces a
/// localized retry [SnackBar] on [ScaffoldMessenger.maybeOf].
Future<void> runDeferredAction({
  required BuildContext? context,
  required Future<void> Function() loadLibrary,
  required String source,
  required Future<void> Function() onLoaded,
  void Function(bool loading)? onLoadingChanged,
  DeferredActionHandle? handle,
  Object? guardKey,
}) async {
  final key = guardKey ?? source;
  if (!_inFlightDeferredActions.add(key)) return;

  var loadingCleared = false;
  void clearLoading() {
    if (loadingCleared) return;
    loadingCleared = true;
    onLoadingChanged?.call(false);
  }

  onLoadingChanged?.call(true);
  try {
    final override = debugDeferredActionLoader;
    await (override != null ? override(source, loadLibrary) : loadLibrary());
  } catch (e, st) {
    if (handle?.isDisposed ?? false) return;
    final attemptReload = debugDeferredActionAttemptReload ?? reloadStaleDeferredChunk;
    if (attemptReload(e)) {
      final timedOut = await _waitReloadFallback(handle);
      if (!timedOut) return;
    }
    ErrorReporting.capture(e, st, section: 'deferred_chunk', source: source);
    clearLoading();
    if (context != null && context.mounted) {
      _showDeferredRetrySnackBar(
        context: context,
        error: e,
        stackTrace: st,
        loadLibrary: loadLibrary,
        source: source,
        onLoaded: onLoaded,
        onLoadingChanged: onLoadingChanged,
        handle: handle,
        guardKey: key,
      );
    }
    return;
  } finally {
    clearLoading();
    _inFlightDeferredActions.remove(key);
  }

  if (context != null && !context.mounted) return;
  await onLoaded();
}

/// Loads a headless deferred library (such as `web_push`) with stale-chunk
/// detection and one automatic page reload on deploy hash mismatch.
///
/// Returns `true` when [loadLibrary] succeeds. When a stale-chunk reload is
/// triggered, waits for the 4-second reload fallback before returning `false`
/// (and reporting to [ErrorReporting.capture] if the reload did not complete).
Future<bool> loadDeferredLibraryWithStaleReload({
  required Future<void> Function() loadLibrary,
  required String section,
  required String source,
  DeferredActionHandle? handle,
}) async {
  try {
    final override = debugDeferredActionLoader;
    await (override != null ? override(source, loadLibrary) : loadLibrary());
    return true;
  } catch (e, st) {
    if (handle?.isDisposed ?? false) return false;
    final attemptReload = debugDeferredActionAttemptReload ?? reloadStaleDeferredChunk;
    if (attemptReload(e)) {
      final timedOut = await _waitReloadFallback(handle);
      if (!timedOut) return false;
    }
    ErrorReporting.capture(e, st, section: section, source: source);
    return false;
  }
}
