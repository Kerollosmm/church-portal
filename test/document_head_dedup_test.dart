import 'package:church_portal/core/document_lang.dart';
import 'package:flutter_test/flutter_test.dart';

const _kBaseUrl = 'https://maximos-domadios-church.web.app/readings/2026-11-08';

DocumentHeadSpec _newBaseSpec(String url) =>
    DocumentHeadSpec(canonicalUrl: url, noIndex: false, ogUrl: url);

Map<String, DocumentHeadSpec> _singleFieldVariants() => const {
  'canonicalUrl': DocumentHeadSpec(canonicalUrl: null, noIndex: false, ogUrl: _kBaseUrl),
  'noIndex': DocumentHeadSpec(canonicalUrl: _kBaseUrl, noIndex: true, ogUrl: _kBaseUrl),
  'title': DocumentHeadSpec(
    canonicalUrl: _kBaseUrl,
    noIndex: false,
    ogUrl: _kBaseUrl,
    title: 'عنوان مختلف',
  ),
  'description': DocumentHeadSpec(
    canonicalUrl: _kBaseUrl,
    noIndex: false,
    ogUrl: _kBaseUrl,
    description: 'وصف مختلف',
  ),
  'ogUrl': DocumentHeadSpec(
    canonicalUrl: _kBaseUrl,
    noIndex: false,
    ogUrl: 'https://maximos-domadios-church.web.app/about',
  ),
  'ogImage': DocumentHeadSpec(
    canonicalUrl: _kBaseUrl,
    noIndex: false,
    ogUrl: _kBaseUrl,
    ogImage: 'https://maximos-domadios-church.web.app/art/other.webp',
  ),
  'ogImageWidth': DocumentHeadSpec(
    canonicalUrl: _kBaseUrl,
    noIndex: false,
    ogUrl: _kBaseUrl,
    ogImageWidth: null,
  ),
  'ogImageHeight': DocumentHeadSpec(
    canonicalUrl: _kBaseUrl,
    noIndex: false,
    ogUrl: _kBaseUrl,
    ogImageHeight: 800,
  ),
  'ogImageAlt': DocumentHeadSpec(
    canonicalUrl: _kBaseUrl,
    noIndex: false,
    ogUrl: _kBaseUrl,
    ogImageAlt: 'بديل مختلف',
  ),
};

void _registerEqualityTests() {
  test('equal DocumentHeadSpec instances compare equal with identical hashCode', () {
    final a = _newBaseSpec(_kBaseUrl);
    final b = _newBaseSpec(_kBaseUrl);
    expect((identical(a, b), a == b, a.hashCode == b.hashCode), (false, true, true));
  });

  test('DocumentHeadSpec differs when any of the 9 fields changes', () {
    final base = _newBaseSpec(_kBaseUrl);
    for (final entry in _singleFieldVariants().entries) {
      expect(base == entry.value, isFalse, reason: '${entry.key} change must break equality');
    }
  });
}

void _registerDedupTests() {
  test('repeated identical setDocumentRouteMeta calls skip redundant apply calls', () {
    final applied = <DocumentHeadSpec>[];
    debugOnApplyDocumentHead = applied.add;
    addTearDown(() {
      debugOnApplyDocumentHead = null;
      resetDocumentHeadState();
    });

    for (var i = 0; i < 4; i++) {
      setDocumentRouteMeta(
        path: '/readings/2026-11-08',
        indexable: true,
        title: 'قراءات اليوم',
        description: 'القراءات الكنسية اليومية',
      );
    }
    reapplyActiveDocumentHead();
    expect(applied.length, 1);

    setDocumentRouteMeta(
      path: '/readings/2026-11-09',
      indexable: true,
      title: 'قراءات اليوم',
      description: 'القراءات الكنسية اليومية',
    );
    expect(applied.length, 2);

    setDocumentRouteMeta(
      path: '/readings/2026-11-09',
      indexable: true,
      title: 'قراءات اليوم',
      description: 'القراءات الكنسية اليومية',
    );
    expect(applied.length, 2);
  });

  test('resetDocumentHeadCacheForTest forces next identical spec to apply', () {
    final applied = <DocumentHeadSpec>[];
    debugOnApplyDocumentHead = applied.add;
    addTearDown(() {
      debugOnApplyDocumentHead = null;
      resetDocumentHeadState();
    });

    setDocumentRouteMeta(path: '/about', indexable: true);
    setDocumentRouteMeta(path: '/about', indexable: true);
    expect(applied.length, 1);

    resetDocumentHeadCacheForTest();
    setDocumentRouteMeta(path: '/about', indexable: true);
    expect(applied.length, 2);
  });
}

void main() {
  setUp(resetDocumentHeadState);
  group('DocumentHeadSpec value equality', _registerEqualityTests);
  group('DocumentHeadSpec apply deduplication', _registerDedupTests);
}
