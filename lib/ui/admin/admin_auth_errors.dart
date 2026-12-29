import 'dart:async';

import 'package:firebase_auth/firebase_auth.dart';

/// Actionable error categories for `/admin` sign-in and password reset.
///
/// Spark-plan scoped: [mfaRequired] guides the servant to contact the parish
/// tech owner instead of starting in-app MFA enrollment.
enum AdminAuthErrorKind {
  invalidCredentials,
  invalidEmail,
  tooManyRequests,
  network,
  mfaRequired,
  unknown,
}

const Map<AdminAuthErrorKind, String> _errorStringKeys = {
  AdminAuthErrorKind.invalidCredentials: 'signInFailed',
  AdminAuthErrorKind.invalidEmail: 'adminAuthErrInvalidEmail',
  AdminAuthErrorKind.tooManyRequests: 'adminAuthErrTooManyRequests',
  AdminAuthErrorKind.network: 'adminAuthErrNetwork',
  AdminAuthErrorKind.mfaRequired: 'adminAuthErrMfaRequired',
  AdminAuthErrorKind.unknown: 'adminAuthErrUnknown',
};

final RegExp _adminEmailPattern = RegExp(r'^[^@\s]+@[^@\s]+\.[^@\s]+$');

/// Returns the `adminStrings` key corresponding to [kind].
///
/// [AdminAuthErrorKind.invalidCredentials] deliberately reuses `signInFailed`
/// so disabled accounts cannot be distinguished from wrong credentials.
String adminAuthErrorStringKey(AdminAuthErrorKind kind) => _errorStringKeys[kind]!;

/// Validates an admin email address after trimming surrounding whitespace.
bool isValidAdminEmail(String raw) => _adminEmailPattern.hasMatch(raw.trim());

AdminAuthErrorKind _classifySignInCode(String code) => switch (code.trim()) {
      'multi-factor-auth-required' => AdminAuthErrorKind.mfaRequired,
      'invalid-credential' ||
      'wrong-password' ||
      'user-not-found' ||
      'INVALID_LOGIN_CREDENTIALS' ||
      'user-disabled' =>
        AdminAuthErrorKind.invalidCredentials,
      'invalid-email' => AdminAuthErrorKind.invalidEmail,
      'too-many-requests' => AdminAuthErrorKind.tooManyRequests,
      'network-request-failed' => AdminAuthErrorKind.network,
      _ => AdminAuthErrorKind.unknown,
    };

/// Classifies a sign-in error into an actionable [AdminAuthErrorKind].
///
/// Checks [FirebaseAuthMultiFactorException] before [FirebaseAuthException]
/// (since it is a subclass) and also matches `multi-factor-auth-required` by
/// code for unit tests. Collapses `user-disabled` into
/// [AdminAuthErrorKind.invalidCredentials] to prevent account enumeration.
AdminAuthErrorKind classifySignInError(Object error) {
  if (error is FirebaseAuthMultiFactorException) return AdminAuthErrorKind.mfaRequired;
  if (error is TimeoutException) return AdminAuthErrorKind.network;
  if (error is! FirebaseAuthException) return AdminAuthErrorKind.unknown;
  return _classifySignInCode(error.code);
}

/// Classifies a password-reset error.
///
/// Returns `null` for `user-not-found` so callers show the same silent-success
/// confirmation and never leak whether an account exists.
AdminAuthErrorKind? classifyResetPasswordError(Object error) {
  if (error is TimeoutException) return AdminAuthErrorKind.network;
  if (error is! FirebaseAuthException) return AdminAuthErrorKind.unknown;
  return switch (error.code.trim()) {
    'user-not-found' => null,
    'invalid-email' => AdminAuthErrorKind.invalidEmail,
    'too-many-requests' => AdminAuthErrorKind.tooManyRequests,
    'network-request-failed' => AdminAuthErrorKind.network,
    _ => AdminAuthErrorKind.unknown,
  };
}
