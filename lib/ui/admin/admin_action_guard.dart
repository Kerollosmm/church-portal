import 'package:material_ui/material_ui.dart';

/// Synchronous re-entry and confirmation-dialog lock controller for admin
/// workflows.
///
/// Acquires locks synchronously before the first `await` and always releases
/// them in `finally`, keeping dialog/action lock state separate from active
/// write state (`_saving`, `_reverting`) so confirmation dialogs disable
/// controls without triggering premature write spinners or breaking remote
/// snapshot-echo checks.
class AdminActionGuard extends ChangeNotifier {
  bool _exclusiveBusy = false;
  bool _dialogBusy = false;
  final Set<Object> _busyKeys = <Object>{};
  bool _disposed = false;

  /// True while a screen-scoped exclusive action ([runExclusive]) is active.
  bool get isBusy => _exclusiveBusy;

  /// True while an exclusive dialog ([runDialog]) is open.
  bool get isDialogOpen => _dialogBusy;

  /// True while [key] is locked by [runForKey] or the whole screen is locked by
  /// [runExclusive].
  bool isKeyBusy(Object key) => _exclusiveBusy || _busyKeys.contains(key);

  /// True while any exclusive lock, dialog lock, or key lock is held.
  bool get isAnyBusy => _exclusiveBusy || _dialogBusy || _busyKeys.isNotEmpty;

  void _safeNotify() {
    if (!_disposed) notifyListeners();
  }

  /// Runs [action] under a screen-scoped exclusive lock.
  ///
  /// Returns `null` immediately without invoking [action] if this guard is
  /// disposed or any exclusive, dialog, or key lock is currently active.
  Future<T?> runExclusive<T>(Future<T> Function() action) async {
    if (_disposed || _exclusiveBusy || _dialogBusy || _busyKeys.isNotEmpty) {
      return null;
    }
    _exclusiveBusy = true;
    _safeNotify();
    try {
      return await action();
    } finally {
      _exclusiveBusy = false;
      _safeNotify();
    }
  }

  /// Runs [action] under a row/item-scoped lock for [key].
  ///
  /// Distinct keys may execute concurrently while preventing duplicate
  /// overlapping actions on the same [key]. Returns `null` immediately if this
  /// guard is disposed, a screen-scoped exclusive lock is held, or [key] is
  /// already locked.
  Future<T?> runForKey<T>(Object key, Future<T> Function() action) async {
    if (_disposed || _exclusiveBusy || _busyKeys.contains(key)) {
      return null;
    }
    _busyKeys.add(key);
    _safeNotify();
    try {
      return await action();
    } finally {
      _busyKeys.remove(key);
      _safeNotify();
    }
  }

  /// Runs [action] under an exclusive dialog lock so confirmation dialogs and
  /// pickers cannot stack across rows or controls.
  ///
  /// May be nested inside [runForKey] (for row actions that open a confirmation
  /// dialog before writing) without conflicting with the held row key.
  /// Returns `null` immediately if this guard is disposed, a screen-scoped
  /// exclusive lock is held, or another dialog is already open.
  Future<T?> runDialog<T>(Future<T> Function() action) async {
    if (_disposed || _exclusiveBusy || _dialogBusy) {
      return null;
    }
    _dialogBusy = true;
    _safeNotify();
    try {
      return await action();
    } finally {
      _dialogBusy = false;
      _safeNotify();
    }
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}

/// Exposes a shared [AdminActionGuard] (for example owned by `FeaturesDocShell`)
/// to descendant editor widgets without altering builder signatures.
class AdminActionGuardScope extends InheritedNotifier<AdminActionGuard> {
  const AdminActionGuardScope({
    super.key,
    required AdminActionGuard guard,
    required super.child,
  }) : super(notifier: guard);

  static AdminActionGuard? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<AdminActionGuardScope>()?.notifier;
}
