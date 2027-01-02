import 'dart:async' show Timer, unawaited;
import 'dart:math' as math;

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
import '../../data/error_reporting.dart';
import '../../data/readings_store.dart';
import '../../domain/cairo_time.dart';
import '../../domain/coptic_calendar.dart';
import '../../domain/daily_verse.dart';
import '../../domain/occasion_theme.dart' show ThemePalette;
import '../../domain/readings.dart';
import '../../domain/season_verses.dart';
import '../../domain/share.dart';
import '../../domain/time_format.dart';
import '../../state/providers.dart';
import '../../state/readings_providers.dart';
import '../widgets/cards.dart' show EdgeAccent, WhatsAppShareAction, shareParishName, whatsappGreen;
import '../widgets/common.dart' show BootSafeSpinner, EmptyState, SkeletonList, localProseDigits;
import '../widgets/deferred_action.dart' show DeferredActionHandle, DeferredActionSpinner, runDeferredAction;
import '../widgets/poster_system.dart' show FocusRingInkWell, PosterSurfaceCard, PosterSurfaceVariant;
import 'readings_date_picker.dart' deferred as date_picker;
import 'readings_widgets.dart';

export '../../domain/readings.dart' show formatBidiScriptureRef;

@visibleForTesting
Future<void> preloadReadingsDatePickerForTest() => date_picker.loadLibrary();

@visibleForTesting
VoidCallback? debugOnReadingsPageBuild;

@visibleForTesting
VoidCallback? debugOnReadingsThemeBuilt;

@visibleForTesting
VoidCallback? debugOnKatamerosItemsBuilt;

@visibleForTesting
VoidCallback? debugOnOutlineSync;

/// Max reading column width on desktop/tablet screens (comfortable <=72ch measure).
const double kReadingsMaxWidth = 660;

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
  'readingsFontMinus': ['أ-', 'A-'],
  'readingsFontPlus': ['أ+', 'A+'],
  'readingsResetText': ['إعادة ضبط حجم الخط', 'Reset text size'],
  'readingsLoading': ['جارٍ تحميل القراءات', 'Loading readings'],
  'readingsCommemoration': ['مناسبة اليوم', "Today's Commemoration"],
  'readingsNoVerseForDay': [
    'لا توجد آية محددة لهذا اليوم',
    'No verse available for this day',
  ],
  'readingsShareVerse': ['مشاركة الآية', 'Share verse'],
  'readingsShareReading': ['مشاركة القراءة', 'Share reading'],
  'readingsBackToTop': ['العودة للأعلى', 'Back to top'],
  'readingsJumpBarLabel': ['الانتقال السريع للقراءات', 'Jump to reading section'],
  'readingsDarkMode': ['الوضع الليلي للقراءة', 'Dark reading mode'],
  'readingsLightMode': ['الوضع النهاري للقراءة', 'Light reading mode'],
  'readingsLineSpacing': ['عرض الآيات في أسطر منفصلة', 'Line-by-line verse spacing'],
  'readingsParagraphSpacing': ['عرض الآيات كفقرة متصلة', 'Paragraph verse spacing'],
  'readingsCollapseAll': ['طي الكل', 'Collapse all'],
  'readingsExpandAll': ['توسيع الكل', 'Expand all'],
  'readingsMoreOptions': ['المزيد', 'More options'],
  'readingsNonFasting': ['فطر', 'Non-fasting'],
  'readingsWeeklyFast': ['يوم صوم', 'Fast day'],
  'readingsPassageActionsHint': ['اضغط مطولاً للمشاركة أو النسخ', 'Long-press to share or copy'],
  'readingsOfflineCache': ['نسخة محفوظة بدون إنترنت', 'Offline cached copy'],
  'katamerosCredit': ['المصدر: القطمارس (katameros.app)', 'Source: Katameros (katameros.app)'],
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
  final int sectionOrdinal;
  final ReadingsSection section;
  final int readingCount;
  final bool isCollapsed;
  @override
  final String? anchorId;
  _SectionHeaderItem(
    this.sectionKey,
    this.section, {
    this.sectionOrdinal = 0,
    this.anchorId,
    this.readingCount = 0,
    this.isCollapsed = false,
  }) : super(ValueKey(readingsSectionAnchorId(sectionKey, sectionOrdinal)));
}

class _ReadingCardItem extends _KatamerosItem {
  final String sectionKey;
  final int sectionOrdinal;
  final int readingIndex;
  final ReadingItem reading;
  @override
  final String anchorId;
  _ReadingCardItem(
    this.sectionKey,
    this.readingIndex,
    this.reading, {
    this.sectionOrdinal = 0,
    required this.anchorId,
  }) : super(ValueKey(readingsItemAnchorId(sectionKey, sectionOrdinal, readingIndex)));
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
  bool _fromCache = false;
  DayReadings? _readings;
  _ReadingsErrorKind? _errorKind;
  late ReadingsStore _store;
  final ScrollController _scrollController = ScrollController();
  final GlobalKey _jumpBarKey = GlobalKey();
  final GlobalKey _scrollViewKey = GlobalKey();
  final Map<String, GlobalKey> _anchorKeys = {};
  List<ReadingsOutlineEntry> _currentOutline = const [];
  double _currentJumpBarExtent = 58.0;
  final ValueNotifier<String?> _activeOutlineId = ValueNotifier<String?>(null);
  final ValueNotifier<double> _scrollProgress = ValueNotifier<double>(0.0);
  static const Duration _outlineSyncThrottle = Duration(milliseconds: 100);
  int _jumpGeneration = 0;
  bool _isProgrammaticJump = false;
  bool _outlineSyncScheduled = false;
  Timer? _outlineSyncTimer;
  double _scrollAccumulator = 0.0;
  final Set<String> _collapsedSections = {};
  int _collapsedVersion = 0;
  (String, ThemePalette, bool, ThemeData?, Locale?)? _cachedReadingsThemeKey;
  ThemeData? _cachedReadingsTheme;
  (DayReadings, bool, int)? _cachedKatamerosItemsKey;
  List<_KatamerosItem>? _cachedKatamerosItems;
  DayReadings? _cachedOutlineReadings;
  List<ReadingsOutlineEntry> _cachedOutline = const [];
  Set<String> _cachedOutlineIds = const {};
  final DeferredActionHandle _datePickerHandle = DeferredActionHandle();
  bool _loadingDatePicker = false;
  bool _pendingSynaxariumJump = false;

  static bool _isSynaxariumTab(String? tab) => tab?.trim().toLowerCase() == 'synaxarium';

  void _schedulePendingSynaxariumJump({int? generation}) {
    final targetGeneration = generation ?? _loadGeneration;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted ||
          !_pendingSynaxariumJump ||
          _selectedTab != 0 ||
          _isLoading ||
          targetGeneration != _loadGeneration) {
        return;
      }
      final readings = _readings;
      if (readings == null || readings.date != _currentIso) return;
      _pendingSynaxariumJump = false;
      final outline = _memoizedOutline(readings).$1;
      ReadingsOutlineEntry? synaxEntry;
      for (final entry in outline) {
        if (entry.kind == 'synaxarium' || entry.sectionKey == 'synaxarium') {
          synaxEntry = entry;
          break;
        }
      }
      if (synaxEntry == null) return;
      final items = _memoizedKatamerosItems(readings, context.isAr);
      unawaited(_jumpToEntry(synaxEntry, items));
    });
  }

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
      _pendingSynaxariumJump = _isSynaxariumTab(widget.initialTab);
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
    final dateOrStoreChanged = oldWidget.dateIso != widget.dateIso || storeChanged;
    if (oldWidget.initialTab != widget.initialTab) {
      final newTab = widget.initialTab == 'verse' ? 1 : 0;
      if (_selectedTab != newTab) {
        if (newTab == 1) {
          _cancelOutlineSync();
          _resetFocusPostFrame();
        }
        _selectedTab = newTab;
      }
      if (_isSynaxariumTab(widget.initialTab)) {
        _pendingSynaxariumJump = true;
        if (!dateOrStoreChanged && !_isLoading && _readings != null && _readings!.date == _currentIso) {
          _schedulePendingSynaxariumJump(generation: _loadGeneration);
        }
      } else {
        _pendingSynaxariumJump = false;
      }
    }
    if (dateOrStoreChanged) {
      final parsed = _tryParseIsoDate(widget.dateIso);
      _dateValid = parsed != null;
      _currentDate = parsed ?? _todayCairoDate();
      _pendingSynaxariumJump = _isSynaxariumTab(widget.initialTab);
      _resetScroll(postFrame: true);
      _loadReadings();
    }
  }

  @override
  void dispose() {
    _cancelOutlineSync();
    _datePickerHandle.dispose();
    _activeOutlineId.dispose();
    _scrollProgress.dispose();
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
    _cancelOutlineSync();
    _activeOutlineId.value = null;
    _scrollProgress.value = 0.0;
    _anchorKeys.clear();
    if (_collapsedSections.isNotEmpty) {
      _collapsedSections.clear();
      _collapsedVersion++;
    }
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
      setState(() {
        _collapsedSections.remove(entry.sectionAnchorId);
        _collapsedVersion++;
      });
      await SchedulerBinding.instance.endOfFrame;
      if (!mounted || gen != _jumpGeneration) return;
      if (_readings != null) items = _memoizedKatamerosItems(_readings!, context.isAr);
    }
    _activeOutlineId.value = entry.id;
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

  void _cancelOutlineSync() {
    _outlineSyncTimer?.cancel();
    _outlineSyncTimer = null;
    _outlineSyncScheduled = false;
  }

  void _requestOutlineSyncFrame() {
    if (_isProgrammaticJump || _outlineSyncScheduled || _readings == null) return;
    _outlineSyncScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final wasScheduled = _outlineSyncScheduled;
      _outlineSyncScheduled = false;
      if (!wasScheduled || !mounted || _isProgrammaticJump || _selectedTab != 0) return;
      _syncActiveOutlineFromScroll();
    });
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  void _scheduleOutlineSync({bool immediate = false}) {
    if (_isProgrammaticJump || _readings == null) return;
    if (immediate) {
      _outlineSyncTimer?.cancel();
      _outlineSyncTimer = null;
      _requestOutlineSyncFrame();
      return;
    }
    if (_outlineSyncScheduled || _outlineSyncTimer != null) return;
    _outlineSyncTimer = Timer(_outlineSyncThrottle, () {
      _outlineSyncTimer = null;
      if (!mounted || _isProgrammaticJump || _selectedTab != 0) return;
      _requestOutlineSyncFrame();
    });
  }

  void _syncActiveOutlineFromScroll() {
    debugOnOutlineSync?.call();
    final outline = _currentOutline;
    if (outline.length < 2 || !_scrollController.hasClients) return;
    final scrollOffset = _scrollController.position.pixels;
    if (scrollOffset <= 24.0) {
      final firstId = outline.first.id;
      if (_activeOutlineId.value != firstId) {
        _activeOutlineId.value = firstId;
      }
      return;
    }
    final thresholdY = _jumpBarBottomY() + 16.0;
    final anchorTops = <String, double>{};
    for (final entry in outline) {
      final box = _anchorKeys[entry.id]?.currentContext?.findRenderObject() as RenderBox?;
      if (box != null && box.attached && box.hasSize) {
        final top = box.localToGlobal(Offset.zero).dy;
        anchorTops[entry.id] = top;
        if (top > thresholdY) break;
      }
    }
    final nextId = resolveActiveReadingsOutlineId(
      outline: outline,
      anchorTops: anchorTops,
      thresholdY: thresholdY,
      scrollOffset: scrollOffset,
    );
    if (nextId != null && nextId != _activeOutlineId.value) {
      _activeOutlineId.value = nextId;
    }
  }

  void _updateScrollProgress(ScrollMetrics metrics) {
    final max = metrics.maxScrollExtent;
    final next = max <= 0.0 ? 0.0 : (metrics.pixels / max).clamp(0.0, 1.0);
    if ((next - _scrollProgress.value).abs() >= 0.002 || next == 0.0 || next == 1.0) {
      _scrollProgress.value = next;
    }
  }

  bool _onScrollMetricsNotification(ScrollMetricsNotification n) {
    if (_selectedTab != 0 || n.depth != 0 || n.metrics.axis != Axis.vertical) return false;
    _updateScrollProgress(n.metrics);
    return false;
  }

  bool _onScrollEndNotification(ScrollEndNotification n) {
    if (_selectedTab != 0 || n.depth != 0 || n.metrics.axis != Axis.vertical) return false;
    _updateScrollProgress(n.metrics);
    if (_isProgrammaticJump) return false;
    _scheduleOutlineSync(immediate: true);
    return false;
  }

  bool _onScrollEvent(ScrollNotification n) {
    if (n is ScrollUpdateNotification) return _onScrollNotification(n);
    if (n is ScrollEndNotification) return _onScrollEndNotification(n);
    return false;
  }

  bool _onScrollNotification(ScrollUpdateNotification n) {
    if (_selectedTab != 0 || n.metrics.axis != Axis.vertical) return false;
    _updateScrollProgress(n.metrics);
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
      _pendingSynaxariumJump = false;
      setState(() {
        _isLoading = false;
        _fromCache = false;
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
        case ReadingsLoaded(:final readings, :final fromCache):
          setState(() {
            _readings = readings;
            _fromCache = fromCache;
            _errorKind = null;
            _isLoading = false;
          });
          if (_pendingSynaxariumJump) {
            _schedulePendingSynaxariumJump(generation: generation);
          }
        case ReadingsNotAvailable():
          setState(() {
            _readings = null;
            _fromCache = false;
            _errorKind = _ReadingsErrorKind.notAvailable;
            _isLoading = false;
          });
        case ReadingsNetworkError():
          setState(() {
            _readings = null;
            _fromCache = false;
            _errorKind = _ReadingsErrorKind.networkError;
            _isLoading = false;
          });
      }
    } catch (e, st) {
      final offline = mounted && !(ref.read(connectivityProvider).value ?? ref.read(connectivityEnvProvider).isOnline);
      if (!offline && !ReadingsStore.isConnectivityError(e)) {
        ErrorReporting.capture(e, st, section: 'content:readings', source: 'page');
      }
      if (!mounted || generation != _loadGeneration) return;
      setState(() {
        _readings = null;
        _fromCache = false;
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
      _pendingSynaxariumJump = false;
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

  Future<void> _pickDate() => runDeferredAction(
        context: context,
        loadLibrary: date_picker.loadLibrary,
        source: 'readings_date_picker',
        handle: _datePickerHandle,
        guardKey: _datePickerHandle,
        onLoadingChanged: (loading) {
          if (mounted) setState(() => _loadingDatePicker = loading);
        },
        onLoaded: () async {
          if (!mounted) return;
          final today = _todayCairoDate();
          final firstDate = DateTime(today.year - 1, today.month, today.day);
          final lastDate = DateTime(today.year + 1, today.month, today.day);
          var initialDate = DateTime(_currentDate.year, _currentDate.month, _currentDate.day);
          if (initialDate.isBefore(firstDate)) {
            initialDate = firstDate;
          } else if (initialDate.isAfter(lastDate)) {
            initialDate = lastDate;
          }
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
        },
      );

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
    _pendingSynaxariumJump = false;
    if (tab == 1) {
      _cancelOutlineSync();
      ref.read(readerFocusModeProvider.notifier).setFocus(false);
    }
    _scrollProgress.value = 0.0;
    setState(() => _selectedTab = tab);
    _syncRoute(tab: tab);
  }

  void _shiftDay(int deltaDays) => _navigateToDate(_currentDate.add(Duration(days: deltaDays)));

  void _scrollToTop() {
    _scrollAccumulator = 0.0;
    ref.read(readerFocusModeProvider.notifier).setFocus(false);
    if (!_scrollController.hasClients) return;
    if (MediaQuery.disableAnimationsOf(context)) {
      _scrollController.jumpTo(0.0);
      _scrollProgress.value = 0.0;
    } else {
      _scrollController.animateTo(
        0.0,
        duration: const Duration(milliseconds: 280),
        curve: Curves.easeOutCubic,
      );
    }
  }

  String _formatVersePayload(Verse verse, {required bool english}) {
    final disp = verse.display(english: english);
    return formatVerseShareText(
      verse: disp.text,
      ref: disp.ref,
      parishName: shareParishName(context, ref.read(settingsProvider).value),
      path: '/readings/$_currentIso?tab=verse',
      english: english,
    );
  }

  void _shareVerse(Verse verse) {
    final text = _formatVersePayload(verse, english: !context.isAr);
    shareOrCopy(
      context,
      title: context.tr('readingsVerseOfDay'),
      shareText: text,
      copyText: text,
      copiedMessage: context.tr('copied'),
      copyFailedMessage: context.tr('passageCopyFailed'),
    );
  }

  void _shareVerseWhatsapp(Verse verse) {
    final english = !context.isAr;
    final parishName = shareParishName(context, ref.read(settingsProvider).value);
    final text = _formatVersePayload(verse, english: english);
    openUrl(
      whatsappShareUri(
        title: '',
        text: text,
        parishName: parishName,
        path: '/readings/$_currentIso?tab=verse',
        english: english,
      ).toString(),
    );
  }

  void _copyVerse(Verse verse) {
    final text = _formatVersePayload(verse, english: !context.isAr);
    copyTextWithFeedback(
      context,
      text: text,
      copiedMessage: context.tr('copied'),
      copyFailedMessage: context.tr('passageCopyFailed'),
    );
  }

  void _shareReading(Verse? verse) {
    final isAr = context.isAr;
    final english = !isAr;
    if (_selectedTab == 1 && verse != null) {
      _shareVerse(verse);
      return;
    }

    final parishName = shareParishName(context, ref.read(settingsProvider).value);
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
      shareText: '$title\n$parishName\n$url',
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
      _shareVerseWhatsapp(verse);
      return;
    }

    final parishName = shareParishName(context, ref.read(settingsProvider).value);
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
        parishName: parishName,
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
    final active = _currentOutline.where((e) => e.id == _activeOutlineId.value).firstOrNull;
    if (active != null && active.sectionAnchorId == sectionId) {
      _activeOutlineId.value = sectionId;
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
        _scrollProgress.value = 0.0;
        ref.read(readerFocusModeProvider.notifier).setFocus(false);
      } else if (_scrollController.hasClients) {
        _updateScrollProgress(_scrollController.position);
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
      _collapsedVersion++;
      if (collapsed) _resyncActiveForCollapsedSection(id);
    });
    if (collapsed) _postCollapseCleanup();
  }

  void _toggleAllSections(List<String> ids) {
    final collapsingAll = !ids.every(_collapsedSections.contains);
    setState(() {
      if (collapsingAll) {
        _collapsedSections.addAll(ids);
        if (_currentOutline.isNotEmpty) _activeOutlineId.value = _currentOutline.first.id;
      } else {
        _collapsedSections.clear();
      }
      _collapsedVersion++;
    });
    if (collapsingAll) {
      _scrollAccumulator = 0.0;
      ref.read(readerFocusModeProvider.notifier).setFocus(false);
    }
    _postCollapseCleanup();
  }

  ThemeData _memoizedReadingsTheme(BuildContext context, OccasionColors pal, {required bool isLocalDark}) {
    final parentTheme = isLocalDark ? null : Theme.of(context);
    final locale = isLocalDark ? Localizations.maybeLocaleOf(context) : null;
    final key = (pal.key, pal.palette, isLocalDark, parentTheme, locale);
    final cached = _cachedReadingsTheme;
    if (cached != null && _cachedReadingsThemeKey == key) return cached;
    _cachedReadingsThemeKey = key;
    final built = buildReadingsTheme(context, pal, isLocalDark: isLocalDark);
    _cachedReadingsTheme = built;
    debugOnReadingsThemeBuilt?.call();
    return built;
  }

  List<_KatamerosItem> _memoizedKatamerosItems(DayReadings readings, bool isAr) {
    final key = (readings, isAr, _collapsedVersion);
    final cached = _cachedKatamerosItems;
    if (cached != null && _cachedKatamerosItemsKey == key) return cached;
    _cachedKatamerosItemsKey = key;
    final items = _buildKatamerosItems(readings, isAr);
    _cachedKatamerosItems = items;
    debugOnKatamerosItemsBuilt?.call();
    return items;
  }

  (List<ReadingsOutlineEntry>, Set<String>) _memoizedOutline(DayReadings readings) {
    if (identical(_cachedOutlineReadings, readings)) {
      return (_cachedOutline, _cachedOutlineIds);
    }
    _cachedOutlineReadings = readings;
    _cachedOutline = buildReadingsOutline(readings);
    _cachedOutlineIds = {for (final e in _cachedOutline) e.id};
    return (_cachedOutline, _cachedOutlineIds);
  }

  List<_KatamerosItem> _buildKatamerosItems(DayReadings readings, bool isAr) {
    final items = <_KatamerosItem>[];
    final feastTitle = readings.title(isAr);
    if (feastTitle.isNotEmpty) {
      items.add(_CommemorationItem(feastTitle));
    }

    final seenSectionCounts = <String, int>{};
    final seenAllSectionCounts = <String, int>{};
    for (final section in readings.sections) {
      final widgetOrdinal = seenAllSectionCounts[section.key] ?? 0;
      seenAllSectionCounts[section.key] = widgetOrdinal + 1;
      if (section.readings.isEmpty) {
        items.add(_SectionHeaderItem(section.key, section, sectionOrdinal: widgetOrdinal));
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
          sectionOrdinal: widgetOrdinal,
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
            sectionOrdinal: widgetOrdinal,
            anchorId: readingsItemAnchorId(section.key, count, i),
          ),
        );
      }
    }

    items.add(const _AttributionItem());
    return items;
  }

  void _restoreControlsOnTap() {
    if (!ref.read(readerFocusModeProvider)) return;
    _scrollAccumulator = 0.0;
    ref.read(readerFocusModeProvider.notifier).setFocus(false);
  }

  Widget _centeredColumn(Widget child) => Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: kReadingsMaxWidth),
          child: SizedBox(width: double.infinity, child: child),
        ),
      );

  @override
  Widget build(BuildContext context) {
    debugOnReadingsPageBuild?.call();
    registerStrings(readingsPageStrings);
    ref.listen<AsyncValue<bool>>(connectivityProvider, (prev, next) {
      if (prev?.value == false &&
          next.value == true &&
          _errorKind == _ReadingsErrorKind.networkError &&
          !_isLoading &&
          _dateValid) {
        _loadReadings(forceFetch: true);
      }
    });
    final isOffline = ref.watch(connectivityProvider.select((c) => c.value == false));
    final darkReadingMode = ref.watch(readingDarkModeProvider);
    ref.watch(readingSpacingProvider);
    ref.watch(settingsProvider);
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
        : features.seasonVerses.activeSetForLiturgicalDate(seasons.value ?? const [], _currentDate);
    final verse = seasonsLoading
        ? null
        : resolveSeasonalVerse(features.dailyVerse, verses, noon, day: _currentDate, seasonSet: seasonSet);

    final osTextScaler = MediaQuery.textScalerOf(context);
    final osScale = osTextScaler.scale(16) / 16;
    final headerScale = osTextScaler.clamp(maxScaleFactor: 2.0).scale(16) / 16;
    final effectiveBodyScale = (osScale * textScale).clamp(0.85, 2.5);
    final todayUtc = ref.watch(liturgicalDayProvider.select((d) => d.date));
    final todayIso = _formatIso(todayUtc);
    final tomorrowIso = _formatIso(todayUtc.add(const Duration(days: 1)));
    final isTomorrow = _currentIso == tomorrowIso;

    final versesLoading =
        !hasFixedVerse && (seasonsLoading || (seasonSet.isEmpty && !versesAsync.hasValue && !versesAsync.hasError));
    final readingsTheme = _memoizedReadingsTheme(context, pal, isLocalDark: isLocalDark);
    final chrome = _buildHeader(
      context,
      pal,
      isAr,
      textScale,
      coptic,
      todayIso,
      isTomorrow: isTomorrow,
      verse: verse,
    );
    return Theme(
      data: readingsTheme,
      child: Material(
        color: isLocalDark ? pal.background : Colors.transparent,
        child: IconTheme.merge(
          data: IconThemeData(color: pal.ink),
          child: SafeArea(
            bottom: false,
            child: Column(
              children: [
                Consumer(
                  child: chrome,
                  builder: (context, ref, child) {
                    final focusMode = ref.watch(readerFocusModeProvider);
                    return AnimatedCrossFade(
                      key: const Key('readingsChromeAnimator'),
                      duration: const Duration(milliseconds: 200),
                      crossFadeState: focusMode ? CrossFadeState.showSecond : CrossFadeState.showFirst,
                      firstChild: child!,
                      secondChild: const SizedBox(width: double.infinity, height: 0),
                    );
                  },
                ),
                Expanded(
                  child: _selectedTab == 0
                      ? _buildKatamerosTab(
                          pal,
                          isAr,
                          (body: effectiveBodyScale, header: headerScale),
                          todayIso,
                          verse: verse,
                          showOfflineCacheChip: isOffline && _fromCache,
                        )
                      : _buildVerseTab(verse, pal, isAr, effectiveBodyScale, versesLoading: versesLoading),
                ),
              ],
            ),
          ),
        ),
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
    final clampedScaler = MediaQuery.textScalerOf(context).clamp(maxScaleFactor: 2.0);
    final highScale = clampedScaler.scale(16) / 16 > 1.5;
    final narrowViewport = MediaQuery.sizeOf(context).width < 360;
    final hPad = narrowViewport ? 6.0 : 12.0;
    return MediaQuery(
      data: MediaQuery.of(context).copyWith(textScaler: clampedScaler),
      child: Container(
        padding: EdgeInsets.fromLTRB(hPad, (highScale || narrowViewport) ? 2 : 12, hPad, 0),
        decoration: BoxDecoration(
          color: pal.background,
          border: Border(bottom: BorderSide(color: pal.hairline.withValues(alpha: 0.55))),
        ),
        child: _centeredColumn(
          Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _buildDayNavBar(
                pal,
                isAr,
                (coptic: coptic, isTomorrow: isTomorrow, isNotToday: _currentIso != todayIso),
              ),
              _buildMinimalControlsBar(pal, isAr, textScale, verse: verse),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildFastingBadge(OccasionColors pal, bool isAr) {
    final fast = formatReadingsFastStatus(
      _currentDate,
      isAr: isAr,
      nonFastingLabel: context.tr('readingsNonFasting'),
      weeklyFastLabel: context.tr('readingsWeeklyFast'),
    );
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 1.5),
      decoration: BoxDecoration(
        color: pal.surfaceAlt,
        borderRadius: BorderRadius.circular(999),
      ),
      child: Text(
        fast.label,
        key: const Key('readingsFastingStatus'),
        style: TextStyle(
          fontSize: 14,
          fontWeight: fast.isFasting ? FontWeight.w700 : FontWeight.w600,
          color: fast.isFasting ? pal.primary : pal.muted,
          height: 1.45,
        ),
      ),
    );
  }

  Widget _buildStatusLineContent(
    OccasionColors pal,
    bool isAr,
    ({String coptic, bool isTomorrow, bool narrow}) status,
  ) {
    final gregorianLabel = '${weekdayName(_currentDate.weekday, arabic: isAr)} ${formatDate(_currentDate, arabic: isAr)}';
    final tomorrowBadge = status.isTomorrow
        ? Container(
            key: const Key('tomorrowReadingsBadge'),
            padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 1),
            decoration: BoxDecoration(color: pal.primary, borderRadius: BorderRadius.circular(999)),
            child: Text(
              context.tr('tomorrowReadings'),
              style: TextStyle(fontSize: 14, fontWeight: FontWeight.w700, color: pal.onPrimary, height: 1.45),
            ),
          )
        : null;
    final fastBadge = _buildFastingBadge(pal, isAr);
    final gregorianText = Semantics(
      header: true,
      child: Text(
        gregorianLabel,
        key: const Key('readingsDateHeaderText'),
        textAlign: TextAlign.center,
        style: TextStyle(fontSize: 14, fontWeight: FontWeight.w700, color: pal.ink, height: 1.45),
      ),
    );
    final copticText = Text(
      status.coptic,
      key: const Key('readingsCopticDateText'),
      textAlign: TextAlign.center,
      style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600, color: pal.goldText, height: 1.45),
    );
    final calIcon = _loadingDatePicker
        ? DeferredActionSpinner(size: 13.5, color: pal.muted)
        : Icon(Icons.calendar_today_rounded, size: 13.5, color: pal.muted);
    if (status.narrow) {
      return Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          Wrap(
            alignment: WrapAlignment.center,
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 6,
            runSpacing: 0,
            children: [?tomorrowBadge, fastBadge, gregorianText, calIcon],
          ),
          copticText,
        ],
      );
    }
    return Wrap(
      alignment: WrapAlignment.center,
      crossAxisAlignment: WrapCrossAlignment.center,
      spacing: 10,
      runSpacing: 2,
      children: [?tomorrowBadge, fastBadge, gregorianText, copticText, calIcon],
    );
  }

  Widget _buildTodayPill(OccasionColors pal) {
    return Semantics(
      button: true,
      child: InkWell(
        key: const Key('readingsHeaderTodayButton'),
        borderRadius: BorderRadius.circular(999),
        onTap: _goToToday,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
          child: Center(
            widthFactor: 1.0,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 4),
              decoration: BoxDecoration(
                color: pal.surface,
                borderRadius: BorderRadius.circular(999),
                border: Border.all(color: pal.controlBorder),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(Icons.today_rounded, size: 14, color: pal.primary),
                  const SizedBox(width: 5),
                  Text(
                    context.tr('readingsToday'),
                    style: TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w700,
                      color: pal.primary,
                      height: 1.45,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildDayNavBar(
    OccasionColors pal,
    bool isAr,
    ({String coptic, bool isTomorrow, bool isNotToday}) status,
  ) {
    final isRtl = Directionality.of(context) == TextDirection.rtl;
    final scaleFactor = MediaQuery.textScalerOf(context).scale(16) / 16;
    final iconStyle = IconButton.styleFrom(
      foregroundColor: pal.muted,
      minimumSize: const Size(48, 48),
      tapTargetSize: MaterialTapTargetSize.padded,
    );
    final prevButton = IconButton(
      key: const Key('prevDayButton'),
      style: iconStyle,
      icon: Icon(
        isRtl ? Icons.arrow_forward_rounded : Icons.arrow_back_rounded,
        size: 18,
        textDirection: TextDirection.ltr,
      ),
      tooltip: context.tr('readingsPrevDay'),
      onPressed: () => _shiftDay(-1),
    );
    final nextButton = IconButton(
      key: const Key('nextDayButton'),
      style: iconStyle,
      icon: Icon(
        isRtl ? Icons.arrow_back_rounded : Icons.arrow_forward_rounded,
        size: 18,
        textDirection: TextDirection.ltr,
      ),
      tooltip: context.tr('readingsNextDay'),
      onPressed: () => _shiftDay(1),
    );
    return LayoutBuilder(
      builder: (context, constraints) {
        final narrow = constraints.maxWidth < 460 || scaleFactor > 1.3;
        final stackNav = scaleFactor > 1.5 && constraints.maxWidth < 400;
        final dateTap = Tooltip(
          message: context.tr('readingsPickDate'),
          child: InkWell(
            key: const Key('pickReadingsDateButton'),
            borderRadius: BorderRadius.circular(8),
            onTap: _pickDate,
            child: KeyedSubtree(
              key: const Key('readingsDateHeaderTap'),
              child: ConstrainedBox(
                constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
                child: Padding(
                  padding: EdgeInsets.symmetric(horizontal: 4, vertical: narrow ? 0 : 3),
                  child: Center(
                    child: _buildStatusLineContent(
                      pal,
                      isAr,
                      (
                        coptic: status.coptic,
                        isTomorrow: status.isTomorrow,
                        narrow: narrow,
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
        final rawNavRow = stackNav
            ? Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      prevButton,
                      if (status.isNotToday) Flexible(child: _buildTodayPill(pal)),
                      nextButton,
                    ],
                  ),
                  Padding(padding: const EdgeInsets.symmetric(horizontal: 2), child: dateTap),
                ],
              )
            : Row(children: [prevButton, Expanded(child: dateTap), nextButton]);
        final navRow = constraints.maxWidth > 520
            ? Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 500),
                  child: rawNavRow,
                ),
              )
            : rawNavRow;
        if (!status.isNotToday || stackNav) return navRow;
        return Column(
          mainAxisSize: MainAxisSize.min,
          children: [navRow, _buildTodayPill(pal)],
        );
      },
    );
  }

  Widget _buildQuietTab({
    required Key key,
    required String label,
    required bool selected,
    required OccasionColors pal,
    required VoidCallback onTap,
    bool compact = false,
    bool narrowPadding = false,
    bool posterFramed = false,
  }) {
    final tabLabel = Center(
      widthFactor: posterFramed ? null : 1.0,
      child: Text(
        label,
        textAlign: TextAlign.center,
        style: TextStyle(
          fontSize: 14,
          fontWeight: selected ? FontWeight.w700 : (posterFramed ? FontWeight.w600 : FontWeight.w500),
          color: selected ? pal.primary : (pal.dark ? pal.ink.withValues(alpha: 0.80) : pal.muted),
          height: 1.45,
        ),
      ),
    );
    if (posterFramed) {
      final radius = BorderRadius.circular(12);
      final bg = selected ? pal.surface : pal.surfaceAlt.withValues(alpha: pal.dark ? 0.75 : 0.72);
      return Semantics(
        role: SemanticsRole.tab,
        button: true,
        selected: selected,
        child: Material(
          color: bg,
          clipBehavior: Clip.antiAlias,
          shape: RoundedRectangleBorder(
            borderRadius: radius,
            side: BorderSide(
              color: selected ? pal.controlBorder : pal.controlBorder.withValues(alpha: 0.85),
            ),
          ),
          child: FocusRingInkWell(
            inkWellKey: key,
            borderRadius: radius,
            focusBorderColor: pal.primary,
            onTap: onTap,
            child: Stack(
              alignment: Alignment.center,
              children: [
                ConstrainedBox(
                  constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
                  child: Padding(
                    padding: EdgeInsets.symmetric(
                      horizontal: compact ? 4 : 12,
                      vertical: compact ? 0 : 6,
                    ),
                    child: tabLabel,
                  ),
                ),
                if (selected)
                  Positioned(
                    left: 0,
                    right: 0,
                    bottom: 0,
                    height: 3,
                    child: IgnorePointer(
                      child: ColoredBox(color: pal.primary),
                    ),
                  ),
              ],
            ),
          ),
        ),
      );
    }
    return Semantics(
      role: SemanticsRole.tab,
      button: true,
      selected: selected,
      child: FocusRingInkWell(
        inkWellKey: key,
        borderRadius: BorderRadius.circular(8),
        focusBorderColor: pal.primary,
        onTap: onTap,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
          child: Container(
            padding: EdgeInsets.symmetric(
              horizontal: compact ? 0 : (narrowPadding ? 2 : 10),
              vertical: (compact || narrowPadding) ? 2 : 4,
            ),
            decoration: BoxDecoration(
              border: Border(
                bottom: BorderSide(
                  color: selected ? pal.primary : Colors.transparent,
                  width: 2,
                ),
              ),
            ),
            child: tabLabel,
          ),
        ),
      ),
    );
  }

  void _openMoreMenu(
    OccasionColors pal, {
    Verse? verse,
    bool includeDarkToggle = false,
  }) {
    final isLineSpacing = ref.read(readingSpacingProvider) == ReadingSpacing.line;
    final darkMode = ref.read(readingDarkModeProvider);
    final collapsibleIds = _selectedTab == 0 ? _collapsibleSectionIds(_readings) : const <String>[];
    final allCollapsed = collapsibleIds.isNotEmpty && collapsibleIds.every(_collapsedSections.contains);
    showReadingsActionSheet(
      context,
      pal: pal,
      sheetKey: const Key('readingsMoreMenu'),
      actions: [
        if (includeDarkToggle && !context.pal.dark)
          ReadingsMenuAction(
            key: const Key('readingDarkModeToggle'),
            icon: darkMode ? Icons.light_mode_rounded : Icons.dark_mode_rounded,
            label: context.tr(darkMode ? 'readingsLightMode' : 'readingsDarkMode'),
            onTap: () => ref.read(readingDarkModeProvider.notifier).toggle(),
          ),
        if (_selectedTab == 0)
          ReadingsMenuAction(
            key: const Key('readingSpacingToggle'),
            icon: isLineSpacing ? Icons.notes_rounded : Icons.view_agenda_outlined,
            label: context.tr(isLineSpacing ? 'readingsParagraphSpacing' : 'readingsLineSpacing'),
            onTap: () => ref.read(readingSpacingProvider.notifier).toggle(),
          ),
        if (collapsibleIds.length >= 2)
          ReadingsMenuAction(
            key: const Key('readingsCollapseAllButton'),
            icon: allCollapsed ? Icons.unfold_more_rounded : Icons.unfold_less_rounded,
            label: context.tr(allCollapsed ? 'readingsExpandAll' : 'readingsCollapseAll'),
            onTap: () => _toggleAllSections(collapsibleIds),
          ),
        ReadingsMenuAction(
          key: const Key('shareReadingButton'),
          icon: Icons.share_rounded,
          label: context.tr('readingsShare'),
          onTap: () => _shareReading(verse),
        ),
        ReadingsMenuAction(
          key: const Key('readingsWhatsappShare'),
          icon: Icons.chat_rounded,
          iconColor: whatsappGreen,
          label: context.tr('shareWhatsapp'),
          onTap: () => _shareReadingWhatsapp(verse),
        ),
      ],
    );
  }

  Widget _buildMinimalControlsBar(
    OccasionColors pal,
    bool isAr,
    double textScale, {
    Verse? verse,
  }) {
    final darkMode = ref.read(readingDarkModeProvider);
    final showDarkToggle = !context.pal.dark;
    return LayoutBuilder(
      builder: (context, constraints) {
        final osScale = MediaQuery.textScalerOf(context).scale(16) / 16;
        final compact = constraints.maxWidth < 370;
        final narrowTabs = constraints.maxWidth < 460;
        final wrapBar = constraints.maxWidth < 430 || (osScale > 1.25 && constraints.maxWidth < 720);
        final moveDarkToMenu = showDarkToggle && constraints.maxWidth < 350;
        final tabItems = [
          _buildQuietTab(
            key: const Key('katamerosTabButton'),
            label: context.tr('readingsTabKatameros'),
            selected: _selectedTab == 0,
            pal: pal,
            compact: compact,
            narrowPadding: narrowTabs,
            posterFramed: wrapBar,
            onTap: () => _selectTab(0),
          ),
          _buildQuietTab(
            key: const Key('verseTabButton'),
            label: context.tr('readingsTabVerse'),
            selected: _selectedTab == 1,
            pal: pal,
            compact: compact,
            narrowPadding: narrowTabs,
            posterFramed: wrapBar,
            onTap: () => _selectTab(1),
          ),
        ];
        final tabs = Semantics(
          role: SemanticsRole.tabBar,
          container: true,
          child: Row(
            children: [
              if (wrapBar || narrowTabs) ...[
                Expanded(child: tabItems[0]),
                if (wrapBar) const SizedBox(width: 10),
                Expanded(child: tabItems[1]),
              ] else ...[
                Flexible(child: tabItems[0]),
                const SizedBox(width: 2),
                Flexible(child: tabItems[1]),
              ],
            ],
          ),
        );
        final controlGap = wrapBar ? 8.0 : (narrowTabs ? 4.0 : 6.0);
        final controlItems = [
          _buildFontSizeControl(pal, isAr, textScale, compact: compact),
          if (showDarkToggle && !moveDarkToMenu)
            IconButton(
              key: const Key('readingDarkModeToggle'),
              tooltip: context.tr(darkMode ? 'readingsLightMode' : 'readingsDarkMode'),
              style: IconButton.styleFrom(
                foregroundColor: darkMode ? pal.primary : pal.muted,
                backgroundColor: pal.surface,
                side: BorderSide(color: pal.controlBorder),
                minimumSize: const Size(48, 48),
                tapTargetSize: MaterialTapTargetSize.padded,
              ),
              icon: Icon(darkMode ? Icons.light_mode_rounded : Icons.dark_mode_rounded, size: 20),
              onPressed: () => ref.read(readingDarkModeProvider.notifier).toggle(),
            ),
          IconButton(
            key: const Key('readingsMoreMenuButton'),
            tooltip: context.tr('readingsMoreOptions'),
            style: IconButton.styleFrom(
              foregroundColor: pal.muted,
              backgroundColor: pal.surface,
              side: BorderSide(color: pal.controlBorder),
              minimumSize: const Size(48, 48),
              tapTargetSize: MaterialTapTargetSize.padded,
            ),
            icon: const Icon(Icons.more_horiz_rounded, size: 20),
            onPressed: () => _openMoreMenu(pal, verse: verse, includeDarkToggle: moveDarkToMenu),
          ),
        ];
        if (wrapBar) {
          final tightVertical = constraints.maxWidth < 340 || osScale > 1.5;
          return Padding(
            padding: EdgeInsets.only(bottom: tightVertical ? 2 : 8),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                tabs,
                SizedBox(height: tightVertical ? 2 : 8),
                PosterSurfaceCard(
                  elevated: false,
                  variant: PosterSurfaceVariant.parchment,
                  radius: 16,
                  padding: EdgeInsets.symmetric(
                    horizontal: constraints.maxWidth < 340 ? 4 : 8,
                    vertical: tightVertical ? 0 : 6,
                  ),
                  child: Align(
                    alignment: AlignmentDirectional.centerEnd,
                    child: Wrap(
                      spacing: controlGap,
                      runSpacing: tightVertical ? 2 : 6,
                      alignment: WrapAlignment.end,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: controlItems,
                    ),
                  ),
                ),
              ],
            ),
          );
        }
        return Row(
          children: [
            Expanded(child: tabs),
            SizedBox(width: narrowTabs ? 2 : 4),
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                for (var i = 0; i < controlItems.length; i++) ...[
                  if (i > 0) SizedBox(width: controlGap),
                  controlItems[i],
                ],
              ],
            ),
          ],
        );
      },
    );
  }

  Widget _buildFontSizeStepButton(
    OccasionColors pal, {
    required ({Key key, String label, String tooltip}) meta,
    required VoidCallback? onPressed,
  }) {
    final enabled = onPressed != null;
    return IconButton(
      key: meta.key,
      tooltip: meta.tooltip,
      padding: EdgeInsets.zero,
      constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
      style: IconButton.styleFrom(
        foregroundColor: pal.ink,
        disabledForegroundColor: pal.muted,
        disabledBackgroundColor: pal.surfaceAlt,
        tapTargetSize: MaterialTapTargetSize.padded,
        minimumSize: const Size(48, 48),
      ),
      icon: Text(
        meta.label,
        style: TextStyle(
          fontSize: 14,
          fontWeight: FontWeight.w700,
          color: enabled ? pal.ink : pal.muted,
          decoration: enabled ? null : TextDecoration.lineThrough,
          decorationColor: pal.muted,
          height: 1.45,
        ),
      ),
      onPressed: onPressed,
    );
  }

  Widget _buildFontSizeControl(
    OccasionColors pal,
    bool isAr,
    double textScale, {
    bool compact = false,
  }) {
    final scalePercent = (textScale * 100).round();
    final canReset = textScale != 1.0;
    return DecoratedBox(
      key: const Key('fontSizeControl'),
      decoration: BoxDecoration(
        color: pal.surface,
        borderRadius: BorderRadius.circular(24),
        border: Border.all(color: pal.controlBorder),
      ),
      child: Wrap(
        alignment: WrapAlignment.center,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          _buildFontSizeStepButton(
            pal,
            meta: (
              key: const Key('fontSizeMinus'),
              label: context.tr('readingsFontMinus'),
              tooltip: context.tr('readingsSmallerText'),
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
            child: FocusRingInkWell(
              inkWellKey: const Key('fontSizeReset'),
              borderRadius: BorderRadius.circular(6),
              focusBorderColor: pal.primary,
              onTap: canReset
                  ? () => ref.read(readingTextScaleProvider.notifier).reset()
                  : null,
              child: ConstrainedBox(
                constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 8),
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      border: Border.symmetric(
                        vertical: BorderSide(
                          color: pal.controlBorder.withValues(alpha: 0.42),
                          width: 1,
                        ),
                      ),
                    ),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 8),
                      child: Center(
                        widthFactor: 1.0,
                        child: Text(
                          '$scalePercent%',
                          textDirection: TextDirection.ltr,
                          style: TextStyle(
                            fontSize: 14,
                            fontWeight: FontWeight.w700,
                            fontFeatures: const [FontFeature.tabularFigures()],
                            color: canReset ? pal.primary : pal.muted,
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
          _buildFontSizeStepButton(
            pal,
            meta: (
              key: const Key('fontSizePlus'),
              label: context.tr('readingsFontPlus'),
              tooltip: context.tr('readingsLargerText'),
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
    final pillStyle = FilledButton.styleFrom(
      minimumSize: const Size(48, 48),
      shape: const StadiumBorder(),
      tapTargetSize: MaterialTapTargetSize.padded,
    );
    final outlinedStyle = OutlinedButton.styleFrom(
      minimumSize: const Size(48, 48),
      shape: const StadiumBorder(),
      tapTargetSize: MaterialTapTargetSize.padded,
    );
    if (isNotAvailable && isOtherDay) {
      return SizedBox(
        width: double.infinity,
        child: FilledButton(
          key: const Key('readingsGoToTodayButton'),
          style: pillStyle,
          onPressed: _goToToday,
          child: _buttonLabel(Icons.today_rounded, context.tr('readingsGoToToday')),
        ),
      );
    }
    final retryButton = FilledButton(
      key: const Key('readingsRetryButton'),
      style: pillStyle,
      onPressed: () => _loadReadings(forceFetch: true),
      child: _buttonLabel(Icons.refresh_rounded, context.tr('readingsRetry')),
    );
    if (isNotAvailable || !isOtherDay) {
      return SizedBox(width: double.infinity, child: retryButton);
    }
    return Wrap(
      alignment: WrapAlignment.center,
      spacing: 12,
      runSpacing: 12,
      children: [
        retryButton,
        OutlinedButton(
          key: const Key('readingsGoToTodayButton'),
          style: outlinedStyle,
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

  Widget _buildOfflineCacheChip(OccasionColors pal) {
    return Semantics(
      liveRegion: true,
      child: Container(
        key: const Key('readingsOfflineCacheChip'),
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 3),
        decoration: BoxDecoration(
          color: pal.surfaceAlt,
          borderRadius: BorderRadius.circular(999),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.cloud_off_rounded, size: 14, color: pal.muted),
            const SizedBox(width: 5),
            Flexible(
              child: Text(
                context.tr('readingsOfflineCache'),
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                  color: pal.muted,
                  height: 1.45,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildKatamerosTab(
    OccasionColors pal,
    bool isAr,
    ({double body, double header}) scales,
    String todayIso, {
    Verse? verse,
    bool showOfflineCacheChip = false,
  }) {
    if (!_dateValid) {
      return _buildInvalidDateView();
    }

    if (_isLoading) {
      return CustomScrollView(
        controller: _scrollController,
        scrollCacheExtent: ScrollCacheExtent.pixels(500),
        slivers: [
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
          SliverPadding(
            padding: const EdgeInsets.fromLTRB(16, 20, 16, 28),
            sliver: SliverToBoxAdapter(
              child: _centeredColumn(
                Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    ReadingsErrorStatusCard(
                      pal: pal,
                      icon: isNotAvailable ? Icons.event_busy_rounded : Icons.wifi_off_rounded,
                      message: context.tr(isNotAvailable ? 'readingsNotAvailable' : 'readingsNetworkError'),
                      actions: _buildErrorActions(isNotAvailable, todayIso),
                    ),
                    if (verse != null) ...[
                      const SizedBox(height: 16),
                      MediaQuery(
                        data: MediaQuery.of(context).copyWith(
                          textScaler: TextScaler.linear(scales.body),
                        ),
                        child: _buildVerseCard(
                          verse,
                          pal,
                          isAr,
                          cardKey: const Key('offlineDailyVerseCard'),
                          heading: context.tr('readingsVerseOfDay'),
                          isOfflineFallback: true,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ),
        ],
      );
    }

    final items = _memoizedKatamerosItems(_readings!, isAr);
    final (outline, outlineIds) = _memoizedOutline(_readings!);
    final scaledChipText = MediaQuery.textScalerOf(context).clamp(maxScaleFactor: 2.0).scale(14.0);
    final jumpBarExtent = math.max(54.0, (scaledChipText * 1.45 + 24.0).ceilToDouble());
    _currentOutline = outline;
    _currentJumpBarExtent = jumpBarExtent;
    final bodyMediaQuery = MediaQuery.of(context).copyWith(
      textScaler: TextScaler.linear(scales.body),
    );
    final isToday = _currentIso == todayIso;

    return NotificationListener<ScrollMetricsNotification>(
      onNotification: _onScrollMetricsNotification,
      child: NotificationListener<ScrollNotification>(
        onNotification: _onScrollEvent,
        child: CustomScrollView(
        key: _scrollViewKey,
        controller: _scrollController,
        scrollCacheExtent: ScrollCacheExtent.pixels(500),
        slivers: [
          if (outline.length >= 2)
            SliverPersistentHeader(
              pinned: true,
              delegate: ReadingsSectionJumpBarDelegate(
                entries: outline,
                activeIdListenable: _activeOutlineId,
                scrollProgressListenable: _scrollProgress,
                pal: pal,
                isAr: isAr,
                semanticsLabel: context.tr('readingsJumpBarLabel'),
                extent: jumpBarExtent,
                maxWidth: kReadingsMaxWidth,
                barKey: _jumpBarKey,
                onSelect: (entry) => _jumpToEntry(entry, items),
              ),
            ),
          if (showOfflineCacheChip)
            SliverToBoxAdapter(
              child: Padding(
                padding: EdgeInsets.fromLTRB(16, outline.length >= 2 ? 8 : 12, 16, 0),
                child: _centeredColumn(
                  Align(
                    alignment: AlignmentDirectional.centerStart,
                    child: _buildOfflineCacheChip(pal),
                  ),
                ),
              ),
            ),
          SliverPadding(
            padding: EdgeInsets.fromLTRB(
              16,
              showOfflineCacheChip ? 8 : (outline.length >= 2 ? 8 : 12),
              16,
              28,
            ),
            sliver: MediaQuery(
              data: bodyMediaQuery,
              child: SliverList.builder(
                itemCount: items.length,
                itemBuilder: (context, index) {
                  final item = items[index];
                  final anchorId = item.anchorId;
                  final isFirst = index == 0;
                  final isLast = index == items.length - 1;
                  Widget child = _buildKatamerosItemWidget(
                    item,
                    pal,
                    isAr,
                    verse: verse,
                    isToday: isToday,
                  );
                  if (anchorId != null && outlineIds.contains(anchorId)) {
                    child = KeyedSubtree(
                      key: _anchorKeyFor(anchorId),
                      child: child,
                    );
                  }
                  return Center(
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: kReadingsMaxWidth + 40),
                      child: SizedBox(
                        width: double.infinity,
                        child: _buildKatamerosCardSlice(
                          pal: pal,
                          isFirst: isFirst,
                          isLast: isLast,
                          child: Padding(
                            padding: EdgeInsets.fromLTRB(
                              20,
                              isFirst ? 16 : 0,
                              20,
                              isLast ? 20 : 0,
                            ),
                            child: child,
                          ),
                        ),
                      ),
                    ),
                  );
                },
              ),
            ),
          ),
        ],
      ),
      ),
    );
  }

  Widget _buildSectionHeader(_SectionHeaderItem item, OccasionColors pal, bool isAr) {
    final id = item.anchorId;
    final canToggle = id != null && item.readingCount > 0;
    final inner = EdgeAccent(
      color: pal.primary,
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 48),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
          child: Row(children: [
            Expanded(
              child: Semantics(
                header: true,
                child: Text(
                  item.section.title(isAr),
                  style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800, color: pal.primary),
                ),
              ),
            ),
            if (canToggle && item.isCollapsed)
              Container(
                key: ValueKey('sectionCount_$id'),
                margin: const EdgeInsetsDirectional.only(end: 6),
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                decoration: BoxDecoration(color: pal.surfaceAlt, borderRadius: BorderRadius.circular(999)),
                child: Text(
                  formatVerseNumber('${item.readingCount}', arabic: isAr),
                  style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: pal.primary),
                ),
              ),
            if (canToggle)
              Icon(
                item.isCollapsed ? Icons.expand_more_rounded : Icons.expand_less_rounded,
                color: pal.primary,
              ),
          ]),
        ),
      ),
    );
    return Padding(
      padding: const EdgeInsets.only(top: 12, bottom: 2),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(6),
        child: DecoratedBox(
          decoration: BoxDecoration(border: Border(bottom: BorderSide(color: pal.primary.withValues(alpha: 0.25)))),
          child: Material(
            color: Colors.transparent,
            child: canToggle
                ? Semantics(
                    button: true,
                    expanded: !item.isCollapsed,
                    child: InkWell(key: ValueKey('sectionToggle_$id'), onTap: () => _toggleSection(id), child: inner),
                  )
                : inner,
          ),
        ),
      ),
    );
  }

  Widget _buildKatamerosItemWidget(
    _KatamerosItem item,
    OccasionColors pal,
    bool isAr, {
    Verse? verse,
    bool isToday = false,
  }) {
    return KeyedSubtree(
      key: item.key,
      child: switch (item) {
        _CommemorationItem(:final title) => Padding(
            padding: const EdgeInsets.only(top: 6, bottom: 6),
            child: DecoratedBox(
              decoration: BoxDecoration(border: Border(bottom: BorderSide(color: pal.hairline.withValues(alpha: 0.5)))),
              child: Padding(
                padding: const EdgeInsets.only(bottom: 10),
                child: Wrap(
                  spacing: 6,
                  runSpacing: 2,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Text(
                      '${context.tr('readingsCommemoration')}:',
                      style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: pal.goldText),
                    ),
                    Semantics(
                      header: true,
                      child: Text(
                        title,
                        style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600, color: pal.primary, height: 1.45),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        _SectionHeaderItem() => _buildSectionHeader(item, pal, isAr),
        _ReadingCardItem(:final sectionKey, :final sectionOrdinal, :final readingIndex, :final reading) =>
          _buildReadingCard(
            reading,
            pal,
            isAr,
            cardKey: ValueKey(
              sectionOrdinal == 0
                  ? 'readingPassage_${sectionKey}_$readingIndex'
                  : 'readingPassage_${sectionKey}_${sectionOrdinal}_$readingIndex',
            ),
            whatsappKey: ValueKey(
              sectionOrdinal == 0
                  ? 'readingPassageWhatsapp_${sectionKey}_$readingIndex'
                  : 'readingPassageWhatsapp_${sectionKey}_${sectionOrdinal}_$readingIndex',
            ),
          ),
        _AttributionItem() => Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              ReadingsEndFooter(
                pal: pal,
                config: ReadingsEndFooterConfig(
                  backToTopLabel: context.tr('readingsBackToTop'),
                  shareLabel: context.tr('readingsShareReading'),
                  dailyVerseLabel: context.tr('readingsTabVerse'),
                  nextDayLabel: context.tr(isToday ? 'tomorrowReadings' : 'readingsNextDay'),
                  onBackToTop: _scrollToTop,
                  onShare: () => _shareReading(verse),
                  onDailyVerse: () => _selectTab(1),
                  onNextDay: () => _shiftDay(1),
                ),
              ),
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 14),
                child: Text(
                  context.tr('katamerosCredit'),
                  textAlign: TextAlign.center,
                  style: TextStyle(fontSize: 12, color: pal.muted),
                ),
              ),
            ],
          ),
      },
    );
  }

  Widget _buildReadingCard(
    ReadingItem item,
    OccasionColors pal,
    bool isAr, {
    required Key cardKey,
    required Key whatsappKey,
  }) {
    final refStr = item.reference(isAr);
    final refIsRtl = item.isReferenceRtl(isAr);
    final localizedRef = isAr && refIsRtl ? localProseDigits(context, refStr) : refStr;
    final formattedRef = refStr.isNotEmpty ? formatBidiScriptureRef(localizedRef, isRtl: refIsRtl) : '';
    final title = item.title(isAr);
    final menuTitle = formattedRef.isNotEmpty ? '$title — $formattedRef' : title;
    final passagePath = '/readings/$_currentIso?tab=katameros';
    final parishName = shareParishName(context, ref.read(settingsProvider).value);
    final copyPayload = formatPassageShareText(
      title: title,
      ref: refStr,
      intro: item.intro(isAr),
      text: item.text(isAr),
      conclusion: item.conclusion(isAr),
      parishName: parishName,
      path: passagePath,
      english: !isAr,
    );
    String passageWhatsappText() => formatPassageWhatsappText(
          title: title,
          ref: refStr,
          intro: item.intro(isAr),
          text: item.text(isAr),
          conclusion: item.conclusion(isAr),
          parishName: parishName,
          path: passagePath,
          english: !isAr,
        );
    void sharePassageWhatsapp() => openUrl(
          whatsappShareUri(
            title: menuTitle,
            path: passagePath,
            text: passageWhatsappText(),
            parishName: parishName,
            english: !isAr,
          ).toString(),
        );
    return ReadingPassageCard(
      key: cardKey,
      item: item,
      formattedRef: formattedRef,
      pal: pal,
      isAr: isAr,
      spacing: ref.read(readingSpacingProvider),
      actionsHint: context.tr('readingsPassageActionsHint'),
      onTapSurface: _restoreControlsOnTap,
      trailingAction: WhatsAppShareAction.icon(
        key: whatsappKey,
        title: menuTitle,
        path: passagePath,
        textBuilder: passageWhatsappText,
        english: !isAr,
      ),
      onOpenMenu: () => showReadingPassageMenu(
        context,
        pal: pal,
        labels: (
          title: menuTitle,
          whatsapp: context.tr('shareWhatsapp'),
          share: context.tr('readingsShare'),
          copy: context.tr('copy'),
        ),
        actions: (
          onWhatsapp: sharePassageWhatsapp,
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

  Widget _buildInvalidDateView() {
    return CustomScrollView(
      controller: _scrollController,
      scrollCacheExtent: ScrollCacheExtent.pixels(500),
      slivers: [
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

  Widget _buildVerseCard(
    Verse verse,
    OccasionColors pal,
    bool isAr, {
    required Key cardKey,
    String? heading,
    required bool isOfflineFallback,
  }) {
    final disp = verse.display(english: !isAr);
    final verseDir = disp.rtl ? TextDirection.rtl : TextDirection.ltr;
    final localizedRef = isAr && disp.rtl ? localProseDigits(context, disp.ref) : disp.ref;
    final formattedRef = disp.ref.isNotEmpty ? formatBidiScriptureRef(localizedRef, isRtl: disp.rtl) : '';
    final prefix = isOfflineFallback ? 'offlineVerse' : 'dailyVerse';
    return ReadingsVerseCard(
      key: cardKey,
      pal: pal,
      verseText: disp.text,
      formattedRef: formattedRef,
      textDirection: verseDir,
      heading: heading,
      actions: ReadingsVerseActionConfig(
        shareKey: Key('${prefix}ShareButton'),
        whatsappKey: Key('${prefix}WhatsappButton'),
        copyKey: Key('${prefix}CopyButton'),
        shareLabel: context.tr('readingsShareVerse'),
        whatsappLabel: context.tr('whatsapp'),
        copyLabel: context.tr('copy'),
        onShare: () => _shareVerse(verse),
        onWhatsapp: () => _shareVerseWhatsapp(verse),
        onCopy: () => _copyVerse(verse),
      ),
    );
  }

  Widget _buildVerseTab(
    Verse? verse,
    OccasionColors pal,
    bool isAr,
    double effectiveBodyScale, {
    bool versesLoading = false,
  }) {
    if (!_dateValid) {
      return _buildInvalidDateView();
    }
    if (verse == null || versesLoading) {
      return CustomScrollView(
        controller: _scrollController,
        scrollCacheExtent: ScrollCacheExtent.pixels(500),
        slivers: [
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

    return CustomScrollView(
      controller: _scrollController,
      scrollCacheExtent: ScrollCacheExtent.pixels(500),
      slivers: [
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
                  child: _buildVerseCard(
                    verse,
                    pal,
                    isAr,
                    cardKey: const Key('dailyVerseCard'),
                    isOfflineFallback: false,
                  ),
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildKatamerosCardSlice({
    required OccasionColors pal,
    required bool isFirst,
    required bool isLast,
    required Widget child,
  }) {
    final key = isFirst ? const Key('readingsColumnCard') : null;
    final side = BorderSide(color: pal.ornamentLine);
    if (isFirst && isLast) {
      return DecoratedBox(
        key: key,
        decoration: BoxDecoration(
          color: pal.surface,
          borderRadius: BorderRadius.circular(kPanelRadius),
          border: Border.all(color: pal.ornamentLine),
        ),
        child: child,
      );
    }
    if (!isFirst && !isLast) {
      return DecoratedBox(
        decoration: BoxDecoration(
          color: pal.surface,
          border: Border.symmetric(vertical: side),
        ),
        child: child,
      );
    }
    return CustomPaint(
      key: key,
      painter: _ReadingsCardCapPainter(
        color: pal.surface,
        borderColor: pal.ornamentLine,
        radius: kPanelRadius,
        isTop: isFirst,
      ),
      child: child,
    );
  }
}

class _ReadingsCardCapPainter extends CustomPainter {
  final Color color;
  final Color borderColor;
  final double radius;
  final bool isTop;

  const _ReadingsCardCapPainter({
    required this.color,
    required this.borderColor,
    required this.radius,
    required this.isTop,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final r = math.min(radius, math.min(size.width / 2, size.height));
    final rect = Offset.zero & size;
    final rrect = RRect.fromRectAndCorners(
      rect,
      topLeft: isTop ? Radius.circular(r) : Radius.zero,
      topRight: isTop ? Radius.circular(r) : Radius.zero,
      bottomLeft: isTop ? Radius.zero : Radius.circular(r),
      bottomRight: isTop ? Radius.zero : Radius.circular(r),
    );
    canvas.drawRRect(rrect, Paint()..color = color);

    const inset = 0.5;
    final arcR = Radius.circular(math.max(0.0, r - inset));
    final path = Path();
    if (isTop) {
      path
        ..moveTo(inset, size.height)
        ..lineTo(inset, r)
        ..arcToPoint(Offset(r, inset), radius: arcR)
        ..lineTo(size.width - r, inset)
        ..arcToPoint(Offset(size.width - inset, r), radius: arcR)
        ..lineTo(size.width - inset, size.height);
    } else {
      path
        ..moveTo(inset, 0)
        ..lineTo(inset, size.height - r)
        ..arcToPoint(Offset(r, size.height - inset), radius: arcR, clockwise: false)
        ..lineTo(size.width - r, size.height - inset)
        ..arcToPoint(Offset(size.width - inset, size.height - r), radius: arcR, clockwise: false)
        ..lineTo(size.width - inset, 0);
    }
    canvas.drawPath(
      path,
      Paint()
        ..color = borderColor
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.0,
    );
  }

  @override
  bool shouldRepaint(covariant _ReadingsCardCapPainter oldDelegate) =>
      color != oldDelegate.color ||
      borderColor != oldDelegate.borderColor ||
      radius != oldDelegate.radius ||
      isTop != oldDelegate.isTop;
}
