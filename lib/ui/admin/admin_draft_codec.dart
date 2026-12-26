import 'dart:typed_data';

const String _dateTagKey = '__draftType';
const String _dateTagVal = 'datetime';
const String _dateIsoKey = 'iso';

bool _isJsonScalar(Object? value) {
  if (value == null || value is bool) return true;
  return value is num || value is String;
}

bool _isPendingUploadMap(Object? value) => value is Map && value['pending'] == true;

Map<String, dynamic>? _encodeDraftMap(Map<Object?, Object?> value) {
  if (value['pending'] == true) return null;
  final out = <String, dynamic>{};
  for (final entry in value.entries) {
    final key = '${entry.key}';
    if (key.startsWith('_pending') || _isPendingUploadMap(entry.value)) continue;
    out[key] = encodeDraftValue(entry.value);
  }
  return out;
}

Object? _encodeDraftNonScalar(Object value) {
  if (value is Uint8List) return null;
  if (value is DateTime) {
    return <String, String>{_dateTagKey: _dateTagVal, _dateIsoKey: value.toUtc().toIso8601String()};
  }
  if (value is List) return [for (final item in value) encodeDraftValue(item)];
  if (value is Map) return _encodeDraftMap(value);
  return null;
}

/// Encodes form values for draft storage, round-tripping [DateTime] as ISO UTC
/// and stripping pending upload maps, `_pending*` keys, and raw byte buffers.
Object? encodeDraftValue(Object? value) {
  if (_isJsonScalar(value)) return value;
  return _encodeDraftNonScalar(value!);
}

DateTime? _tryDecodeDraftDate(Map<Object?, Object?> value) {
  if (value[_dateTagKey] != _dateTagVal) return null;
  final iso = value[_dateIsoKey];
  return iso is String ? DateTime.tryParse(iso) : null;
}

Object? _decodeDraftMap(Map<Object?, Object?> value) {
  final date = _tryDecodeDraftDate(value);
  if (date != null) return date;
  return <String, dynamic>{
    for (final entry in value.entries) '${entry.key}': decodeDraftValue(entry.value),
  };
}

/// Restores draft values encoded by [encodeDraftValue].
Object? decodeDraftValue(Object? value) {
  if (value is List) return [for (final item in value) decodeDraftValue(item)];
  if (value is Map) return _decodeDraftMap(value);
  return value;
}
