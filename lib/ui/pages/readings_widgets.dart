import 'package:flutter/services.dart' show HardwareKeyboard, KeyDownEvent, LogicalKeyboardKey;
import 'package:material_ui/material_ui.dart';

import '../../core/theme.dart';
import '../../domain/occasion_theme.dart' show ThemePalette;
import '../../domain/readings.dart';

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
    width: 40,
    child: IgnorePointer(
      child: DecoratedBox(
        key: key,
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: begin,
            end: end,
            colors: [
              pal.background,
              pal.background.withValues(alpha: 0.75),
              pal.background.withValues(alpha: 0.0),
            ],
          ),
        ),
      ),
    ),
  );
}

/// Horizontal scrollable strip with bidirectional edge fades matching [_ReadingsJumpBarStrip].
class ReadingsFadeScrollStrip extends StatefulWidget {
  final String keyPrefix;
  final OccasionColors pal;
  final Widget child;

  const ReadingsFadeScrollStrip({
    super.key,
    required this.keyPrefix,
    required this.pal,
    required this.child,
  });

  @override
  State<ReadingsFadeScrollStrip> createState() => _ReadingsFadeScrollStripState();
}

class _ReadingsFadeScrollStripState extends State<ReadingsFadeScrollStrip> {
  final ScrollController _controller = ScrollController();
  bool _showStartFade = false;
  bool _showEndFade = false;

  @override
  void initState() {
    super.initState();
    _controller.addListener(_updateFades);
    WidgetsBinding.instance.addPostFrameCallback((_) => _updateFades());
  }

  @override
  void didUpdateWidget(ReadingsFadeScrollStrip oldWidget) {
    super.didUpdateWidget(oldWidget);
    WidgetsBinding.instance.addPostFrameCallback((_) => _updateFades());
  }

  @override
  void dispose() {
    _controller.removeListener(_updateFades);
    _controller.dispose();
    super.dispose();
  }

  void _updateFades() {
    if (!mounted || !_controller.hasClients) return;
    final pos = _controller.position;
    final canScrollStart = pos.maxScrollExtent > 2.0 && pos.pixels > 2.0;
    final canScrollEnd = pos.maxScrollExtent > 2.0 && pos.pixels < pos.maxScrollExtent - 2.0;
    if (canScrollStart != _showStartFade || canScrollEnd != _showEndFade) {
      setState(() {
        _showStartFade = canScrollStart;
        _showEndFade = canScrollEnd;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final pal = widget.pal;
    return Stack(
      children: [
        NotificationListener<ScrollMetricsNotification>(
          onNotification: (_) {
            _updateFades();
            return false;
          },
          child: SingleChildScrollView(
            key: Key('${widget.keyPrefix}Scroll'),
            controller: _controller,
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsetsDirectional.only(end: 12),
            child: widget.child,
          ),
        ),
        if (_showStartFade)
          _buildHorizontalEdgeFade(isEnd: false, pal: pal, key: Key('${widget.keyPrefix}StartFade')),
        if (_showEndFade)
          _buildHorizontalEdgeFade(isEnd: true, pal: pal, key: Key('${widget.keyPrefix}EndFade')),
      ],
    );
  }
}

/// Pinned horizontal jump bar for Katameros liturgical sections and key sub-readings.
class ReadingsSectionJumpBarDelegate extends SliverPersistentHeaderDelegate {
  final List<ReadingsOutlineEntry> entries;
  final String activeId;
  final OccasionColors pal;
  final bool isAr;
  final String semanticsLabel;
  final double extent;
  final double maxWidth;
  final GlobalKey? barKey;
  final ValueChanged<ReadingsOutlineEntry> onSelect;

  const ReadingsSectionJumpBarDelegate({
    required this.entries,
    required this.activeId,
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

  @override
  Widget build(BuildContext context, double shrinkOffset, bool overlapsContent) {
    return MediaQuery(
      data: MediaQuery.of(context).copyWith(
        textScaler: MediaQuery.textScalerOf(context).clamp(maxScaleFactor: 2.0),
      ),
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
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 3),
            child: Center(
              child: ConstrainedBox(
                constraints: BoxConstraints(maxWidth: maxWidth),
                child: SizedBox(
                  width: double.infinity,
                  child: _ReadingsJumpBarStrip(
                    entries: entries,
                    activeId: activeId,
                    pal: pal,
                    isAr: isAr,
                    onSelect: onSelect,
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  @override
  bool shouldRebuild(ReadingsSectionJumpBarDelegate oldDelegate) =>
      entries != oldDelegate.entries ||
      activeId != oldDelegate.activeId ||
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
            color: selected ? pal.primary : pal.surface,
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
                  padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 5),
                  child: Center(
                    widthFactor: 1.0,
                    child: Text(
                      entry.label(widget.isAr),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: selected ? FontWeight.w700 : FontWeight.w600,
                        color: selected ? pal.onPrimary : pal.ink,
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
            padding: const EdgeInsetsDirectional.only(end: 12),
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

/// Opens a themed compact bottom sheet with Share and Copy actions for a reading passage (ADR-226).
void showReadingPassageMenu(
  BuildContext context, {
  required OccasionColors pal,
  required ({String title, String share, String copy}) labels,
  required ({VoidCallback onShare, VoidCallback onCopy}) actions,
}) {
  showModalBottomSheet<void>(
    context: context,
    showDragHandle: true,
    backgroundColor: pal.surface,
    builder: (sheetCtx) => Theme(
      data: buildReadingsTheme(sheetCtx, pal, isLocalDark: pal.dark),
      child: _ReadingPassageMenuSheet(
        pal: pal,
        labels: labels,
        actions: actions,
      ),
    ),
  );
}

class _ReadingPassageMenuSheet extends StatelessWidget {
  final OccasionColors pal;
  final ({String title, String share, String copy}) labels;
  final ({VoidCallback onShare, VoidCallback onCopy}) actions;

  const _ReadingPassageMenuSheet({
    required this.pal,
    required this.labels,
    required this.actions,
  });

  Widget _tile(BuildContext ctx, Key key, IconData icon, String label, VoidCallback onTap) => ListTile(
        key: key,
        minTileHeight: 52,
        leading: Icon(icon, color: pal.primary),
        title: Text(label, style: TextStyle(color: pal.ink, fontWeight: FontWeight.w600)),
        onTap: () {
          Navigator.of(ctx).pop();
          onTap();
        },
      );

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      child: Column(
        key: const Key('readingPassageMenu'),
        mainAxisSize: MainAxisSize.min,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 6),
            child: Align(
              alignment: AlignmentDirectional.centerStart,
              child: Text(
                labels.title,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontWeight: FontWeight.w800, color: pal.primary),
              ),
            ),
          ),
          _tile(context, const Key('passageMenuShare'), Icons.share_rounded, labels.share, actions.onShare),
          _tile(context, const Key('passageMenuCopy'), Icons.copy_rounded, labels.copy, actions.onCopy),
          const SizedBox(height: 8),
        ],
      ),
    );
  }
}

/// Card displaying a single Katameros reading passage with an accessible long-press actions menu.
class ReadingPassageCard extends StatelessWidget {
  final ReadingItem item;
  final String formattedRef;
  final OccasionColors pal;
  final bool isAr;
  final ReadingSpacing spacing;
  final String actionsHint;
  final VoidCallback? onOpenMenu;

  const ReadingPassageCard({
    super.key,
    required this.item,
    required this.formattedRef,
    required this.pal,
    required this.isAr,
    this.spacing = ReadingSpacing.paragraph,
    this.actionsHint = '',
    this.onOpenMenu,
  });

  Widget _buildHeader() {
    return Wrap(
      spacing: 8,
      runSpacing: 6,
      alignment: WrapAlignment.spaceBetween,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        Semantics(
          header: true,
          child: Text(
            item.title(isAr),
            style: TextStyle(
              fontSize: 14.5,
              fontWeight: FontWeight.bold,
              color: pal.primary,
            ),
          ),
        ),
        if (formattedRef.isNotEmpty)
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 3),
            decoration: BoxDecoration(
              color: pal.surfaceAlt,
              borderRadius: BorderRadius.circular(999),
            ),
            child: Text(
              formattedRef,
              textDirection: item.isReferenceRtl(isAr) ? TextDirection.rtl : TextDirection.ltr,
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w600,
                color: pal.ink,
              ),
            ),
          ),
      ],
    );
  }

  Widget _buildItalicNote(String note, {required bool isRtl}) {
    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: Text(
        note,
        textDirection: isRtl ? TextDirection.rtl : TextDirection.ltr,
        style: TextStyle(
          fontSize: 13,
          fontStyle: FontStyle.italic,
          color: pal.muted,
          height: 1.4,
        ),
      ),
    );
  }

  TextSpan _verseSpan(ReadingVerse v, TextStyle numStyle, {bool sep = false}) => TextSpan(children: [
        if (sep) const TextSpan(text: ' '),
        if (v.number != null && v.number!.isNotEmpty) TextSpan(text: '${formatVerseNumber(v.number!, arabic: isAr)} ', style: numStyle),
        TextSpan(text: v.text),
      ]);

  Widget _buildPassageBody(String rawText) {
    final dir = item.isTextRtl(isAr) ? TextDirection.rtl : TextDirection.ltr;
    final verses = parseReadingVerses(item, isAr: isAr);
    final isLine = spacing == ReadingSpacing.line;
    final bodyStyle = TextStyle(fontSize: 15.5, height: isLine ? 2.05 : 1.85, color: pal.ink);
    final numStyle = TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: pal.goldText);
    if (!verses.any((v) => v.number != null && v.number!.isNotEmpty) && verses.length <= 1) {
      return Text(rawText, textDirection: dir, style: bodyStyle.copyWith(height: isLine ? 2.1 : 1.85));
    }
    if (isLine) {
      return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        for (var i = 0; i < verses.length; i++)
          Padding(
            padding: EdgeInsets.only(bottom: i + 1 < verses.length ? 12 : 0),
            child: Text.rich(TextSpan(style: bodyStyle, children: [_verseSpan(verses[i], numStyle)]), textDirection: dir),
          ),
      ]);
    }
    return Text.rich(TextSpan(style: bodyStyle, children: [for (var i = 0; i < verses.length; i++) _verseSpan(verses[i], numStyle, sep: i > 0)]), textDirection: dir);
  }

  Widget _buildCardSurface(Widget content, {bool focused = false}) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      decoration: BoxDecoration(
        color: pal.surface,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: focused ? pal.primary : pal.controlBorder,
          width: focused ? 2.0 : 1.0,
        ),
      ),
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
            padding: const EdgeInsets.only(top: 8),
            child: _buildPassageBody(text),
          ),
        if (conclusion.isNotEmpty) _buildItalicNote(conclusion, isRtl: item.isConclusionRtl(isAr)),
      ],
    );

    if (cb == null) {
      return _buildCardSurface(SelectionArea(child: body));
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
                onLongPress: cb,
                onSecondaryTap: cb,
                child: _buildCardSurface(body, focused: focused),
              ),
            );
          },
        ),
      ),
    );
  }
}
