// Tiny, safe Markdown subset for the assistant's replies (ADR-030).
//
// Supports **bold** / __bold__, *italic* / _italic_, `-`/`*`/`+`/`•` bullets,
// `1.` / `1)` numbered lists, `#` headings (rendered bold) and [text](url)
// links. Everything else is plain text: raw HTML tags are stripped, images
// (`![alt](url)`) keep only their alt text, code spans lose their backticks,
// and any `*` left unpaired is dropped so a literal asterisk never shows.
//
// Pure Dart (no Flutter) so it is unit-testable; `SafeMarkdown` renders it.

import 'bidi.dart' show formatWesternBidi, ltrIsolate, stripBidiMarks;
import 'rules.dart' show normalizeDigits;
import 'share.dart' show canonicalShareUrl, kCanonicalOrigin;

enum MdBlockKind { paragraph, bullet, numbered, heading }

class MdInline {
  final String text;
  final bool bold;
  final bool italic;

  /// The link target, only when it passed [safeLinkTarget]; null otherwise.
  final String? link;
  const MdInline(this.text, {this.bold = false, this.italic = false, this.link});

  @override
  String toString() => 'MdInline($text, b:$bold, i:$italic, link:$link)';
}

class MdBlock {
  final MdBlockKind kind;

  /// The list marker for numbered items ("1."); empty otherwise.
  final String marker;
  final int indent;
  final List<MdInline> spans;
  const MdBlock(this.kind, this.spans, {this.marker = '', this.indent = 0});

  String get plainText => spans.map((s) => s.text).join();
}

final _whitespaceRe = RegExp(r'\s');
final _telTargetRe = RegExp(r'^tel:\+?[0-9\-\s().]{3,}$', caseSensitive: false);
final _blockquotePrefixRe = RegExp(r'^>+\s?');
final _wordCharRe = RegExp(r'[\p{L}\p{N}]', unicode: true);
final _arabicIndicDigitRe = RegExp(r'[٠-٩]');
final _telPrefixRe = RegExp(r'^tel:', caseSensitive: false);
final _leadingBulletStarRe = RegExp(r'^\s*\*\s+');

/// Returns [raw] if it is a link the assistant may open — `http(s)://…`,
/// `tel:…` or an internal route (`/path`, not `//host`) — else null.
String? safeLinkTarget(String raw) {
  final t = raw.trim();
  if (t.isEmpty || t.contains(_whitespaceRe)) return null;
  if (t.startsWith('/')) {
    if (t.startsWith('//') || t.contains('\\')) return null;
    return t;
  }
  final uri = Uri.tryParse(t);
  if (uri == null || !uri.hasScheme) return null;
  switch (uri.scheme.toLowerCase()) {
    case 'http':
    case 'https':
      return uri.host.isEmpty ? null : t;
    case 'tel':
      return _telTargetRe.hasMatch(t) ? t : null;
    default:
      return null;
  }
}

final _bulletRe = RegExp(r'^(\s*)[-*+•·]\s+(.*)$');
final _numberRe = RegExp(r'^(\s*)([0-9٠-٩۰-۹]{1,3})[.)]\s+(.*)$');
final _headingRe = RegExp(r'^\s{0,3}#{1,6}\s+(.*?)\s*#*\s*$');
final _hrRe = RegExp(r'^\s*([-*_])(\s*\1){2,}\s*$');
final _htmlTagRe = RegExp(r'</?[A-Za-z][A-Za-z0-9-]*(\s[^<>]*)?/?>');
final _imageRe = RegExp(r'!\[([^\]]*)\]\([^)]*\)');

/// Parses [source] into blocks. Blank lines separate paragraphs; consecutive
/// non-list lines join into one paragraph with line breaks kept.
List<MdBlock> parseSimpleMarkdown(String source) {
  final text = source.replaceAll('\r\n', '\n').replaceAllMapped(_imageRe, (m) => m.group(1)!).replaceAll(_htmlTagRe, '');
  final blocks = <MdBlock>[];
  final para = <String>[];
  void flush() {
    if (para.isEmpty) return;
    blocks.add(MdBlock(MdBlockKind.paragraph, parseInline(para.join('\n'))));
    para.clear();
  }

  for (final rawLine in text.split('\n')) {
    final line = rawLine.replaceAll('\t', '    ');
    if (line.trim().isEmpty || _hrRe.hasMatch(line) || line.trim().startsWith('```')) {
      flush();
      continue;
    }
    final h = _headingRe.firstMatch(line);
    if (h != null) {
      flush();
      blocks.add(MdBlock(MdBlockKind.heading,
          parseInline(h.group(1)!).map((s) => MdInline(s.text, bold: true, italic: s.italic, link: s.link)).toList()));
      continue;
    }
    final b = _bulletRe.firstMatch(line);
    if (b != null) {
      flush();
      blocks.add(MdBlock(MdBlockKind.bullet, parseInline(b.group(2)!), indent: b.group(1)!.length >= 2 ? 1 : 0));
      continue;
    }
    final n = _numberRe.firstMatch(line);
    if (n != null) {
      flush();
      blocks.add(MdBlock(MdBlockKind.numbered, parseInline(n.group(3)!),
          marker: '${n.group(2)}.', indent: n.group(1)!.length >= 2 ? 1 : 0));
      continue;
    }
    final quote = line.trimLeft().startsWith('>') ? line.trimLeft().replaceFirst(_blockquotePrefixRe, '') : line;
    para.add(quote.trimRight());
  }
  flush();
  return blocks;
}

/// Inline parser: emphasis, links, code spans. Unpaired markers are dropped
/// (`*`) or kept literally (`_` inside words, e.g. snake_case).
List<MdInline> parseInline(String s) {
  final out = <MdInline>[];
  _inline(s, false, false, out);
  // Merge adjacent runs with the same style.
  final merged = <MdInline>[];
  for (final r in out) {
    if (r.text.isEmpty) continue;
    final last = merged.isEmpty ? null : merged.last;
    if (last != null && last.bold == r.bold && last.italic == r.italic && last.link == null && r.link == null) {
      merged[merged.length - 1] = MdInline(last.text + r.text, bold: r.bold, italic: r.italic);
    } else {
      merged.add(r);
    }
  }
  return merged;
}

bool _isWordChar(String c) => _wordCharRe.hasMatch(c);

void _inline(String s, bool bold, bool italic, List<MdInline> out) {
  final buf = StringBuffer();
  void emit() {
    if (buf.isNotEmpty) out.add(MdInline(buf.toString(), bold: bold, italic: italic));
    buf.clear();
  }

  var i = 0;
  while (i < s.length) {
    final c = s[i];
    // Escapes: \* \_ \[ …
    if (c == '\\' && i + 1 < s.length && r'\*_[]()`#'.contains(s[i + 1])) {
      buf.write(s[i + 1]);
      i += 2;
      continue;
    }
    // Code span: drop the backticks, keep the text verbatim.
    if (c == '`') {
      final end = s.indexOf('`', i + 1);
      if (end > i) {
        buf.write(s.substring(i + 1, end));
        i = end + 1;
      } else {
        i++;
      }
      continue;
    }
    // Link: [label](target)
    if (c == '[') {
      final close = s.indexOf(']', i + 1);
      if (close > i && close + 1 < s.length && s[close + 1] == '(') {
        var end = -1, depth = 0;
        for (var j = close + 2; j < s.length; j++) {
          if (s[j] == '(') depth++;
          if (s[j] == ')') {
            if (depth == 0) {
              end = j;
              break;
            }
            depth--;
          }
        }
        if (end > close) {
          emit();
          final label = s.substring(i + 1, close);
          final target = safeLinkTarget(s.substring(close + 2, end));
          final inner = <MdInline>[];
          _inline(label, bold, italic, inner);
          for (final r in inner) {
            out.add(MdInline(r.text, bold: r.bold, italic: r.italic, link: target));
          }
          i = end + 1;
          continue;
        }
      }
    }
    // Strong: ** or __
    if ((c == '*' || c == '_') && i + 1 < s.length && s[i + 1] == c) {
      final marker = '$c$c';
      final end = s.indexOf(marker, i + 2);
      final leftOk = c == '*' || i == 0 || !_isWordChar(s[i - 1]);
      if (end > i + 2 && leftOk) {
        emit();
        _inline(s.substring(i + 2, end), true, italic, out);
        i = end + 2;
        continue;
      }
      if (c == '*') {
        i += 2; // unpaired ** — drop it
        continue;
      }
    }
    // Emphasis: * or _
    if (c == '*' || c == '_') {
      final next = i + 1 < s.length ? s[i + 1] : '';
      final leftOk = c == '*' || i == 0 || !_isWordChar(s[i - 1]);
      if (leftOk && next.isNotEmpty && next.trim().isNotEmpty) {
        var end = i + 1;
        while (true) {
          end = s.indexOf(c, end);
          if (end < 0) break;
          final rightOk = c == '*' || end + 1 >= s.length || !_isWordChar(s[end + 1]);
          if (s[end - 1].trim().isNotEmpty && rightOk && !(end + 1 < s.length && s[end + 1] == c)) break;
          end++;
        }
        if (end > i + 1) {
          emit();
          _inline(s.substring(i + 1, end), bold, true, out);
          i = end + 1;
          continue;
        }
      }
      if (c == '*') {
        i++; // unpaired * — never show a literal asterisk
        continue;
      }
    }
    buf.write(c);
    i++;
  }
  emit();
}

bool _isRtlRune(int r) =>
    (r >= 0x0590 && r <= 0x08FF) || (r >= 0xFB1D && r <= 0xFDFF) || (r >= 0xFE70 && r <= 0xFEFF);

bool _isLtrRune(int r) =>
    (r >= 0x0041 && r <= 0x005A) || (r >= 0x0061 && r <= 0x007A) || (r >= 0x00C0 && r <= 0x024F);

/// True when the first strong directional character of [s] is Arabic/Hebrew.
bool startsRtl(String s) {
  for (final r in s.runes) {
    if (_isRtlRune(r)) return true;
    if (_isLtrRune(r)) return false;
  }
  return false;
}

/// Matches any Arabic script character (used to detect Arabic replies regardless of leading Latin/digits).
final arabicScriptRe = RegExp(r'[\u0600-\u06FF\u0750-\u077F\u08A0-\u08FF\uFB50-\uFDFF\uFE70-\uFEFF]');

/// Matches any Arabic letter (excluding Arabic-Indic digits and punctuation).
final _arabicLetterRe = RegExp(r'(?=\p{Script=Arabic})\p{L}', unicode: true);

/// True when [s] should render RTL (starts with an RTL character or contains Arabic letters).
bool prefersRtlDirection(String s) => startsRtl(s) || _arabicLetterRe.hasMatch(s);
final _mdLinkRe = RegExp(r'\[([^\[\]]+)\]\(([^()\r\n]+)\)');
final _bareUrlRe = RegExp(
  r'(?<![A-Za-z0-9_+.-]:)(?<![A-Za-z0-9]_*)(https?://[^\s<>`]+)',
  caseSensitive: false,
);
final _bareRouteRe = RegExp(
  r'(?<![A-Za-z0-9_/.:])(/(?:mass-schedule|readings?(?:/(?:\d{4}-\d{2}-\d{2}|[Tt][Oo][Dd][Aa][Yy]|[Yy]{4}-[Mm]{2}-[Dd]{2}))?|church-education|church-activities|public-services|about|contact|news|donations|notifications|search|(?:section|page)/[A-Za-z0-9_-]+))(?![A-Za-z0-9_/-])',
);
final _readingsAliasRe = RegExp(r'^/readings?(?:/(\d{4}-\d{2}-\d{2}|today|yyyy-mm-dd))?/?$', caseSensitive: false);
final _isoDateOnlyRe = RegExp(r'^(\d{4})-(\d{2})-(\d{2})$');
const _hSpace = r' \t\u00A0\u2000-\u200A\u202F\u205F\u3000';
final _barePhoneOrTelRe = RegExp(
  '(?<![A-Za-z0-9_/.:])(tel:\\+?[0-9٠-٩](?:[$_hSpace\\-().]?[0-9٠-٩]){2,})|'
  '(?<![0-9٠-٩A-Za-z:/])('
  '\\+[0-9٠-٩]{1,3}(?:[$_hSpace\\-().]?[0-9٠-٩]){6,13}|'
  '(?:01|٠١)[0125٠١٢٥](?:[$_hSpace\\-]?[0-9٠-٩]){8}|'
  '(?:0|٠)[2-9٢-٩](?:[$_hSpace\\-]?[0-9٠-٩]){7,8}'
  ')(?![0-9٠-٩A-Za-z:/])',
  caseSensitive: false,
);
final _amRe = RegExp(r'(\d{1,2}(?::\d{2})?)\s*AM\b', caseSensitive: false);
final _pmRe = RegExp(r'(\d{1,2}(?::\d{2})?)\s*PM\b', caseSensitive: false);
final _katamerosHostRe = RegExp(r'^(?:[a-z0-9-]+\.)*katameros\.(?:app|bible|org|net|com)$');
final _isoDateInUrlRe = RegExp(r'(?<!\d)(\d{4}-\d{2}-\d{2})(?!\d)');
final _dmyDateInUrlRe = RegExp(r'(?<!\d)(\d{2})-(\d{2})-(\d{4})(?!\d)');
final _rawHttpUrlRe = RegExp(r'^https?://', caseSensitive: false);
final _hasDigitsRe = RegExp(r'[0-9٠-٩]');
final _dateOrTimeRe = RegExp(r'^(?:\d{4}-\d{2}-\d{2}|\d{1,2}:\d{2})$');

const _portalHosts = <String>{
  'maximos-domadios-church.web.app',
  'maximos-domadios-church.pages.dev',
  'asafra-church-portal.web.app',
};

const _trailingUrlPunct = '.,;:!?،؛؟»«”"“\'\\]}>…`';

const _routeLabels = <String, (String, String)>{
  '/mass-schedule': ('جدول القداسات والمواسم', 'Mass schedule'),
  '/readings': ('القراءات اليومية', 'Daily readings'),
  '/church-education': ('مدارس الأحد والاجتماعات', 'Sunday school & meetings'),
  '/church-activities': ('أنشطة الكنيسة', 'Church activities'),
  '/public-services': ('الخدمات العامة', 'Public services'),
  '/about': ('عن الكنيسة', 'About the church'),
  '/contact': ('صفحة تواصل معنا', 'Contact page'),
  '/news': ('الأخبار والإعلانات', 'Parish news'),
  '/donations': ('التبرعات', 'Donations'),
  '/notifications': ('الإشعارات', 'Notifications'),
  '/search': ('البحث', 'Search'),
};

String _routeLabel(String path, {required bool arabic}) {
  final qIdx = path.indexOf('?');
  final clean = qIdx < 0 ? path : path.substring(0, qIdx);
  final exact = _routeLabels[clean];
  if (exact != null) return arabic ? exact.$1 : exact.$2;
  if (clean.startsWith('/readings/')) return arabic ? 'القراءات اليومية' : 'Daily readings';
  if (clean.startsWith('/section/')) return arabic ? 'صفحة القسم' : 'Section page';
  if (clean.startsWith('/page/')) return arabic ? 'صفحة الكنيسة' : 'Church page';
  return path;
}

String? _validIsoDate(String? raw) {
  if (raw == null) return null;
  final trimmed = raw.trim();
  final m = _isoDateOnlyRe.firstMatch(trimmed);
  if (m == null) return null;
  final year = int.tryParse(m.group(1)!);
  if (year == null) return null;
  final month = int.tryParse(m.group(2)!);
  if (month == null) return null;
  final day = int.tryParse(m.group(3)!);
  if (day == null) return null;
  return _isValidDayMonthYear(day, month, year) ? trimmed : null;
}

String _routeCheckPath(String rawPath) {
  var p = rawPath;
  final hashIdx = p.indexOf('#');
  if (hashIdx >= 0) p = p.substring(0, hashIdx);
  final qIdx = p.indexOf('?');
  if (qIdx >= 0) p = p.substring(0, qIdx);
  while (p.length > 1 && p.endsWith('/')) {
    p = p.substring(0, p.length - 1);
  }
  return p;
}

String _normalizeInternalRoute(String rawPath, {String? todayReadingsIso}) {
  final qIdx = rawPath.indexOf('?');
  final hIdx = rawPath.indexOf('#');
  final splitIdx = (qIdx >= 0 && hIdx >= 0)
      ? (qIdx < hIdx ? qIdx : hIdx)
      : (qIdx >= 0 ? qIdx : hIdx);
  final pathPart = splitIdx < 0 ? rawPath : rawPath.substring(0, splitIdx);
  final suffixPart = splitIdx < 0 ? '' : rawPath.substring(splitIdx);
  final m = _readingsAliasRe.firstMatch(pathPart);
  if (m == null) return rawPath;
  final date = _validIsoDate(m.group(1));
  final base = date != null
      ? '/readings/$date'
      : (todayReadingsIso != null ? '/readings/$todayReadingsIso' : '/readings');
  return '$base$suffixPart';
}

String _normalizeHost(Uri uri) {
  final h = uri.host.toLowerCase();
  return h.startsWith('www.') ? h.substring(4) : h;
}

bool _isHostOrSub(String host, String domain) => host == domain || host.endsWith('.$domain');

bool _isValidDayMonthYear(int day, int month, int year) {
  if (year < 1900) return false;
  final dt = DateTime.utc(year, month, day);
  if (dt.year != year) return false;
  if (dt.month != month) return false;
  return dt.day == day;
}

String? _isoFromDmy(String haystack) {
  final m = _dmyDateInUrlRe.firstMatch(haystack);
  if (m == null) return null;
  final day = int.tryParse(m.group(1)!);
  if (day == null) return null;
  final month = int.tryParse(m.group(2)!);
  if (month == null) return null;
  final year = int.tryParse(m.group(3)!);
  if (year == null) return null;
  return _isValidDayMonthYear(day, month, year) ? '${m.group(3)!}-${m.group(2)!}-${m.group(1)!}' : null;
}

/// True when [raw] points to an external Katameros website.
bool isExternalKatamerosUrl(String raw) {
  final uri = Uri.tryParse(raw.trim());
  if (uri == null || !uri.hasScheme) return false;
  final scheme = uri.scheme.toLowerCase();
  if (scheme != 'http' && scheme != 'https') return false;
  return _katamerosHostRe.hasMatch(uri.host.toLowerCase());
}

/// Rewrites an external Katameros URL to our internal `/readings` (or
/// `/readings/YYYY-MM-DD` when a valid date is present), or returns null if
/// [raw] is not an external Katameros URL.
String? rewriteKatamerosUrl(String raw) {
  if (!isExternalKatamerosUrl(raw)) return null;
  final uri = Uri.parse(raw.trim());
  final haystack = '${uri.path}?${uri.query}';
  final iso = _isoDateInUrlRe.firstMatch(haystack)?.group(1) ?? _isoFromDmy(haystack);
  return iso == null ? '/readings' : '/readings/$iso';
}

String? _portalInternalRoute(Uri uri) {
  final host = _normalizeHost(uri);
  if (!_portalHosts.contains(host)) return null;
  var path = uri.path;
  if (path.length > 1 && path.endsWith('/')) path = path.substring(0, path.length - 1);
  if (path.isEmpty || path == '/') return null;
  final match = _bareRouteRe.firstMatch(path);
  return (match != null && match.group(1) == path) ? path : null;
}

const _friendlyDomainLabels = <({List<String> domains, String ar, String en})>[
  (domains: ['wa.me'], ar: 'التواصل عبر واتساب', en: 'Chat on WhatsApp'),
  (domains: ['facebook.com', 'fb.com'], ar: 'صفحة الكنيسة على فيسبوك', en: 'Church Facebook page'),
  (domains: ['instagram.com'], ar: 'حساب الكنيسة على إنستغرام', en: 'Church Instagram'),
  (domains: ['st-takla.org'], ar: 'موقع الأنبا تكلا هيمانوت', en: 'St-Takla.org'),
  (domains: ['drive.google.com', 'docs.google.com'], ar: 'فتح الملف', en: 'Open document'),
];

bool _isGoogleMapsUri(Uri uri, String host) {
  final path = uri.path.toLowerCase();
  if (host == 'maps.google.com' || host == 'maps.app.goo.gl') return true;
  if (host == 'goo.gl') return path.startsWith('/maps');
  return host.startsWith('google.') && path.startsWith('/maps');
}

String? _whatsappOrYoutubeLabel(Uri uri, String host, String path, {required bool arabic}) {
  if (_isHostOrSub(host, 'whatsapp.com')) {
    return path.startsWith('/channel')
        ? (arabic ? 'قناة الكنيسة على واتساب' : 'Church WhatsApp channel')
        : (arabic ? 'التواصل عبر واتساب' : 'Chat on WhatsApp');
  }
  if (_isHostOrSub(host, 'youtube.com') || host == 'youtu.be') {
    final isLive = path.contains('/live') || uri.query.toLowerCase().contains('live');
    return isLive
        ? (arabic ? 'البث المباشر على يوتيوب' : 'YouTube live stream')
        : (arabic ? 'قناة الكنيسة على يوتيوب' : 'Church YouTube channel');
  }
  return null;
}

String? _matchFriendlyLabel(Uri uri, {required bool arabic}) {
  final rawHost = uri.host.toLowerCase();
  final host = _normalizeHost(uri);
  final path = uri.path.toLowerCase();
  if (_katamerosHostRe.hasMatch(rawHost)) {
    return arabic ? 'القراءات اليومية' : 'Daily readings';
  }
  final media = _whatsappOrYoutubeLabel(uri, host, path, arabic: arabic);
  if (media != null) return media;
  if (_isGoogleMapsUri(uri, host)) {
    return arabic ? 'موقع الكنيسة على خرائط جوجل' : 'Church on Google Maps';
  }
  for (final entry in _friendlyDomainLabels) {
    if (entry.domains.any((d) => _isHostOrSub(host, d))) {
      return arabic ? entry.ar : entry.en;
    }
  }
  return _portalHosts.contains(host) ? (arabic ? 'موقع الكنيسة' : 'Church website') : null;
}

/// Returns a concise, visitor-friendly label for a validated `http(s)` URL so
/// long raw URLs never wrap over multiple lines inside Arabic replies.
String friendlyUrlLabel(String rawUrl, {required bool arabic}) {
  final uri = Uri.tryParse(rawUrl.trim());
  if (uri == null || uri.host.isEmpty) {
    return arabic ? ltrIsolate(rawUrl) : rawUrl;
  }
  final matched = _matchFriendlyLabel(uri, arabic: arabic);
  if (matched != null) return matched;
  final host = _normalizeHost(uri);
  return arabic ? ltrIsolate(host) : host;
}

({String url, String trailing}) _splitTrailingUrlPunct(String raw) {
  var url = raw;
  final tail = StringBuffer();
  while (url.isNotEmpty) {
    final last = url[url.length - 1];
    if (_trailingUrlPunct.contains(last)) {
      tail.write(last);
      url = url.substring(0, url.length - 1);
      continue;
    }
    if (last == ')' && ')'.allMatches(url).length > '('.allMatches(url).length) {
      tail.write(last);
      url = url.substring(0, url.length - 1);
      continue;
    }
    break;
  }
  final reversed = tail.toString().split('').reversed.join();
  return (url: url, trailing: reversed);
}

String _asciiDigits(String s) => s.replaceAllMapped(
      _arabicIndicDigitRe,
      (m) => '${m.group(0)!.codeUnitAt(0) - 0x0660}',
    );

String? _normalizeTelTarget(String raw) {
  final stripped = _asciiDigits(raw.trim()).replaceFirst(_telPrefixRe, '');
  final hasPlus = stripped.trimLeft().startsWith('+');
  final digits = stripped.replaceAll(_nonDigitsRe, '');
  if (digits.length < 3) return null;
  final candidate = 'tel:${hasPlus ? '+' : ''}$digits';
  return safeLinkTarget(candidate);
}

bool _isValidPhoneCandidate(String raw) {
  if (_dateOrTimeRe.hasMatch(raw.trim())) return false;
  final ascii = _asciiDigits(raw.trim());
  final digits = ascii.replaceAll(_nonDigitsRe, '');
  if (ascii.startsWith('+')) return digits.length >= 8 && digits.length <= 15;
  if (ascii.startsWith('01')) return digits.length == 11;
  return digits.length == 9 || digits.length == 10;
}

String _trimDuplicateLabelPrefix(StringBuffer out, String label) {
  final current = out.toString();
  final re = RegExp('${RegExp.escape(label)}\\s*[:：\\-—–]\\s*\$');
  final m = re.firstMatch(current);
  if (m == null) return current;
  final trimmed = current.substring(0, m.start);
  out
    ..clear()
    ..write(trimmed);
  return trimmed;
}

String _formatExternalOrRewrittenUrl(
  String cleanUrl, {
  required bool arabic,
  bool Function(String path)? routeEnabled,
  String? existingLabel,
  StringBuffer? preceding,
  String? todayReadingsIso,
}) {
  final katamerosPath = rewriteKatamerosUrl(cleanUrl);
  if (katamerosPath != null) {
    final target = _normalizeInternalRoute(katamerosPath, todayReadingsIso: todayReadingsIso);
    final label = (existingLabel != null && existingLabel.isNotEmpty && !_rawHttpUrlRe.hasMatch(existingLabel))
        ? existingLabel
        : _routeLabel(target, arabic: arabic);
    if (routeEnabled != null && !routeEnabled(_routeCheckPath(target))) return label;
    if (preceding != null) _trimDuplicateLabelPrefix(preceding, label);
    return '[$label]($target)';
  }
  final parsed = Uri.tryParse(cleanUrl);
  final portalPath = parsed == null ? null : _portalInternalRoute(parsed);
  if (portalPath != null) {
    final target = _normalizeInternalRoute(portalPath, todayReadingsIso: todayReadingsIso);
    final label = (existingLabel != null && existingLabel.isNotEmpty && !_rawHttpUrlRe.hasMatch(existingLabel))
        ? existingLabel
        : _routeLabel(target, arabic: arabic);
    if (routeEnabled != null && !routeEnabled(_routeCheckPath(target))) return label;
    if (preceding != null) _trimDuplicateLabelPrefix(preceding, label);
    return '[$label]($target)';
  }
  final label = (existingLabel != null && existingLabel.isNotEmpty && !_rawHttpUrlRe.hasMatch(existingLabel))
      ? existingLabel
      : friendlyUrlLabel(cleanUrl, arabic: arabic);
  if (preceding != null) _trimDuplicateLabelPrefix(preceding, label);
  return '[$label]($cleanUrl)';
}

int _countLeadingUnderscores(String s) {
  var count = 0;
  var i = s.length - 1;
  while (i >= 0 && s[i] == '_') {
    count++;
    i--;
  }
  if (count == 0) return 0;
  if (i >= 0 && _isWordChar(s[i])) return 0;
  return count;
}

({bool bold, bool italic}) _openAsteriskMarkers(String preceding) {
  final nl = preceding.lastIndexOf('\n');
  var line = nl < 0 ? preceding : preceding.substring(nl + 1);
  // Ignore a leading bullet list marker (`* item`).
  line = line.replaceFirst(_leadingBulletStarRe, '');
  var bold = false;
  var italic = false;
  var i = 0;
  while (i < line.length) {
    final c = line[i];
    if (c == '\\' && i + 1 < line.length) {
      i += 2;
      continue;
    }
    if (c == '`') {
      final end = line.indexOf('`', i + 1);
      if (end > i) {
        i = end + 1;
        continue;
      }
    }
    if (c == '[') {
      final close = line.indexOf(']', i + 1);
      if (close > i && close + 1 < line.length && line[close + 1] == '(') {
        var end = -1, depth = 0;
        for (var j = close + 2; j < line.length; j++) {
          if (line[j] == '(') depth++;
          if (line[j] == ')') {
            if (depth == 0) {
              end = j;
              break;
            }
            depth--;
          }
        }
        if (end > close) {
          i = end + 1;
          continue;
        }
      }
    }
    if (c == '*') {
      if (i + 1 < line.length && line[i + 1] == '*') {
        bold = !bold;
        i += 2;
        continue;
      }
      if (italic) {
        if (i > 0 && line[i - 1].trim().isNotEmpty) {
          italic = false;
        }
      } else {
        final nextIsNonSpace = i + 1 >= line.length || line[i + 1].trim().isNotEmpty;
        if (nextIsNonSpace) {
          italic = true;
        }
      }
    }
    i++;
  }
  return (bold: bold, italic: italic);
}

int _closingAsterisksToStrip(String preceding, String url) {
  if (!url.endsWith('*')) return 0;
  final open = _openAsteriskMarkers(preceding);
  if (!open.bold && !open.italic) return 0;
  var trailingStars = 0;
  for (var i = url.length - 1; i >= 0 && url[i] == '*'; i--) {
    trailingStars++;
  }
  var strip = 0;
  if (open.bold && trailingStars >= 2) {
    strip += 2;
    trailingStars -= 2;
  }
  if (open.italic && trailingStars >= 1) {
    strip += 1;
  }
  return strip;
}

String _expandBareUrls(
  String chunk, {
  required bool arabic,
  bool Function(String path)? routeEnabled,
  String? todayReadingsIso,
}) {
  final out = StringBuffer();
  var cursor = 0;
  for (final m in _bareUrlRe.allMatches(chunk)) {
    out.write(chunk.substring(cursor, m.start));
    final raw = m.group(1)!;
    final preceding = out.toString();
    var split = _splitTrailingUrlPunct(raw);
    final closingAsterisks = _closingAsterisksToStrip(preceding, split.url);
    if (closingAsterisks > 0) {
      final trimmed = split.url.substring(0, split.url.length - closingAsterisks);
      final resplit = _splitTrailingUrlPunct(trimmed);
      split = (url: resplit.url, trailing: '${resplit.trailing}${'*' * closingAsterisks}${split.trailing}');
    }
    final leadingUnderscores = _countLeadingUnderscores(preceding);
    if (leadingUnderscores > 0 && split.url.endsWith('_')) {
      var stripped = 0;
      var url = split.url;
      while (stripped < leadingUnderscores && url.endsWith('_')) {
        url = url.substring(0, url.length - 1);
        stripped++;
      }
      final resplit = _splitTrailingUrlPunct(url);
      split = (url: resplit.url, trailing: '${resplit.trailing}${'_' * stripped}${split.trailing}');
    }
    final safe = safeLinkTarget(split.url);
    var nextCursor = m.end;
    if (safe == null) {
      out.write(raw);
    } else {
      // Unwrap enclosing backtick pair(s) so _inline parses the generated link
      // instead of rendering it verbatim as a code span.
      var prefix = out.toString();
      var unwrapped = false;
      while (prefix.endsWith('`') && nextCursor < chunk.length && chunk[nextCursor] == '`') {
        prefix = prefix.substring(0, prefix.length - 1);
        nextCursor++;
        unwrapped = true;
      }
      if (unwrapped) {
        out
          ..clear()
          ..write(prefix);
      }
      out
        ..write(_formatExternalOrRewrittenUrl(
          safe,
          arabic: arabic,
          routeEnabled: routeEnabled,
          preceding: out,
          todayReadingsIso: todayReadingsIso,
        ))
        ..write(split.trailing);
    }
    cursor = nextCursor;
  }
  out.write(chunk.substring(cursor));
  return out.toString();
}

String _expandBarePhones(String text) => text.splitMapJoin(
      _mdLinkRe,
      onMatch: (m) => m[0]!,
      onNonMatch: (chunk) => chunk.replaceAllMapped(_barePhoneOrTelRe, (m) {
        final rawTel = m.group(1);
        if (rawTel != null) {
          final split = _splitTrailingUrlPunct(rawTel);
          final target = _normalizeTelTarget(split.url);
          if (target == null) return rawTel;
          final display = split.url.replaceFirst(_telPrefixRe, '').trim();
          return '[${ltrIsolate(display)}]($target)${split.trailing}';
        }
        final rawPhone = m.group(2)!;
        if (!_isValidPhoneCandidate(rawPhone)) return rawPhone;
        final target = _normalizeTelTarget(rawPhone);
        if (target == null) return rawPhone;
        return '[${ltrIsolate(rawPhone)}]($target)';
      }),
    );

/// Normalizes assistant replies for consistent display: upgrades Markdown
/// links (rewriting external Katameros/portal URLs, replacing raw URL labels
/// with friendly labels, and BiDi-isolating `tel:` labels), auto-links bare
/// `http(s)` URLs, internal portal routes, `tel:` URIs, and phone numbers
/// outside existing links (respecting [routeEnabled] when provided), and in
/// Arabic converts `AM`/`PM` to `ص`/`م` outside link targets.
String formatAssistantReply(
  String text, {
  required bool arabic,
  bool Function(String path)? routeEnabled,
  String? todayReadingsIso,
}) {
  final validToday = _validIsoDate(todayReadingsIso);
  String localize(String s) =>
      s.replaceAllMapped(_amRe, (m) => '${m[1]} ص').replaceAllMapped(_pmRe, (m) => '${m[1]} م');
  final withUrlsAndRoutes = text.splitMapJoin(
    _mdLinkRe,
    onMatch: (m) {
      final rawLabel = arabic ? localize(m[1]!) : m[1]!;
      final rawTarget = m[2]!.trim();
      final safe = safeLinkTarget(rawTarget);
      final lowerSafe = safe?.toLowerCase();
      if (lowerSafe != null && _rawHttpUrlRe.hasMatch(lowerSafe)) {
        return _formatExternalOrRewrittenUrl(
          safe!,
          arabic: arabic,
          routeEnabled: routeEnabled,
          existingLabel: rawLabel.trim(),
          todayReadingsIso: validToday,
        );
      }
      if (safe != null && safe.startsWith('/')) {
        final normalized = _normalizeInternalRoute(safe, todayReadingsIso: validToday);
        if (routeEnabled != null && !routeEnabled(_routeCheckPath(normalized))) {
          return rawLabel;
        }
        return '[$rawLabel]($normalized)';
      }
      if (lowerSafe != null && lowerSafe.startsWith('tel:') && _hasDigitsRe.hasMatch(rawLabel)) {
        return '[${ltrIsolate(rawLabel)}]($safe)';
      }
      return '[$rawLabel]($rawTarget)';
    },
    onNonMatch: (chunk) {
      final withUrls = _expandBareUrls(
        chunk,
        arabic: arabic,
        routeEnabled: routeEnabled,
        todayReadingsIso: validToday,
      );
      final expanded = withUrls.splitMapJoin(
        _mdLinkRe,
        onMatch: (m) => m[0]!,
        onNonMatch: (part) => part.replaceAllMapped(_bareRouteRe, (m) {
          final path = _normalizeInternalRoute(m[1]!, todayReadingsIso: validToday);
          if (routeEnabled != null && !routeEnabled(_routeCheckPath(path))) {
            return _routeLabel(path, arabic: arabic);
          }
          return '[${_routeLabel(path, arabic: arabic)}]($path)';
        }),
      );
      return arabic ? localize(expanded) : expanded;
    },
  );
  return _expandBarePhones(withUrlsAndRoutes);
}

final _plainTextTokenRe = RegExp(
  r'\u2066([^\u2069]*)\u2069|(https?://[^\s<>]+)|\+?[0-9٠-٩۰-۹]+(?:[:./\-–—][0-9٠-٩۰-۹]+|\s*[\-–—]\s*[0-9٠-٩۰-۹]+|[\s\-][0-9٠-٩۰-۹]+)*',
  caseSensitive: false,
);
final _httpUrlTokenRe = RegExp(r'https?://[^\s<>]+', caseSensitive: false);
final _nonDigitsRe = RegExp(r'[^0-9]+');
final _trailingColonRe = RegExp(r'[:：]\s*$');
final _excessBlankLinesRe = RegExp(r'\n{3,}');

/// Maximum URL-encoded `text` query length passed to `https://wa.me/?text=...`
/// so long replies never exceed browser or intent URL limits.
const int kMaxWhatsAppEncodedTextLength = 4000;

String _digitsOnly(String s) => normalizeDigits(s).replaceAll(_nonDigitsRe, '');

bool _isHttpUrl(String raw) {
  final safe = safeLinkTarget(raw);
  return safe != null && _rawHttpUrlRe.hasMatch(safe.toLowerCase());
}

bool _urlsEquivalent(String a, String b) {
  if (a == b) return true;
  final ua = Uri.tryParse(a);
  final ub = Uri.tryParse(b);
  if (ua == null || ub == null) return false;
  return ua.toString() == ub.toString();
}

bool _labelContainsExactUrl(String cleanLabel, String resolvedUrl) {
  for (final m in _httpUrlTokenRe.allMatches(cleanLabel)) {
    if (_urlsEquivalent(_splitTrailingUrlPunct(m.group(0)!).url, resolvedUrl)) {
      return true;
    }
  }
  return false;
}

bool _labelHasSamePhone(String normalizedLabel, String targetDigits) {
  if (targetDigits.isEmpty) return false;
  if (_digitsOnly(normalizedLabel) == targetDigits) return true;
  for (final m in _plainTextTokenRe.allMatches(normalizedLabel)) {
    if (m.group(1) != null || m.group(2) != null) continue;
    if (_digitsOnly(m.group(0)!) == targetDigits) return true;
  }
  return false;
}

String _formatPlainTextTokens(String text) {
  if (text.isEmpty) return '';
  return text.splitMapJoin(
    _plainTextTokenRe,
    onMatch: (m) {
      final isolated = m.group(1);
      if (isolated != null) {
        return _isHttpUrl(isolated) ? ltrIsolate(isolated) : formatWesternBidi(isolated);
      }
      final url = m.group(2);
      if (url != null) {
        final split = _splitTrailingUrlPunct(url);
        final safe = safeLinkTarget(split.url);
        if (safe != null) return '${ltrIsolate(safe)}${split.trailing}';
        return normalizeDigits(url);
      }
      return formatWesternBidi(m.group(0)!);
    },
    onNonMatch: normalizeDigits,
  );
}

const _trackingQueryKeys = <String>{
  'fbclid',
  'gclid',
  'gbraid',
  'wbraid',
  'dclid',
  'msclkid',
  'yclid',
  'mc_cid',
  'mc_eid',
  'igshid',
  'si',
  '_ga',
  '_gl',
  'ref_src',
};

bool _isTrackingParam(String key) {
  final lower = key.toLowerCase();
  return lower.startsWith('utm_') || _trackingQueryKeys.contains(lower);
}

String _stripInternalTrackingParams(String target) {
  if (!target.contains('?')) return target;
  final uri = Uri.tryParse(target);
  if (uri == null) return target;
  if (uri.queryParametersAll.isEmpty) {
    return target.endsWith('?') ? target.substring(0, target.length - 1) : target;
  }
  final kept = <String, List<String>>{};
  var removed = false;
  for (final entry in uri.queryParametersAll.entries) {
    if (_isTrackingParam(entry.key)) {
      removed = true;
    } else {
      kept[entry.key] = entry.value;
    }
  }
  if (!removed) return target;
  return Uri(
    path: uri.path,
    queryParameters: kept.isEmpty ? null : kept,
    fragment: uri.hasFragment && uri.fragment.isNotEmpty ? uri.fragment : null,
  ).toString();
}

String _formatPlainLink(String rawLabel, String target, {required String origin}) {
  final cleanLabel = stripBidiMarks(rawLabel).trim();
  final lower = target.toLowerCase();
  if (lower.startsWith('tel:')) {
    final number = normalizeDigits(target.substring(4).trim());
    final normalizedLabel = normalizeDigits(cleanLabel);
    if (_labelHasSamePhone(normalizedLabel, _digitsOnly(number))) {
      return _formatPlainTextTokens(cleanLabel);
    }
    final phoneToken = formatWesternBidi(number);
    if (cleanLabel.isEmpty) return phoneToken;
    return _joinLabelAndTarget(_formatPlainTextTokens(cleanLabel), phoneToken);
  }
  final cleanTarget = target.startsWith('/') ? _stripInternalTrackingParams(target) : target;
  final resolvedUrl = cleanTarget.startsWith('/') ? canonicalShareUrl(path: cleanTarget, origin: origin) : cleanTarget;
  final urlToken = ltrIsolate(resolvedUrl);
  if (cleanLabel.isEmpty || _urlsEquivalent(cleanLabel, resolvedUrl) || cleanLabel == target) {
    return urlToken;
  }
  if (_labelContainsExactUrl(cleanLabel, resolvedUrl)) {
    return _formatPlainTextTokens(cleanLabel);
  }
  return _joinLabelAndTarget(_formatPlainTextTokens(cleanLabel), urlToken);
}

String _joinLabelAndTarget(String label, String targetToken) {
  if (_trailingColonRe.hasMatch(label)) return '$label $targetToken';
  return '$label: $targetToken';
}

String _serializeBlockSpans(List<MdInline> spans, {required String origin}) {
  final out = StringBuffer();
  var i = 0;
  while (i < spans.length) {
    final rawLink = spans[i].link;
    final safe = rawLink == null ? null : safeLinkTarget(rawLink);
    if (safe == null) {
      out.write(_formatPlainTextTokens(spans[i].text));
      i++;
      continue;
    }
    final labelBuf = StringBuffer(spans[i].text);
    i++;
    while (i < spans.length && spans[i].link != null && safeLinkTarget(spans[i].link!) == safe) {
      labelBuf.write(spans[i].text);
      i++;
    }
    out.write(_formatPlainLink(labelBuf.toString(), safe, origin: origin));
  }
  return out.toString().split('\n').map((l) => l.trimRight()).join('\n');
}

String _serializeBlock(MdBlock block, {required String origin}) {
  final body = _serializeBlockSpans(block.spans, origin: origin).trim();
  if (body.isEmpty) return '';
  final pad = '  ' * block.indent;
  return switch (block.kind) {
    MdBlockKind.heading || MdBlockKind.paragraph => body,
    MdBlockKind.bullet => '$pad• $body',
    MdBlockKind.numbered => block.marker.trim().isEmpty
        ? '$pad$body'
        : '$pad${formatWesternBidi(block.marker)} $body',
  };
}

bool _isListKind(MdBlockKind kind) => kind == MdBlockKind.bullet || kind == MdBlockKind.numbered;

/// Serializes an assistant reply into clean plain text suitable for clipboard
/// copy and WhatsApp sharing: strips raw Markdown syntax, preserves headings
/// and bullet/numbered lists, expands internal portal routes to canonical
/// absolute URLs without tracking parameters, enforces Western numerals (`0-9`),
/// and wraps technical/numeric tokens in Unicode LTR isolates (`\u2066…\u2069`).
String formatAssistantPlainText(String source, {String origin = kCanonicalOrigin}) {
  if (source.trim().isEmpty) return '';
  final blocks = parseSimpleMarkdown(source);
  final out = StringBuffer();
  MdBlockKind? prevKind;
  for (final block in blocks) {
    final rendered = _serializeBlock(block, origin: origin);
    if (rendered.isEmpty) continue;
    if (prevKind != null) {
      final sep = _isListKind(prevKind) && _isListKind(block.kind) ? '\n' : '\n\n';
      out.write(sep);
    }
    out.write(rendered);
    prevKind = block.kind;
  }
  return out
      .toString()
      .replaceAll(_excessBlankLinesRe, '\n\n')
      .split('\n')
      .map((l) => l.trimRight())
      .join('\n')
      .trim();
}

/// Safely bounds [text] so `Uri.encodeComponent(result).length` stays within
/// [maxEncodedLength] without splitting UTF-16 surrogate pairs or leaving an
/// unclosed Unicode Left-to-Right Isolate (`\u2066`).
String boundWhatsAppShareText(String text, {int maxEncodedLength = kMaxWhatsAppEncodedTextLength}) {
  if (text.isEmpty || maxEncodedLength <= 0) return '';
  if (Uri.encodeComponent(text).length <= maxEncodedLength) return text;
  const ellipsis = '…';
  final ellipsisLen = Uri.encodeComponent(ellipsis).length;
  final pdiLen = Uri.encodeComponent('\u2069').length;
  final buf = StringBuffer();
  var encodedLen = 0;
  var openIsolates = 0;
  for (final rune in text.runes) {
    final ch = String.fromCharCode(rune);
    final chLen = Uri.encodeComponent(ch).length;
    final nextOpen = rune == 0x2066
        ? openIsolates + 1
        : (rune == 0x2069 && openIsolates > 0 ? openIsolates - 1 : openIsolates);
    final reserve = ellipsisLen + (nextOpen > 0 ? pdiLen * nextOpen : 0);
    if (encodedLen + chLen + reserve > maxEncodedLength) break;
    buf.write(ch);
    encodedLen += chLen;
    openIsolates = nextOpen;
  }
  var prefix = buf.toString().trimRight();
  if (openIsolates > 0) prefix = '$prefix${'\u2069' * openIsolates}';
  return prefix.isEmpty ? (ellipsisLen <= maxEncodedLength ? ellipsis : '') : '$prefix$ellipsis';
}
