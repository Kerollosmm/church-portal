import 'dart:convert';
import 'dart:typed_data';

/// Yields to the browser event loop before decoding large Base64 payloads so
/// pending input and paint frames are not starved during media loads.
Future<Uint8List?> decodeBase64OffThread(String input) async {
  await Future<void>.delayed(Duration.zero);
  try {
    return base64Decode(input);
  } on FormatException {
    return null;
  }
}
