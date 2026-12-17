// ignore: unnecessary_import
import 'package:flutter/rendering.dart' show ScrollCacheExtent;
import 'package:flutter/scheduler.dart' show SchedulerBinding;
import 'package:flutter/semantics.dart' show SemanticsRole;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/document_lang.dart';
import '../../core/document_title.dart';
import '../../core/l10n.dart';
import '../../core/launch.dart';
import '../../core/theme.dart';
import '../../data/readings_store.dart';
import '../../domain/cairo_time.dart';
import '../../domain/coptic_calendar.dart';
import '../../domain/daily_verse.dart';
import '../../domain/readings.dart';
import '../../domain/season_verses.dart';
import '../../domain/share.dart';
import '../../domain/time_format.dart';
import '../../state/providers.dart';
import '../../state/readings_providers.dart';
import '../widgets/cards.dart' show EdgeAccent, whatsappGreen;
import '../widgets/common.dart' show BootSafeSpinner, EmptyState, SkeletonList;
import 'readings_date_picker.dart' deferred as date_picker;
import 'readings_widgets.dart';

export '../../domain/readings.dart' show formatBidiScriptureRef;

@visibleForTesting
Future<void> preloadReadingsDatePickerForTest() => date_picker.loadLibrary();

/// Max reading column width on desktop/tablet screens (comfortable reading measure).
const double kReadingsMaxWidth = 800;

/// Deferred-chunk strings for [ReadingsPage] (keeps `main.dart.js` unchanged).
const Map<String, List<String>> readingsPageStrings = {
  'readingsNotAvailable': [
    'قراءات هذا اليوم غير متوفرة حاليًا.',
    'Readings for this date are not available right now.',
  ],
  'readingsInvalidDate': [
    'التاريخ المطلوب غير صحيح.',
    'The requested date is invalid.',
  ],
  'readingsNetworkError': [
    'تعذّر تحميل قراءات هذا اليوم — اتصل بالإنترنت وحاول مجددًا',
    'Could not load readings for this day. Connect to the internet and try again.',
  ],
  'readingsGoToToday': ['العودة إلى اليوم', 'Go to today'],
  'readingsToday': ['اليوم', 'Today'],
  'tomorrowReadings': ['قراءات الغد', "Tomorrow's readings"],
  'readingsPickDate': ['اختر يومًا', 'Pick a date'],
  'readingsRetry': ['إعادة المحاولة', 'Retry'],
  'passageCopyFailed': [
    'تعذّر النسخ تلقائيًا. يمكنك تحديد النص ونسخه يدويًا.',
    'Could not copy automatically. You can select and copy the text manually.',
  ],
  'readingsVerseOfDay': ['آية اليوم', 'Verse of the day'],
  'readingsTodayTitle': ['قراءات اليوم', "Today's readings"],
  'readingsPrevDay': ['اليوم السابق', 'Previous day'],
  'readingsNextDay': ['اليوم التالي', 'Next day'],
  'readingsTabKatameros': ['القطمارس', 'Katameros'],
  'readingsTabVerse': ['آية اليوم', 'Daily Verse'],
  'readingsShare': ['مشاركة', 'Share'],
  'readingsSmallerText': ['تصغير الخط', 'Smaller text'],
  'readingsLargerText': ['تكبير الخط', 'Larger text'],
  'readingsResetText': ['إعادة ضبط حجم الخط', 'Reset text size'],
  'readingsLoading': ['جارٍ تحميل القراءات', 'Loading readings'],
  'readingsCommemoration': ['مناسبة اليوم', "Today's Commemoration"],
  'readingsNoVerseForDay': [
    'لا توجد آية محددة لهذا اليوم',
    'No verse available for this day',
  ],
  'readingsShareVerse': ['مشاركة الآية', 'Share verse'],
  'readingsJumpBarLabel': ['الانتقال السريع للقراءات', 'Jump to reading section'],
  'readingsDarkMode': ['الوضع الليلي للقراءة', 'Dark reading mode'],
  'readingsLightMode': ['الوضع النهاري للقراءة', 'Light reading mode'],
  'readingsLineSpacing': ['عرض الآيات في أسطر منفصلة', 'Line-by-line verse spacing'],
  'readingsParagraphSpacing': ['عرض الآيات كفقرة متصلة', 'Paragraph verse spacing'],
  'readingsCollapseAll': ['طي الكل', 'Collapse all'],
  'readingsExpandAll': ['توسيع الكل', 'Expand all'],
  'readingsCollapseShort': ['طي الكل', 'Collapse'],
  'readingsExpandShort': ['توسيع', 'Expand'],
  'readingsLinesShort': ['أسطر', 'Lines'],
  'readingsParagraphShort': ['فقرة', 'Paragraph'],
  'readingsDarkShort': ['ليلي', 'Dark'],
  'readingsLightShort': ['نهاري', 'Light'],
  'readingsPassageActionsHint': ['اضغط مطولاً للمشاركة أو النسخ', 'Long-press to share or copy'],
};

enum _ReadingsErrorKind { notAvailable, networkError }

sealed class _KatamerosItem {
  final Key key;
  const _KatamerosItem(this.key);

  String? get anchorId => null;
}

class _CommemorationItem extends _KatamerosItem {
  final String title;
  const _CommemorationItem(this.title) : super(const ValueKey('commemoration_item'));
}

class _SectionHeaderItem extends _KatamerosItem {
  final String sectionKey;
  final ReadingsSection section;
  final int readingCount;
  final bool isCollapsed;
  @override
  final String? anchorId;
  _SectionHeaderItem(this.sectionKey, this.section, {this.anchorId, this.readingCount = 0, this.isCollapsed = false})
      : super(ValueKey('section_$sectionKey'));
}

class _ReadingCardItem extends _KatamerosItem {
  final String sectionKey;
  final int readingIndex;
  final ReadingItem reading;
  @override
  final String anchorId;
  _ReadingCardItem(
    this.sectionKey,
    this.readingIndex,
    this.reading, {
    required this.anchorId,
  }) : super(ValueKey('reading_${sectionKey}_$readingIndex'));
}

class _AttributionItem extends _KatamerosItem {
  const _AttributionItem() : super(const ValueKey('attribution_item'));
}

/// Reading screen for the day's Verse of the Day and Katameros readings (`/readings/:date`, ADR-058).
///
/// Operates offline from the cached JSON (`ReadingsStore`), provides font-size
/// scaling (A- / A+), day switcher, and responsive tabs for verse / Katameros.
class ReadingsPage extends ConsumerStatefulWidget {
  final String dateIso;
  final String? initialTab;
  final ReadingsStore? store;

  const ReadingsPage({
    super.key,
    required this.dateIso,
    this.initialTab,
    this.store,
  });

  @override
  ConsumerState<ReadingsPage> createState() => _ReadingsPageState();
}

class _ReadingsPageState extends ConsumerState<ReadingsPage> {
  late DateTime _currentDate;
  late bool _dateValid;
  int _selectedTab = 0; // 0 = katameros, 1 = verse
  bool _isLoading = true;
  DayReadings? _readings;
  _ReadingsErrorKind? _errorKind;
  late ReadingsStore _store;
  final ScrollController _scrollController = ScrollController();
  final GlobalKey _jumpBarKey = GlobalKey();
  final GlobalKey _scrollViewKey = GlobalKey();
  final Map<String, GlobalKey> _anchorKeys = {};
  List<ReadingsOutlineEntry> _currentOutline = const [];
  double _currentJumpBarExtent = 58.0;
  String? _activeOutlineId;
  int _jumpGeneration = 0;
  bool _isProgrammaticJump = false;
  bool _outlineSyncScheduled = false;
  double _scrollAccumulator = 0.0;
  final Set<String> _collapsedSections = {};

  @override
  void initState() {
    super.initState();
    _store = widget.store ?? ref.read(readingsStoreProvider);
    final parsed = _tryParseIsoDate(widget.dateIso);
    _dateValid = parsed != null;
    _currentDate = parsed ?? _todayCairoDate();
    if (widget.initialTab == 'verse') {
      _selectedTab = 1;
    } else {
      _selectedTab = 0;
    }
    _loadReadings();
  }

  @override
  void didUpdateWidget(ReadingsPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    var storeChanged = false;
    if (!identical(oldWidget.store, widget.store)) {
      _store = widget.store ?? ref.read(readingsStoreProvider);
      storeChanged = true;
    }
    if (oldWidget.dateIso != widget.dateIso || storeChanged) {
      final parsed = _tryParseIsoDate(widget.dateIso);
      _dateValid = parsed != null;
      _currentDate = parsed ?? _todayCairoDate();
      _resetScroll(postFrame: true);
      _loadReadings();
    }
    if (oldWidget.initialTab != widget.initialTab) {
      final newTab = widget.initialTab == 'verse' ? 1 : 0;
      if (_selectedTab != newTab) {
        if (newTab == 1) {
          _resetFocusPostFrame();
        }
        _selectedTab = newTab;
      }
    }
  }

  @override
  void dispose() {
    _scrollController.dispose();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      try {
        ref.read(readerFocusModeProvider.notifier).setFocus(false);
      } catch (_) {}
    });
    super.dispose();
  }

  void _resetFocusPostFrame() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        ref.read(readerFocusModeProvider.notifier).setFocus(false);
      }
    });
  }

  void _resetScroll({bool postFrame = false}) {
    _scrollAccumulator = 0.0;
    _jumpGeneration++;
    _isProgrammaticJump = false;
    _outlineSyncScheduled = false;
    _activeOutlineId = null;
    _anchorKeys.clear();
    _collapsedSections.clear();
    if (postFrame) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        if (_scrollController.hasClients) {
          _scrollController.jumpTo(0.0);
        }
        ref.read(readerFocusModeProvider.notifier).setFocus(false);
      });
      return;
    }
    if (_scrollController.hasClients) {
      _scrollController.jumpTo(0.0);
    }
    ref.read(readerFocusModeProvider.notifier).setFocus(false);
  }

  GlobalKey _anchorKeyFor(String id) => _anchorKeys.putIfAbsent(id, GlobalKey.new);

  double _jumpBarBottomY() {
    final barBox = _jumpBarKey.currentContext?.findRenderObject() as RenderBox?;
    if (barBox != null && barBox.attached && barBox.hasSize) {
      return barBox.localToGlobal(Offset.zero).dy + barBox.size.height;
    }
    final viewBox = _scrollViewKey.currentContext?.findRenderObject() as RenderBox?;
    if (viewBox != null && viewBox.attached && viewBox.hasSize) {
      return viewBox.localToGlobal(Offset.zero).dy + _currentJumpBarExtent;
    }
    return _currentJumpBarExtent;
  }

  Future<void> _alignAnchorBelowJumpBar(GlobalKey key, int gen) async {
    for (var pass = 0; pass < 2; pass++) {
      if (!mounted || gen != _jumpGeneration || !_scrollController.hasClients) return;
      final box = key.currentContext?.findRenderObject() as RenderBox?;
      if (box == null || !box.attached || !box.hasSize) return;
      final desiredTop = _jumpBarBottomY() + 8.0;
      final delta = box.localToGlobal(Offset.zero).dy - desiredTop;
      if (delta.abs() <= 2.0) return;
      final pos = _scrollController.position;
      final target = (pos.pixels + delta).clamp(pos.minScrollExtent, pos.maxScrollExtent);
      if ((target - pos.pixels).abs() <= 1.0) return;
      await _scrollController.animateTo(
        target,
        duration: Duration(milliseconds: pass == 0 ? 260 : 120),
        curve: Curves.easeOutCubic,
      );
      await SchedulerBinding.instance.endOfFrame;
    }
  }

  (int?, int?) _mountedIndexRange(List<_KatamerosItem> items) {
    int? first, last;
    for (var i = 0; i < items.length; i++) {
      final id = items[i].anchorId;
      if (id != null && _anchorKeys[id]?.currentContext != null) { first ??= i; last = i; }
    }
    return (first, last);
  }

  double _nextJumpOffset(ScrollPosition cur, List<_KatamerosItem> items, int targetIndex, (double, double) state) {
    final (firstM, lastM) = _mountedIndexRange(items);
    final minStep = cur.viewportDimension * 0.85;
    if (lastM != null && lastM < targetIndex) {
      final rem = (items.length - 1 - lastM).clamp(1, items.length);
      final jump = (cur.maxScrollExtent - cur.pixels) * ((targetIndex - lastM) / rem).clamp(0.0, 1.0);
      return cur.pixels + (jump > minStep ? jump : minStep);
    }
    if (firstM != null && firstM > targetIndex) {
      final span = cur.pixels - state.$1;
      return cur.pixels - (span > minStep * 2 ? span * 0.5 : minStep);
    }
    return cur.pixels + minStep * state.$2;
  }

  Future<void> _jumpToEntry(ReadingsOutlineEntry entry, List<_KatamerosItem> items) async {
    final gen = ++_jumpGeneration;
    _isProgrammaticJump = true;
    if (_collapsedSections.contains(entry.sectionAnchorId)) {
      setState(() => _collapsedSections.remove(entry.sectionAnchorId));
      await SchedulerBinding.instance.endOfFrame;
      if (!mounted || gen != _jumpGeneration) return;
      if (_readings != null) items = _buildKatamerosItems(_readings!, context.isAr);
    }
    if (_activeOutlineId != entry.id) setState(() => _activeOutlineId = entry.id);
    var aligned = false;
    try {
      final key = _anchorKeyFor(entry.id);
      if (key.currentContext != null) { await _alignAnchorBelowJumpBar(key, gen); aligned = true; return; }
      final targetIndex = items.indexWhere((it) => it.anchorId == entry.id);
      if (targetIndex < 0 || !_scrollController.hasClients) return;

      final pos = _scrollController.position;
      var low = pos.minScrollExtent, lastDir = 1.0;
      if (pos.maxScrollExtent > 0) {
        _scrollController.jumpTo((pos.maxScrollExtent * (targetIndex / items.length)).clamp(low, pos.maxScrollExtent));
        await SchedulerBinding.instance.endOfFrame;
        if (!mounted || gen != _jumpGeneration) return;
      }

      for (var step = 0; step < 24; step++) {
        if (key.currentContext?.mounted ?? false) { await _alignAnchorBelowJumpBar(key, gen); aligned = true; return; }
        if (!_scrollController.hasClients) return;
        final cur = _scrollController.position;
        final next = _nextJumpOffset(cur, items, targetIndex, (low, lastDir)).clamp(cur.minScrollExtent, cur.maxScrollExtent);
        if ((next - cur.pixels).abs() < 1.0) break;
        if (next > cur.pixels) low = cur.pixels;
        lastDir = next > cur.pixels ? 1.0 : -1.0;
        _scrollController.jumpTo(next);
        await SchedulerBinding.instance.endOfFrame;
        if (!mounted || gen != _jumpGeneration) return;
      }
      if ((key.currentContext?.mounted ?? false) && gen == _jumpGeneration) {
        await _alignAnchorBelowJumpBar(key, gen);
        aligned = true;
      }
    } finally {
      if (gen == _jumpGeneration) {
        _isProgrammaticJump = false;
        if (!aligned && mounted) _syncActiveOutlineFromScroll();
      }
    }
  }

  void _scheduleOutlineSync() {
    if (_isProgrammaticJump || _outlineSyncScheduled || _readings == null) return;
    _outlineSyncScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _outlineSyncScheduled = false;
      if (!mounted || _isProgrammaticJump || _selectedTab != 0) return;
      _syncActiveOutlineFromScroll();
    });
  }

  void _syncActiveOutlineFromScroll() {
    final outline = _currentOutline;
    if (outline.length < 2 || !_scrollController.hasClients) return;
    final scrollOffset = _scrollController.position.pixels;
    final anchorTops = <String, double>{};
    if (scrollOffset > 24.0) {
      for (final entry in outline) {
        final box = _anchorKeys[entry.id]?.currentContext?.findRenderObject() as RenderBox?;
        if (box != null && box.attached && box.hasSize) {
          anchorTops[entry.id] = box.localToGlobal(Offset.zero).dy;
        }
      }
    }
    final nextId = resolveActiveReadingsOutlineId(
      outline: outline,
      anchorTops: anchorTops,
      thresholdY: _jumpBarBottomY() + 16.0,
      scrollOffset: scrollOffset,
    );
    if (nextId != null && nextId != _activeOutlineId) {
      setState(() => _activeOutlineId = nextId);
    }
  }

  bool _onScrollNotification(ScrollUpdateNotification n) {
    if (_selectedTab != 0 || n.metrics.axis != Axis.vertical) return false;
    if (_isProgrammaticJump) return false;
    _scheduleOutlineSync();
    final offset = n.metrics.pixels;
    if (offset <= 24.0) {
      _scrollAccumulator = 0.0;
      ref.read(readerFocusModeProvider.notifier).setFocus(false);
      return false;
    }
    final dy = n.scrollDelta ?? 0.0;
    if (dy > 0) {
      // Scrolling down (reading forward)
      if (_scrollAccumulator < 0) _scrollAccumulator = 0;
      _scrollAccumulator += dy;
      if (_scrollAccumulator >= 40.0 && offset >= 60.0) {
        ref.read(readerFocusModeProvider.notifier).setFocus(true);
      }
    } else if (dy < 0) {
      // Scrolling up (returning towards top)
      if (_scrollAccumulator > 0) _scrollAccumulator = 0;
      _scrollAccumulator += dy; // dy is negative
      if (_scrollAccumulator <= -40.0) {
        ref.read(readerFocusModeProvider.notifier).setFocus(false);
      }
    }
    return false;
  }

  static final RegExp _isoDateRe = RegExp(r'^(\d{4})-(\d{2})-(\d{2})$');

  static DateTime? _tryParseIsoDate(String iso) {
    final m = _isoDateRe.firstMatch(iso.trim());
    if (m == null) return null;
    final y = int.parse(m[1]!);
    final mo = int.parse(m[2]!);
    final d = int.parse(m[3]!);
    final dt = DateTime.utc(y, mo, d);
    if (dt.year != y || dt.month != mo || dt.day != d) return null;
    final coptic = CopticDate.fromGregorian(dt);
    if (coptic.year < 1 || coptic.month < 1 || coptic.month > 13) return null;
    return dt;
  }

  DateTime _todayCairoDate() => ref.read(liturgicalDayProvider).date;

  static String _formatIso(DateTime date) {
    final y = date.year.toString().padLeft(4, '0');
    final m = date.month.toString().padLeft(2, '0');
    final d = date.day.toString().padLeft(2, '0');
    return '$y-$m-$d';
  }

  String get _currentIso => _formatIso(_currentDate);

  /// Bumped per request: a slower answer for a date the user already left is dropped, so the page
  /// never shows one day's header with another day's readings.
  int _loadGeneration = 0;

  Future<void> _loadReadings({bool forceFetch = false}) async {
    final generation = ++_loadGeneration;
    if (!_dateValid) {
      setState(() {
        _isLoading = false;
        _readings = null;
        _errorKind = null;
      });
      return;
    }
    setState(() {
      _isLoading = true;
      _errorKind = null;
    });

    try {
      final result = await _store.fetchReadings(_currentIso, forceFetch: forceFetch);
      if (!mounted || generation != _loadGeneration) return;
      switch (result) {
        case ReadingsLoaded(:final readings):
          setState(() {
            _readings = readings;
            _errorKind = null;
            _isLoading = false;
          });
        case ReadingsNotAvailable():
          setState(() {
            _readings = null;
            _errorKind = _ReadingsErrorKind.notAvailable;
            _isLoading = false;
          });
        case ReadingsNetworkError():
          setState(() {
            _readings = null;
            _errorKind = _ReadingsErrorKind.networkError;
            _isLoading = false;
          });
      }
    } catch (_) {
      if (!mounted || generation != _loadGeneration) return;
      setState(() {
        _readings = null;
        _errorKind = _ReadingsErrorKind.networkError;
        _isLoading = false;
      });
    }
  }

  void _navigateToDate(DateTime target) {
    _resetScroll();
    final targetIso = _formatIso(target);
    final router = GoRouter.maybeOf(context);
    if (router != null) {
      _syncRoute(iso: targetIso);
    } else {
      setState(() {
        _currentDate = target;
        _dateValid = true;
      });
      _loadReadings();
    }
  }

  void _goToToday() => _navigateToDate(_todayCairoDate());

  OccasionColors _effectivePalette(BuildContext context, bool darkReadingMode) =>
      (darkReadingMode && !context.pal.dark) ? kDarkReadingColors : context.pal;

  Future<void> _pickDate() async {
    final today = _todayCairoDate();
    final firstDate = DateTime(today.year - 1, today.month, today.day);
    final lastDate = DateTime(today.year + 1, today.month, today.day);
    var initialDate = DateTime(_currentDate.year, _currentDate.month, _currentDate.day);
    if (initialDate.isBefore(firstDate)) {
      initialDate = firstDate;
    } else if (initialDate.isAfter(lastDate)) {
      initialDate = lastDate;
    }
    await date_picker.loadLibrary();
    if (!mounted) return;
    final pal = _effectivePalette(context, ref.read(readingDarkModeProvider));
    final picked = await date_picker.showReadingsDatePicker(
      context,
      initialDate: initialDate,
      range: DateTimeRange(start: firstDate, end: lastDate),
      pal: pal,
    );
    if (picked == null || !mounted) return;
    final target = DateTime.utc(picked.year, picked.month, picked.day);
    if (_dateValid && _formatIso(target) == _currentIso) return;
    _navigateToDate(target);
  }

  void _syncRoute({String? iso, int? tab}) {
    final targetIso = iso ?? _currentIso;
    final targetTab = (tab ?? _selectedTab) == 1 ? 'verse' : 'katameros';
    final router = GoRouter.maybeOf(context);
    if (router == null) return;
    final uri = router.routerDelegate.currentConfiguration.uri;
    final qp = Map<String, String>.from(uri.queryParameters);
    qp['tab'] = targetTab;
    final target = Uri(path: '/readings/$targetIso', queryParameters: qp);
    if (uri.path == target.path && uri.query == target.query) return;
    if (uri.path == target.path) {
      Router.neglect(context, () => router.replace(target.toString()));
    } else {
      router.go(target.toString());
    }
  }

  void _selectTab(int tab) {
    if (_selectedTab == tab) return;
    if (tab == 1) {
      ref.read(readerFocusModeProvider.notifier).setFocus(false);
    }
    setState(() => _selectedTab = tab);
    _syncRoute(tab: tab);
  }

  void _shiftDay(int deltaDays) => _navigateToDate(_currentDate.add(Duration(days: deltaDays)));

  void _shareReading(Verse? verse) {
    final isAr = context.isAr;
    final english = !isAr;
    if (_selectedTab == 1 && verse != null) {
      final disp = verse.display(english: english);
      final text = formatVerseShareText(
        verse: disp.text,
        ref: disp.ref,
        path: '/readings/$_currentIso?tab=verse',
        english: english,
      );
      shareOrCopy(
        context,
        title: context.tr('readingsVerseOfDay'),
        shareText: text,
        copyText: text,
        copiedMessage: context.tr('copied'),
        copyFailedMessage: context.tr('passageCopyFailed'),
      );
      return;
    }

    final tab = _selectedTab == 1 ? 'verse' : 'katameros';
    final url = canonicalShareUrl(path: '/readings/$_currentIso?tab=$tab', english: english);
    final loadedForCurrent = !_isLoading && _readings != null && _readings!.date == _currentIso;
    final feast = loadedForCurrent ? _readings!.title(isAr).trim() : '';
    final fallbackTitle = _selectedTab == 1
        ? context.tr('readingsVerseOfDay')
        : context.tr('readingsTodayTitle');
    final title = feast.isNotEmpty ? '$fallbackTitle — $feast' : fallbackTitle;
    shareOrCopy(
      context,
      title: title,
      shareText: '$title\n$url',
      shareUrl: url,
      copyText: url,
      copiedMessage: context.tr('linkCopied'),
      copyFailedMessage: context.tr('linkCopyFailed', {'u': url}),
    );
  }

  void _shareReadingWhatsapp(Verse? verse) {
    final isAr = context.isAr;
    final english = !isAr;
    if (_selectedTab == 1 && verse != null) {
      final disp = verse.display(english: english);
      final text = formatVerseShareText(
        verse: disp.text,
        ref: disp.ref,
        path: '/readings/$_currentIso?tab=verse',
        english: english,
      );
      openUrl(
        whatsappShareUri(
          title: '',
          text: text,
          path: '/readings/$_currentIso?tab=verse',
          english: english,
        ).toString(),
      );
      return;
    }

    final tab = _selectedTab == 1 ? 'verse' : 'katameros';
    final loadedForCurrent = !_isLoading && _readings != null && _readings!.date == _currentIso;
    final feast = loadedForCurrent ? _readings!.title(isAr).trim() : '';
    final fallbackTitle = _selectedTab == 1
        ? context.tr('readingsVerseOfDay')
        : context.tr('readingsTodayTitle');
    final title = feast.isNotEmpty ? '$fallbackTitle — $feast' : fallbackTitle;
    openUrl(
      whatsappShareUri(
        title: title,
        path: '/readings/$_currentIso?tab=$tab',
        english: english,
      ).toString(),
    );
  }

  List<String> _collapsibleSectionIds(DayReadings? readings) {
    if (readings == null) return const [];
    final ids = <String>[], seen = <String, int>{};
    for (final s in readings.sections) {
      if (s.readings.isEmpty) continue;
      final c = seen[s.key] ?? 0;
      seen[s.key] = c + 1;
      ids.add(readingsSectionAnchorId(s.key, c));
    }
    return ids;
  }

  void _resyncActiveForCollapsedSection(String sectionId) {
    final active = _currentOutline.where((e) => e.id == _activeOutlineId).firstOrNull;
    if (active != null && active.sectionAnchorId == sectionId) {
      _activeOutlineId = sectionId;
    }
  }

  void _postCollapseCleanup() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final nonScrollable = !_scrollController.hasClients ||
          _scrollController.position.maxScrollExtent <= 24.0 ||
          _scrollController.position.pixels <= 24.0;
      if (nonScrollable) {
        _scrollAccumulator = 0.0;
        ref.read(readerFocusModeProvider.notifier).setFocus(false);
      }
      _syncActiveOutlineFromScroll();
    });
  }

  void _toggleSection(String id) {
    var collapsed = false;
    setState(() {
      if (!_collapsedSections.remove(id)) {
        _collapsedSections.add(id);
        collapsed = true;
      }
      if (collapsed) _resyncActiveForCollapsedSection(id);
    });
    if (collapsed) _postCollapseCleanup();
  }

  void _toggleAllSections(List<String> ids) {
    final collapsingAll = !ids.every(_collapsedSections.contains);
    setState(() {
      if (collapsingAll) {
        _collapsedSections.addAll(ids);
        if (_currentOutline.isNotEmpty) _activeOutlineId = _currentOutline.first.id;
      } else {
        _collapsedSections.clear();
      }
    });
    if (collapsingAll) {
      _scrollAccumulator = 0.0;
      ref.read(readerFocusModeProvider.notifier).setFocus(false);
    }
    _postCollapseCleanup();
  }

  List<_KatamerosItem> _buildKatamerosItems(DayReadings readings, bool isAr) {
    final items = <_KatamerosItem>[];
    final feastTitle = readings.title(isAr);
    if (feastTitle.isNotEmpty) {
      items.add(_CommemorationItem(feastTitle));
    }

    final seenSectionCounts = <String, int>{};
    for (final section in readings.sections) {
      if (section.readings.isEmpty) {
        items.add(_SectionHeaderItem(section.key, section));
        continue;
      }
      final count = seenSectionCounts[section.key] ?? 0;
      seenSectionCounts[section.key] = count + 1;
      final sectionId = readingsSectionAnchorId(section.key, count);
      final isCollapsed = _collapsedSections.contains(sectionId);
      items.add(
        _SectionHeaderItem(
          section.key,
          section,
          anchorId: sectionId,
          readingCount: section.readings.length,
          isCollapsed: isCollapsed,
        ),
      );
      if (isCollapsed) continue;
      for (var i = 0; i < section.readings.length; i++) {
        items.add(
          _ReadingCardItem(
            section.key,
            i,
            section.readings[i],
            anchorId: readingsItemAnchorId(section.key, count, i),
          ),
        );
      }
    }

    items.add(const _AttributionItem());
    return items;
  }

  Widget _centeredColumn(Widget child) => Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: kReadingsMaxWidth),
          child: SizedBox(width: double.infinity, child: child),
        ),
      );

  @override
  Widget build(BuildContext context) {
    registerStrings(readingsPageStrings);
    final darkReadingMode = ref.watch(readingDarkModeProvider);
    ref.watch(readingSpacingProvider);
    final pal = _effectivePalette(context, darkReadingMode);
    final isLocalDark = darkReadingMode && !context.pal.dark;
    final isAr = context.isAr;
    final topic = _dateValid
        ? '${context.tr('readings')} (${formatDate(_currentDate, arabic: isAr)})'
        : context.tr('readings');
    final coptic = CopticDate.fromGregorian(_currentDate).format(arabic: isAr);
    setDocumentRouteMeta(
      path: '/readings/$_currentIso',
      indexable: _dateValid,
      title: context.documentTitle(topic),
      description: _dateValid ? 'القراءات الكنسية اليومية (القطمارس) — $coptic — $_currentIso' : null,
    );
    final textScale = ref.watch(readingTextScaleProvider);
    final versesAsync = ref.watch(dailyVersesProvider);
    final verses = versesAsync.value ?? const [];
    final features = ref.watch(featuresProvider);
    final hasFixedVerse =
        features.dailyVerse.mode == DailyVerseConfig.fixed && features.dailyVerse.textAr.trim().isNotEmpty;
    final seasons = features.seasonVerses.isEmpty ? null : ref.watch(seasonsProvider);
    final seasonsLoading = !hasFixedVerse && seasons != null && !seasons.hasValue && !seasons.hasError;
    final noon = CairoTime.at(_currentDate.year, _currentDate.month, _currentDate.day, 12 * 60);
    final seasonSet = (seasons == null || seasonsLoading)
        ? const <Verse>[]
        : features.seasonVerses.activeSet(seasons.value ?? const [], noon);
    final verse = seasonsLoading
        ? null
        : resolveSeasonalVerse(features.dailyVerse, verses, noon, day: _currentDate, seasonSet: seasonSet);

    final osScale = MediaQuery.textScalerOf(context).scale(16) / 16;
    final effectiveBodyScale = (osScale * textScale).clamp(0.85, 2.5);
    final todayUtc = ref.watch(liturgicalDayProvider.select((d) => d.date));
    final todayIso = _formatIso(todayUtc);
    final tomorrowIso = _formatIso(todayUtc.add(const Duration(days: 1)));
    final isTomorrow = _currentIso == tomorrowIso;

    final versesLoading =
        !hasFixedVerse && (seasonsLoading || (seasonSet.isEmpty && !versesAsync.hasValue && !versesAsync.hasError));
    final readingsTheme = buildReadingsTheme(context, pal, isLocalDark: isLocalDark);
    return Theme(
      data: readingsTheme,
      child: Material(
        color: isLocalDark ? pal.background : Colors.transparent,
        child: IconTheme.merge(data: IconThemeData(color: pal.ink), child: SafeArea(
          bottom: false,
          child: _selectedTab == 0
              ? _buildKatamerosTab(verse, pal, isAr, textScale, coptic, effectiveBodyScale, todayIso,
                  isTomorrow: isTomorrow)
              : _buildVerseTab(verse, pal, isAr, textScale, coptic, effectiveBodyScale, todayIso,
                  isTomorrow: isTomorrow, versesLoading: versesLoading),
        )),
      ),
    );
  }

  Widget _buildHeader(
    BuildContext context,
    OccasionColors pal,
    bool isAr,
    double textScale,
    String coptic,
    String todayIso, {
    bool isTomorrow = false,
    Verse? verse,
  }) {
    return MediaQuery(
      data: MediaQuery.of(context).copyWith(
        textScaler: MediaQuery.textScalerOf(context).clamp(maxScaleFactor: 2.0),
      ),
      child: Container(
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 2),
        color: pal.background,
        child: _centeredColumn(
          Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _buildDayNavBar(pal, isAr, coptic, isTomorrow: isTomorrow),
              const SizedBox(height: 4),
              _buildTabSelector(pal, isAr),
              const SizedBox(height: 4),
              _buildControlsRow(pal, isAr, textScale, todayIso, verse: verse),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildDayNavBar(OccasionColors pal, bool isAr, String coptic, {bool isTomorrow = false}) {
    final isRtl = Directionality.of(context) == TextDirection.rtl;
    final gregorianLabel = '${weekdayName(_currentDate.weekday, arabic: isAr)} ${formatDate(_currentDate, arabic: isAr)}';
    final scaleFactor = MediaQuery.textScalerOf(context).scale(16) / 16;
    final prevButton = IconButton(
      key: const Key('prevDayButton'),
      icon: Icon(
        isRtl ? Icons.arrow_forward_rounded : Icons.arrow_back_rounded,
        textDirection: TextDirection.ltr,
      ),
      tooltip: context.tr('readingsPrevDay'),
      onPressed: () => _shiftDay(-1),
    );
    final pickButton = IconButton(
      key: const Key('pickReadingsDateButton'),
      icon: const Icon(Icons.calendar_today_rounded, size: 18),
      tooltip: context.tr('readingsPickDate'),
      onPressed: _pickDate,
    );
    final nextButton = IconButton(
      key: const Key('nextDayButton'),
      icon: Icon(
        isRtl ? Icons.arrow_back_rounded : Icons.arrow_forward_rounded,
        textDirection: TextDirection.ltr,
      ),
      tooltip: context.tr('readingsNextDay'),
      onPressed: () => _shiftDay(1),
    );
    final dateColumn = Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (isTomorrow)
          Container(
            key: const Key('tomorrowReadingsBadge'),
            margin: const EdgeInsets.only(bottom: 4),
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
            decoration: BoxDecoration(
              color: pal.primary,
              borderRadius: BorderRadius.circular(999),
            ),
            child: Text(
              context.tr('tomorrowReadings'),
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w700,
                color: pal.onPrimary,
              ),
            ),
          ),
        Semantics(
          header: true,
          child: Text(
            gregorianLabel,
            key: const Key('readingsDateHeaderText'),
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: 13.5,
              fontWeight: FontWeight.w700,
              color: pal.ink,
              height: 1.25,
            ),
            softWrap: true,
          ),
        ),
        const SizedBox(height: 2),
        Text(
          coptic,
          key: const Key('readingsCopticDateText'),
          textAlign: TextAlign.center,
          style: TextStyle(
            fontSize: 12,
            fontWeight: FontWeight.w600,
            color: pal.goldText,
            height: 1.25,
          ),
          softWrap: true,
        ),
      ],
    );
    final dateTap = InkWell(
      key: const Key('readingsDateHeaderTap'), borderRadius: BorderRadius.circular(10), onTap: _pickDate,
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 48),
        child: Padding(padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2), child: Center(child: dateColumn)),
      ),
    );
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
      decoration: BoxDecoration(
        color: pal.surface,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: pal.controlBorder),
      ),
      child: LayoutBuilder(
        builder: (context, constraints) {
          if (scaleFactor > 1.5 && constraints.maxWidth < 400) {
            return Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    prevButton,
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [pickButton, nextButton],
                    ),
                  ],
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(8, 0, 8, 4),
                  child: dateTap,
                ),
              ],
            );
          }
          return Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              prevButton,
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 4),
                  child: dateTap,
                ),
              ),
              pickButton,
              nextButton,
            ],
          );
        },
      ),
    );
  }

  Widget _buildTabButton({
    required Key key,
    required String label,
    required bool selected,
    required OccasionColors pal,
    required VoidCallback onTap,
  }) {
    return Expanded(
      child: Semantics(
        role: SemanticsRole.tab,
        button: true,
        selected: selected,
        child: InkWell(
          key: key,
          borderRadius: BorderRadius.circular(999),
          onTap: onTap,
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 48),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 8),
              decoration: BoxDecoration(
                color: selected ? pal.bar : Colors.transparent,
                borderRadius: BorderRadius.circular(999),
                border: selected ? Border.all(color: pal.selectedChipBorder, width: 1.5) : null,
              ),
              alignment: Alignment.center,
              child: Text(
                label,
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 13.5,
                  fontWeight: FontWeight.bold,
                  color: selected ? pal.onBar : pal.ink,
                  height: 1.25,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildTabSelector(OccasionColors pal, bool isAr) {
    return Semantics(
      role: SemanticsRole.tabBar,
      container: true,
      child: Material(
        color: pal.surface,
        shape: StadiumBorder(side: BorderSide(color: pal.controlBorder)),
        clipBehavior: Clip.antiAlias,
        child: Row(
          children: [
            _buildTabButton(
              key: const Key('katamerosTabButton'),
              label: context.tr('readingsTabKatameros'),
              selected: _selectedTab == 0,
              pal: pal,
              onTap: () => _selectTab(0),
            ),
            _buildTabButton(
              key: const Key('verseTabButton'),
              label: context.tr('readingsTabVerse'),
              selected: _selectedTab == 1,
              pal: pal,
              onTap: () => _selectTab(1),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildControlPill({
    required Key key,
    required IconData icon,
    required String label,
    required String tooltip,
    required OccasionColors pal,
    required VoidCallback onPressed,
    bool active = false,
  }) {
    final fg = active ? pal.onPrimary : pal.ink;
    return Tooltip(
      message: tooltip,
      child: OutlinedButton.icon(
        key: key,
        style: OutlinedButton.styleFrom(
          backgroundColor: active ? pal.primary : pal.surface,
          foregroundColor: fg,
          side: BorderSide(color: active ? pal.selectedChipBorder : pal.controlBorder),
          minimumSize: const Size(48, 48),
          tapTargetSize: MaterialTapTargetSize.padded,
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
          textStyle: const TextStyle(fontFamily: AppFonts.body, fontSize: 12.5, fontWeight: FontWeight.w700),
        ),
        icon: Icon(icon, size: 17, color: fg),
        label: Text(label, maxLines: 1),
        onPressed: onPressed,
      ),
    );
  }

  Widget _buildControlsRow(
    OccasionColors pal,
    bool isAr,
    double textScale,
    String todayIso, {
    Verse? verse,
  }) {
    final isNotToday = _currentIso != todayIso;
    final darkMode = ref.read(readingDarkModeProvider);
    final isLineSpacing = ref.read(readingSpacingProvider) == ReadingSpacing.line;
    final collapsibleIds = _selectedTab == 0 ? _collapsibleSectionIds(_readings) : const <String>[];
    final allCollapsed = collapsibleIds.isNotEmpty && collapsibleIds.every(_collapsedSections.contains);
    final showDarkToggle = !context.pal.dark;
    final controls = <Widget>[
      _buildFontSizeControl(pal, isAr, textScale),
      if (collapsibleIds.length >= 2)
        _buildControlPill(
          key: const Key('readingsCollapseAllButton'),
          icon: allCollapsed ? Icons.unfold_more_rounded : Icons.unfold_less_rounded,
          label: context.tr(allCollapsed ? 'readingsExpandShort' : 'readingsCollapseShort'),
          tooltip: context.tr(allCollapsed ? 'readingsExpandAll' : 'readingsCollapseAll'),
          pal: pal,
          active: allCollapsed,
          onPressed: () => _toggleAllSections(collapsibleIds),
        ),
      if (_selectedTab == 0)
        _buildControlPill(
          key: const Key('readingSpacingToggle'),
          icon: isLineSpacing ? Icons.view_agenda_outlined : Icons.notes_rounded,
          label: context.tr(isLineSpacing ? 'readingsLinesShort' : 'readingsParagraphShort'),
          tooltip: context.tr(isLineSpacing ? 'readingsParagraphSpacing' : 'readingsLineSpacing'),
          pal: pal,
          active: isLineSpacing,
          onPressed: () => ref.read(readingSpacingProvider.notifier).toggle(),
        ),
      if (showDarkToggle)
        _buildControlPill(
          key: const Key('readingDarkModeToggle'),
          icon: darkMode ? Icons.light_mode_rounded : Icons.dark_mode_rounded,
          label: context.tr(darkMode ? 'readingsLightShort' : 'readingsDarkShort'),
          tooltip: context.tr(darkMode ? 'readingsLightMode' : 'readingsDarkMode'),
          pal: pal,
          active: darkMode,
          onPressed: () => ref.read(readingDarkModeProvider.notifier).toggle(),
        ),
      if (isNotToday)
        OutlinedButton.icon(
          key: const Key('readingsHeaderTodayButton'),
          style: OutlinedButton.styleFrom(
            backgroundColor: pal.surface,
            foregroundColor: pal.primary,
            side: BorderSide(color: pal.controlBorder),
            tapTargetSize: MaterialTapTargetSize.padded,
            minimumSize: const Size(48, 48),
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
            textStyle: const TextStyle(fontFamily: AppFonts.body, fontSize: 12.5, fontWeight: FontWeight.w700),
          ),
          icon: const Icon(Icons.today_rounded, size: 17),
          label: Text(context.tr('readingsToday'), maxLines: 1),
          onPressed: _goToToday,
        ),
      IconButton.filled(
        key: const Key('readingsWhatsappShare'),
        tooltip: context.tr('shareWhatsapp'),
        style: IconButton.styleFrom(
          backgroundColor: whatsappGreen,
          foregroundColor: Colors.white, // palette-exempt: white on darkened WhatsApp brand green
          minimumSize: const Size(48, 48),
        ),
        icon: const Icon(Icons.chat_rounded, size: 20),
        onPressed: () => _shareReadingWhatsapp(verse),
      ),
      _buildControlPill(
        key: const Key('shareReadingButton'),
        icon: Icons.share_rounded,
        label: context.tr('readingsShare'),
        tooltip: context.tr('readingsShare'),
        pal: pal,
        onPressed: () => _shareReading(verse),
      ),
    ];
    return ReadingsFadeScrollStrip(
      keyPrefix: 'readingsControls',
      pal: pal,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (var i = 0; i < controls.length; i++) ...[
            if (i > 0) const SizedBox(width: 6),
            controls[i],
          ],
        ],
      ),
    );
  }

  Widget _buildFontSizeControl(OccasionColors pal, bool isAr, double textScale) {
    final scalePercent = (textScale * 100).round();
    final canReset = textScale != 1.0;
    return Container(
      key: const Key('fontSizeControl'),
      decoration: BoxDecoration(
        color: pal.surface,
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: pal.controlBorder),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          IconButton(
            key: const Key('fontSizeMinus'),
            tooltip: context.tr('readingsSmallerText'),
            icon: const Icon(Icons.remove_rounded, size: 18),
            constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
            style: IconButton.styleFrom(
              tapTargetSize: MaterialTapTargetSize.padded,
              minimumSize: const Size(48, 48),
            ),
            onPressed: textScale > 0.85
                ? () => ref.read(readingTextScaleProvider.notifier).decrease()
                : null,
          ),
          Semantics(
            button: true,
            enabled: canReset,
            label: '${context.tr('readingsResetText')} $scalePercent%',
            excludeSemantics: true,
            child: InkWell(
              key: const Key('fontSizeReset'),
              borderRadius: BorderRadius.circular(4),
              onTap: canReset
                  ? () => ref.read(readingTextScaleProvider.notifier).reset()
                  : null,
              child: ConstrainedBox(
                constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
                  child: Center(
                    widthFactor: 1.0,
                    child: Text(
                      '$scalePercent%',
                      textScaler: MediaQuery.textScalerOf(context).clamp(maxScaleFactor: 1.5),
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.bold,
                        color: canReset ? pal.primary : pal.ink,
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
          IconButton(
            key: const Key('fontSizePlus'),
            tooltip: context.tr('readingsLargerText'),
            icon: const Icon(Icons.add_rounded, size: 18),
            constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
            style: IconButton.styleFrom(
              tapTargetSize: MaterialTapTargetSize.padded,
              minimumSize: const Size(48, 48),
            ),
            onPressed: textScale < 2.0
                ? () => ref.read(readingTextScaleProvider.notifier).increase()
                : null,
          ),
        ],
      ),
    );
  }

  Widget _buildErrorActions(bool isNotAvailable, String todayIso) {
    final isOtherDay = _currentIso != todayIso;
    if (isNotAvailable && isOtherDay) {
      return FilledButton(
        key: const Key('readingsGoToTodayButton'),
        onPressed: _goToToday,
        child: _buttonLabel(Icons.today_rounded, context.tr('readingsGoToToday')),
      );
    }
    final retryButton = FilledButton(
      key: const Key('readingsRetryButton'),
      onPressed: () => _loadReadings(forceFetch: true),
      child: _buttonLabel(Icons.refresh_rounded, context.tr('readingsRetry')),
    );
    if (isNotAvailable || !isOtherDay) return retryButton;
    return Wrap(
      alignment: WrapAlignment.center,
      spacing: 12,
      runSpacing: 12,
      children: [
        retryButton,
        OutlinedButton(
          key: const Key('readingsGoToTodayButton'),
          onPressed: _goToToday,
          child: _buttonLabel(Icons.today_rounded, context.tr('readingsGoToToday')),
        ),
      ],
    );
  }

  Widget _buttonLabel(IconData icon, String label) => Wrap(
        alignment: WrapAlignment.center,
        crossAxisAlignment: WrapCrossAlignment.center,
        spacing: 8,
        children: [Icon(icon), Text(label)],
      );

  Widget _buildCollapsibleHeaderSliver(
    OccasionColors pal,
    bool isAr,
    double textScale,
    String coptic,
    String todayIso, {
    bool isTomorrow = false,
    Verse? verse,
  }) {
    return SliverFloatingHeader(
      child: _buildHeader(
        context,
        pal,
        isAr,
        textScale,
        coptic,
        todayIso,
        isTomorrow: isTomorrow,
        verse: verse,
      ),
    );
  }

  Widget _buildKatamerosTab(
    Verse? verse,
    OccasionColors pal,
    bool isAr,
    double textScale,
    String coptic,
    double effectiveBodyScale,
    String todayIso, {
    bool isTomorrow = false,
  }) {
    final sliverHeader = _buildCollapsibleHeaderSliver(
      pal,
      isAr,
      textScale,
      coptic,
      todayIso,
      isTomorrow: isTomorrow,
      verse: verse,
    );

    if (!_dateValid) {
      return _buildInvalidDateView(pal, sliverHeader);
    }

    if (_isLoading) {
      return CustomScrollView(
        controller: _scrollController,
        scrollCacheExtent: ScrollCacheExtent.pixels(500),
        slivers: [
          sliverHeader,
          SliverPadding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
            sliver: SliverToBoxAdapter(
              child: _centeredColumn(
                Semantics(
                  liveRegion: true,
                  label: context.tr('readingsLoading'),
                  child: const SkeletonList(count: 4, itemHeight: 120),
                ),
              ),
            ),
          ),
        ],
      );
    }

    if (_errorKind != null || _readings == null) {
      final isNotAvailable = _errorKind == _ReadingsErrorKind.notAvailable;
      return CustomScrollView(
        controller: _scrollController,
        scrollCacheExtent: ScrollCacheExtent.pixels(500),
        slivers: [
          sliverHeader,
          SliverFillRemaining(
            hasScrollBody: false,
            child: Center(
              child: Padding(
                padding: const EdgeInsets.all(24.0),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      isNotAvailable ? Icons.event_busy_rounded : Icons.wifi_off_rounded,
                      size: 48,
                      color: pal.muted,
                    ),
                    const SizedBox(height: 12),
                    Semantics(
                      liveRegion: true,
                      child: Text(
                        context.tr(isNotAvailable ? 'readingsNotAvailable' : 'readingsNetworkError'),
                        textAlign: TextAlign.center,
                        style: TextStyle(fontSize: 14, color: pal.ink, height: 1.5),
                      ),
                    ),
                    const SizedBox(height: 16),
                    _buildErrorActions(isNotAvailable, todayIso),
                  ],
                ),
              ),
            ),
          ),
        ],
      );
    }

    final items = _buildKatamerosItems(_readings!, isAr);
    final outline = buildReadingsOutline(_readings!);
    final outlineIds = {for (final e in outline) e.id};
    final activeOutlineId =
        outline.isEmpty ? '' : (outlineIds.contains(_activeOutlineId) ? _activeOutlineId! : outline.first.id);
    final headerScale = MediaQuery.textScalerOf(context).clamp(maxScaleFactor: 2.0).scale(16) / 16;
    final jumpBarExtent = (56.0 + (headerScale - 1.0) * 16.0).ceilToDouble().clamp(56.0, 72.0);
    _currentOutline = outline;
    _currentJumpBarExtent = jumpBarExtent;

    return NotificationListener<ScrollUpdateNotification>(
      onNotification: _onScrollNotification,
      child: CustomScrollView(
        key: _scrollViewKey,
        controller: _scrollController,
        scrollCacheExtent: ScrollCacheExtent.pixels(500),
        slivers: [
          sliverHeader,
          if (outline.length >= 2)
            SliverPersistentHeader(
              pinned: true,
              delegate: ReadingsSectionJumpBarDelegate(
                entries: outline,
                activeId: activeOutlineId,
                pal: pal,
                isAr: isAr,
                semanticsLabel: context.tr('readingsJumpBarLabel'),
                extent: jumpBarExtent,
                maxWidth: kReadingsMaxWidth,
                barKey: _jumpBarKey,
                onSelect: (entry) => _jumpToEntry(entry, items),
              ),
            ),
          SliverPadding(
            padding: EdgeInsets.fromLTRB(16, outline.length >= 2 ? 4 : 8, 16, 24),
            sliver: SliverList.builder(
              itemCount: items.length,
              itemBuilder: (context, index) {
                final item = items[index];
                final anchorId = item.anchorId;
                Widget child = MediaQuery(
                  data: MediaQuery.of(context).copyWith(
                    textScaler: TextScaler.linear(effectiveBodyScale),
                  ),
                  child: _buildKatamerosItemWidget(item, pal, isAr),
                );
                if (anchorId != null && outlineIds.contains(anchorId)) {
                  child = KeyedSubtree(
                    key: _anchorKeyFor(anchorId),
                    child: child,
                  );
                }
                return _centeredColumn(child);
              },
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildSectionHeader(_SectionHeaderItem item, OccasionColors pal, bool isAr) {
    final id = item.anchorId;
    final canToggle = id != null && item.readingCount > 0;
    final inner = EdgeAccent(
      color: pal.primary,
      child: ConstrainedBox(constraints: const BoxConstraints(minHeight: 48), child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
        child: Row(children: [
          Expanded(child: Semantics(header: true, child: Text(item.section.title(isAr),
              style: TextStyle(fontSize: 15, fontWeight: FontWeight.bold, color: pal.primary)))),
          if (canToggle && item.isCollapsed)
            Container(
              key: ValueKey('sectionCount_$id'), margin: const EdgeInsetsDirectional.only(end: 6),
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
              decoration: BoxDecoration(color: pal.surfaceAlt, borderRadius: BorderRadius.circular(999)),
              child: Text(formatVerseNumber('${item.readingCount}', arabic: isAr),
                  style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: pal.primary)),
            ),
          if (canToggle) Icon(item.isCollapsed ? Icons.expand_more_rounded : Icons.expand_less_rounded, color: pal.primary),
        ]),
      )),
    );
    return Padding(padding: const EdgeInsets.only(top: 4, bottom: 4), child: ClipRRect(
      borderRadius: BorderRadius.circular(8),
      child: DecoratedBox(
        decoration: BoxDecoration(border: Border(bottom: BorderSide(color: pal.controlBorder.withValues(alpha: 0.45)))),
        child: Material(color: Colors.transparent, child: canToggle
            ? Semantics(button: true, expanded: !item.isCollapsed,
                child: InkWell(key: ValueKey('sectionToggle_$id'), onTap: () => _toggleSection(id), child: inner))
            : inner),
      ),
    ));
  }

  Widget _buildKatamerosItemWidget(_KatamerosItem item, OccasionColors pal, bool isAr) {
    return KeyedSubtree(
      key: item.key,
      child: switch (item) {
        _CommemorationItem(:final title) => Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
              decoration: BoxDecoration(
                color: pal.surface,
                borderRadius: BorderRadius.circular(16),
                border: Border.all(color: pal.controlBorder),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    context.tr('readingsCommemoration'),
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w800,
                      color: pal.goldText,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Semantics(
                    header: true,
                    child: Text(
                      title,
                      style: TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.bold,
                        color: pal.primary,
                        height: 1.4,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        _SectionHeaderItem() => _buildSectionHeader(item, pal, isAr),
        _ReadingCardItem(:final sectionKey, :final readingIndex, :final reading) => Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: _buildReadingCard(
              reading,
              pal,
              isAr,
              cardKey: ValueKey('readingPassage_${sectionKey}_$readingIndex'),
            ),
          ),
        _AttributionItem() => Padding(
            padding: const EdgeInsets.symmetric(vertical: 12),
            child: Text(
              context.tr('katamerosCredit'),
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 12, color: pal.muted),
            ),
          ),
      },
    );
  }

  Widget _buildReadingCard(
    ReadingItem item,
    OccasionColors pal,
    bool isAr, {
    required Key cardKey,
  }) {
    final refStr = item.reference(isAr);
    final formattedRef = refStr.isNotEmpty ? formatBidiScriptureRef(refStr, isRtl: item.isReferenceRtl(isAr)) : '';
    final title = item.title(isAr);
    final menuTitle = formattedRef.isNotEmpty ? '$title — $formattedRef' : title;
    final copyPayload = formatPassageShareText(
      title: title,
      ref: refStr,
      intro: item.intro(isAr),
      text: item.text(isAr),
      conclusion: item.conclusion(isAr),
      path: '/readings/$_currentIso?tab=katameros',
      english: !isAr,
    );
    return ReadingPassageCard(
      key: cardKey,
      item: item,
      formattedRef: formattedRef,
      pal: pal,
      isAr: isAr,
      spacing: ref.read(readingSpacingProvider),
      actionsHint: context.tr('readingsPassageActionsHint'),
      onOpenMenu: () => showReadingPassageMenu(
        context,
        pal: pal,
        labels: (
          title: menuTitle,
          share: context.tr('readingsShare'),
          copy: context.tr('copy'),
        ),
        actions: (
          onShare: () => shareOrCopy(
            context,
            title: menuTitle,
            shareText: copyPayload,
            copyText: copyPayload,
            copiedMessage: context.tr('copied'),
            copyFailedMessage: context.tr('passageCopyFailed'),
          ),
          onCopy: () => copyTextWithFeedback(
            context,
            text: copyPayload,
            copiedMessage: context.tr('copied'),
            copyFailedMessage: context.tr('passageCopyFailed'),
          ),
        ),
      ),
    );
  }

  Widget _buildInvalidDateView(OccasionColors pal, Widget sliverHeader) {
    return CustomScrollView(
      controller: _scrollController,
      scrollCacheExtent: ScrollCacheExtent.pixels(500),
      slivers: [
        sliverHeader,
        SliverFillRemaining(
          hasScrollBody: false,
          child: Center(
            child: Padding(
              padding: const EdgeInsets.all(24.0),
              child: Semantics(
                liveRegion: true,
                child: EmptyState(
                  key: const Key('readingsInvalidDateNotice'),
                  icon: Icons.event_busy_rounded,
                  message: context.tr('readingsInvalidDate'),
                  action: FilledButton(
                    key: const Key('readingsGoToTodayButton'),
                    onPressed: _goToToday,
                    child: _buttonLabel(Icons.today_rounded, context.tr('readingsGoToToday')),
                  ),
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildVerseTab(
    Verse? verse,
    OccasionColors pal,
    bool isAr,
    double textScale,
    String coptic,
    double effectiveBodyScale,
    String todayIso, {
    bool isTomorrow = false,
    bool versesLoading = false,
  }) {
    final sliverHeader = _buildCollapsibleHeaderSliver(
      pal,
      isAr,
      textScale,
      coptic,
      todayIso,
      isTomorrow: isTomorrow,
      verse: verse,
    );
    if (!_dateValid) {
      return _buildInvalidDateView(pal, sliverHeader);
    }
    if (verse == null || versesLoading) {
      return CustomScrollView(
        controller: _scrollController,
        scrollCacheExtent: ScrollCacheExtent.pixels(500),
        slivers: [
          sliverHeader,
          SliverFillRemaining(
            hasScrollBody: false,
            child: MediaQuery(
              data: MediaQuery.of(context).copyWith(
                textScaler: TextScaler.linear(effectiveBodyScale),
              ),
              child: Center(
                child: Semantics(
                  liveRegion: true,
                  label: versesLoading ? context.tr('readingsLoading') : null,
                  child: versesLoading
                      ? const BootSafeSpinner()
                      : Text(
                          context.tr('readingsNoVerseForDay'),
                          style: TextStyle(fontSize: 14, color: pal.muted),
                        ),
                ),
              ),
            ),
          ),
        ],
      );
    }

    final disp = verse.display(english: !isAr);
    final verseDir = disp.rtl ? TextDirection.rtl : TextDirection.ltr;

    return CustomScrollView(
      controller: _scrollController,
      scrollCacheExtent: ScrollCacheExtent.pixels(500),
      slivers: [
        sliverHeader,
        SliverPadding(
          padding: const EdgeInsets.all(20),
          sliver: SliverToBoxAdapter(
            child: MediaQuery(
              data: MediaQuery.of(context).copyWith(
                textScaler: TextScaler.linear(effectiveBodyScale),
              ),
              child: Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 600),
                  child: Container(
                    key: const Key('dailyVerseCard'),
                    padding: const EdgeInsets.all(24),
                    decoration: BoxDecoration(
                      color: pal.surface,
                      borderRadius: BorderRadius.circular(16),
                      border: Border.all(color: pal.controlBorder),
                      boxShadow: pal.panelShadow,
                    ),
                    child: SelectionArea(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.center,
                        children: [
                          Icon(Icons.format_quote_rounded, size: 36, color: pal.primary),
                          const SizedBox(height: 12),
                          Text(
                            disp.text,
                            textAlign: TextAlign.center,
                            textDirection: verseDir,
                            style: TextStyle(
                              fontSize: 18.5,
                              height: 1.85,
                              fontWeight: FontWeight.bold,
                              color: pal.primary,
                            ),
                          ),
                          const SizedBox(height: 16),
                          Container(
                            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 4),
                            decoration: BoxDecoration(
                              color: pal.surfaceAlt,
                              borderRadius: BorderRadius.circular(999),
                            ),
                            child: Text(
                              formatBidiScriptureRef(disp.ref, isRtl: disp.rtl),
                              textDirection: verseDir,
                              style: TextStyle(
                                fontSize: 13,
                                fontWeight: FontWeight.w600,
                                color: pal.ink,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}
