import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('every asset file under assets/art/ is referenced in lib/ or web/index.html', () {
    final artDir = Directory('assets/art');
    expect(artDir.existsSync(), isTrue);

    final artFiles = artDir
        .listSync(recursive: true)
        .whereType<File>()
        .map((f) => f.path.replaceAll('\\', '/'))
        .toList()
      ..sort();
    expect(artFiles, isNotEmpty);

    final haystack = StringBuffer()
      ..writeln(File('web/index.html').readAsStringSync());
    for (final entity in Directory('lib').listSync(recursive: true)) {
      if (entity is File && entity.path.endsWith('.dart')) {
        haystack.writeln(entity.readAsStringSync());
      }
    }
    final corpus = haystack.toString();

    final unreferenced = artFiles.where((path) => !corpus.contains(path)).toList();
    expect(
      unreferenced,
      isEmpty,
      reason: 'Unreferenced files in assets/art/ ship inside the bundle: $unreferenced',
    );
  });
}
