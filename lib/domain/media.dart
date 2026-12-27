// Optional images on content items (priests, saints, milestones, activities,
// alerts, seasons). Pure Dart: no Flutter / Firebase imports.
//
// A content document MAY carry an `image` map; absent / null = no image and
// the UI keeps its icon / initials placeholder:
//   {source: 'url'|'inline'|'storage', url?, mediaId?, alt?, w?, h?}
// * url     — an external https:// image the admin pasted.
// * inline  — bytes stored in Firestore `media/{mediaId}` (Spark plan: no
//             Cloud Storage). Lists never download the bytes; the card
//             fetches `media/{mediaId}` lazily.
// * storage — Cloud Storage for Firebase (needs the Blaze plan). `url` holds
//             the download URL and `mediaId` the object name, so the public
//             UI renders it exactly like a `url` image.

import 'dart:typed_data';

/// Limits shared by the client (resize/compress) and firestore.rules.
class MediaLimits {
  MediaLimits._();

  /// Long edge after resizing (px).
  static const maxEdge = 800;

  /// Second attempt when the first pass is still above [targetBytes].
  static const fallbackEdge = 640;

  /// Size we aim for after compression (~250 KB).
  static const targetBytes = 250000;

  /// Hard reject above this many bytes after compression (700 KB; also the
  /// `bytes` cap in firestore.rules).
  static const maxBytes = 700000;

  /// Base64 length cap enforced by firestore.rules (`dataBase64`). 700,000
  /// bytes encode to 933,336 chars, so the client limit always fits under it
  /// (and a media doc stays well below Firestore's 1 MiB document limit).
  static const maxBase64Chars = 950000;

  /// Encoder qualities tried in order until the result fits [targetBytes].
  static const qualities = [0.8, 0.7, 0.6, 0.5];

  static const contentTypes = ['image/jpeg', 'image/webp', 'image/png'];

  /// Max length of a pasted URL (matches the other URL fields and the rules).
  static const maxUrlLength = 500;
  static const maxAltLength = 300;

  /// Photos in an item's detail-page `gallery` (also the rules' list cap).
  static const maxGalleryItems = 8;

  /// Admin-defined `extraFields` rows on an item (also the rules' list cap).
  static const maxExtraFields = 15;

  /// Max document references tracked in `media/{id}.refs` (mirrors `firestore.rules`).
  static const maxRefs = 20;

  /// Minimum age before an unreferenced `media/{id}` doc may be deleted by
  /// the Owner Orphan Sweep, protecting in-progress unsaved editor drafts.
  static const orphanProtectionWindow = Duration(minutes: 15);
}

/// Content/page collections whose documents may carry `image` or `gallery`
/// inline media references (mirrors `imageCollections` in `admin_schema.dart`).
const mediaContentCollections = <String>[
  'alerts',
  'seasons',
  'meetings',
  'activities',
  'facilities',
  'priests',
  'milestones',
  'saints',
  'entries',
  'pages',
];

/// Owner-only content collections that may also carry inline `image` refs.
/// Scanned best-effort by `FirestoreMediaRepository` (skips on editor
/// `permission-denied`).
const ownerMediaContentCollections = <String>[
  'donations',
];

/// Full 11-collection union of public and owner-only media content collections.
/// Use ONLY in owner-scoped code (orphan sweep, media ref validation, duplicate
/// cover copying); keep [mediaContentCollections] at 10 so non-owner editors
/// never query `donations`.
const allMediaContentCollections = <String>[
  ...mediaContentCollections,
  ...ownerMediaContentCollections,
];

/// Canonical reference string stored in `media/{id}.refs` (`<collection>/<docId>`).
String canonicalMediaRef(String collection, String docId) => '$collection/$docId';

/// Lightweight metadata + optional decoded preview bytes for one `media/{id}`
/// document listed in the admin media picker or orphan sweep.
class MediaListItem {
  final String id;
  final int? w;
  final int? h;
  final int bytes;
  final DateTime? createdAt;
  final String createdBy;

  /// Explicit `refs` array from Firestore, or `null` for legacy `media/{id}`
  /// documents created before ref tracking.
  final List<String>? refs;
  final Uint8List? previewBytes;

  const MediaListItem({
    required this.id,
    this.w,
    this.h,
    this.bytes = 0,
    this.createdAt,
    this.createdBy = '',
    this.refs,
    this.previewBytes,
  });

  int get refCount => refs?.length ?? 0;
  bool get hasExplicitRefs => refs != null;

  MediaListItem withoutPreviewBytes() => previewBytes == null
      ? this
      : MediaListItem(
          id: id,
          w: w,
          h: h,
          bytes: bytes,
          createdAt: createdAt,
          createdBy: createdBy,
          refs: refs,
        );
}

typedef MediaPage = ({List<MediaListItem> items, String? nextCursor, bool hasMore});

class MediaSource {
  MediaSource._();
  static const url = 'url';
  static const inline = 'inline';
  static const storage = 'storage';
  static const all = [url, inline, storage];
}

final _mediaIdRe = RegExp(r'^[A-Za-z0-9_-]{1,128}$');

/// The `image` map of a content document.
class MediaImage {
  final String source;
  final String url;
  final String mediaId;
  final String alt;
  final int? w, h;

  const MediaImage({required this.source, this.url = '', this.mediaId = '', this.alt = '', this.w, this.h});

  const MediaImage.inline(this.mediaId, {this.alt = '', this.w, this.h})
      : source = MediaSource.inline,
        url = '';

  const MediaImage.url(this.url, {this.alt = '', this.w, this.h})
      : source = MediaSource.url,
        mediaId = '';

  /// Tolerant reader: anything unusable (wrong type, unknown source, missing
  /// url / mediaId) is "no image" (null), never an exception.
  static MediaImage? fromMap(Object? v) {
    if (v is! Map) return null;
    final source = v['source'];
    if (source is! String || !MediaSource.all.contains(source)) return null;
    String s(Object? x) => x is String ? x.trim() : '';
    int? n(Object? x) => x is int ? x : (x is num ? x.toInt() : null);
    final img = MediaImage(
      source: source,
      url: s(v['url']),
      mediaId: s(v['mediaId']),
      alt: s(v['alt']),
      w: n(v['w']),
      h: n(v['h']),
    );
    return img.isUsable ? img : null;
  }

  /// Can be rendered: a url image needs an https URL; an inline image a media id.
  bool get isUsable => switch (source) {
        MediaSource.url => isValidImageUrl(url),
        MediaSource.inline => _mediaIdRe.hasMatch(mediaId),
        MediaSource.storage => isValidImageUrl(url),
        _ => false,
      };

  /// Rendered from the network (url / storage) rather than from `media/`.
  bool get isRemote => source != MediaSource.inline;

  /// `media/{mediaId}` this image owns (inline only), for clean-up.
  String? get ownedMediaId => source == MediaSource.inline && mediaId.isNotEmpty ? mediaId : null;

  double? get aspectRatio => (w != null && h != null && w! > 0 && h! > 0) ? w! / h! : null;

  Map<String, dynamic> toMap() => {
        'source': source,
        if (url.isNotEmpty) 'url': url,
        if (mediaId.isNotEmpty) 'mediaId': mediaId,
        if (alt.isNotEmpty) 'alt': alt,
        if (w != null) 'w': w,
        if (h != null) 'h': h,
      };

  MediaImage copyWith({String? url, String? alt}) =>
      MediaImage(source: source, url: url ?? this.url, mediaId: mediaId, alt: alt ?? this.alt, w: w, h: h);

  @override
  bool operator ==(Object other) =>
      other is MediaImage &&
      other.source == source &&
      other.url == url &&
      other.mediaId == mediaId &&
      other.alt == alt &&
      other.w == w &&
      other.h == h;

  @override
  int get hashCode => Object.hash(source, url, mediaId, alt, w, h);
}

/// Default origin for resolving site-hosted `/media/...` paths on non-web
/// platforms when no build-time `SITE_ORIGIN` override is passed.
const kDefaultMediaSiteOrigin = 'https://maximos-domadios-church.pages.dev';

/// Known first-party portal hosts whose `/media/...` URLs are normalized to
/// relative `/media/...` paths in Firestore and resolved against the active host.
const kKnownSiteHosts = <String>{
  'maximos-domadios-church.web.app',
  'maximos-domadios-church.firebaseapp.com',
  'asafra-church-portal.web.app',
  'maximos-domadios-church.pages.dev',
};

/// Same pattern as `validImage` in firestore.rules.
final _httpsImageRe = RegExp(r'^https://[^/\s]+[.][^/\s]+([/?#]\S*)?$');

/// Safe site-relative `/media/...` path (mirrors `validImage` in firestore.rules).
/// Disallows `..`, `//`, spaces, control chars, and delimiter chars.
final _relativeMediaPathRe =
    RegExp(r'^/media/(?:[A-Za-z0-9_-]+/)*[A-Za-z0-9_-]+(?:\.[A-Za-z0-9_-]+)*(?:[?#][^\s\x1f]*)?$');

/// True when [v] is a safe site-relative `/media/...` path (≤ 500 chars).
bool isRelativeMediaPath(String v) {
  final s = v.trim();
  return s.isNotEmpty && s.length <= MediaLimits.maxUrlLength && _relativeMediaPathRe.hasMatch(s);
}

String? _extractSiteMediaPath(String raw, {String? currentOrigin}) {
  final s = raw.trim();
  if (s.isEmpty || s.startsWith('//')) return null;
  if (isRelativeMediaPath(s)) return s;
  if (s.startsWith('media/')) {
    final prefixed = '/$s';
    return isRelativeMediaPath(prefixed) ? prefixed : null;
  }
  final u = Uri.tryParse(s);
  if (u == null || (u.scheme != 'https' && u.scheme != 'http') || u.userInfo.isNotEmpty) return null;
  final host = u.host.toLowerCase();
  final currentHost = currentOrigin == null ? null : Uri.tryParse(currentOrigin)?.host.toLowerCase();
  final known = kKnownSiteHosts.contains(host) ||
      (currentHost != null && currentHost.isNotEmpty && host == currentHost);
  if (!known) return null;
  final suffix = '${u.path}${u.hasQuery ? '?${u.query}' : ''}${u.hasFragment ? '#${u.fragment}' : ''}';
  return isRelativeMediaPath(suffix) ? suffix : null;
}

String _stripTrailingSlash(String origin) =>
    origin.endsWith('/') ? origin.substring(0, origin.length - 1) : origin;

/// Resolves relative `/media/...` (or `media/...`) paths and known site-host
/// `/media/...` URLs against [currentOrigin] (on web) or [fallbackOrigin] (on
/// native). External URLs are returned untouched.
String resolveMediaUrlWithOrigin(
  String url, {
  required bool isWeb,
  required String fallbackOrigin,
  String? currentOrigin,
}) {
  final s = url.trim();
  if (s.isEmpty) return '';
  final mediaPath = _extractSiteMediaPath(s, currentOrigin: currentOrigin);
  if (mediaPath == null) return s;
  final base = isWeb && currentOrigin != null && currentOrigin.isNotEmpty
      ? _stripTrailingSlash(currentOrigin)
      : _stripTrailingSlash(fallbackOrigin);
  return '$base$mediaPath';
}

/// Strips the origin from known first-party site hosts (or [currentOrigin]) when
/// the path is a safe `/media/...` path, returning `/media/...` for Firestore
/// storage. Also normalizes `media/...` to `/media/...`. External URLs stay untouched.
String normalizeMediaUrlForStorageWithOrigin(String url, {String? currentOrigin}) {
  final s = url.trim();
  if (s.isEmpty) return '';
  return _extractSiteMediaPath(s, currentOrigin: currentOrigin) ?? s;
}

/// Physical pixel threshold at or below which standard `i.ytimg.com` YouTube
/// thumbnails are rewritten to 16:9 `mqdefault.jpg` (320x180).
const kYoutubeThumbnailDownscaleMaxPx = 480;

final _youtubeThumbPathRe = RegExp(
  r'^(/vi/[A-Za-z0-9_-]+/)(?:maxresdefault|sddefault|hqdefault)\.jpg$',
);

/// Rewrites standard `https://i.ytimg.com/vi/<video_id>/(maxresdefault|sddefault|hqdefault).jpg`
/// URLs to 16:9 `mqdefault.jpg` (320x180) when [targetPhysicalPx] is bounded and
/// `<= kYoutubeThumbnailDownscaleMaxPx`. Returns [url] unchanged otherwise.
String downscaleYoutubeThumbnailUrl(String url, {int? targetPhysicalPx}) {
  if (targetPhysicalPx == null ||
      targetPhysicalPx <= 0 ||
      targetPhysicalPx > kYoutubeThumbnailDownscaleMaxPx) {
    return url;
  }
  final uri = Uri.tryParse(url);
  if (uri == null ||
      uri.scheme != 'https' ||
      uri.host.toLowerCase() != 'i.ytimg.com' ||
      uri.userInfo.isNotEmpty ||
      uri.hasPort) {
    return url;
  }
  final match = _youtubeThumbPathRe.firstMatch(uri.path);
  if (match == null) return url;
  return uri.replace(path: '${match.group(1)}mqdefault.jpg').toString();
}

/// https URL with a host or safe relative `/media/...` path, no spaces, ≤ 500 chars
/// (mirrors firestore.rules).
bool isValidImageUrl(String v) {
  final s = v.trim();
  if (s.isEmpty || s.length > MediaLimits.maxUrlLength) return false;
  if (isRelativeMediaPath(s)) return true;
  if (!_httpsImageRe.hasMatch(s)) return false;
  final u = Uri.tryParse(s);
  return u != null && u.scheme == 'https' && u.host.contains('.');
}

/// Error key for l10n (`imageTooLarge`, `imageEmpty`) or null when the
/// compressed bytes may be stored.
String? validateMediaBytes(int bytes) {
  if (bytes <= 0) return 'imageEmpty';
  if (bytes > MediaLimits.maxBytes) return 'imageTooLarge';
  return null;
}

/// Base64 length of [bytes] raw bytes.
int base64Length(int bytes) => ((bytes + 2) ~/ 3) * 4;

/// Target size that fits [maxEdge] on the long edge, never upscaling.
({int w, int h}) fitWithin(int w, int h, [int maxEdge = MediaLimits.maxEdge]) {
  if (w <= 0 || h <= 0) return (w: 0, h: 0);
  final long = w > h ? w : h;
  if (long <= maxEdge) return (w: w, h: h);
  final scale = maxEdge / long;
  int r(double v) => v.round() < 1 ? 1 : v.round();
  return (w: r(w * scale), h: r(h * scale));
}

/// `media/{id}` docs owned by [v]: a single `image` map or a `gallery` list
/// of image maps (anything else owns none).
Set<String> _ownedMediaIds(Object? v) {
  if (v is List) {
    return {
      for (final e in v)
        if (MediaImage.fromMap(e)?.ownedMediaId case final String id) id,
    };
  }
  final id = MediaImage.fromMap(v)?.ownedMediaId;
  return id == null ? <String>{} : {id};
}

/// Media ids an edit leaves behind (old inline image replaced or removed),
/// so the caller can delete them best effort. [before] / [after] may each be
/// a single `image` map or a `gallery` list.
List<String> orphanedMediaIds(Object? before, Object? after) =>
    _ownedMediaIds(before).difference(_ownedMediaIds(after)).toList();

/// Every inline `media/{id}` a content document references through its cover
/// `image` and its `gallery`.
Set<String> extractDocMediaIds(Map<String, dynamic>? data) {
  if (data == null) return <String>{};
  return {..._ownedMediaIds(data['image']), ..._ownedMediaIds(data['gallery'])};
}

/// Media ids a document save (or delete, [after] = null) leaves behind. An
/// inline image moved between the cover `image` and the `gallery` in the same
/// save is still referenced, so it is never reported.
List<String> orphanedDocMediaIds(Map<String, dynamic>? before, Map<String, dynamic>? after) =>
    extractDocMediaIds(before).difference(extractDocMediaIds(after)).toList();

final _arabicScript = RegExp(r'[\u0600-\u06FF\u0750-\u077F]');

/// Text alternative of an image for the current language (live check
/// 4 Nov 2026). An image has one admin-entered `alt`, usually Arabic: on the
/// English site an Arabic-only alt gives way to the item's English [label]
/// (its name), so screen readers do not read Arabic there. Otherwise the alt
/// wins, and [label] is the fallback when there is none.
String imageAltFor(String alt, String label, {required bool english}) {
  final a = alt.trim();
  if (a.isEmpty) return label;
  if (english && label.trim().isNotEmpty && _arabicScript.hasMatch(a) && !_arabicScript.hasMatch(label)) {
    return label;
  }
  return a;
}
