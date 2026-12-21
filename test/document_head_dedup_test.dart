import 'package:church_portal/core/document_lang.dart';
import 'package:flutter_test/flutter_test.dart';

DocumentHeadSpec _baseSpec({
  String? canonicalUrl = 'https://maximos-domadios-church.web.app/readings/2026-11-08',
  bool noIndex = false,
  String title = 'القطمارس — كنيسة القديسين',
  String description = 'القراءات الكنسية اليومية',
  String ogUrl = 'https://maximos-domadios-church.web.app/readings/2026-11-08',
  String ogImage = kDefaultOgImageUrl,
  int? ogImageWidth = kDefaultOgImageWidth,
  int? ogImageHeight = kDefaultOgImageHeight,
  String ogImageAlt = kDefaultOgImageAlt,
}) =>
    DocumentHeadSpec(
      canonicalUrl: canonicalUrl,
      noIndex: noIndex,
      title: title,
      description: description,
      ogUrl: ogUrl,
      ogImage: ogImage,
      ogImageWidth: ogImageWidth,
      ogImageHeight: ogImageHeight,
      ogImageAlt: ogImageAlt,
    );

void _registerEqualityTests() {
  test('equal DocumentHeadSpec instances compare equal with identical hashCode', () {
    final a = _baseSpec();
    final b = _baseSpec();
    expect((a == b, a.hashCode == b.hashCode), (true, true));
  });

  test('DocumentHeadSpec differs when any of the 9 fields changes', () {
    final base = _baseSpec();
    final variants = <String, DocumentHeadSpec>{
      'canonicalUrl': _baseSpec(canonicalUrl: null),
      'noIndex': _baseSpec(noIndex: true),
      'title': _baseSpec(title: 'عنوان مختلف'),
      'description': _baseSpec(description: 'وصف مختلف'),
      'ogUrl': _baseSpec(ogUrl: 'https://maximos-domadios-church.web.app/about'),
      'ogImage': _baseSpec(ogImage: 'https://maximos-domadios-church.web.app/art/other.webp'),
      'ogImageWidth': _baseSpec(ogImageWidth: null),
      'ogImageHeight': _baseSpec(ogImageHeight: 800),
      'ogImageAlt': _baseSpec(ogImageAlt: 'بديل مختلف'),
    };
    for (final entry in variants.entries) {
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
