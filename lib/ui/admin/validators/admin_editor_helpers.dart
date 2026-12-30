// Editor state comparison, save payload splitting, search normalization, and error formatting.
import 'dart:async' show TimeoutException;

import 'package:firebase_core/firebase_core.dart';

import '../../../data/admin_repository.dart';
import '../../../domain/error_privacy.dart' show scrubText;
import '../../../domain/site_search.dart' show normalizeSearchText;
import '../admin_strings.dart' show adminStrings;

/// Deep-copies nested [Map] and [List] values without mutating source collections.
Object? deepCopyValue(Object? v) {
  if (v is Map) return _copyMap(v);
  if (v is List) return _copyList(v);
  return v;
}

Map<String, dynamic> _copyMap(Map<Object?, Object?> v) => <String, dynamic>{
      for (final e in v.entries) '${e.key}': deepCopyValue(e.value),
    };

List<dynamic> _copyList(List<Object?> v) => <dynamic>[
      for (final e in v) deepCopyValue(e),
    ];

bool _sameList(List<Object?> a, List<Object?> b) {
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (!sameValue(a[i], b[i])) return false;
  }
  return true;
}

bool _sameMap(Map<Object?, Object?> a, Map<Object?, Object?> b) {
  if (a.length != b.length) return false;
  for (final k in a.keys) {
    if (!b.containsKey(k)) return false;
    if (!sameValue(a[k], b[k])) return false;
  }
  return true;
}

/// Deep equality for collected form values (lists, maps, DateTime, scalars).
bool sameValue(Object? a, Object? b) {
  if (a is DateTime && b is DateTime) return a.isAtSameMomentAs(b);
  if (a is List && b is List) return _sameList(a, b);
  if (a is Map && b is Map) return _sameMap(a, b);
  return a == b;
}

/// Metadata stamped on every save; not content.
const _metadataKeys = {'updatedAt', 'updatedBy'};

/// True when the stored version [next] differs from the version the editor
/// was built from ([shown]) only in metadata, or in fields whose new value
/// the editor already holds ([editorValues]) — typically the snapshot of the
/// editor's own save. The form then stays mounted (no scroll reset, BUG-12)
/// instead of being rebuilt from [next].
bool isEchoOfEditor(Map<String, dynamic>? shown, Map<String, dynamic>? next, Map<String, dynamic> editorValues) {
  if (shown == null || next == null) return false;
  for (final k in {...shown.keys, ...next.keys}) {
    if (_metadataKeys.contains(k) || sameValue(shown[k], next[k])) continue;
    if (!editorValues.containsKey(k) || !sameValue(editorValues[k], next[k])) return false;
  }
  return true;
}

/// Only the keys whose value differs from [initial]: an edit never writes
/// back stale values of fields another admin changed meanwhile.
Map<String, dynamic> changedFields(Map<String, dynamic> initial, Map<String, dynamic> current) => {
      for (final e in current.entries)
        if (!initial.containsKey(e.key) || !sameValue(initial[e.key], e.value)) e.key: e.value,
    };

/// Normalized, lower-cased text used by the admin list search.
String searchableText(Map<String, dynamic> data) =>
    normalizeSearchText(data.values.whereType<String>().join(' '));

/// Keys saved in a write of their own: Firestore evaluates at most 1,000
/// rule expressions per request, and a full gallery (8 photos) plus a full
/// `extraFields` list (15 rows) in one write exceeds it (firestore.rules,
/// validGallery / validExtraFields; ADR-020). `dayEvents` (settings/features,
/// «اليوم والبث المباشر»): 20 events with end dates plus any other changed
/// Today key (strip, live switch…) in one write exceeds it too (ADR-044).
const separatelySavedKeys = ['gallery', 'extraFields', 'blocks', 'dayEvents', 'phones', 'altars'];

/// Splits a save [payload] into writes made one after the other: everything
/// else first (it creates a new document), then each non-empty list in
/// [separatelySavedKeys] order (`gallery`, `extraFields`, `blocks`,
/// `dayEvents`, `phones`, `altars`).
/// Empty or cleared lists cost almost nothing and stay in the first write.
/// Empty writes are dropped.
List<Map<String, dynamic>> splitSavePayload(Map<String, dynamic> payload) {
  bool own(String k) => separatelySavedKeys.contains(k) && payload[k] is List && (payload[k] as List).isNotEmpty;
  final base = {
    for (final e in payload.entries)
      if (!own(e.key)) e.key: e.value,
  };
  return [
    if (base.isNotEmpty) base,
    for (final k in separatelySavedKeys)
      if (own(k)) {k: payload[k]},
  ];
}

const _firebaseCodeStringKeys = <String, String>{
  'permission-denied': 'adminErrPermissionDenied',
  'unavailable': 'adminErrUnavailable',
  'unauthenticated': 'adminErrUnauthenticated',
};

String _formatFirebaseException(FirebaseException error, {required bool isAr}) {
  final code = error.code.trim();
  final guidanceKey = _firebaseCodeStringKeys[code];
  if (guidanceKey != null) {
    final pair = adminStrings[guidanceKey]!;
    return '[$code] ${isAr ? pair[0] : pair[1]}';
  }
  final message = scrubText((error.message ?? '').trim());
  if (code.isNotEmpty && message.isNotEmpty) return '[$code] $message';
  if (code.isNotEmpty) return '[$code]';
  if (message.isNotEmpty) return message;
  final plugin = error.plugin.trim();
  return plugin.isNotEmpty ? '[$plugin]' : '[firebase_error]';
}

const _domainErrorKeys = <Type, String>{
  StaleDocumentException: 'staleDocError',
  LastOwnerException: 'adminLastOwnerError',
  AdminUidExistsException: 'adminUidExistsError',
};

String _pickAdminError(String key, bool isAr) {
  final pair = adminStrings[key]!;
  return isAr ? pair[0] : pair[1];
}

/// Formats an error for administrative error displays, surfacing structured
/// Firebase error codes (e.g. `[permission-denied]`) with plain Arabic-first
/// guidance instead of raw/opaque strings.
String formatAdminError(Object error, {bool isAr = true}) {
  final pairKey = _domainErrorKeys[error.runtimeType];
  if (pairKey != null) return _pickAdminError(pairKey, isAr);
  if (error is PartialBatchException) {
    return _pickAdminError('partialBatchError', isAr)
        .replaceAll('{done}', '${error.committed}')
        .replaceAll('{total}', '${error.total}')
        .replaceAll('{e}', formatAdminError(error.cause, isAr: isAr));
  }
  if (error is TimeoutException) return '[timeout] ${_pickAdminError('adminTimeoutError', isAr)}';
  if (error is FirebaseException) return _formatFirebaseException(error, isAr: isAr);
  return scrubText('$error');
}
