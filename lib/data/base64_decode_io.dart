import 'dart:convert';
import 'dart:isolate';
import 'dart:typed_data';

/// Decodes [input] off the UI isolate on native platforms so large inline
/// Firestore media payloads do not stall UI frames.
Future<Uint8List?> decodeBase64OffThread(String input) => Isolate.run(() {
      try {
        return base64Decode(input);
      } on FormatException {
        return null;
      }
    });
