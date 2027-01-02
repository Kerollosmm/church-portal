import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter/services.dart' show HardwareKeyboard, KeyDownEvent, LogicalKeyboardKey;
import 'package:material_ui/material_ui.dart';

import '../../core/theme.dart';
import '../../domain/coptic_feasts.dart' show copticFastOn;
import '../../domain/occasion_theme.dart' show ThemePalette;
import '../../domain/readings.dart';
import '../widgets/poster_system.dart' show PosterStateCard;
import '../widgets/whatsapp_share_action.dart' show whatsappGreen;

/// Concise fasting status for the slim `/readings` top status line (ADR-226).
({String label, bool isFasting}) formatReadingsFastStatus(
  DateTime date, {
  required bool isAr,
  required String nonFastingLabel,
  required String weeklyFastLabel,
}) {
  final fast = copticFastOn(date);
  if (fast == null) return (label: nonFastingLabel, isFasting: false);
  if (fast.en.contains('weekly')) return (label: weeklyFastLabel, isFasting: true);
  return (label: isAr ? fast.ar : fast.en, isFasting: true);
}

/// Distinct, WCAG AA (>= 4.5:1) color for reading introductions and conclusions,
/// darkened in light themes and lightened in dark themes while staying quieter than body text.
Color readingsNoteColor(OccasionColors pal) {
  final base = pal.dark ? pal.script : pal.goldText;
  return Color.lerp(base, pal.ink, pal.dark ? 0.30 : 0.48)!;
}

/// High-contrast warm dark palette for local `/readings` dark mode (ADR-220; WCAG AA, zero violet).
const OccasionColors kDarkReadingColors = OccasionColors(
  ThemePalette(
    primary: 0xFFE8C47C, onPrimary: 0xFF1A140C, onPrimaryAccent: 0xFF5A1616,
    background: 0xFF141210, surface: 0xFF1E1B18, surfaceAlt: 0xFF2A2520,
    ink: 0xFFF2ECE4, muted: 0xFFC4B9AC, goldText: 0xFFE2BE72, script: 0xFFF09080,
  ),
  key: 'darkReading',
);

/// Clean themed tooltip styling for `/readings` (ADR-226; avoids Material's default grey bar).
TooltipThemeData buildReadingsTooltipTheme(OccasionColors pal) {
  final bg = pal.dark ? pal.surfaceAlt : pal.ink;
  final fg = pal.dark ? pal.ink : pal.background;
  return TooltipThemeData(
    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
    margin: const EdgeInsets.symmetric(horizontal: 12),
    textStyle: TextStyle(fontFamily: AppFonts.body, fontSize: 12.5, fontWeight: FontWeight.w600, color: fg),
    decoration: BoxDecoration(
      color: bg,
      borderRadius: BorderRadius.circular(10),
      border: Border.all(color: pal.dark ? pal.controlBorder : pal.ink),
    ),
  );
}

/// Local [ThemeData] for `/readings` and [ReadingsDatePickerDialog] (ADR-226).
///
/// Wraps local dark reading mode in a full dark [ThemeData] with >= 3:1 focus
/// highlights and dark [OccasionColors] so [EmptyState], [BootSafeSpinner],
/// buttons, and focus rings pass WCAG 2.2 AA contrast.
ThemeData buildReadingsTheme(BuildContext context, OccasionColors pal, {required bool isLocalDark}) {
  final tooltip = buildReadingsTooltipTheme(pal);
  if (!isLocalDark) {
    return Theme.of(context).copyWith(tooltipTheme: tooltip);
  }
  final locale = Localizations.maybeLocaleOf(context) ?? const Locale('ar');
  final darkTheme = buildTheme(locale, palette: pal.palette, key: pal.key);
  return darkTheme.copyWith(
    focusColor: pal.primary.withValues(alpha: 0.45),
    hoverColor: pal.primary.withValues(alpha: 0.14),
    highlightColor: pal.primary.withValues(alpha: 0.22),
    tooltipTheme: tooltip,
  );
}

Widget _buildHorizontalEdgeFade({
  required bool isEnd,
  required OccasionColors pal,
  required Key key,
}) {
  final begin = isEnd ? AlignmentDirectional.centerEnd : AlignmentDirectional.centerStart;
  final end = isEnd ? AlignmentDirectional.centerStart : AlignmentDirectional.centerEnd;
  return PositionedDirectional(
    start: isEnd ? null : 0,
    end: isEnd ? 0 : null,
    top: 0,
    bottom: 0,
    width: 38,
    child: IgnorePointer(
      child: DecoratedBox(
        key: key,
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: begin,
            end: end,
            colors: [
              pal.background,
              pal.background,
              pal.background.withValues(alpha: 0.0),
            ],
            stops: const [0.0, 0.65, 1.0],
          ),
        ),
        child: isEnd
            ? Align(
                alignment: AlignmentDirectional.centerEnd,
                child: Padding(
                  padding: const EdgeInsetsDirectional.only(end: 2),
                  child: ExcludeSemantics(
                    child: Container(
                      width: 26,
                      height: 26,
                      decoration: BoxDecoration(
                        color: pal.surface,
                        shape: BoxShape.circle,
                        border: Border.all(color: pal.controlBorder, width: 1.1),
                      ),
                      alignment: Alignment.center,
                      // Icons.chevron_right_rounded has matchTextDirection: true,
                      // so it points '<' in RTL and '>' in LTR automatically.
                      child: Icon(
                        Icons.chevron_right_rounded,
                        size: 16,
                        color: pal.ink.withValues(alpha: 0.78),
                      ),
                    ),
                  ),
                ),
              )
            : null,
      ),
    ),
  );
}

String _resolveJumpBarActiveId(List<ReadingsOutlineEntry> entries, String? rawId) {
  if (entries.isEmpty) return '';
  if (rawId != null && entries.any((e) => e.id == rawId)) return rawId;
  return entries.first.id;
}

@visibleForTesting
VoidCallback? debugOnReadingsJumpBarStripBuild;

@visibleForTesting
({double progress, Rect fillRect, TextDirection textDirection})? debugInspectProgressHairline(
  CustomPaint paint,
  Size size,
) {
  final painter = paint.painter;
  if (painter is! _ReadingsProgressHairlinePainter) return null;
  return (
    progress: painter.progress,
    fillRect: painter.fillRect(size),
    textDirection: painter.textDirection,
  );
}

class _ReadingsProgressHairlinePainter extends CustomPainter {
  final ValueListenable<double> progressListenable;
  final Color color;
  final TextDirection textDirection;

  _ReadingsProgressHairlinePainter({
    required this.progressListenable,
    required this.color,
    required this.textDirection,
  }) : super(repaint: progressListenable);

  double get progress => progressListenable.value.clamp(0.0, 1.0);

  Rect fillRect(Size size) {
    final width = size.width * progress;
    final left = textDirection == TextDirection.rtl ? size.width - width : 0.0;
    return Rect.fromLTWH(left, 0.0, width, size.height);
  }

  @override
  void paint(Canvas canvas, Size size) {
    final clamped = progress;
    if (clamped <= 0.0 || size.isEmpty) return;
    canvas.drawRect(fillRect(size), Paint()..color = color);
  }

  @override
  bool shouldRepaint(_ReadingsProgressHairlinePainter oldDelegate) =>
      progressListenable != oldDelegate.progressListenable ||
      color != oldDelegate.color ||
      textDirection != oldDelegate.textDirection;
}

/// Pinned horizontal jump bar for Katameros liturgical sections and key sub-readings.
class ReadingsSectionJumpBarDelegate extends SliverPersistentHeaderDelegate {
  final List<ReadingsOutlineEntry> entries;
  final ValueListenable<String?> activeIdListenable;
  final ValueListenable<double>? scrollProgressListenable;
  final OccasionColors pal;
  final bool isAr;
  final String semanticsLabel;
  final double extent;
  final double maxWidth;
  final GlobalKey? barKey;
  final ValueChanged<ReadingsOutlineEntry> onSelect;

  const ReadingsSectionJumpBarDelegate({
    required this.entries,
    required this.activeIdListenable,
    this.scrollProgressListenable,
    required this.pal,
    required this.isAr,
    required this.semanticsLabel,
    required this.extent,
    required this.maxWidth,
    this.barKey,
    required this.onSelect,
  });

  @override
  double get minExtent => extent;

  @override
  double get maxExtent => extent;

  Widget _buildProgressHairline(BuildContext context) {
    final listenable = scrollProgressListenable;
    if (listenable == null) return const SizedBox.shrink();
    final barColor = pal.dark ? pal.primary : pal.goldText;
    final textDirection = Directionality.of(context);
    return Positioned(
      left: 0,
      right: 0,
      bottom: 0,
      height: 2,
      child: RepaintBoundary(
        child: IgnorePointer(
          child: ExcludeSemantics(
            child: SizedBox(
              key: const Key('readingsScrollProgressBar'),
              width: double.infinity,
              height: 2,
              child: CustomPaint(
                key: const Key('readingsScrollProgressFill'),
                painter: _ReadingsProgressHairlinePainter(
                  progressListenable: listenable,
                  color: barColor,
                  textDirection: textDirection,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context, double shrinkOffset, bool overlapsContent) {
    return MediaQuery.withClampedTextScaling(
      maxScaleFactor: 2.0,
      child: Semantics(
        container: true,
        label: semanticsLabel,
        child: KeyedSubtree(
          key: barKey,
          child: Container(
            key: const Key('readingsJumpBar'),
            height: extent,
            decoration: BoxDecoration(
              color: pal.background,
              border: Border(
                bottom: BorderSide(
                  color: overlapsContent ? pal.hairline : Colors.transparent,
                ),
              ),
            ),
            child: Stack(
              children: [
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 2),
                  child: Center(
                    child: ConstrainedBox(
                      constraints: BoxConstraints(maxWidth: maxWidth),
                      child: SizedBox(
                        width: double.infinity,
                        child: ValueListenableBuilder<String?>(
                          valueListenable: activeIdListenable,
                          builder: (context, rawActiveId, _) => _ReadingsJumpBarStrip(
                            entries: entries,
                            activeId: _resolveJumpBarActiveId(entries, rawActiveId),
                            pal: pal,
                            isAr: isAr,
                            onSelect: onSelect,
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
                _buildProgressHairline(context),
              ],
            ),
          ),
        ),
      ),
    );
  }

  @override
  bool shouldRebuild(ReadingsSectionJumpBarDelegate oldDelegate) =>
      entries != oldDelegate.entries ||
      activeIdListenable != oldDelegate.activeIdListenable ||
      scrollProgressListenable != oldDelegate.scrollProgressListenable ||
      pal != oldDelegate.pal ||
      isAr != oldDelegate.isAr ||
      extent != oldDelegate.extent ||
      maxWidth != oldDelegate.maxWidth ||
      barKey != oldDelegate.barKey ||
      semanticsLabel != oldDelegate.semanticsLabel;
}

class _ReadingsJumpBarStrip extends StatefulWidget {
  final List<ReadingsOutlineEntry> entries;
  final String activeId;
  final OccasionColors pal;
  final bool isAr;
  final ValueChanged<ReadingsOutlineEntry> onSelect;

  const _ReadingsJumpBarStrip({
    required this.entries,
    required this.activeId,
    required this.pal,
    required this.isAr,
    required this.onSelect,
  });

  @override
  State<_ReadingsJumpBarStrip> createState() => _ReadingsJumpBarStripState();
}

class _ReadingsJumpBarStripState extends State<_ReadingsJumpBarStrip> {
  final ScrollController _chipScrollController = ScrollController();
  final GlobalKey _viewportKey = GlobalKey();
  final Map<String, GlobalKey> _chipKeys = {};
  bool _showStartFade = false;
  bool _showEndFade = false;

  @override
  void initState() {
    super.initState();
    _chipScrollController.addListener(_updateFades);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _updateFades();
      _scrollActiveChipIntoView(animate: false);
    });
  }

  @override
  void didUpdateWidget(_ReadingsJumpBarStrip oldWidget) {
    super.didUpdateWidget(oldWidget);
    final activeChanged = oldWidget.activeId != widget.activeId;
    final entriesChanged = oldWidget.entries != widget.entries;
    if (!activeChanged && !entriesChanged) return;
    if (entriesChanged) {
      final validIds = {for (final e in widget.entries) e.id};
      _chipKeys.removeWhere((k, _) => !validIds.contains(k));
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _updateFades();
      if (activeChanged) {
        _scrollActiveChipIntoView(animate: true);
      }
    });
  }

  @override
  void dispose() {
    _chipScrollController.removeListener(_updateFades);
    _chipScrollController.dispose();
    super.dispose();
  }

  GlobalKey _keyForChip(String id) => _chipKeys.putIfAbsent(id, GlobalKey.new);

  void _updateFades() {
    if (!mounted || !_chipScrollController.hasClients) return;
    final pos = _chipScrollController.position;
    final canScrollStart = pos.maxScrollExtent > 2.0 && pos.pixels > 2.0;
    final canScrollEnd = pos.maxScrollExtent > 2.0 && pos.pixels < pos.maxScrollExtent - 2.0;
    if (canScrollStart != _showStartFade || canScrollEnd != _showEndFade) {
      setState(() {
        _showStartFade = canScrollStart;
        _showEndFade = canScrollEnd;
      });
    }
  }

  void _scrollActiveChipIntoView({required bool animate}) {
    if (!mounted || !_chipScrollController.hasClients) return;
    final pos = _chipScrollController.position;
    if (pos.maxScrollExtent <= 0) return;
    final chipBox = _chipKeys[widget.activeId]?.currentContext?.findRenderObject() as RenderBox?;
    final listBox = _viewportKey.currentContext?.findRenderObject() as RenderBox?;
    if (chipBox == null || listBox == null || !chipBox.attached || !listBox.attached) return;

    final chipOrigin = chipBox.localToGlobal(Offset.zero, ancestor: listBox);
    final chipCenter = chipOrigin.dx + chipBox.size.width / 2;
    final viewportCenter = listBox.size.width / 2;
    final isRtl = Directionality.of(context) == TextDirection.rtl;
    final delta = isRtl ? (viewportCenter - chipCenter) : (chipCenter - viewportCenter);
    final target = (pos.pixels + delta).clamp(pos.minScrollExtent, pos.maxScrollExtent);
    if ((target - pos.pixels).abs() <= 1.0) return;

    if (animate) {
      _chipScrollController.animateTo(
        target,
        duration: const Duration(milliseconds: 220),
        curve: Curves.easeOutCubic,
      );
    } else {
      _chipScrollController.jumpTo(target);
    }
  }

  Widget _buildChip(ReadingsOutlineEntry entry) {
    final selected = entry.id == widget.activeId;
    final pal = widget.pal;
    return Semantics(
      button: true,
      selected: selected,
      child: KeyedSubtree(
        key: _keyForChip(entry.id),
        child: Center(
          child: Material(
            color: selected ? (pal.barEdge ?? pal.bar) : pal.surface,
            shape: StadiumBorder(
              side: BorderSide(
                color: selected ? pal.selectedChipBorder : pal.controlBorder,
                width: selected ? 1.5 : 1.0,
              ),
            ),
            clipBehavior: Clip.antiAlias,
            child: InkWell(
              key: ValueKey('jumpChip_${entry.id}'),
              onTap: () => widget.onSelect(entry),
              child: ConstrainedBox(
                constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 6),
                  child: Center(
                    widthFactor: 1.0,
                    child: Text(
                      entry.label(widget.isAr),
                      style: TextStyle(
                        fontSize: 14,
                        fontWeight: selected ? FontWeight.w700 : FontWeight.w600,
                        color: selected ? pal.onBar : pal.ink,
                        height: 1.45,
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildEdgeFade({required bool isEnd, required OccasionColors pal}) => _buildHorizontalEdgeFade(
        isEnd: isEnd,
        pal: pal,
        key: Key(isEnd ? 'readingsJumpBarEndFade' : 'readingsJumpBarStartFade'),
      );

  @override
  Widget build(BuildContext context) {
    debugOnReadingsJumpBarStripBuild?.call();
    final pal = widget.pal;
    return Stack(
      key: _viewportKey,
      children: [
        NotificationListener<ScrollMetricsNotification>(
          onNotification: (_) {
            _updateFades();
            return false;
          },
          child: SingleChildScrollView(
            key: const Key('readingsJumpBarScroll'),
            controller: _chipScrollController,
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsetsDirectional.only(end: 36),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                for (var i = 0; i < widget.entries.length; i++) ...[
                  if (i > 0) const SizedBox(width: 8),
                  _buildChip(widget.entries[i]),
                ],
              ],
            ),
          ),
        ),
        if (_showStartFade) _buildEdgeFade(isEnd: false, pal: pal),
        if (_showEndFade) _buildEdgeFade(isEnd: true, pal: pal),
      ],
    );
  }
}

bool _isPassageMenuShortcut(LogicalKeyboardKey key) {
  if (key == LogicalKeyboardKey.contextMenu) return true;
  return key == LogicalKeyboardKey.f10 && HardwareKeyboard.instance.isShiftPressed;
}

bool _isPassageActivateKey(LogicalKeyboardKey key) =>
    key == LogicalKeyboardKey.enter ||
    key == LogicalKeyboardKey.numpadEnter ||
    key == LogicalKeyboardKey.space;

KeyEventResult _handlePassageMenuKey(FocusNode node, KeyEvent event, VoidCallback onMenu) {
  if (event is! KeyDownEvent) return KeyEventResult.ignored;
  final key = event.logicalKey;
  if (_isPassageMenuShortcut(key)) {
    onMenu();
    return KeyEventResult.handled;
  }
  if (node.hasPrimaryFocus && _isPassageActivateKey(key)) {
    onMenu();
    return KeyEventResult.handled;
  }
  return KeyEventResult.ignored;
}

/// Single menu item rendered in `/readings` bottom sheets (`«⋯»` menu and passage menu).
class ReadingsMenuAction {
  final Key key;
  final IconData icon;
  final String label;
  final Color? iconColor;
  final VoidCallback onTap;

  const ReadingsMenuAction({
    required this.key,
    required this.icon,
    required this.label,
    this.iconColor,
    required this.onTap,
  });
}

/// Opens a themed, accessible bottom sheet for `/readings` actions (ADR-226).
void showReadingsActionSheet(
  BuildContext context, {
  required OccasionColors pal,
  required Key sheetKey,
  String? title,
  required List<ReadingsMenuAction> actions,
}) {
  showModalBottomSheet<void>(
    context: context,
    showDragHandle: true,
    backgroundColor: pal.surface,
    builder: (sheetCtx) => Theme(
      data: buildReadingsTheme(sheetCtx, pal, isLocalDark: pal.dark),
      child: _ReadingsActionSheet(pal: pal, sheetKey: sheetKey, title: title, actions: actions),
    ),
  );
}

class _ReadingsActionSheet extends StatelessWidget {
  final OccasionColors pal;
  final Key sheetKey;
  final String? title;
  final List<ReadingsMenuAction> actions;

  const _ReadingsActionSheet({
    required this.pal,
    required this.sheetKey,
    this.title,
    required this.actions,
  });

  Widget _tile(BuildContext ctx, ReadingsMenuAction a) => ListTile(
        key: a.key,
        minTileHeight: 52,
        leading: Icon(a.icon, color: a.iconColor ?? pal.primary),
        title: Text(a.label, style: TextStyle(color: pal.ink, fontWeight: FontWeight.w600)),
        onTap: () {
          Navigator.of(ctx).pop();
          a.onTap();
        },
      );

  @override
  Widget build(BuildContext context) {
    final heading = title;
    return SafeArea(
      child: SingleChildScrollView(
        child: Column(
          key: sheetKey,
          mainAxisSize: MainAxisSize.min,
          children: [
            if (heading != null && heading.isNotEmpty)
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 0, 20, 6),
                child: Align(
                  alignment: AlignmentDirectional.centerStart,
                  child: Text(
                    heading,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontWeight: FontWeight.w800, color: pal.primary),
                  ),
                ),
              ),
            for (final a in actions) _tile(context, a),
            const SizedBox(height: 8),
          ],
        ),
      ),
    );
  }
}

/// Opens a themed compact bottom sheet with WhatsApp, Share, and Copy actions for a reading passage (ADR-226).
void showReadingPassageMenu(
  BuildContext context, {
  required OccasionColors pal,
  required ({String title, String whatsapp, String share, String copy}) labels,
  required ({VoidCallback onWhatsapp, VoidCallback onShare, VoidCallback onCopy}) actions,
}) =>
    showReadingsActionSheet(
      context,
      pal: pal,
      sheetKey: const Key('readingPassageMenu'),
      title: labels.title,
      actions: [
        ReadingsMenuAction(
          key: const Key('passageMenuWhatsappShare'),
          icon: Icons.chat_rounded,
          iconColor: whatsappGreen,
          label: labels.whatsapp,
          onTap: actions.onWhatsapp,
        ),
        ReadingsMenuAction(
          key: const Key('passageMenuShare'),
          icon: Icons.share_rounded,
          label: labels.share,
          onTap: actions.onShare,
        ),
        ReadingsMenuAction(
          key: const Key('passageMenuCopy'),
          icon: Icons.copy_rounded,
          label: labels.copy,
          onTap: actions.onCopy,
        ),
      ],
    );

/// Borderless editorial reading passage with accessible long-press actions menu (ADR-226).
class ReadingPassageCard extends StatelessWidget {
  final ReadingItem item;
  final String formattedRef;
  final OccasionColors pal;
  final bool isAr;
  final ReadingSpacing spacing;
  final String actionsHint;
  final VoidCallback? onOpenMenu;
  final VoidCallback? onTapSurface;
  final Widget? trailingAction;

  const ReadingPassageCard({
    super.key,
    required this.item,
    required this.formattedRef,
    required this.pal,
    required this.isAr,
    this.spacing = ReadingSpacing.paragraph,
    this.actionsHint = '',
    this.onOpenMenu,
    this.onTapSurface,
    this.trailingAction,
  });

  Widget _buildHeader() {
    final headerWrap = Wrap(
      spacing: 10,
      runSpacing: 4,
      alignment: WrapAlignment.spaceBetween,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        Semantics(
          header: true,
          child: Text(
            item.title(isAr),
            style: TextStyle(
              fontSize: 15.5,
              fontWeight: FontWeight.w700,
              color: pal.primary,
            ),
          ),
        ),
        if (formattedRef.isNotEmpty)
          Text(
            formattedRef,
            textDirection: item.isReferenceRtl(isAr) ? TextDirection.rtl : TextDirection.ltr,
            style: TextStyle(
              fontSize: 14,
              fontWeight: FontWeight.w600,
              color: pal.dark ? pal.goldText : readingsNoteColor(pal),
              height: 1.45,
            ),
          ),
      ],
    );
    if (trailingAction == null) return headerWrap;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        Expanded(child: headerWrap),
        trailingAction!,
      ],
    );
  }

  Widget _buildItalicNote(String note, {required bool isRtl}) {
    final cleaned = isRtl ? note.replaceAll(' ،', '،') : note;
    return Padding(
      padding: const EdgeInsets.only(top: 6),
      child: Text(
        cleaned,
        textDirection: isRtl ? TextDirection.rtl : TextDirection.ltr,
        style: TextStyle(
          fontSize: 14,
          fontWeight: FontWeight.w500,
          fontStyle: isRtl ? FontStyle.normal : FontStyle.italic,
          color: pal.dark ? pal.goldText : readingsNoteColor(pal),
          height: 1.55,
        ),
      ),
    );
  }

  TextSpan _verseSpan(ReadingVerse v, TextStyle numStyle, {bool sep = false, bool isRtl = false}) => TextSpan(children: [
        if (sep) const TextSpan(text: ' '),
        if (v.number != null && v.number!.isNotEmpty) TextSpan(text: '${formatVerseNumber(v.number!, arabic: isAr)} ', style: numStyle),
        TextSpan(text: isRtl ? v.text.replaceAll('?', '؟') : v.text),
      ]);

  Widget _buildPassageBody(String rawText) {
    final dir = item.isTextRtl(isAr) ? TextDirection.rtl : TextDirection.ltr;
    final isRtl = dir == TextDirection.rtl;
    final verses = parseReadingVerses(item, isAr: isAr);
    final isLine = spacing == ReadingSpacing.line;
    final bodyStyle = TextStyle(fontSize: 16.5, height: isLine ? 2.1 : 1.9, color: pal.ink);
    final numStyle = TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: pal.dark ? pal.goldText : readingsNoteColor(pal));
    if (!verses.any((v) => v.number != null && v.number!.isNotEmpty) && verses.length <= 1) {
      return Text(isRtl ? rawText.replaceAll('?', '؟') : rawText, textDirection: dir, style: bodyStyle.copyWith(height: isLine ? 2.15 : 1.9));
    }
    if (isLine) {
      return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        for (var i = 0; i < verses.length; i++)
          Padding(
            padding: EdgeInsets.only(bottom: i + 1 < verses.length ? 12 : 0),
            child: Text.rich(TextSpan(style: bodyStyle, children: [_verseSpan(verses[i], numStyle, isRtl: isRtl)]), textDirection: dir),
          ),
      ]);
    }
    return Text.rich(TextSpan(style: bodyStyle, children: [for (var i = 0; i < verses.length; i++) _verseSpan(verses[i], numStyle, sep: i > 0, isRtl: isRtl)]), textDirection: dir);
  }

  Widget _buildReadingSurface(Widget content, {bool focused = false}) {
    final decoration = focused
        ? BoxDecoration(
            borderRadius: BorderRadius.circular(8),
            border: Border.all(color: pal.primary, width: 2.0),
          )
        : BoxDecoration(
            border: Border(bottom: BorderSide(color: pal.hairline.withValues(alpha: 0.6))),
          );
    return Container(
      padding: EdgeInsets.fromLTRB(focused ? 8 : 0, trailingAction != null ? 2 : 12, focused ? 8 : 0, 16),
      decoration: decoration,
      child: content,
    );
  }

  @override
  Widget build(BuildContext context) {
    final ref = item.reference(isAr);
    final intro = item.intro(isAr);
    final text = item.text(isAr);
    final conclusion = item.conclusion(isAr);
    final hasBody = intro.isNotEmpty || text.isNotEmpty || conclusion.isNotEmpty || ref.isNotEmpty;
    final cb = hasBody ? onOpenMenu : null;

    final body = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _buildHeader(),
        if (intro.isNotEmpty) _buildItalicNote(intro, isRtl: item.isIntroRtl(isAr)),
        if (text.isNotEmpty)
          Padding(
            padding: EdgeInsets.only(top: trailingAction != null ? 2 : 10),
            child: _buildPassageBody(text),
          ),
        if (conclusion.isNotEmpty) _buildItalicNote(conclusion, isRtl: item.isConclusionRtl(isAr)),
      ],
    );

    if (cb == null) {
      return _buildReadingSurface(SelectionArea(child: body));
    }

    return Semantics(
      container: true,
      onLongPress: cb,
      onLongPressHint: actionsHint.isEmpty ? null : actionsHint,
      child: Focus(
        onKeyEvent: (node, event) => _handlePassageMenuKey(node, event, cb),
        child: Builder(
          builder: (focusCtx) {
            final focused = Focus.of(focusCtx).hasPrimaryFocus;
            return SelectionArea(
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                excludeFromSemantics: true,
                onTap: onTapSurface,
                onLongPress: cb,
                onSecondaryTap: cb,
                child: _buildReadingSurface(body, focused: focused),
              ),
            );
          },
        ),
      ),
    );
  }
}

/// Compact warm-parchment status card shown when Katameros fails to load or is unavailable.
class ReadingsErrorStatusCard extends StatelessWidget {
  final OccasionColors pal;
  final IconData icon;
  final String message;
  final Widget actions;

  const ReadingsErrorStatusCard({
    super.key,
    required this.pal,
    required this.icon,
    required this.message,
    required this.actions,
  });

  @override
  Widget build(BuildContext context) {
    final isDarkTheme = Theme.of(context).brightness == Brightness.dark;
    final card = PosterStateCard.error(
      key: const Key('readingsErrorStatusCard'),
      icon: icon,
      message: message,
      liveRegion: true,
      actions: actions,
    );
    return pal.dark && !isDarkTheme
        ? Theme(data: buildReadingsTheme(context, pal, isLocalDark: true), child: card)
        : card;
  }
}

/// Button labels and keys for [ReadingsVerseCard] direct sharing controls.
class ReadingsVerseActionConfig {
  final Key shareKey;
  final Key whatsappKey;
  final Key copyKey;
  final String shareLabel;
  final String whatsappLabel;
  final String copyLabel;
  final VoidCallback onShare;
  final VoidCallback onWhatsapp;
  final VoidCallback onCopy;

  const ReadingsVerseActionConfig({
    required this.shareKey,
    required this.whatsappKey,
    required this.copyKey,
    required this.shareLabel,
    required this.whatsappLabel,
    required this.copyLabel,
    required this.onShare,
    required this.onWhatsapp,
    required this.onCopy,
  });
}

/// Warm-parchment Daily Verse card with direct 1-tap Share, WhatsApp, and Copy actions.
class ReadingsVerseCard extends StatelessWidget {
  final OccasionColors pal;
  final String verseText;
  final String formattedRef;
  final TextDirection textDirection;
  final String? heading;
  final ReadingsVerseActionConfig actions;

  const ReadingsVerseCard({
    super.key,
    required this.pal,
    required this.verseText,
    required this.formattedRef,
    required this.textDirection,
    this.heading,
    required this.actions,
  });

  Widget _buildHeading(Color goldAccent) {
    final title = heading;
    if (title == null || title.isEmpty) {
      return Icon(Icons.format_quote_rounded, size: 36, color: pal.primary);
    }
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(Icons.format_quote_rounded, size: 28, color: goldAccent),
        const SizedBox(height: 2),
        Semantics(
          header: true,
          child: Text(
            title,
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: 18,
              fontWeight: FontWeight.w800,
              color: pal.primary,
              height: 1.35,
            ),
          ),
        ),
        const SizedBox(height: 6),
        Container(
          key: const Key('verseHeadingGoldRule'),
          width: 48,
          height: 2,
          decoration: BoxDecoration(
            color: goldAccent,
            borderRadius: BorderRadius.circular(999),
          ),
        ),
      ],
    );
  }

  Widget _buildActionButton({
    required Key key,
    required IconData icon,
    required Color iconColor,
    required Color textColor,
    required String label,
    required VoidCallback onTap,
  }) {
    return OutlinedButton(
      key: key,
      onPressed: onTap,
      style: OutlinedButton.styleFrom(
        foregroundColor: textColor,
        backgroundColor: pal.background,
        side: BorderSide(color: pal.ornamentLine),
        minimumSize: const Size(48, 48),
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
        tapTargetSize: MaterialTapTargetSize.padded,
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Icon(icon, size: 18, color: iconColor),
          const SizedBox(width: 6),
          Flexible(
            child: Text(
              label,
              textAlign: TextAlign.center,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: textColor, height: 1.25),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildActionBar(BuildContext context) {
    final shareBtn = _buildActionButton(
      key: actions.shareKey,
      icon: Icons.share_rounded,
      iconColor: pal.primary,
      textColor: pal.primary,
      label: actions.shareLabel,
      onTap: actions.onShare,
    );
    final whatsappBtn = _buildActionButton(
      key: actions.whatsappKey,
      icon: Icons.chat_rounded,
      iconColor: whatsappGreen,
      textColor: pal.ink,
      label: actions.whatsappLabel,
      onTap: actions.onWhatsapp,
    );
    final copyBtn = _buildActionButton(
      key: actions.copyKey,
      icon: Icons.copy_rounded,
      iconColor: pal.muted,
      textColor: pal.ink,
      label: actions.copyLabel,
      onTap: actions.onCopy,
    );
    return MediaQuery.withClampedTextScaling(
      maxScaleFactor: 2.0,
      child: LayoutBuilder(
        builder: (ctx, constraints) {
          final scale = MediaQuery.textScalerOf(ctx).scale(16) / 16;
          if (constraints.maxWidth >= 300 && scale <= 1.35) {
            return Row(
              children: [
                Expanded(child: shareBtn),
                const SizedBox(width: 8),
                Expanded(child: whatsappBtn),
                const SizedBox(width: 8),
                Expanded(child: copyBtn),
              ],
            );
          }
          return Wrap(
            alignment: WrapAlignment.center,
            spacing: 8,
            runSpacing: 8,
            children: [shareBtn, whatsappBtn, copyBtn],
          );
        },
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final goldAccent = pal.dark ? pal.primary : pal.goldText;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 20),
      decoration: BoxDecoration(
        color: pal.surface,
        borderRadius: BorderRadius.circular(kPanelRadius),
        border: Border.all(color: pal.ornamentLine),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SelectionArea(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                _buildHeading(goldAccent),
                const SizedBox(height: 14),
                Text(
                  verseText,
                  textAlign: TextAlign.center,
                  textDirection: textDirection,
                  style: TextStyle(
                    fontSize: 19,
                    height: 1.9,
                    fontWeight: FontWeight.bold,
                    color: pal.primary,
                  ),
                ),
                if (formattedRef.isNotEmpty) ...[
                  const SizedBox(height: 14),
                  Text(
                    formattedRef,
                    textAlign: TextAlign.center,
                    textDirection: textDirection,
                    style: TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w600,
                      color: pal.goldText,
                      height: 1.45,
                    ),
                  ),
                ],
              ],
            ),
          ),
          const SizedBox(height: 18),
          Container(height: 1, color: pal.ornamentLine),
          const SizedBox(height: 14),
          _buildActionBar(context),
        ],
      ),
    );
  }
}

/// Configuration for [ReadingsEndFooter] labels and actions.
class ReadingsEndFooterConfig {
  final String backToTopLabel;
  final String shareLabel;
  final String dailyVerseLabel;
  final String nextDayLabel;
  final VoidCallback onBackToTop;
  final VoidCallback onShare;
  final VoidCallback onDailyVerse;
  final VoidCallback onNextDay;

  const ReadingsEndFooterConfig({
    required this.backToTopLabel,
    required this.shareLabel,
    required this.dailyVerseLabel,
    required this.nextDayLabel,
    required this.onBackToTop,
    required this.onShare,
    required this.onDailyVerse,
    required this.onNextDay,
  });
}

/// Calm devotional footer rendered at the end of loaded Katameros readings above attribution.
class ReadingsEndFooter extends StatelessWidget {
  final OccasionColors pal;
  final ReadingsEndFooterConfig config;

  const ReadingsEndFooter({
    super.key,
    required this.pal,
    required this.config,
  });

  Widget _footerButton({
    required Key key,
    required IconData icon,
    required String label,
    required VoidCallback onPressed,
    bool emphasize = false,
  }) {
    final fg = emphasize ? pal.primary : pal.ink;
    return OutlinedButton.icon(
      key: key,
      onPressed: onPressed,
      style: OutlinedButton.styleFrom(
        foregroundColor: fg,
        backgroundColor: emphasize ? pal.surfaceAlt : pal.background,
        side: BorderSide(color: emphasize ? pal.controlBorder : pal.ornamentLine),
        minimumSize: const Size(48, 48),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
        tapTargetSize: MaterialTapTargetSize.padded,
      ),
      icon: Icon(icon, size: 18, color: pal.primary),
      label: Text(
        label,
        style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700, color: fg, height: 1.35),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final goldAccent = pal.dark ? pal.primary : pal.goldText;
    return MediaQuery.withClampedTextScaling(
      maxScaleFactor: 2.0,
      child: Padding(
        key: const Key('readingsEndFooter'),
        padding: const EdgeInsets.only(top: 18, bottom: 4),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Center(
              child: Container(
                width: 44,
                height: 2,
                decoration: BoxDecoration(
                  color: goldAccent,
                  borderRadius: BorderRadius.circular(999),
                ),
              ),
            ),
            const SizedBox(height: 16),
            Wrap(
              alignment: WrapAlignment.center,
              spacing: 10,
              runSpacing: 10,
              children: [
                _footerButton(
                  key: const Key('readingsFooterBackToTop'),
                  icon: Icons.arrow_upward_rounded,
                  label: config.backToTopLabel,
                  onPressed: config.onBackToTop,
                ),
                _footerButton(
                  key: const Key('readingsFooterShare'),
                  icon: Icons.share_rounded,
                  label: config.shareLabel,
                  onPressed: config.onShare,
                ),
                _footerButton(
                  key: const Key('readingsFooterDailyVerse'),
                  icon: Icons.format_quote_rounded,
                  label: config.dailyVerseLabel,
                  onPressed: config.onDailyVerse,
                ),
                _footerButton(
                  key: const Key('readingsFooterNextDay'),
                  icon: Icons.calendar_today_rounded,
                  label: config.nextDayLabel,
                  onPressed: config.onNextDay,
                  emphasize: true,
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
