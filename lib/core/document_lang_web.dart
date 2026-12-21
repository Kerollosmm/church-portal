import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:web/web.dart' as web;

import 'document_lang.dart' show DocumentHeadSpec, documentHeadCacheGeneration;

DocumentHeadSpec? _lastAppliedHeadSpec;
int _lastAppliedGeneration = -1;

/// Clears the web `<head>` deduplication cache between tests.
@visibleForTesting
void resetDocumentHeadCacheForTest() {
  _lastAppliedHeadSpec = null;
  _lastAppliedGeneration = -1;
}

void setDocumentLanguage(String languageCode) {
  final root = web.document.documentElement;
  if (root != null && root.getAttribute('lang') != languageCode) root.setAttribute('lang', languageCode);
}

void _upsertMeta(web.HTMLHeadElement head, String attrName, String attrValue, String content) {
  final existing = head.querySelector('meta[$attrName="$attrValue"]');
  if (existing != null) {
    if (existing.getAttribute('content') != content) existing.setAttribute('content', content);
    return;
  }
  head.appendChild(web.document.createElement('meta')
    ..setAttribute(attrName, attrValue)
    ..setAttribute('content', content));
}

void _syncOptionalMeta(web.HTMLHeadElement head, String attrName, String attrValue, String? content) {
  if (content != null && content.isNotEmpty) {
    _upsertMeta(head, attrName, attrValue, content);
  } else {
    head.querySelector('meta[$attrName="$attrValue"]')?.remove();
  }
}

/// Creates, updates or removes `<title>`, `<link rel="canonical">`,
/// `<meta name="robots" content="noindex">`, description, `og:*`, and
/// `twitter:*` tags in `<head>` to match [spec].
void applyDocumentHead(DocumentHeadSpec spec) {
  final gen = documentHeadCacheGeneration;
  if (_lastAppliedGeneration == gen && spec == _lastAppliedHeadSpec) return;
  final title = spec.title;
  if (title.isNotEmpty && web.document.title != title) {
    web.document.title = title;
  }
  final head = web.document.head;
  if (head == null) return;
  _lastAppliedHeadSpec = spec;
  _lastAppliedGeneration = gen;
  final canonical = head.querySelector('link[rel="canonical"]');
  final url = spec.canonicalUrl;
  if (url != null) {
    final link = canonical ?? (web.document.createElement('link')..setAttribute('rel', 'canonical'));
    if (link.getAttribute('href') != url) link.setAttribute('href', url);
    if (canonical == null) head.appendChild(link);
  } else {
    canonical?.remove();
  }
  _syncOptionalMeta(head, 'name', 'robots', spec.noIndex ? 'noindex' : null);
  _upsertMeta(head, 'name', 'description', spec.description);
  _upsertMeta(head, 'property', 'og:title', spec.title);
  _upsertMeta(head, 'property', 'og:description', spec.description);
  _upsertMeta(head, 'property', 'og:url', spec.ogUrl);
  _upsertMeta(head, 'property', 'og:image', spec.ogImage);
  _syncOptionalMeta(head, 'property', 'og:image:width', spec.ogImageWidth?.toString());
  _syncOptionalMeta(head, 'property', 'og:image:height', spec.ogImageHeight?.toString());
  _syncOptionalMeta(head, 'property', 'og:image:alt', spec.ogImageAlt);
  _upsertMeta(head, 'name', 'twitter:title', spec.title);
  _upsertMeta(head, 'name', 'twitter:image', spec.ogImage);
}
