import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

final _htmlCommentRe = RegExp(r'<!--[\s\S]*?-->');
final _dartTokenRe = RegExp(
  r'r"""[\s\S]*?"""|'
  r"r'''[\s\S]*?'''|"
  r'r"[^"]*"|'
  r"r'[^']*'|"
  r'"""(?:\\.|[\s\S])*?"""|'
  r"'''(?:\\.|[\s\S])*?'''|"
  r'"(?:\\.|[^"\\])*"|'
  r"'(?:\\.|[^'\\])*'|"
  r'//[^\r\n]*|'
  r'/\*[\s\S]*?\*/',
);

String _stripHtmlComments(String source) => source.replaceAll(_htmlCommentRe, ' ');

String _stripDartComments(String source) => source.replaceAllMapped(_dartTokenRe, (match) {
      final token = match.group(0)!;
      return token.startsWith('//') || token.startsWith('/*') ? ' ' : token;
    });

bool _hasAssetReference(String corpus, String assetPath) {
  final escaped = RegExp.escape(assetPath);
  return RegExp('(?:^|[\\s"\'(=/])$escaped(?:[\\s"\')>,?#;]|\$)').hasMatch(corpus);
}

List<String> _findUnreferencedArtAssets(
  List<String> artFiles, {
  required String htmlSource,
  required Iterable<String> dartSources,
}) {
  final haystack = StringBuffer()..writeln(_stripHtmlComments(htmlSource));
  for (final dart in dartSources) {
    haystack.writeln(_stripDartComments(dart));
  }
  final corpus = haystack.toString();
  return artFiles.where((path) => !_hasAssetReference(corpus, path)).toList();
}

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

    final dartSources = Directory('lib')
        .listSync(recursive: true)
        .whereType<File>()
        .where((f) => f.path.endsWith('.dart'))
        .map((f) => f.readAsStringSync());

    final unreferenced = _findUnreferencedArtAssets(
      artFiles,
      htmlSource: File('web/index.html').readAsStringSync(),
      dartSources: dartSources,
    );
    expect(
      unreferenced,
      isEmpty,
      reason: 'Unreferenced files in assets/art/ ship inside the bundle: $unreferenced',
    );
  });

  test('asset reference guard ignores comments, longer filenames, and missing paths', () {
    const assets = [
      'assets/art/dart_used.webp',
      'assets/art/html_used.webp',
      'assets/art/dart_line_comment.webp',
      'assets/art/dart_block_comment.webp',
      'assets/art/html_comment.webp',
      'assets/art/prefix_match.webp',
      'assets/art/suffix_digit.webp',
      'assets/art/subpath.webp',
      'assets/art/missing.webp',
    ];
    const html = '''
      <!-- assets/art/html_comment.webp -->
      <img src="assets/assets/art/html_used.webp" alt="">
    ''';
    const dart = '''
      // Removed assets/art/dart_line_comment.webp
      /* Old assets/art/dart_block_comment.webp */
      const origin = 'https://example.com'; const real = 'assets/art/dart_used.webp';
      const backup = 'assets/art/prefix_match.webp.bak';
      const numbered = 'assets/art/suffix_digit.webp2';
      const nested = 'assets/art/subpath.webp/extra';
    ''';

    expect(
      _findUnreferencedArtAssets(assets, htmlSource: html, dartSources: const [dart]),
      [
        'assets/art/dart_line_comment.webp',
        'assets/art/dart_block_comment.webp',
        'assets/art/html_comment.webp',
        'assets/art/prefix_match.webp',
        'assets/art/suffix_digit.webp',
        'assets/art/subpath.webp',
        'assets/art/missing.webp',
      ],
    );
  });
}
