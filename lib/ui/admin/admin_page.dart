import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../config/app_config.dart';
import '../../core/l10n.dart';
import '../../core/semantics_scroll_guard.dart';
import '../../core/theme.dart';
import '../../data/admin_repository.dart';
import '../../data/auth_loader.dart';
import '../../data/error_reporting.dart';
import '../../domain/cairo_time.dart';
import '../../domain/error_privacy.dart' show stableErrorType;
import '../../state/providers.dart';
import '../widgets/coptic_cross.dart';
import '../widgets/deferred_date_localizations.dart';
import '../widgets/offline_banner.dart';
import '../widgets/poster_system.dart';
import 'admin_access.dart';
import 'admin_action_guard.dart';
import 'admin_auth_errors.dart';
import 'admin_draft_store.dart';
import 'admin_env_guard.dart';
import 'admin_schema.dart';
import 'admin_screens.dart';
import 'admin_strings.dart';
import 'admin_validators.dart';
import 'advanced_owner_screen.dart';
import 'appearance_editor.dart';
import 'assistant_admin.dart';
import 'banner_editor.dart';
import 'contact_admin.dart';
import 'collection_list.dart';
import 'doc_editor.dart' show AdminLiturgiesScope;
import 'features_editor.dart';
import 'notifications_admin.dart';
import 'season_preset_admin.dart';
import 'session_policy.dart';
import 'session_policy_stub.dart' if (dart.library.js_interop) 'session_policy_web.dart' as focus_impl;
import 'unsaved_guard.dart';

/// Declared in the deferred `/admin` chunk so `firebase_auth`, [auth_loader],
/// and [AdminRepository] stay out of `main.dart.js`. On web, `firebase-auth.js`
/// is skipped at initial boot via `window.flutterfire_ignore_scripts` and
/// loaded lazily here before constructing [FirebaseAuth.instance].
///
/// Uses `autoDispose` so leaving `/admin` clears a transient failure, and sets
/// `retry: (_, _) => null` so failures surface an immediate [ErrorState] with
/// manual retry rather than Riverpod's multi-second background retry loop.
final adminAuthLoadedProvider = FutureProvider.autoDispose<bool>(
  (ref) async {
    if (!ref.watch(firebaseStatusProvider).available) return false;
    try {
      await ensureFirebaseAuthLoaded();
      return true;
    } catch (e, st) {
      ErrorReporting.capture(e, st, section: 'deferred_chunk', source: 'firebase_auth');
      Error.throwWithStackTrace(e, st);
    }
  },
  retry: (_, _) => null,
);

/// Declared in the deferred `/admin` chunk so `firebase_auth` and
/// [AdminRepository] stay out of `main.dart.js`.
final adminRepositoryProvider = Provider.autoDispose<AdminRepository?>((ref) {
  final ready = ref.watch(adminAuthLoadedProvider).value ?? false;
  return ready ? AdminRepository(FirebaseFirestore.instance, FirebaseAuth.instance) : null;
});

/// Hidden /admin area: email/password sign-in, role check (admins/{uid}),
/// then the dashboard.
/// Mirrors `Icons.logout` in RTL layouts (ADR-208).
const IconData _kLogoutRtlIcon = IconData(0xe3b3, fontFamily: 'MaterialIcons', matchTextDirection: true);

class AdminPage extends ConsumerStatefulWidget {
  final DateTime Function()? now;
  final RememberMeStorage? rememberMeStorage;
  const AdminPage({super.key, this.now, this.rememberMeStorage});

  @override
  ConsumerState<AdminPage> createState() => _AdminPageState();
}

/// Tracks UIDs whose sign-out failed or timed out while still signed in so
/// leaving and reopening `/admin` keeps the dashboard locked until sign-out succeeds.
final Set<String> _pendingSignOutUids = <String>{};

@visibleForTesting
void debugResetPendingSignOutState() => _pendingSignOutUids.clear();

class _AdminPageState extends ConsumerState<AdminPage> with WidgetsBindingObserver {
  bool _rememberMe = false;
  AdminRepository? _repo;
  Stream<User?>? _authStream;
  String? _accessUid;
  Stream<AdminAccess> Function()? _watchAccess;
  Stream<AdminAccess> Function()? _retryWatchAccess;
  AdminTokenRefresher? _tokenRefresher;
  VoidCallback? _removeFocusListener;
  VoidCallback? _onSignOut;
  bool _hadAuthenticatedUser = false;
  bool _popScheduled = false;
  bool _signingOut = false;
  bool _signOutFailed = false;
  bool _pendingSignOutRetryScheduled = false;
  bool _sessionMetaFailed = false;
  AdminSignOutReason? _lastSignOutReason;
  int? _sessionAuthTimeMs;
  String? _sessionMetaUid;
  int _sessionMetaGen = 0;
  SessionAgeAnchor? _sessionAgeAnchor;
  String? _pendingRememberMeUid;
  bool? _pendingRememberMe;
  void Function(AdminSignOutReason reason)? _onSignOutWithReason;

  RememberMeStorage get _rememberMeStorage => widget.rememberMeStorage ?? focus_impl.getRememberMeStorage();

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _removeFocusListener = focus_impl.addWindowFocusListener(_onResume);
  }

  @override
  void dispose() {
    _stopTokenRefresher();
    WidgetsBinding.instance.removeObserver(this);
    _removeFocusListener?.call();
    _removeFocusListener = null;
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _onResume();
    }
  }

  void _onResume() {
    if (!_signingOut) {
      _tokenRefresher?.onResume();
    }
  }

  void _stopTokenRefresher() {
    _tokenRefresher?.dispose();
    _tokenRefresher = null;
  }

  void _schedulePopAboveAdmin() {
    if (_popScheduled) return;
    _popScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _popScheduled = false;
      if (mounted) popRoutesAboveAdmin(context);
    });
  }

  void _syncRepo(AdminRepository? repo) {
    if (identical(repo, _repo)) return;
    final hadRepo = _repo != null;
    _repo = repo;
    _authStream = repo?.authChanges();
    _clearUser(clearDrafts: hadRepo);
    _onSignOut = repo == null ? null : () => _handleSignOut(repo);
    _onSignOutWithReason = repo == null ? null : (reason) => _handleSignOut(repo, reason: reason);
  }

  void _syncUser(AdminRepository repo, String uid) {
    if (_accessUid == uid && _watchAccess != null) return;
    if (_accessUid != null && _accessUid != uid) {
      AdminDraftStore.instance.clearAllDrafts();
    }
    if (_pendingRememberMeUid != null && _pendingRememberMeUid != uid) {
      _pendingRememberMeUid = null;
      _pendingRememberMe = null;
    }
    _stopTokenRefresher();
    _accessUid = uid;
    AdminDraftStore.activeUid = uid;
    _watchAccess = () => repo.accessChanges(uid);
    _retryWatchAccess = () => repo.accessChanges(uid, forceRefreshToken: true);
    _hydrateSessionMeta(repo, uid);
    _tokenRefresher = AdminTokenRefresher(
      refreshToken: () async {
        final current = repo.auth.currentUser;
        if (current == null || current.uid != uid) return;
        await current.getIdToken(true).timeout(AdminTokenRefresher.defaultTimeout);
      },
      now: widget.now,
    )..start();
  }

  void _failSessionMeta(String? uid, int gen) {
    if (!mounted || gen != _sessionMetaGen) return;
    setState(() {
      _rememberMe = false;
      _sessionAgeAnchor = null;
      _sessionMetaFailed = true;
      if (uid != null) _sessionMetaUid = uid;
    });
  }

  void _retrySessionMeta(AdminRepository repo, String uid) {
    final pendingRememberMe = _pendingRememberMeUid == uid ? _pendingRememberMe : null;
    setState(() {
      _sessionMetaUid = null;
      _sessionMetaFailed = false;
      _sessionAgeAnchor = null;
    });
    if (pendingRememberMe != null) {
      _recordSignedInPersistence(repo, pendingRememberMe);
      return;
    }
    _hydrateSessionMeta(repo, uid);
  }

  void _clearSignOutFailure() {
    _signOutFailed = false;
    _pendingSignOutRetryScheduled = false;
    _pendingSignOutUids.clear();
  }

  void _schedulePendingSignOutRetry(AdminRepository repo, String uid) {
    if (_pendingSignOutRetryScheduled || _signingOut) return;
    _pendingSignOutRetryScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_pendingSignOutUids.contains(uid) || _signingOut) return;
      _handleSignOut(repo, reason: AdminSignOutReason.signOutFailed);
    });
  }

  Future<void> _hydrateSessionMeta(AdminRepository repo, String uid) async {
    if (_sessionMetaUid == uid) return;
    _sessionMetaUid = uid;
    _sessionMetaFailed = false;
    final gen = ++_sessionMetaGen;
    try {
      final user = repo.auth.currentUser;
      if (user == null || user.uid != uid) {
        if (gen == _sessionMetaGen) _sessionMetaUid = null;
        return;
      }
      final token = await user.getIdTokenResult(true).timeout(const Duration(seconds: 10));
      final authTime = token.authTime;
      final issuedAt = token.issuedAtTime;
      if (!mounted || gen != _sessionMetaGen || _accessUid != uid) return;
      if (authTime == null || issuedAt == null) {
        _failSessionMeta(uid, gen);
        return;
      }
      final authTimeMs = authTime.toUtc().millisecondsSinceEpoch;
      final resolved = _rememberMeStorage.resolveForSession(uid: uid, authTimeMs: authTimeMs);
      setState(() {
        _sessionMetaFailed = false;
        _sessionAuthTimeMs = authTimeMs;
        _rememberMe = resolved;
        _sessionAgeAnchor = SessionAgeAnchor(
          authTime: authTime,
          issuedAtTime: issuedAt,
          localNow: widget.now,
        );
      });
    } catch (_) {
      // Fail closed: keep dashboard locked until original session age can be read.
      _failSessionMeta(uid, gen);
    }
  }

  Future<void> _recordSignedInPersistence(AdminRepository repo, bool rememberMe) async {
    final gen = ++_sessionMetaGen;
    final initialUid = repo.auth.currentUser?.uid ?? _accessUid;
    _pendingRememberMeUid = initialUid;
    _pendingRememberMe = rememberMe;
    if (mounted) {
      setState(() {
        _rememberMe = rememberMe;
        _lastSignOutReason = null;
        _signOutFailed = false;
        _sessionMetaFailed = false;
        _sessionAgeAnchor = null;
        if (initialUid != null) _sessionMetaUid = initialUid;
      });
    }
    try {
      final user = repo.auth.currentUser;
      if (user == null) {
        _failSessionMeta(_accessUid, gen);
        return;
      }
      _pendingRememberMeUid = user.uid;
      final token = await user.getIdTokenResult(true).timeout(const Duration(seconds: 10));
      final authTime = token.authTime;
      final issuedAt = token.issuedAtTime;
      if (authTime == null || issuedAt == null) {
        _failSessionMeta(user.uid, gen);
        return;
      }
      final authTimeMs = authTime.toUtc().millisecondsSinceEpoch;
      if (gen != _sessionMetaGen) return;
      _rememberMeStorage.recordSignIn(uid: user.uid, authTimeMs: authTimeMs, rememberMe: rememberMe);
      _pendingRememberMeUid = null;
      _pendingRememberMe = null;
      if (!mounted || gen != _sessionMetaGen) return;
      setState(() {
        _sessionMetaUid = user.uid;
        _sessionMetaFailed = false;
        _sessionAuthTimeMs = authTimeMs;
        _rememberMe = rememberMe;
        _sessionAgeAnchor = SessionAgeAnchor(
          authTime: authTime,
          issuedAtTime: issuedAt,
          localNow: widget.now,
        );
      });
    } catch (_) {
      _failSessionMeta(repo.auth.currentUser?.uid ?? _accessUid, gen);
    }
  }

  void _clearUser({bool clearDrafts = true}) {
    if (clearDrafts) {
      AdminDraftStore.instance.clearAllDrafts();
    }
    AdminDraftStore.activeUid = null;
    _stopTokenRefresher();
    _accessUid = null;
    _watchAccess = null;
    _retryWatchAccess = null;
    _sessionMetaUid = null;
    _sessionMetaFailed = false;
    _sessionMetaGen++;
    _sessionAgeAnchor = null;
    _pendingRememberMeUid = null;
    _pendingRememberMe = null;
  }

  Future<void> _handleSignOut(
    AdminRepository repo, {
    AdminSignOutReason reason = AdminSignOutReason.manual,
  }) async {
    if (_signingOut) return;
    AdminDraftStore.instance.clearAllDrafts();
    runBeforeForceSignOut();
    final uid = _accessUid ?? repo.auth.currentUser?.uid;
    final authTimeMs = _sessionAuthTimeMs;
    popRoutesAboveAdmin(context);
    _clearUser();
    _hadAuthenticatedUser = false;
    _rememberMe = false;
    _sessionAuthTimeMs = null;
    if (uid != null && authTimeMs != null) {
      _rememberMeStorage.clearForSession(uid: uid, authTimeMs: authTimeMs);
    }
    if (mounted) {
      setState(() {
        _signingOut = true;
        _signOutFailed = false;
      });
      // Let AdminCheckGate, AdminDashboard, and mounted collection streams
      // unmount and cancel their Firestore listeners before revoking auth.
      await WidgetsBinding.instance.endOfFrame;
    }
    try {
      await repo.signOut().timeout(const Duration(seconds: 15));
      if (uid != null) _pendingSignOutUids.remove(uid);
      _pendingSignOutUids.clear();
      _pendingSignOutRetryScheduled = false;
      if (mounted) {
        setState(() {
          _signOutFailed = false;
          _lastSignOutReason = reason == AdminSignOutReason.manual ? null : reason;
        });
      }
    } catch (e, st) {
      ErrorReporting.capture(e, st, section: 'admin_auth', source: 'sign_out');
      final current = repo.auth.currentUser;
      final stillSignedIn = current != null;
      if (stillSignedIn) {
        _pendingSignOutUids.add(current.uid);
        if (uid != null) _pendingSignOutUids.add(uid);
      } else {
        _pendingSignOutUids.clear();
        _pendingSignOutRetryScheduled = false;
      }
      if (mounted) {
        setState(() {
          _signOutFailed = stillSignedIn;
          _lastSignOutReason = stillSignedIn ? AdminSignOutReason.signOutFailed : reason;
        });
      }
    } finally {
      if (mounted) setState(() => _signingOut = false);
    }
  }

  Widget _loadingAdminFrame(BuildContext context) => _AdminFrame(
        child: Center(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 440),
              child: PosterStateCard.loading(semanticLabel: context.tr('loading')),
            ),
          ),
        ),
      );

  Widget _sessionMetaFailedScreen(BuildContext context, AdminRepository repo, String uid) => _AdminFrame(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 440),
              child: PosterSurfaceCard(
                padding: const EdgeInsets.all(24),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(Icons.lock_outline, size: 48, color: context.pal.alert),
                    const SizedBox(height: 10),
                    Semantics(
                      liveRegion: true,
                      child: Text(context.tr('adminCheckFailed'), textAlign: TextAlign.center),
                    ),
                    const SizedBox(height: 16),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      alignment: WrapAlignment.center,
                      children: [
                        FilledButton(
                          key: const ValueKey('session-meta-retry-btn'),
                          style: FilledButton.styleFrom(minimumSize: const Size(48, 48)),
                          onPressed: () => _retrySessionMeta(repo, uid),
                          child: Text(context.tr('retry')),
                        ),
                        OutlinedButton(
                          style: OutlinedButton.styleFrom(minimumSize: const Size(48, 48)),
                          onPressed: () => _handleSignOut(repo),
                          child: Text(context.tr('signOut')),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      );

  Widget _signOutFailedScreen(BuildContext context, AdminRepository repo) => _AdminFrame(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 440),
              child: PosterSurfaceCard(
                padding: const EdgeInsets.all(24),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(Icons.lock_outline, size: 48, color: context.pal.alert),
                    const SizedBox(height: 10),
                    Semantics(
                      liveRegion: true,
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            context.tr('signOutFailedTitle'),
                            textAlign: TextAlign.center,
                            style: const TextStyle(fontWeight: FontWeight.w800),
                          ),
                          const SizedBox(height: 6),
                          Text(context.tr('signOutFailedBody'), textAlign: TextAlign.center),
                        ],
                      ),
                    ),
                    const SizedBox(height: 16),
                    FilledButton(
                      key: const ValueKey('retry-sign-out-btn'),
                      style: FilledButton.styleFrom(minimumSize: const Size(48, 48)),
                      onPressed: () => _handleSignOut(repo, reason: AdminSignOutReason.signOutFailed),
                      child: Text(context.tr('retrySignOut')),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      );

  @override
  Widget build(BuildContext context) =>
      DeferredDateLocalizationsScope(child: _buildAdminBody(context));

  Widget _buildAdminBody(BuildContext context) {
    registerAdminStrings();
    final authLoaded = ref.watch(adminAuthLoadedProvider);
    final repo = ref.watch(adminRepositoryProvider);
    _syncRepo(repo);
    if (repo == null) {
      // Check error before isLoading: Riverpod 3 keeps isLoading true during
      // automatic retry backoff on AsyncError, while manual ref.invalidate
      // sets isRefreshing so tapping Retry immediately shows a spinner.
      if (!authLoaded.hasValue && authLoaded.hasError && !authLoaded.isRefreshing) {
        return _AdminFrame(
          child: Center(
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 440),
                child: PosterStateCard.error(
                  message: context.tr('loadError'),
                  retryLabel: context.tr('retry'),
                  onRetry: () => ref.invalidate(adminAuthLoadedProvider),
                ),
              ),
            ),
          ),
        );
      }
      if (!authLoaded.hasValue && authLoaded.isLoading) {
        return _AdminFrame(
          child: Center(
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 440),
                child: PosterStateCard.loading(semanticLabel: context.tr('loading')),
              ),
            ),
          ),
        );
      }
      return _AdminFrame(child: Center(child: Text(context.tr('adminUnavailable'))));
    }
    return StreamBuilder<User?>(
      stream: _authStream,
      initialData: repo.auth.currentUser,
      builder: (context, snap) {
        if (_signingOut) {
          return _loadingAdminFrame(context);
        }
        final user = snap.data ?? repo.auth.currentUser;
        if (snap.connectionState == ConnectionState.waiting && user == null) {
          return _loadingAdminFrame(context);
        }
        if (user == null) {
          _clearSignOutFailure();
          _clearUser();
          if (_hadAuthenticatedUser) {
            _hadAuthenticatedUser = false;
            _schedulePopAboveAdmin();
          }
          return _AdminFrame(
            child: AdminLoginForm(
              onSignIn: repo.signInWithPersistence,
              onResetPassword: (email) async {
                await repo.sendPasswordResetEmail(email);
                return true;
              },
              onRememberMeSignedIn: (remember) => _recordSignedInPersistence(repo, remember),
              signOutReason: _lastSignOutReason,
            ),
          );
        }
        if (_signOutFailed || _pendingSignOutUids.contains(user.uid)) {
          // Only auto-retry on re-entry; on the current mount wait for the user's Retry tap.
          if (!_signOutFailed) {
            _schedulePendingSignOutRetry(repo, user.uid);
          }
          return _signOutFailedScreen(context, repo);
        }
        _hadAuthenticatedUser = true;
        _syncUser(repo, user.uid);
        if (_sessionAgeAnchor == null || _sessionMetaUid != user.uid) {
          if (_sessionMetaFailed && _sessionMetaUid == user.uid) {
            return _sessionMetaFailedScreen(context, repo, user.uid);
          }
          return _loadingAdminFrame(context);
        }
        return AdminCheckGate(
          key: ValueKey(user.uid),
          repo: repo,
          uid: user.uid,
          email: user.email ?? '',
          watchAccess: _watchAccess!,
          retryWatchAccess: _retryWatchAccess,
          rememberMe: _rememberMe,
          sessionAgeAnchor: _sessionAgeAnchor,
          onSignOut: _onSignOut!,
          onSignOutWithReason: _onSignOutWithReason,
        );
      },
    );
  }
}

/// Plain admin chrome for the sign-in / permission states.
class _AdminFrame extends ConsumerWidget {
  final Widget child;
  const _AdminFrame({required this.child});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return Scaffold(
      appBar: AppBar(
        title: Row(children: [
          const ChurchSeal(size: 30),
          const SizedBox(width: 8),
          Flexible(child: Text(context.tr('admin'), overflow: TextOverflow.ellipsis)),
        ]),
        leading: IconButton(
          tooltip: context.tr('backHome'),
          icon: const Icon(Icons.home_rounded),
          onPressed: () => context.go('/'),
        ),
        actions: [const LanguageToggle()],
      ),
      body: Column(
        children: [
          const NonProdAdminBanner(),
          Expanded(child: child),
        ],
      ),
    );
  }
}

class LanguageToggle extends ConsumerWidget {
  const LanguageToggle({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) => IconButton(
    tooltip: context.tr('language'),
    onPressed: () => ref.read(localeProvider.notifier).toggle(),
    icon: Text(
      context.isAr ? 'EN' : 'ع',
      style: TextStyle(fontWeight: FontWeight.w800, color: context.pal.ink),
    ),
  );
}

/// Checks admins/{uid}; a failed lookup shows a retry action instead of the
/// "not admin" screen, and paused/expired accounts see a clear status message.
class AdminCheckGate extends StatefulWidget {
  final AdminBackend repo;
  final String uid;
  final String email;
  final Future<AdminAccess> Function()? loadAccess;
  final Future<AdminAccess> Function()? retryLoadAccess;
  final Stream<AdminAccess>? accessChanges;
  final Stream<AdminAccess> Function()? watchAccess;
  final Stream<AdminAccess> Function()? retryWatchAccess;
  final bool rememberMe;
  final SessionAgeAnchor? sessionAgeAnchor;
  final VoidCallback onSignOut;
  final void Function(AdminSignOutReason reason)? onSignOutWithReason;
  const AdminCheckGate({
    super.key,
    required this.repo,
    required this.uid,
    required this.email,
    this.loadAccess,
    this.retryLoadAccess,
    this.accessChanges,
    this.watchAccess,
    this.retryWatchAccess,
    required this.rememberMe,
    this.sessionAgeAnchor,
    required this.onSignOut,
    this.onSignOutWithReason,
  }) : assert(
          accessChanges != null || watchAccess != null,
          'Either accessChanges or watchAccess must be provided',
        );

  @override
  State<AdminCheckGate> createState() => _AdminCheckGateState();
}

class _AdminCheckGateState extends State<AdminCheckGate> {
  static const _maxTimerDelay = Duration(days: 24);
  late Future<AdminAccess>? _future = widget.loadAccess?.call();
  late Stream<AdminAccess> _accessStream = _openAccessStream(isRetry: false);
  Timer? _expiryTimer;
  DateTime? _scheduledExpiry;
  DateTime? _expiredForTarget;
  AdminAccess? _lastLiveAccess;
  int _attempt = 0;
  int _expiryGen = 0;
  bool _wasAllowed = false;
  bool _popScheduled = false;
  String? _lastReportedErrorKey;

  Stream<AdminAccess> _openAccessStream({required bool isRetry}) {
    final watcher = isRetry ? (widget.retryWatchAccess ?? widget.watchAccess) : widget.watchAccess;
    return watcher?.call() ?? widget.accessChanges!;
  }

  bool _inputsChanged(AdminCheckGate oldWidget) =>
      oldWidget.uid != widget.uid ||
      oldWidget.loadAccess != widget.loadAccess ||
      oldWidget.retryLoadAccess != widget.retryLoadAccess ||
      oldWidget.accessChanges != widget.accessChanges ||
      oldWidget.watchAccess != widget.watchAccess ||
      oldWidget.retryWatchAccess != widget.retryWatchAccess ||
      oldWidget.repo != widget.repo;

  void _resetAccessCheck({required bool isRetry}) {
    _attempt++;
    final loader = isRetry ? (widget.retryLoadAccess ?? widget.loadAccess) : widget.loadAccess;
    _future = loader?.call();
    _accessStream = _openAccessStream(isRetry: isRetry);
    _scheduledExpiry = null;
    _expiredForTarget = null;
    _lastLiveAccess = null;
    _wasAllowed = false;
    _lastReportedErrorKey = null;
    _expiryGen++;
    _expiryTimer?.cancel();
    _expiryTimer = null;
  }

  bool _shouldDropRetainedAccess(Object? error, AdminAccess? retained) {
    if (retained == null) return true;
    if (!retained.isAllowed) return false;
    return isAdminAuthError(error);
  }

  void _schedulePopAboveAdmin() {
    if (_popScheduled) return;
    _popScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _popScheduled = false;
      if (mounted) popRoutesAboveAdmin(context);
    });
  }

  @override
  void didUpdateWidget(covariant AdminCheckGate oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (_inputsChanged(oldWidget)) {
      _resetAccessCheck(isRetry: false);
    }
  }

  @override
  void dispose() {
    _expiryGen++;
    _expiryTimer?.cancel();
    super.dispose();
  }

  void _ensureExpiryTimer(AdminAccess access) {
    final target = access.isAllowed ? access.expiresAt?.toUtc() : null;
    if (target == _scheduledExpiry) return;
    _scheduledExpiry = target;
    if (_expiredForTarget != target) _expiredForTarget = null;
    _expiryTimer?.cancel();
    _expiryTimer = null;
    final gen = ++_expiryGen;
    if (target == null) return;
    final remaining = target.difference(DateTime.now().toUtc());
    _scheduleExpiryStep(target, gen, remaining);
  }

  void _scheduleExpiryStep(DateTime targetUtc, int gen, Duration remaining) {
    if (!mounted || gen != _expiryGen || _scheduledExpiry != targetUtc) return;
    if (remaining <= Duration.zero) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && gen == _expiryGen && _scheduledExpiry == targetUtc) {
          setState(() => _expiredForTarget = targetUtc);
        }
      });
      return;
    }
    // Cap each Timer step at 24 days so 32-bit JS setTimeout never overflows (~24.8 days).
    final isChunk = remaining > _maxTimerDelay;
    final step = isChunk ? _maxTimerDelay : remaining;
    _expiryTimer = Timer(step, () {
      if (!mounted || gen != _expiryGen || _scheduledExpiry != targetUtc) return;
      if (!isChunk) {
        setState(() => _expiredForTarget = targetUtc);
        return;
      }
      final wallRemaining = targetUtc.difference(DateTime.now().toUtc());
      final trackedRemaining = remaining - _maxTimerDelay;
      final nextRemaining = wallRemaining < trackedRemaining ? wallRemaining : trackedRemaining;
      _scheduleExpiryStep(targetUtc, gen, nextRemaining);
    });
  }

  void _reportGateError(Object? error, StackTrace? stackTrace, {required String source}) {
    if (error == null) return;
    final code = error is FirebaseException ? error.code : '';
    final key = '$_attempt|$source|${stableErrorType(error)}|$code|${error.hashCode}';
    if (_lastReportedErrorKey == key) return;
    _lastReportedErrorKey = key;
    ErrorReporting.capture(error, stackTrace, section: 'admin_auth', source: source);
  }

  Widget _errorScreen(
    BuildContext context, {
    Object? error,
    StackTrace? stackTrace,
    String source = 'access_stream',
  }) {
    _reportGateError(error, stackTrace, source: source);
    return _AdminFrame(
      child: Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(24),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 440),
            child: PosterSurfaceCard(
              padding: const EdgeInsets.all(24),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(Icons.cloud_off_rounded, size: 48, color: context.pal.alert),
                  const SizedBox(height: 10),
                  Text(context.tr('adminCheckFailed'), textAlign: TextAlign.center),
                  if (error != null) ...[
                    const SizedBox(height: 6),
                    Semantics(
                      liveRegion: true,
                      child: Text(
                        formatAdminError(error, isAr: context.isAr),
                        textAlign: TextAlign.center,
                        style: Theme.of(context).textTheme.bodySmall?.copyWith(color: context.pal.muted),
                      ),
                    ),
                  ],
                  const SizedBox(height: 14),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    alignment: WrapAlignment.center,
                    children: [
                      FilledButton(
                        style: FilledButton.styleFrom(minimumSize: const Size(48, 48)),
                        onPressed: () => setState(() => _resetAccessCheck(isRetry: true)),
                        child: Text(context.tr('retry')),
                      ),
                      OutlinedButton(
                        style: OutlinedButton.styleFrom(minimumSize: const Size(48, 48)),
                        onPressed: widget.onSignOut,
                        child: Text(context.tr('signOut')),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildLiveStream(BuildContext context, {required Stream<AdminAccess> stream, AdminAccess? initialData}) {
    return StreamBuilder<AdminAccess>(
      key: ValueKey('access-live-$_attempt'),
      stream: stream,
      initialData: initialData,
      builder: (context, live) {
        final isLiveData = !live.hasError &&
            live.hasData &&
            (live.connectionState == ConnectionState.active || live.connectionState == ConnectionState.done);
        if (isLiveData) {
          _lastLiveAccess = live.data;
          _lastReportedErrorKey = null;
        }
        if (live.hasError) {
          final retained = _lastLiveAccess;
          if (_shouldDropRetainedAccess(live.error, retained)) {
            AdminDraftStore.instance.clearAllDrafts();
            _lastLiveAccess = null;
            if (_wasAllowed) {
              _wasAllowed = false;
              _schedulePopAboveAdmin();
            }
            return _errorScreen(
              context,
              error: live.error,
              stackTrace: live.stackTrace,
              source: 'access_stream',
            );
          }
          return _forAccess(context, retained!);
        }
        if (initialData == null && !live.hasData) {
          if (live.connectionState == ConnectionState.waiting) {
            return _AdminFrame(
              child: Center(
                child: Padding(
                  padding: const EdgeInsets.all(24),
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 440),
                    child: PosterStateCard.loading(semanticLabel: context.tr('loading')),
                  ),
                ),
              ),
            );
          }
          return _errorScreen(context);
        }
        final current = live.data ?? _lastLiveAccess ?? initialData ?? const AdminAccess(status: AdminAccountStatus.none);
        return _forAccess(context, current);
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    registerAdminStrings();
    if (_future == null) {
      return _buildLiveStream(context, stream: _accessStream);
    }
    return FutureBuilder<AdminAccess>(
      key: ValueKey('access-check-$_attempt'),
      future: _future,
      builder: (context, adm) {
        if (adm.connectionState != ConnectionState.done) {
          return _AdminFrame(
            child: Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 440),
                  child: PosterStateCard.loading(semanticLabel: context.tr('loading')),
                ),
              ),
            ),
          );
        }
        if (adm.hasError) {
          return _errorScreen(
            context,
            error: adm.error,
            stackTrace: adm.stackTrace,
            source: 'access_check',
          );
        }
        // Live access after the authoritative server check: a demoted, stopped,
        // expired, or removed admin loses access at once.
        return _buildLiveStream(context, stream: _accessStream, initialData: adm.data);
      },
    );
  }

  Widget _forAccess(BuildContext context, AdminAccess rawAccess) {
    var access = rawAccess;
    final targetUtc = access.isAllowed ? access.expiresAt?.toUtc() : null;
    final firedForTarget = targetUtc != null && _expiredForTarget == targetUtc;
    if (access.isAllowed && targetUtc != null && (firedForTarget || !DateTime.now().toUtc().isBefore(targetUtc))) {
      access = AdminAccess(role: access.role, status: AdminAccountStatus.expired, expiresAt: access.expiresAt);
    }
    _ensureExpiryTimer(access);

    if (!access.isAllowed) {
      AdminDraftStore.instance.clearAllDrafts();
      if (_wasAllowed) {
        _wasAllowed = false;
        _schedulePopAboveAdmin();
      }
      final (IconData icon, String message) = switch (access.status) {
        AdminAccountStatus.stopped => (Icons.pause_circle_outline, context.tr('adminStoppedAccount')),
        AdminAccountStatus.expired => (
            Icons.event_busy_outlined,
            access.expiresAt == null
                ? context.tr('adminExpiredAccount')
                : '${context.tr('adminExpiredAccount')} (${fmtDate(CairoTime.fromInstant(access.expiresAt!))})'
          ),
        _ => (Icons.lock_outline, context.tr('notAdmin')),
      };
      return _AdminFrame(
        child: Center(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 440),
              child: PosterSurfaceCard(
                padding: const EdgeInsets.all(24),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(icon, size: 48, color: context.pal.alert),
                    const SizedBox(height: 10),
                    Text(message, textAlign: TextAlign.center),
                    const SizedBox(height: 4),
                    Text(widget.email, style: TextStyle(color: context.pal.muted)),
                    const SizedBox(height: 14),
                    OutlinedButton(
                      style: OutlinedButton.styleFrom(minimumSize: const Size(48, 48)),
                      onPressed: widget.onSignOut,
                      child: Text(context.tr('signOut')),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      );
    }
    _wasAllowed = true;
    return AdminDashboard(
      key: ValueKey('admin-dashboard-${widget.uid}'),
      repo: widget.repo,
      uid: widget.uid,
      email: widget.email.isEmpty ? widget.uid : widget.email,
      role: access.role!,
      rememberMe: widget.rememberMe,
      sessionAgeAnchor: widget.sessionAgeAnchor,
      onSignOut: widget.onSignOut,
      onSignOutWithReason: widget.onSignOutWithReason,
    );
  }
}

class AdminLoginForm extends StatefulWidget {
  final Future<void> Function(String email, String password, {bool rememberMe}) onSignIn;
  final Future<bool> Function(String email) onResetPassword;
  final bool initialRememberMe;
  final ValueChanged<bool>? onRememberMeSignedIn;
  final AdminSignOutReason? signOutReason;
  const AdminLoginForm({
    super.key,
    required this.onSignIn,
    required this.onResetPassword,
    this.initialRememberMe = false,
    this.onRememberMeSignedIn,
    this.signOutReason,
  });

  @override
  State<AdminLoginForm> createState() => _AdminLoginFormState();
}

class _AdminLoginFormState extends State<AdminLoginForm> {
  final _email = TextEditingController();
  final _password = TextEditingController();
  final AdminActionGuard _actionGuard = AdminActionGuard();
  late bool _rememberMe = widget.initialRememberMe;
  bool _obscurePassword = true;
  bool _signingIn = false;
  bool _emailMissing = false;
  bool _passwordMissing = false;
  AdminAuthErrorKind? _errorKind;

  void _onGuardChanged() {
    if (mounted) setState(() {});
  }

  @override
  void initState() {
    super.initState();
    _actionGuard.addListener(_onGuardChanged);
  }

  @override
  void dispose() {
    _actionGuard.removeListener(_onGuardChanged);
    _actionGuard.dispose();
    _email.dispose();
    _password.dispose();
    super.dispose();
  }

  Future<void> _signIn() => _actionGuard.runExclusive(() async {
        final emailEmpty = _email.text.trim().isEmpty;
        final passwordEmpty = _password.text.isEmpty;
        if (emailEmpty || passwordEmpty) {
          setState(() {
            _emailMissing = emailEmpty;
            _passwordMissing = passwordEmpty;
            _errorKind = null;
          });
          return;
        }
        if (!isValidAdminEmail(_email.text)) {
          setState(() {
            _emailMissing = false;
            _passwordMissing = false;
            _errorKind = AdminAuthErrorKind.invalidEmail;
          });
          return;
        }
        final remember = _rememberMe;
        setState(() {
          _signingIn = true;
          _emailMissing = false;
          _passwordMissing = false;
          _errorKind = null;
        });
        try {
          await widget.onSignIn(_email.text, _password.text, rememberMe: remember);
          widget.onRememberMeSignedIn?.call(remember);
        } catch (e) {
          if (mounted) setState(() => _errorKind = classifySignInError(e));
        } finally {
          if (mounted) setState(() => _signingIn = false);
        }
      });

  Future<void> _resetPassword() => _actionGuard.runExclusive(() async {
        final messenger = ScaffoldMessenger.of(context);
        final email = _email.text.trim();
        if (!isValidAdminEmail(email)) {
          setState(() => _errorKind = AdminAuthErrorKind.invalidEmail);
          return;
        }
        setState(() => _errorKind = null);
        bool ok;
        try {
          ok = await widget.onResetPassword(email);
        } catch (e) {
          final kind = classifyResetPasswordError(e);
          if (kind == null) {
            ok = true;
          } else {
            if (mounted) setState(() => _errorKind = kind);
            return;
          }
        }
        if (!mounted) return;
        messenger.showSnackBar(SnackBar(content: Text(context.tr(ok ? 'resetSent' : 'resetFailed'))));
      });

  String? _signOutReasonText(BuildContext context) => switch (widget.signOutReason) {
        AdminSignOutReason.idleExpired => context.tr('signOutReasonIdle'),
        AdminSignOutReason.ceilingExpired => context.tr('signOutReasonCeiling'),
        AdminSignOutReason.signOutFailed => context.tr('signOutFailedBody'),
        AdminSignOutReason.manual || null => null,
      };

  @override
  Widget build(BuildContext context) {
    registerAdminStrings();
    final busy = _signingIn || _actionGuard.isBusy;
    final reasonText = _signOutReasonText(context);
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 400),
          child: PosterSurfaceCard(
            padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 16),
            child: Material(
              type: MaterialType.transparency,
              child: AutofillGroup(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    const Center(child: ChurchSeal(size: 48)),
                    const SizedBox(height: 8),
                    PosterSectionHeader(title: context.tr('signIn'), titleSize: 22),
                    const SizedBox(height: 6),
                    Text(
                      context.tr('adminSignInSubtitle'),
                      style: TextStyle(
                        color: context.pal.poster.parchmentMuted,
                        fontSize: 13.5,
                        height: 1.4,
                      ),
                    ),
                    if (reasonText != null) ...[
                      const SizedBox(height: 10),
                      Semantics(
                        liveRegion: true,
                        child: Container(
                          key: const ValueKey('login-signout-reason'),
                          padding: const EdgeInsets.all(10),
                          decoration: BoxDecoration(
                            color: context.pal.alert.withValues(alpha: 0.1),
                            borderRadius: BorderRadius.circular(8),
                            border: Border.all(color: context.pal.alert.withValues(alpha: 0.45)),
                          ),
                          child: Text(
                            reasonText,
                            style: TextStyle(color: context.pal.alert, fontWeight: FontWeight.w600),
                          ),
                        ),
                      ),
                    ],
                    const SizedBox(height: 12),
                  TextField(
                    key: const ValueKey('login-email'),
                    controller: _email,
                    keyboardType: TextInputType.emailAddress,
                    textInputAction: TextInputAction.next,
                    textDirection: TextDirection.ltr,
                    autofillHints: const [AutofillHints.email],
                    onChanged: !_emailMissing ? null : (_) => setState(() => _emailMissing = false),
                    decoration: InputDecoration(
                      labelText: context.tr('emailLabel'),
                      prefixIcon: const Icon(Icons.email_outlined),
                      errorText: _emailMissing ? context.tr('emailRequired') : null,
                    ),
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    key: const ValueKey('login-password'),
                    controller: _password,
                    obscureText: _obscurePassword,
                    textInputAction: TextInputAction.done,
                    textDirection: TextDirection.ltr,
                    autofillHints: const [AutofillHints.password],
                    onSubmitted: (_) => _signIn(),
                    onChanged: !_passwordMissing ? null : (_) => setState(() => _passwordMissing = false),
                    decoration: InputDecoration(
                      labelText: context.tr('password'),
                      prefixIcon: const Icon(Icons.lock_outline),
                      suffixIcon: IconButton(
                        key: const ValueKey('login-password-toggle'),
                        constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
                        icon: Icon(
                          _obscurePassword ? Icons.visibility_outlined : Icons.visibility_off_outlined,
                        ),
                        tooltip: context.tr(_obscurePassword ? 'adminShowPassword' : 'adminHidePassword'),
                        onPressed: () => setState(() => _obscurePassword = !_obscurePassword),
                      ),
                      errorText: _passwordMissing ? context.tr('passwordRequired') : null,
                    ),
                  ),
                  const SizedBox(height: 4),
                  CheckboxListTile(
                    key: const ValueKey('login-remember-me'),
                    value: _rememberMe,
                    controlAffinity: ListTileControlAffinity.leading,
                    contentPadding: EdgeInsets.zero,
                    dense: true,
                    title: Text(context.tr('rememberMe')),
                    onChanged: busy ? null : (v) => setState(() => _rememberMe = v ?? false),
                  ),
                  if (_errorKind != null)
                    Padding(
                      padding: const EdgeInsets.only(top: 8),
                      child: Semantics(
                        liveRegion: true,
                        child: Container(
                          key: const ValueKey('login-error-callout'),
                          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                          decoration: BoxDecoration(
                            color: context.pal.alert.withValues(alpha: 0.1),
                            borderRadius: BorderRadius.circular(10),
                            border: Border.all(color: context.pal.alert.withValues(alpha: 0.45)),
                          ),
                          child: Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Icon(Icons.error_outline, color: context.pal.alert, size: 20),
                              const SizedBox(width: 8),
                              Expanded(
                                child: Text(
                                  context.tr(adminAuthErrorStringKey(_errorKind!)),
                                  style: TextStyle(color: context.pal.alert, fontWeight: FontWeight.w600),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  const SizedBox(height: 8),
                  FilledButton(
                    key: const ValueKey('login-submit'),
                    style: FilledButton.styleFrom(minimumSize: const Size(48, 48)),
                    onPressed: busy ? null : _signIn,
                    child: _signingIn
                        ? SizedBox.square(
                            dimension: 18,
                            child: CircularProgressIndicator(strokeWidth: 2, color: context.pal.disabledSpinnerFor()), // poster-guard-exempt: inline button busy indicator
                          )
                        : Text(context.tr('signIn')),
                  ),
                  const SizedBox(height: 4),
                  TextButton(
                    style: TextButton.styleFrom(minimumSize: const Size(48, 48)),
                    onPressed: busy ? null : _resetPassword,
                    child: Text(context.tr('forgotPassword')),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    ),
    );
  }
}

/// Sidebar / drawer navigation group (P2-18).
enum AdminGroup {
  home,
  schedule,
  announcements,
  church,
  services,
  pages,
  messages,
  ownerSettings,
}

/// Canonical admin dashboard sections, including deep-link-only sections
/// like [seasonPreset].
enum AdminSection {
  overview('overview'),
  liturgies('liturgies'),
  meetings('meetings'),
  today('today'),
  seasons('seasons'),
  seasonPreset('seasonPreset'),
  alerts('alerts'),
  banner('banner'),
  app('app'),
  priests('priests'),
  saints('saints'),
  milestones('milestones'),
  church('church'),
  facilities('facilities'),
  activities('activities'),
  features('features'),
  appearance('appearance'),
  pages('pages'),
  categories('categories'),
  messages('messages'),
  assistant('assistant'),
  admins('admins'),
  contactCats('contactCats'),
  seasonSettings('seasonSettings'),
  donations('donations'),
  advanced('advanced');

  const AdminSection(this.id);
  final String id;

  AdminSection get sidebarSection => this == seasonPreset ? seasons : this;

  static AdminSection parse(String raw) {
    switch (raw) {
      case 'entries':
        return AdminSection.categories;
      case 'departedPriests':
        return AdminSection.priests;
      default:
        for (final s in AdminSection.values) {
          if (s.id == raw) return s;
        }
        return AdminSection.overview;
    }
  }
}

/// One admin destination (sidebar / drawer entry).
class AdminDest {
  final AdminSection section;
  final IconData icon;
  final String labelAr, labelEn;
  final AdminGroup group;
  String get id => section.id;
  const AdminDest(
    this.section,
    this.icon,
    this.labelAr,
    this.labelEn, {
    this.group = AdminGroup.home,
  });
}

/// Destinations shown to [role] across 7 editor groups + owner settings (P2-18).
List<AdminDest> adminDestinations(String role) => [
      const AdminDest(AdminSection.overview, Icons.dashboard_outlined, 'الرئيسية', 'Overview', group: AdminGroup.home),
      // Schedule
      AdminDest(AdminSection.liturgies, adminIcon('liturgies'), 'القداسات والصلوات', 'Liturgies',
          group: AdminGroup.schedule),
      AdminDest(AdminSection.meetings, adminIcon('meetings'), 'الاجتماعات', 'Meetings', group: AdminGroup.schedule),
      const AdminDest(AdminSection.today, Icons.today_outlined, 'اليوم والبث', 'Today & live stream',
          group: AdminGroup.schedule),
      AdminDest(AdminSection.seasons, adminIcon('seasons'), 'المواسم', 'Seasons', group: AdminGroup.schedule),
      // Announcements
      AdminDest(AdminSection.alerts, adminIcon('alerts'), 'التنويهات', 'Notices', group: AdminGroup.announcements),
      const AdminDest(AdminSection.banner, Icons.announcement_outlined, 'شريط الإعلان العلوي', 'Top banner',
          group: AdminGroup.announcements),
      const AdminDest(
          AdminSection.app, Icons.notifications_active_outlined, 'الإعلانات والإشعارات', 'Announcements & notifications',
          group: AdminGroup.announcements),
      // Church
      AdminDest(AdminSection.priests, adminIcon('priests'), 'الآباء الكهنة', 'Priests', group: AdminGroup.church),
      AdminDest(AdminSection.saints, adminIcon('saints'), 'شفعاء الكنيسة', 'Patron saints', group: AdminGroup.church),
      AdminDest(AdminSection.milestones, adminIcon('milestones'), 'محطات تاريخية', 'Milestones',
          group: AdminGroup.church),
      const AdminDest(AdminSection.church, Icons.church_outlined, 'بيانات الكنيسة', 'Church info',
          group: AdminGroup.church),
      // Services & activities
      AdminDest(AdminSection.facilities, adminIcon('services'), 'الخدمات العامة', 'Public services',
          group: AdminGroup.services),
      AdminDest(AdminSection.activities, adminIcon('activities'), 'الأنشطة والكورالات', 'Activities',
          group: AdminGroup.services),
      // Pages
      const AdminDest(AdminSection.features, Icons.toggle_on_outlined, 'الأقسام والرئيسية', 'Sections & home',
          group: AdminGroup.pages),
      const AdminDest(AdminSection.appearance, Icons.palette_outlined, 'المظهر والثيمات', 'Appearance & themes',
          group: AdminGroup.pages),
      AdminDest(AdminSection.pages, adminIcon('pages'), 'الصفحات المخصصة', 'Custom pages', group: AdminGroup.pages),
      AdminDest(AdminSection.categories, adminIcon('categories'), 'الأقسام المخصصة', 'Custom sections',
          group: AdminGroup.pages),
      // Messages
      const AdminDest(AdminSection.messages, Icons.mail_outline, 'رسائل الزوار', 'Contact messages',
          group: AdminGroup.messages),
      const AdminDest(AdminSection.assistant, Icons.smart_toy_outlined, 'المساعد الذكي', 'AI assistant',
          group: AdminGroup.messages),
      // Owner settings
      if (role == AdminRoles.owner) ...[
        const AdminDest(AdminSection.donations, Icons.card_giftcard_outlined, 'التبرعات', 'Donations',
            group: AdminGroup.ownerSettings),
        const AdminDest(AdminSection.admins, Icons.admin_panel_settings_outlined, 'المشرفون', 'Admins',
            group: AdminGroup.ownerSettings),
        const AdminDest(AdminSection.contactCats, Icons.forum_outlined, 'أنواع رسائل التواصل', 'Contact form types',
            group: AdminGroup.ownerSettings),
        const AdminDest(AdminSection.seasonSettings, Icons.celebration_outlined, 'إعدادات المواسم', 'Season settings',
            group: AdminGroup.ownerSettings),
        const AdminDest(AdminSection.advanced, Icons.tune_outlined, 'متقدم', 'Advanced',
            group: AdminGroup.ownerSettings),
      ],
    ];

/// Responsive dashboard: sidebar on desktop, drawer on mobile.
class AdminDashboard extends StatefulWidget {
  final AdminBackend repo;
  final String uid, email, role;
  final VoidCallback onSignOut;
  final void Function(AdminSignOutReason reason)? onSignOutWithReason;
  final String initial;
  final bool rememberMe;
  final SessionPolicy? sessionPolicy;
  final SessionAgeAnchor? sessionAgeAnchor;
  const AdminDashboard({
    super.key,
    required this.repo,
    required this.uid,
    required this.email,
    required this.role,
    required this.onSignOut,
    this.onSignOutWithReason,
    this.initial = 'overview',
    this.rememberMe = false,
    this.sessionPolicy,
    this.sessionAgeAnchor,
  });

  @override
  State<AdminDashboard> createState() => _AdminDashboardState();
}

class _AdminDashboardState extends State<AdminDashboard> {
  final UnsavedGuardRegistry _unsaved = UnsavedGuardRegistry();
  final GlobalKey _overviewKey = GlobalKey();
  final ScrollController _sidebarScrollController = ScrollController();
  late AdminSection _current = AdminSection.parse(widget.initial);
  late bool _overviewMounted = _current == AdminSection.overview;
  final List<AdminSection> _history = <AdminSection>[];
  GoRouterDelegate? _routerDelegate;
  bool _routerInitialized = false;
  bool _syncingUrl = false;
  int _navEpoch = 0;
  bool _confirmingDiscard = false;
  late MessagesFeed _messagesFeed = MessagesFeed(widget.repo);

  @override
  void initState() {
    super.initState();
    installWebSemanticsScrollGuard();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final delegate = GoRouter.maybeOf(context)?.routerDelegate;
    if (!identical(delegate, _routerDelegate)) {
      _routerDelegate?.removeListener(_onRouterChanged);
      _routerDelegate = delegate;
      _routerDelegate?.addListener(_onRouterChanged);
      if (!_routerInitialized && delegate != null) {
        _routerInitialized = true;
        final uri = delegate.currentConfiguration.uri;
        if (uri.path == AppConfig.adminPath) {
          final sec = uri.queryParameters['section'];
          if (sec != null && sec.isNotEmpty) {
            _current = AdminSection.parse(sec);
            _overviewMounted = _current == AdminSection.overview;
          }
        }
      }
    }
  }

  @override
  void didUpdateWidget(covariant AdminDashboard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.repo != oldWidget.repo || widget.uid != oldWidget.uid) {
      _messagesFeed.dispose();
      _messagesFeed = MessagesFeed(widget.repo);
    }
  }

  // #146 (ADR-095): no startup scan of the 12 collections any more (it cost a
  // full read of each on every admin login). Expired trash (> 30 days) is
  // purged lazily when a list screen opens and daily by the push Worker.

  @override
  void dispose() {
    _routerDelegate?.removeListener(_onRouterChanged);
    _sidebarScrollController.dispose();
    _messagesFeed.dispose();
    _unsaved.dispose();
    super.dispose();
  }

  void _pushHistory(AdminSection section) {
    if (_history.isNotEmpty && _history.last == section) return;
    if (_history.length >= 50) _history.removeAt(0);
    _history.add(section);
  }

  void _syncUrlForSection(AdminSection target) {
    final router = GoRouter.maybeOf(context);
    if (router == null) return;
    final uri = router.routerDelegate.currentConfiguration.uri;
    if (uri.path != AppConfig.adminPath) return;
    final qp = Map<String, String>.from(uri.queryParameters);
    if (target == AdminSection.overview) {
      qp.remove('section');
    } else {
      qp['section'] = target.id;
    }
    final next = Uri(path: uri.path, queryParameters: qp.isEmpty ? null : qp).toString();
    if (next == uri.toString()) return;
    _syncingUrl = true;
    try {
      router.go(next);
    } finally {
      _syncingUrl = false;
    }
  }

  Future<void> _onRouterChanged() async {
    if (_syncingUrl || !mounted) return;
    final uri = _routerDelegate?.currentConfiguration.uri;
    if (uri == null || uri.path != AppConfig.adminPath) return;
    final target = AdminSection.parse(uri.queryParameters['section'] ?? 'overview');
    if (target == _current) return;
    if (_confirmingDiscard || !await _confirmDiscardIfNeeded()) {
      if (mounted) _syncUrlForSection(_current);
      return;
    }
    if (!mounted || target == _current) return;
    if (_history.isNotEmpty && _history.last == target) {
      _history.removeLast();
    } else {
      _pushHistory(_current);
    }
    setState(() => _current = target);
  }

  Future<bool> _confirmDiscardIfNeeded() async {
    if (!_unsaved.isDirty) {
      _navEpoch++;
      return true;
    }
    if (_confirmingDiscard) return false;
    final epoch = ++_navEpoch;
    _confirmingDiscard = true;
    try {
      final discard = await confirmDiscardChanges(context);
      return discard && mounted && epoch == _navEpoch;
    } finally {
      _confirmingDiscard = false;
    }
  }

  Future<void> _navigateTo(AdminSection target, {required bool inDrawer}) async {
    if (_confirmingDiscard) return;
    if (target == _current) {
      if (inDrawer && mounted) Navigator.of(context).pop();
      return;
    }
    if (!await _confirmDiscardIfNeeded()) return;
    if (inDrawer && mounted) Navigator.of(context).pop();
    if (mounted) {
      _pushHistory(_current);
      setState(() => _current = target);
      _syncUrlForSection(target);
    }
  }

  Future<void> _open(String id) => _navigateTo(AdminSection.parse(id), inDrawer: false);

  Future<void> _handleNavTap(AdminSection section, bool inDrawer) =>
      _navigateTo(section, inDrawer: inDrawer);

  void _handleSessionSignOut([AdminSignOutReason reason = AdminSignOutReason.manual]) {
    AdminDraftStore.instance.clearAllDrafts();
    popRoutesAboveAdmin(context);
    final withReason = widget.onSignOutWithReason;
    if (withReason != null) {
      withReason(reason);
      return;
    }
    widget.onSignOut();
  }

  Future<void> _handleSignOut(bool inDrawer) async {
    if (_confirmingDiscard) return;
    if (!await _confirmDiscardIfNeeded()) return;
    if (inDrawer && mounted) Navigator.of(context).pop();
    _handleSessionSignOut();
  }

  bool get _isOwner => widget.role == AdminRoles.owner;

  Widget _ownerOnly() => Center(key: const ValueKey('ownerOnly'), child: Text(context.tr('ownerOnly')));

  Widget? _nonOverviewScreen() {
    final repo = widget.repo;
    switch (_current) {
      case AdminSection.overview:
        return null;
      case AdminSection.features:
        return FeaturesScreen(repo: repo, isOwner: _isOwner, onOpen: _open);
      case AdminSection.banner:
        return BannerScreen(repo: repo, isOwner: _isOwner, onOpen: _open);
      case AdminSection.appearance:
        return Consumer(
          builder: (context, ref, _) => AppearanceScreen(
            repo: repo,
            isOwner: _isOwner,
            activeSeasonKeys: [
              for (final k in ref.watch(activeSeasonKeysProvider).split(','))
                if (k.isNotEmpty) k,
            ],
          ),
        );
      // Keyed per section: 'today' and 'seasonSettings' edit the same
      // document (settings/features) with different fields, so a reused
      // screen would keep the other section's form state.
      case AdminSection.today:
        return ChurchInfoScreen(key: const ValueKey('today'), repo: repo, doc: todaySettingsDoc, isOwner: _isOwner);
      case AdminSection.seasonSettings:
        return _isOwner
            ? AdminLiturgiesScope(
                loadLiturgies: () => repo.getActiveOnce('liturgies'),
                child: ChurchInfoScreen(
                  key: const ValueKey('seasonSettings'),
                  repo: repo,
                  doc: seasonSettingsDoc,
                  isOwner: _isOwner,
                ),
              )
            : _ownerOnly();
      case AdminSection.seasons:
        return SeasonsHubScreen(key: const ValueKey('seasons'), repo: repo, initialTab: 0);
      case AdminSection.seasonPreset:
        return SeasonsHubScreen(key: const ValueKey('seasons-preset'), repo: repo, initialTab: 1);
      case AdminSection.app:
        return AppAndNotificationsScreen(key: const ValueKey('app'), repo: repo, role: widget.role);
      case AdminSection.church:
        return ChurchInfoScreen(key: const ValueKey('church'), repo: repo, isOwner: _isOwner);
      case AdminSection.assistant:
        return Consumer(
          builder: (context, ref, _) => AssistantAdminScreen(
            repo: repo,
            isOwner: _isOwner,
            appCheckActive: ref.watch(firebaseStatusProvider).appCheckActive,
          ),
        );
      case AdminSection.messages:
        return MessagesScreen(repo: repo);
      case AdminSection.contactCats:
        return _isOwner ? ContactCategoriesScreen(repo: repo) : _ownerOnly();
      case AdminSection.admins:
        return _isOwner ? AdminsScreen(repo: repo, selfUid: widget.uid) : _ownerOnly();
      case AdminSection.advanced:
        return _isOwner
            ? Consumer(
                builder: (context, ref, _) => AdvancedOwnerScreen(
                  key: const ValueKey('advanced'),
                  repo: repo,
                  appCheckActive: ref.watch(firebaseStatusProvider).appCheckActive,
                  loadRelease: () => ref.read(appReleaseLoaderProvider)(),
                ),
              )
            : _ownerOnly();
      case AdminSection.donations:
        if (!_isOwner) return _ownerOnly();
        final def = collectionById(_current.id);
        if (def == null) return null;
        return CollectionListScreen(key: ValueKey(def.id), repo: repo, def: def, isOwner: _isOwner);
      case AdminSection.liturgies:
      case AdminSection.meetings:
      case AdminSection.alerts:
      case AdminSection.priests:
      case AdminSection.saints:
      case AdminSection.milestones:
      case AdminSection.facilities:
      case AdminSection.activities:
      case AdminSection.pages:
      case AdminSection.categories:
        final def = collectionById(_current.id);
        if (def == null) return null;
        return CollectionListScreen(key: ValueKey(def.id), repo: repo, def: def, isOwner: _isOwner);
    }
  }

  /// Keeps [OverviewScreen] mounted offstage once visited so switching tabs
  /// never tears down and re-reads all 12 collection listeners (ADR-204).
  Widget _screen() {
    final active = _nonOverviewScreen();
    final isOverview = active == null;
    if (isOverview) _overviewMounted = true;
    if (!_overviewMounted) return active!;
    return Stack(
      fit: StackFit.expand,
      children: [
        Offstage(
          offstage: !isOverview,
          child: ExcludeFocus(
            excluding: !isOverview,
            child: TickerMode(
              enabled: isOverview,
              child: OverviewScreen(
                key: _overviewKey,
                repo: widget.repo,
                role: widget.role,
                onOpen: _open,
              ),
            ),
          ),
        ),
        if (!isOverview) active,
      ],
    );
  }

  Widget _nav(BuildContext context, {required bool inDrawer}) {
    final dests = adminDestinations(widget.role);
    // A Material (not a coloured Container) so the selected tile's highlight
    // is painted where it can be seen (PR #23: it was hidden under the
    // Container colour, leaving only the text tinted).
    return Material(
      color: context.pal.surfaceAlt,
      child: SafeArea(
        child: ListView(
          key: PageStorageKey<String>(inDrawer ? 'admin-drawer-scroll' : 'admin-sidebar-scroll'),
          controller: inDrawer ? null : _sidebarScrollController,
          primary: false,
          padding: const EdgeInsets.symmetric(vertical: 8),
          children: [
            Padding(
              key: const ValueKey('nav-header'),
              padding: const EdgeInsets.fromLTRB(12, 8, 12, 6),
              child: PosterSurfaceCard(
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                child: Row(
                  children: [
                    Icon(Icons.verified_user, color: context.pal.success, size: 18),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            widget.email,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(fontWeight: FontWeight.w700, color: context.pal.ink),
                          ),
                          Text(
                            context.tr('role_${widget.role}'),
                            style: TextStyle(color: context.pal.muted, fontSize: 12),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
            Divider(key: const ValueKey('nav-divider-top'), color: context.pal.ornament.withValues(alpha: 0.35)),
            for (final g in AdminGroup.values)
              if (dests.any((d) => d.group == g)) ...[
                Padding(
                  key: ValueKey('nav-group-${g.name}'),
                  padding: const EdgeInsets.fromLTRB(16, 10, 16, 4),
                  child: Text(
                    context.tr('grp_${g.name}'),
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w800,
                      color: context.pal.muted,
                    ),
                  ),
                ),
                for (final d in dests.where((d) => d.group == g))
                  ListTile(
                    key: ValueKey('nav-${d.id}'),
                    minTileHeight: 48,
                    leading: Icon(d.icon),
                    title: Text(context.pick(d.labelAr, d.labelEn), style: const TextStyle(fontWeight: FontWeight.w600)),
                    trailing: d.section == AdminSection.messages ? _messagesBadge(context) : null,
                    selected: _current.sidebarSection == d.section,
                    // Same colours for every entry: burgundy icons, ink labels;
                    // the selected one gets a gold highlight and a burgundy
                    // label (icon and text alike).
                    iconColor: context.pal.primary,
                    textColor: context.pal.ink,
                    selectedColor: context.pal.primary,
                    selectedTileColor: context.pal.ornament.withValues(alpha: 0.22),
                    shape: const RoundedRectangleBorder(borderRadius: BorderRadius.all(Radius.circular(10))),
                    onTap: () => _handleNavTap(d.section, inDrawer),
                  ),
              ],
            const Divider(key: ValueKey('nav-divider-bottom')),
            ListTile(
              key: const ValueKey('nav-signOut'),
              minTileHeight: 48,
              leading: Icon(_kLogoutRtlIcon, color: context.pal.alert),
              title: Text(context.tr('signOut')),
              onTap: () => _handleSignOut(inDrawer),
            ),
          ],
        ),
      ),
    );
  }

  Widget _messagesBadge(BuildContext context) => ListenableBuilder(
        key: ObjectKey(_messagesFeed),
        listenable: _messagesFeed,
        builder: (context, _) {
          final unread = _messagesFeed.unreadCount;
          if (unread <= 0) return const SizedBox.shrink();
          return KeyedSubtree(
            key: const ValueKey('nav-messages-badge'),
            child: PosterStatusBadge(
              label: _messagesFeed.unreadBadgeLabel,
              tone: PosterBadgeTone.alert,
            ),
          );
        },
      );

  Future<void> _handleOpenSite() async {
    if (_confirmingDiscard) return;
    if (!await _confirmDiscardIfNeeded()) return;
    if (mounted) context.go('/');
  }

  @override
  Widget build(BuildContext context) {
    registerAdminStrings();
    final wide = MediaQuery.sizeOf(context).width >= 1000;
    final resolvedSection = _current.sidebarSection;
    final dest = adminDestinations(widget.role)
        .firstWhere((d) => d.section == resolvedSection, orElse: () => adminDestinations(widget.role).first);
    return MessagesFeedScope(
      feed: _messagesFeed,
      child: UnsavedGuardScope(
        registry: _unsaved,
        child: AdminSessionGuard(
          enabled: true,
          policy: widget.sessionPolicy ??
              (widget.rememberMe ? const SessionPolicy.personal() : const SessionPolicy.shared()),
          sessionAgeAnchor: widget.sessionAgeAnchor,
          unsaved: _unsaved,
          onSignOut: _handleSessionSignOut,
          onSignOutWithReason: _handleSessionSignOut,
          child: ListenableBuilder(
            listenable: _unsaved,
            builder: (context, child) => PopScope(
              canPop: !_unsaved.isDirty && _history.isEmpty && _current == AdminSection.overview,
              onPopInvokedWithResult: (didPop, result) async {
                if (didPop || _confirmingDiscard) return;
                if (_history.isNotEmpty || _current != AdminSection.overview) {
                  if (!await _confirmDiscardIfNeeded()) return;
                  if (!mounted || (_history.isEmpty && _current == AdminSection.overview)) return;
                  final prev = _history.isNotEmpty ? _history.removeLast() : AdminSection.overview;
                  setState(() => _current = prev);
                  _syncUrlForSection(prev);
                  return;
                }
                final discard = await _confirmDiscardIfNeeded();
                if (discard && context.mounted) {
                  final nav = Navigator.of(context);
                  if (nav.canPop()) nav.pop(result);
                }
              },
              child: child!,
            ),
            child: Scaffold(
              backgroundColor: context.pal.background,
              appBar: AppBar(
                title: Row(
                  children: [
                    const ChurchSeal(size: 28),
                    const SizedBox(width: 8),
                    Flexible(
                      child: Text(
                        '${context.tr('admin')} — ${context.pick(dest.labelAr, dest.labelEn)}',
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ],
                ),
                actions: [
                  IconButton(
                    tooltip: context.tr('openSite'),
                    icon: const Icon(Icons.public),
                    onPressed: _handleOpenSite,
                  ),
                  const LanguageToggle(),
                ],
              ),
              drawer: wide ? null : Drawer(child: _nav(context, inDrawer: true)),
              body: Column(
                children: [
                  const NonProdAdminBanner(),
                  OfflineBanner(message: context.tr('adminOfflineBanner')),
                  Expanded(
                    child: wide
                        ? Row(
                            children: [
                              SizedBox(width: 270, child: _nav(context, inDrawer: false)),
                              const VerticalDivider(width: 1),
                              Expanded(child: _screen()),
                            ],
                          )
                        : _screen(),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
