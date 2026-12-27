import 'dart:convert';

import '../firebase_options.dart';
import 'bootstrap_cache.dart';
import 'bootstrap_rest_fetch_stub.dart'
    if (dart.library.js_interop) 'bootstrap_rest_fetch_web.dart' as impl;

/// Upper bound on a single cold-boot Firestore REST GET attempt.
const Duration bootstrapRestTimeout = Duration(seconds: 5);

/// Idempotent cancellation handle bridging [FirestoreRepository] to the web
/// `AbortController` of an in-flight bootstrap REST GET request.
class BootstrapRestAbort {
  bool _aborted = false;
  void Function()? _onAbort;

  bool get isAborted => _aborted;

  void attach(void Function() onAbort) {
    if (_aborted) {
      _invoke(onAbort);
      return;
    }
    _onAbort = onAbort;
  }

  void abort() {
    if (_aborted) return;
    _aborted = true;
    final cb = _onAbort;
    _onAbort = null;
    if (cb != null) _invoke(cb);
  }

  static void _invoke(void Function() cb) {
    try {
      cb();
    } catch (_) {}
  }
}

/// Injectable fetcher signature for cold-boot REST races in [FirestoreRepository].
typedef BootstrapRestFetcher = Future<Map<String, dynamic>?> Function(
  BootstrapDoc doc, {
  BootstrapRestAbort? abort,
});

/// Builds the Firestore REST v1 document URL strictly for public
/// `settings/church` and `settings/features`.
String bootstrapRestUrl(BootstrapDoc doc, {String? projectId}) {
  final pid = projectId ?? DefaultFirebaseOptions.web.projectId;
  final docId = switch (doc) {
    BootstrapDoc.church => 'church',
    BootstrapDoc.features => 'features',
  };
  return 'https://firestore.googleapis.com/v1/projects/$pid/databases/(default)/documents/settings/$docId';
}

/// Fetches and decodes a public bootstrap document over 1-RTT Firestore REST
/// on web, returning `null` on non-web platforms, abort, timeout, non-200
/// status, network error, or malformed JSON.
Future<Map<String, dynamic>?> fetchBootstrapDocRest(
  BootstrapDoc doc, {
  BootstrapRestAbort? abort,
  Duration timeout = bootstrapRestTimeout,
}) async {
  if (abort?.isAborted == true) return null;
  try {
    final text = await impl.fetchBootstrapRestText(
      bootstrapRestUrl(doc),
      timeout: timeout,
      attachAbort: abort?.attach,
    );
    if (text == null || abort?.isAborted == true) return null;
    return decodeFirestoreRestDocument(text);
  } catch (_) {
    return null;
  }
}

/// Decodes a Firestore REST v1 document JSON body into the exact JSON-safe
/// `Map<String, dynamic>` representation produced by
/// `toBootstrapJsonSafe(normalizeDoc(...))`. Returns `null` on malformed or
/// error payloads.
Map<String, dynamic>? decodeFirestoreRestDocument(String body) {
  final Object? decoded;
  try {
    decoded = jsonDecode(body);
  } catch (_) {
    return null;
  }
  if (decoded is! Map || decoded.containsKey('error')) return null;
  final fields = decoded['fields'];
  if (fields == null) {
    return decoded['name'] is String ? <String, dynamic>{} : null;
  }
  if (fields is! Map) return null;
  return decodeFirestoreRestFields(fields);
}

/// Decodes a Firestore REST v1 `fields` map into a JSON-safe Dart map.
Map<String, dynamic> decodeFirestoreRestFields(Map<dynamic, dynamic> fields) => {
      for (final entry in fields.entries) entry.key.toString(): decodeFirestoreRestValue(entry.value),
    };

/// Decodes a single Firestore REST v1 typed value wrapper into the exact
/// JSON-safe format produced by `toBootstrapJsonSafe(normalizeDoc(...))`.
///
/// `referenceValue`, `geoPointValue`, `bytesValue`, and `nullValue` map to
/// `null`, matching `toBootstrapJsonSafe` which strips non-JSON Firestore
/// types (`DocumentReference`, `GeoPoint`, `Blob`) to `null`.
Object? decodeFirestoreRestValue(Object? raw) {
  if (raw is! Map) return null;
  if (raw.containsKey('stringValue')) {
    final v = raw['stringValue'];
    return v is String ? v : null;
  }
  if (raw.containsKey('booleanValue')) {
    final v = raw['booleanValue'];
    return v is bool ? v : null;
  }
  if (raw.containsKey('integerValue')) {
    final v = raw['integerValue'];
    if (v is int) return v;
    return v is String ? int.tryParse(v) : null;
  }
  if (raw.containsKey('doubleValue')) {
    final v = raw['doubleValue'];
    if (v is num) return v.isFinite ? v.toDouble() : null;
    if (v is String) {
      final parsed = double.tryParse(v);
      return parsed != null && parsed.isFinite ? parsed : null;
    }
    return null;
  }
  if (raw.containsKey('timestampValue')) {
    final v = raw['timestampValue'];
    return v is String ? DateTime.tryParse(v)?.toUtc().toIso8601String() : null;
  }
  if (raw.containsKey('nullValue') ||
      raw.containsKey('referenceValue') ||
      raw.containsKey('geoPointValue')) {
    return null;
  }
  if (raw.containsKey('arrayValue')) {
    final arr = raw['arrayValue'];
    if (arr is! Map) return <dynamic>[];
    final values = arr['values'];
    if (values is! List) return <dynamic>[];
    return [for (final item in values) decodeFirestoreRestValue(item)];
  }
  if (raw.containsKey('mapValue')) {
    final map = raw['mapValue'];
    if (map is! Map) return <String, dynamic>{};
    final nested = map['fields'];
    if (nested is! Map) return <String, dynamic>{};
    return decodeFirestoreRestFields(nested);
  }
  return null;
}
