import 'package:flutter/gestures.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/launch.dart';
import '../../core/theme.dart';
import '../../domain/bidi.dart' show formatWesternBidi, ltrIsolate, stripBidiMarks;
import '../../domain/rules.dart' show normalizeDigits;
import '../../domain/simple_markdown.dart';
import 'poster_system.dart' show FocusRingInkWell;

/// Renders the assistant's reply as the safe Markdown subset of
/// `parseSimpleMarkdown` (ADR-030): bold, italics, bullet / numbered lists and
/// links. Never renders HTML or images. Links open only when
/// `safeLinkTarget` accepted them (http(s), tel:, internal routes); any other
/// link stays plain, untappable text. Text direction is RTL when the visible
/// text starts with an RTL character or contains Arabic letters, so an Arabic
/// reply is RTL even in the English UI or when prefixed with a Latin label or
/// URL.
/// Inline links are underlined in `pal.primary`; unique safe links also render
/// as clearly tappable `>= 48x48` action pills below the `SelectionArea` so
/// mobile visitors can tap them reliably without fighting text selection.
class SafeMarkdown extends StatefulWidget {
  @visibleForTesting
  static int debugParseCount = 0;

  final String data;
  final TextStyle style;
  final bool westernBidi;
  const SafeMarkdown(this.data, {super.key, required this.style, this.westernBidi = false});

  @override
  State<SafeMarkdown> createState() => _SafeMarkdownState();
}

typedef _SafeLinkEntry = ({String target, String label});

final _hasThreeDigitsRe = RegExp(r'(?:[0-9٠-٩].*){3}');
final _westernBidiTokenRe = RegExp(
  r'\u2066([^\u2069]*)\u2069|\+?[0-9٠-٩۰-۹]+(?:[:./\-–—][0-9٠-٩۰-۹]+|[\s\-][0-9٠-٩۰-۹]+)*',
);

class _SafeMarkdownState extends State<SafeMarkdown> {
  final List<TapGestureRecognizer> _recognizers = [];
  late List<MdBlock> _blocks;
  late TextDirection _dir;
  late List<_SafeLinkEntry> _links;
  late List<List<TapGestureRecognizer?>> _spanRecognizers;

  @override
  void initState() {
    super.initState();
    _rebuildParsedState();
  }

  @override
  void didUpdateWidget(covariant SafeMarkdown oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.data != widget.data) {
      _rebuildParsedState();
    }
  }

  void _rebuildParsedState() {
    _clearRecognizers();
    assert(() {
      SafeMarkdown.debugParseCount++;
      return true;
    }());
    _blocks = parseSimpleMarkdown(widget.data);
    final visibleText = _blocks.map((b) => b.plainText).join('\n');
    _dir = prefersRtlDirection(visibleText) ? TextDirection.rtl : TextDirection.ltr;
    _links = _collectUniqueLinks(_blocks);
    _spanRecognizers = [
      for (final b in _blocks)
        [
          for (final s in b.spans) _createRecognizer(s.link),
        ],
    ];
  }

  TapGestureRecognizer? _createRecognizer(String? link) {
    final safe = link == null ? null : safeLinkTarget(link);
    if (safe == null) return null;
    final t = TapGestureRecognizer()..onTap = () => _open(safe);
    _recognizers.add(t);
    return t;
  }

  void _clearRecognizers() {
    for (final r in _recognizers) {
      r.dispose();
    }
    _recognizers.clear();
  }

  @override
  void dispose() {
    _clearRecognizers();
    super.dispose();
  }

  void _open(String target) {
    if (!mounted) return;
    final safe = safeLinkTarget(target);
    if (safe == null) return;
    if (safe.startsWith('/')) {
      final router = GoRouter.maybeOf(context);
      if (router != null) {
        router.go(safe);
        return;
      }
    }
    openUrl(safe);
  }

  List<_SafeLinkEntry> _collectUniqueLinks(List<MdBlock> blocks) {
    final seen = <String>{};
    final finished = <String>{};
    final bufByTarget = <String, StringBuffer>{};
    final order = <String>[];
    for (final b in blocks) {
      String? activeTarget;
      for (final s in b.spans) {
        final raw = s.link;
        final safe = raw == null ? null : safeLinkTarget(raw);
        if (safe == null) {
          if (activeTarget != null) finished.add(activeTarget);
          activeTarget = null;
          continue;
        }
        if (activeTarget != safe) {
          if (activeTarget != null) finished.add(activeTarget);
          activeTarget = safe;
          if (seen.add(safe)) {
            order.add(safe);
            bufByTarget[safe] = StringBuffer();
          }
        }
        if (!finished.contains(safe)) {
          bufByTarget[safe]!.write(s.text);
        }
      }
      if (activeTarget != null) finished.add(activeTarget);
    }
    return [
      for (final target in order)
        if ((bufByTarget[target]?.toString().trim() ?? '').isNotEmpty)
          (target: target, label: bufByTarget[target]!.toString().trim()),
    ];
  }

  String _formatText(String text, TextDirection dir) {
    if (!widget.westernBidi || text.isEmpty) return text;
    if (dir == TextDirection.rtl) {
      return text.replaceAllMapped(_westernBidiTokenRe, (m) => formatWesternBidi(m[1] ?? m[0]!));
    }
    return normalizeDigits(text);
  }

  InlineSpan _span(MdInline r, TapGestureRecognizer? rec, Color linkColor, TextDirection dir) {
    var style = TextStyle(
      fontWeight: r.bold ? FontWeight.w700 : null,
      fontStyle: r.italic ? FontStyle.italic : null,
    );
    if (rec != null) {
      style = style.copyWith(
        color: linkColor,
        fontWeight: r.bold ? FontWeight.w700 : FontWeight.w600,
        decoration: TextDecoration.underline,
        decorationColor: linkColor,
      );
    }
    return TextSpan(
      text: _formatText(r.text, dir),
      style: style,
      recognizer: rec,
      mouseCursor: rec == null ? null : SystemMouseCursors.click,
    );
  }

  String _pillLabel(_SafeLinkEntry entry, TextDirection dir) {
    final target = entry.target;
    if (target.toLowerCase().startsWith('tel:')) {
      final number = target.substring(4).trim();
      final cleanLabel = stripBidiMarks(entry.label).trim();
      final iso = widget.westernBidi ? formatWesternBidi : ltrIsolate;
      if (_hasThreeDigitsRe.hasMatch(cleanLabel)) return iso(cleanLabel);
      return '$cleanLabel · ${iso(number)}';
    }
    return _formatText(entry.label, dir);
  }

  (IconData leading, IconData? trailing) _pillIcons(String target) {
    final lower = target.toLowerCase();
    if (lower.startsWith('tel:')) return (Icons.call_rounded, null);
    if (lower.startsWith('/')) {
      final icon = switch (lower) {
        final p when p.startsWith('/readings') => Icons.menu_book_rounded,
        final p when p.startsWith('/mass-schedule') => Icons.access_time_filled_rounded,
        final p when p.startsWith('/contact') => Icons.mail_outline_rounded,
        final p when p.startsWith('/donations') => Icons.card_giftcard_rounded,
        _ => Icons.arrow_forward_rounded,
      };
      return (icon, icon == Icons.arrow_forward_rounded ? null : Icons.arrow_forward_rounded);
    }
    final uri = Uri.tryParse(target);
    final host = uri?.host.toLowerCase() ?? '';
    if (host == 'whatsapp.com' || host.endsWith('.whatsapp.com') || host == 'wa.me') {
      return (Icons.chat_rounded, Icons.open_in_new_rounded);
    }
    if (host.contains('facebook.com') || host == 'fb.com') {
      return (Icons.public_rounded, Icons.open_in_new_rounded);
    }
    if (host.contains('youtube.com') || host == 'youtu.be') {
      return (Icons.play_circle_outline_rounded, Icons.open_in_new_rounded);
    }
    if (host.contains('maps.google.') || host == 'maps.app.goo.gl' || (host.contains('google.') && uri!.path.contains('/maps'))) {
      return (Icons.place_outlined, Icons.open_in_new_rounded);
    }
    return (Icons.link_rounded, Icons.open_in_new_rounded);
  }

  Widget _buildLinkPill(BuildContext context, int index, _SafeLinkEntry entry, TextDirection dir) {
    final pal = context.pal;
    final poster = pal.poster;
    final (leading, trailing) = _pillIcons(entry.target);
    final iconColor = pal.dark ? pal.goldText : pal.primary;
    final bg = pal.dark ? pal.surfaceAlt : pal.surface;
    final border = pal.dark ? pal.controlBorder : poster.goldBorder;
    final radius = BorderRadius.circular(999);
    final label = _pillLabel(entry, dir);
    final lowerTarget = entry.target.toLowerCase();
    final isExternal = lowerTarget.startsWith('http://') || lowerTarget.startsWith('https://');
    return Semantics(
      link: !lowerTarget.startsWith('tel:'),
      button: true,
      child: Material(
        color: bg,
        shape: RoundedRectangleBorder(
          borderRadius: radius,
          side: BorderSide(color: border, width: 1.1),
        ),
        clipBehavior: Clip.antiAlias,
        child: FocusRingInkWell(
          inkWellKey: Key('safeMarkdownLink_$index'),
          onTap: () => _open(entry.target),
          mouseCursor: SystemMouseCursors.click,
          borderRadius: radius,
          focusBorderColor: iconColor,
          child: ConstrainedBox(
            constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  ExcludeSemantics(child: Icon(leading, size: 18, color: iconColor)),
                  const SizedBox(width: 7),
                  Flexible(
                    child: Text(
                      label,
                      softWrap: true,
                      style: TextStyle(
                        fontFamily: AppFonts.body,
                        fontSize: 13.5,
                        fontWeight: FontWeight.w600,
                        color: poster.parchmentInk,
                        height: 1.35,
                      ),
                    ),
                  ),
                  if (trailing != null) ...[
                    const SizedBox(width: 6),
                    ExcludeSemantics(
                      child: Icon(
                        trailing,
                        size: isExternal ? 15 : 16,
                        color: poster.parchmentMuted,
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final pal = context.pal;
    final linkColor = pal.dark ? pal.goldText : pal.primary;
    final children = <Widget>[];
    for (var i = 0; i < _blocks.length; i++) {
      final b = _blocks[i];
      final recs = _spanRecognizers[i];
      final text = Text.rich(
        TextSpan(children: [
          for (var j = 0; j < b.spans.length; j++) _span(b.spans[j], recs[j], linkColor, _dir),
        ]),
        style: widget.style,
      );
      final gap = i == 0 ? 0.0 : (b.kind == MdBlockKind.paragraph || b.kind == MdBlockKind.heading ? 8.0 : 4.0);
      if (b.kind == MdBlockKind.bullet || b.kind == MdBlockKind.numbered) {
        children.add(Padding(
          padding: EdgeInsetsDirectional.only(top: gap, start: 4.0 + b.indent * 16),
          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            ConstrainedBox(
              constraints: BoxConstraints(minWidth: b.kind == MdBlockKind.bullet ? 16 : 24),
              child: Padding(
                padding: const EdgeInsetsDirectional.only(end: 6),
                child: Text(b.kind == MdBlockKind.bullet ? '•' : _formatText(b.marker, _dir), style: widget.style),
              ),
            ),
            Expanded(child: text),
          ]),
        ));
      } else {
        children.add(Padding(padding: EdgeInsets.only(top: gap), child: text));
      }
    }
    return Directionality(
      textDirection: _dir,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          SelectionArea(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: children),
          ),
          if (_links.isNotEmpty) ...[
            const SizedBox(height: 10),
            Wrap(
              key: const Key('safeMarkdownLinksBar'),
              spacing: 8,
              runSpacing: 8,
              children: [
                for (var i = 0; i < _links.length; i++) _buildLinkPill(context, i, _links[i], _dir),
              ],
            ),
          ],
        ],
      ),
    );
  }
}
