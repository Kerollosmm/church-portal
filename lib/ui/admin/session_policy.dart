import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/l10n.dart';
import '../../core/theme.dart';
import 'admin_strings.dart';
import 'session_policy_stub.dart' if (dart.library.js_interop) 'session_policy_web.dart' as focus_impl;
import 'unsaved_guard.dart';

/// Shared office PC idle limit (PR-23.5).
const Duration kSharedIdleLimit = Duration(minutes: 30);

/// Shared office PC hard absolute session lifetime (PR-23.5).
const Duration kSharedAbsoluteCeiling = Duration(hours: 8);

/// Personal device ("Remember me") hard absolute session lifetime (PR-23.5).
/// Mirrors the server-side `sessionFresh()` 14-day `auth_time` rule.
const Duration kPersonalAbsoluteCeiling = Duration(days: 14);

/// Upper bound for a single JS `setTimeout` step so 32-bit delays never overflow.
const Duration kMaxTimerChunk = Duration(days: 24);

/// Per-tab `sessionStorage` marker preventing another tab from upgrading a
/// shared-PC tab into personal-device persistence.
const String kSharedTabSessionKey = 'admin_shared_tab';

/// Why an admin session ended.
enum AdminSignOutReason {
  manual,
  idleExpired,
  ceilingExpired,
  signOutFailed,
}

VoidCallback? _beforeForceSignOutHook;

/// Registers a synchronous pre-sign-out hook (used by draft storage to wipe
/// cached edits before network sign-out without introducing circular imports).
void registerBeforeForceSignOut(VoidCallback? callback) => _beforeForceSignOutHook = callback;

/// Invokes the registered pre-sign-out cleanup hook if present.
void runBeforeForceSignOut() => _beforeForceSignOutHook?.call();

/// Versioned `localStorage` key scoped to one Auth session `(uid, authTimeMs)`.
String rememberMeStorageKey(String uid, int authTimeMs) => 'admin_remember_v2:$uid:$authTimeMs';

/// Cross-tab safe storage for personal-device opt-in (PR-23.5).
///
/// Personal opt-in survives browser restarts via `(uid, authTimeMs)` in
/// `localStorage`, while a per-tab `sessionStorage` marker keeps a shared-PC
/// tab isolated if another tab signs in with "Remember me".
class RememberMeStorage {
  final String? Function(String key) readLocal;
  final void Function(String key, String value) writeLocal;
  final void Function(String key) removeLocal;
  final String? Function(String key) readSession;
  final void Function(String key, String value) writeSession;
  final void Function(String key) removeSession;

  const RememberMeStorage({
    required this.readLocal,
    required this.writeLocal,
    required this.removeLocal,
    required this.readSession,
    required this.writeSession,
    required this.removeSession,
  });

  /// Records the user's persistence choice for the newly signed-in session.
  void recordSignIn({required String uid, required int authTimeMs, required bool rememberMe}) {
    final key = rememberMeStorageKey(uid, authTimeMs);
    if (rememberMe) {
      removeSession(kSharedTabSessionKey);
      writeLocal(key, '1');
      return;
    }
    writeSession(kSharedTabSessionKey, '1');
    removeLocal(key);
  }

  /// Resolves whether the current tab should treat `(uid, authTimeMs)` as a
  /// personal device, keeping shared tabs isolated from other tabs' opt-ins.
  bool resolveForSession({required String uid, required int authTimeMs}) {
    if (readSession(kSharedTabSessionKey) == '1') return false;
    return readLocal(rememberMeStorageKey(uid, authTimeMs)) == '1';
  }

  /// Clears stored markers for the specified session on sign-out.
  void clearForSession({required String uid, required int authTimeMs}) {
    removeSession(kSharedTabSessionKey);
    removeLocal(rememberMeStorageKey(uid, authTimeMs));
  }
}

/// Computes clock-skew-safe session age without comparing server [authTime]
/// directly against the local PC wall clock.
Duration computeSessionAge({
  required DateTime authTime,
  required DateTime issuedAtTime,
  required Duration stopwatchElapsed,
  required DateTime tokenLoadedLocalWall,
  required DateTime localWallNow,
}) {
  final rawServerAge = issuedAtTime.toUtc().difference(authTime.toUtc());
  final serverAge = rawServerAge.isNegative ? Duration.zero : rawServerAge;
  final rawWallElapsed = localWallNow.difference(tokenLoadedLocalWall);
  final wallElapsed = rawWallElapsed.isNegative ? Duration.zero : rawWallElapsed;
  final elapsed = stopwatchElapsed > wallElapsed ? stopwatchElapsed : wallElapsed;
  return serverAge + elapsed;
}

/// Anchors session age to server `(authTime, issuedAtTime)` plus monotonic
/// stopwatch and local wall-clock delta across OS sleep.
class SessionAgeAnchor {
  final DateTime authTime;
  final DateTime issuedAtTime;
  final DateTime loadedLocalWall;
  final Stopwatch _stopwatch;
  final DateTime Function() _localNow;

  SessionAgeAnchor({
    required this.authTime,
    required this.issuedAtTime,
    DateTime Function()? localNow,
    Stopwatch? stopwatch,
  })  : _localNow = localNow ?? DateTime.now,
        _stopwatch = stopwatch ?? (Stopwatch()..start()),
        loadedLocalWall = (localNow ?? DateTime.now)();

  /// Returns the current clock-skew-safe session age.
  Duration currentAge() => computeSessionAge(
        authTime: authTime,
        issuedAtTime: issuedAtTime,
        stopwatchElapsed: _stopwatch.elapsed,
        tokenLoadedLocalWall: loadedLocalWall,
        localWallNow: _localNow(),
      );
}

/// Idle and absolute-lifetime policy for admin sessions (P1-13, PR-23.5).
class SessionPolicy {
  final Duration? idleLimit;
  final Duration absoluteCeiling;
  final Duration warnBefore;
  final Duration confirmTimeout;

  const SessionPolicy({
    this.idleLimit = kSharedIdleLimit,
    this.absoluteCeiling = kSharedAbsoluteCeiling,
    this.warnBefore = const Duration(seconds: 60),
    this.confirmTimeout = const Duration(seconds: 60),
  });

  /// Shared office PC policy: 30-minute idle limit and 8-hour ceiling.
  const SessionPolicy.shared()
      : idleLimit = kSharedIdleLimit,
        absoluteCeiling = kSharedAbsoluteCeiling,
        warnBefore = const Duration(seconds: 60),
        confirmTimeout = const Duration(seconds: 60);

  /// Personal device policy: no idle limit and 14-day ceiling.
  const SessionPolicy.personal()
      : idleLimit = null,
        absoluteCeiling = kPersonalAbsoluteCeiling,
        warnBefore = const Duration(seconds: 60),
        confirmTimeout = const Duration(seconds: 60);

  Duration get warnAt {
    final limit = idleLimit;
    if (limit == null) return Duration.zero;
    return limit > warnBefore ? limit - warnBefore : Duration.zero;
  }
}

/// Tracks activity and absolute session lifetime for `/admin`.
///
/// On expiry (idle or ceiling, including wake from OS sleep with dirty edits),
/// this guard skips `confirmDiscardChanges`, invokes [onBeforeForceSignOut] and
/// [runBeforeForceSignOut], and calls [onSignOutWithReason] (or [onSignOut]).
class AdminSessionGuard extends StatefulWidget {
  final bool enabled;
  final SessionPolicy policy;
  final UnsavedGuardRegistry unsaved;
  final VoidCallback onSignOut;
  final void Function(AdminSignOutReason reason)? onSignOutWithReason;
  final VoidCallback? onBeforeForceSignOut;
  final SessionAgeAnchor? sessionAgeAnchor;
  final DateTime Function()? now;
  final Widget child;

  const AdminSessionGuard({
    super.key,
    required this.enabled,
    required this.unsaved,
    required this.onSignOut,
    required this.child,
    this.policy = const SessionPolicy(),
    this.onSignOutWithReason,
    this.onBeforeForceSignOut,
    this.sessionAgeAnchor,
    this.now,
  });

  @override
  State<AdminSessionGuard> createState() => _AdminSessionGuardState();
}

class _AdminSessionGuardState extends State<AdminSessionGuard> with WidgetsBindingObserver {
  Timer? _warnTimer;
  Timer? _signOutTimer;
  Timer? _ceilingTimer;
  Timer? _countdownTimer;
  DateTime? _lastActivityAt;
  late DateTime _sessionStartedAt = _now();
  VoidCallback? _removeFocusListener;
  OverlayEntry? _warningOverlay;
  bool _overlayInsertScheduled = false;
  bool _warning = false;
  bool _listenersAttached = false;
  bool _forceSigningOut = false;
  int _timerGen = 0;
  int _ceilingGen = 0;
  int _secondsLeft = 0;

  DateTime _now() => (widget.now ?? DateTime.now)();

  Duration _currentSessionAge() {
    final anchor = widget.sessionAgeAnchor;
    if (anchor != null) return anchor.currentAge();
    final elapsed = _now().difference(_sessionStartedAt);
    return elapsed.isNegative ? Duration.zero : elapsed;
  }

  @override
  void initState() {
    super.initState();
    if (widget.enabled) {
      _attachListeners();
      _resetAllTimers();
    }
  }

  @override
  void didUpdateWidget(covariant AdminSessionGuard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.enabled && !oldWidget.enabled) {
      _forceSigningOut = false;
      _sessionStartedAt = _now();
      _attachListeners();
      _resetAllTimers();
    } else if (!widget.enabled && oldWidget.enabled) {
      _detachListeners();
      _cancelAllTimers();
      _lastActivityAt = null;
      _setWarning(false);
    } else if (widget.enabled &&
        (widget.policy != oldWidget.policy || widget.sessionAgeAnchor != oldWidget.sessionAgeAnchor)) {
      _forceSigningOut = false;
      _resetAllTimers();
    }
  }

  @override
  void dispose() {
    _detachListeners();
    _cancelAllTimers();
    _removeWarningOverlay();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _checkWallClock();
    }
  }

  void _attachListeners() {
    if (_listenersAttached) return;
    _listenersAttached = true;
    GestureBinding.instance.pointerRouter.addGlobalRoute(_onGlobalPointer);
    HardwareKeyboard.instance.addHandler(_onKeyEvent);
    WidgetsBinding.instance.addObserver(this);
    _removeFocusListener = focus_impl.addWindowFocusListener(_checkWallClock);
  }

  void _detachListeners() {
    if (!_listenersAttached) return;
    _listenersAttached = false;
    GestureBinding.instance.pointerRouter.removeGlobalRoute(_onGlobalPointer);
    HardwareKeyboard.instance.removeHandler(_onKeyEvent);
    WidgetsBinding.instance.removeObserver(this);
    _removeFocusListener?.call();
    _removeFocusListener = null;
  }

  void _onGlobalPointer(PointerEvent event) {
    if (event is PointerDownEvent ||
        event is PointerMoveEvent ||
        event is PointerHoverEvent ||
        event is PointerSignalEvent ||
        event is PointerPanZoomStartEvent) {
      _recordActivity();
    }
  }

  bool _onKeyEvent(KeyEvent event) {
    _recordActivity();
    return false;
  }

  void _cancelIdleTimers() {
    _timerGen++;
    _warnTimer?.cancel();
    _warnTimer = null;
    _signOutTimer?.cancel();
    _signOutTimer = null;
    _countdownTimer?.cancel();
    _countdownTimer = null;
  }

  void _cancelCeilingTimer() {
    _ceilingGen++;
    _ceilingTimer?.cancel();
    _ceilingTimer = null;
  }

  void _cancelAllTimers() {
    _cancelIdleTimers();
    _cancelCeilingTimer();
  }

  void _setWarning(bool visible, {int? secondsLeft}) {
    _warning = visible;
    if (secondsLeft != null) {
      _secondsLeft = secondsLeft > 0 ? secondsLeft : 0;
    }
    _syncWarningOverlay();
  }

  void _syncWarningOverlay() {
    if (!mounted || !widget.enabled || !_warning) {
      _removeWarningOverlay();
      return;
    }
    final existing = _warningOverlay;
    if (existing != null) {
      existing.markNeedsBuild();
      return;
    }
    _insertWarningOverlay();
  }

  void _insertWarningOverlay() {
    if (!mounted || !widget.enabled || !_warning || _warningOverlay != null) return;
    if (SchedulerBinding.instance.schedulerPhase == SchedulerPhase.persistentCallbacks) {
      if (_overlayInsertScheduled) return;
      _overlayInsertScheduled = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _overlayInsertScheduled = false;
        _insertWarningOverlay();
      });
      return;
    }
    final overlay = Overlay.maybeOf(context, rootOverlay: true);
    if (overlay == null) return;
    final entry = OverlayEntry(builder: _buildWarningBanner);
    _warningOverlay = entry;
    overlay.insert(entry);
  }

  void _removeWarningOverlay() {
    final entry = _warningOverlay;
    _warningOverlay = null;
    if (entry == null) return;
    try {
      entry.remove();
    } catch (_) {}
    entry.dispose();
  }

  void _recordActivity() {
    if (!mounted || !widget.enabled || _forceSigningOut) return;
    if (_checkCeilingExpired()) return;
    final limit = widget.policy.idleLimit;
    if (limit == null) return;
    final last = _lastActivityAt;
    if (last != null && _now().difference(last) >= limit) {
      _forceSignOut(AdminSignOutReason.idleExpired);
      return;
    }
    if (_warning) {
      _setWarning(false);
    }
    _resetIdleTimers();
  }

  void _resetAllTimers() {
    _resetCeilingTimer();
    _resetIdleTimers();
  }

  void _resetCeilingTimer() {
    _cancelCeilingTimer();
    if (!widget.enabled || _forceSigningOut) return;
    final remaining = widget.policy.absoluteCeiling - _currentSessionAge();
    if (remaining <= Duration.zero) {
      if (SchedulerBinding.instance.schedulerPhase == SchedulerPhase.persistentCallbacks) {
        final gen = _ceilingGen;
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted || !widget.enabled || _forceSigningOut || gen != _ceilingGen) return;
          _forceSignOut(AdminSignOutReason.ceilingExpired);
        });
        return;
      }
      _forceSignOut(AdminSignOutReason.ceilingExpired);
      return;
    }
    _scheduleCeilingStep(remaining, _ceilingGen);
  }

  void _scheduleCeilingStep(Duration remaining, int gen) {
    if (!mounted || !widget.enabled || _forceSigningOut || gen != _ceilingGen) return;
    final isChunk = remaining > kMaxTimerChunk;
    final step = isChunk ? kMaxTimerChunk : remaining;
    _ceilingTimer = Timer(step, () {
      if (!mounted || !widget.enabled || _forceSigningOut || gen != _ceilingGen) return;
      final nextRemaining = widget.policy.absoluteCeiling - _currentSessionAge();
      if (nextRemaining <= Duration.zero) {
        _forceSignOut(AdminSignOutReason.ceilingExpired);
        return;
      }
      _scheduleCeilingStep(nextRemaining, gen);
    });
  }

  bool _checkCeilingExpired() {
    if (_currentSessionAge() >= widget.policy.absoluteCeiling) {
      _forceSignOut(AdminSignOutReason.ceilingExpired);
      return true;
    }
    return false;
  }

  void _resetIdleTimers() {
    _cancelIdleTimers();
    final limit = widget.policy.idleLimit;
    if (!widget.enabled || _forceSigningOut || limit == null) {
      _lastActivityAt = null;
      if (_warning) _setWarning(false);
      return;
    }
    _lastActivityAt = _now();
    _scheduleIdleFromElapsed(Duration.zero);
  }

  void _scheduleIdleFromElapsed(Duration elapsed) {
    _cancelIdleTimers();
    final limit = widget.policy.idleLimit;
    if (limit == null) return;
    if (elapsed >= limit) {
      _forceSignOut(AdminSignOutReason.idleExpired);
      return;
    }
    final gen = _timerGen;
    final untilSignOut = limit - elapsed;
    if (elapsed >= widget.policy.warnAt) {
      _setWarning(true, secondsLeft: untilSignOut.inSeconds);
      _startCountdown();
      _signOutTimer = _chunkedDelay(untilSignOut, gen, () => _forceSignOut(AdminSignOutReason.idleExpired));
      return;
    }
    if (_warning) _setWarning(false);
    _secondsLeft = widget.policy.warnBefore.inSeconds;
    _warnTimer = _chunkedDelay(widget.policy.warnAt - elapsed, gen, _showWarning);
    _signOutTimer = _chunkedDelay(untilSignOut, gen, () => _forceSignOut(AdminSignOutReason.idleExpired));
  }

  Timer _chunkedDelay(Duration delay, int gen, VoidCallback onDone) {
    final isChunk = delay > kMaxTimerChunk;
    final step = isChunk ? kMaxTimerChunk : delay;
    return Timer(step, () {
      if (!mounted || !widget.enabled || _forceSigningOut || gen != _timerGen) return;
      if (!isChunk) {
        onDone();
        return;
      }
      _checkWallClock();
    });
  }

  void _checkWallClock() {
    if (!mounted || !widget.enabled || _forceSigningOut) return;
    if (_checkCeilingExpired()) return;
    _resetCeilingTimer();
    final limit = widget.policy.idleLimit;
    final last = _lastActivityAt;
    if (limit == null || last == null) return;
    final elapsed = _now().difference(last);
    if (elapsed.isNegative) {
      _resetIdleTimers();
      return;
    }
    _scheduleIdleFromElapsed(elapsed);
  }

  void _showWarning() {
    if (!mounted || !widget.enabled || _forceSigningOut) return;
    final limit = widget.policy.idleLimit;
    if (limit == null) return;
    final remaining = (limit - widget.policy.warnAt).inSeconds;
    _setWarning(true, secondsLeft: remaining);
    _startCountdown();
  }

  void _startCountdown() {
    _countdownTimer?.cancel();
    _countdownTimer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (!mounted || !_warning) return;
      if (_secondsLeft > 0) {
        _secondsLeft--;
        _syncWarningOverlay();
      }
    });
  }

  void _forceSignOut(AdminSignOutReason reason) {
    if (_forceSigningOut) return;
    _forceSigningOut = true;
    _cancelAllTimers();
    if (_warning) _setWarning(false);
    widget.onBeforeForceSignOut?.call();
    runBeforeForceSignOut();
    final withReason = widget.onSignOutWithReason;
    if (withReason != null) {
      withReason(reason);
      return;
    }
    widget.onSignOut();
  }

  Widget _buildWarningBanner(BuildContext overlayContext) {
    final theme = mounted ? Theme.of(context) : Theme.of(overlayContext);
    return Positioned(
      top: 8,
      left: 12,
      right: 12,
      child: Theme(
        data: theme,
        child: Builder(
          builder: (bannerContext) {
            final secs = '$_secondsLeft';
            return SafeArea(
              child: Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 560),
                  child: Material(
                    key: const ValueKey('session-idle-warning'),
                    elevation: 6,
                    borderRadius: BorderRadius.circular(12),
                    color: bannerContext.pal.surface,
                    child: Container(
                      padding: const EdgeInsets.all(14),
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(color: bannerContext.pal.alert, width: 1.5),
                      ),
                      child: Wrap(
                        spacing: 12,
                        runSpacing: 8,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        alignment: WrapAlignment.spaceBetween,
                        children: [
                          ConstrainedBox(
                            constraints: const BoxConstraints(maxWidth: 360),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(Icons.timer_outlined, color: bannerContext.pal.alert),
                                const SizedBox(width: 10),
                                Flexible(
                                  child: Column(
                                    mainAxisSize: MainAxisSize.min,
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        bannerContext.tr('sessionWarnTitle', {'s': secs}),
                                        style: TextStyle(fontWeight: FontWeight.w800, color: bannerContext.pal.alert),
                                      ),
                                      const SizedBox(height: 2),
                                      Text(
                                        bannerContext.tr('sessionWarnBody'),
                                        style: TextStyle(fontSize: 13, color: bannerContext.pal.ink),
                                      ),
                                    ],
                                  ),
                                ),
                              ],
                            ),
                          ),
                          FilledButton(
                            key: const ValueKey('session-stay-btn'),
                            onPressed: _recordActivity,
                            child: Text(bannerContext.tr('staySignedIn')),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            );
          },
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    registerAdminStrings();
    if (_warningOverlay != null && _warningOverlay!.mounted) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _warningOverlay != null && _warningOverlay!.mounted) {
          _warningOverlay!.markNeedsBuild();
        }
      });
    }
    return Focus(
      canRequestFocus: false,
      skipTraversal: true,
      onKeyEvent: (_, _) {
        _recordActivity();
        return KeyEventResult.ignored;
      },
      child: Listener(
        behavior: HitTestBehavior.translucent,
        onPointerDown: (_) => _recordActivity(),
        onPointerMove: (_) => _recordActivity(),
        onPointerHover: (_) => _recordActivity(),
        onPointerSignal: (_) => _recordActivity(),
        child: widget.child,
      ),
    );
  }
}
