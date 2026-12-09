// ignore: unnecessary_import
import 'package:flutter/rendering.dart' show ScrollCacheExtent;
import 'package:flutter/scheduler.dart' show SchedulerBinding;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/document_lang.dart';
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
import '../widgets/cards.dart' show ActionChipButton, EdgeAccent, whatsappGreen;
import '../widgets/common.dart' show BootSafeSpinner, SkeletonList;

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
  'readingsCommemoration': ['مناسبة اليوم', "Today's Commemoration"],
  'readingsNoVerseForDay': [
    'لا توجد آية محددة لهذا اليوم',
    'No verse available for this day',
  ],
  'readingsShareVerse': ['مشاركة الآية', 'Share verse'],
  'readingsJumpBarLabel': ['الانتقال السريع للقراءات', 'Jump to reading section'],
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
  @override
  final String anchorId;
  _SectionHeaderItem(this.sectionKey, this.section, {required this.anchorId})
      : super(ValueKey('section_$sectionKey'));
}

class _ReadingCardItem extends _KatamerosItem {
  final String sectionKey;
  final int readingIndex;
  final ReadingItem reading;
  _ReadingCardItem(this.sectionKey, this.readingIndex, this.reading)
      : super(ValueKey('reading_${sectionKey}_$readingIndex'));

  @override
  String get anchorId => 'reading_${sectionKey}_$readingIndex';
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

final _trailingScriptureRange = RegExp(r'([0-9٠-٩۰-۹][0-9٠-٩۰-۹\s:,\-–—.;/]*)$');

/// Isolates the trailing chapter/verse range LTR (`\u2066...\u2069`) in RTL text
/// so `متى 10:24-33` and `1 كورنثوس 12: 1-11` keep the book name RTL and numbers LTR.
String formatBidiScriptureRef(String ref, {required bool isRtl}) {
  if (!isRtl || ref.isEmpty) return ref;
  final m = _trailingScriptureRange.firstMatch(ref);
  if (m == null) return ref;
  final prefix = ref.substring(0, m.start);
  final range = m.group(1)!;
  return '$prefix\u2066$range\u2069';
}

class _ReadingsPageState extends ConsumerState<ReadingsPage> {
  late DateTime _currentDate;
  late bool _dateValid;
  int _selectedTab = 0; // 0 = katameros, 1 = verse
  bool _isLoading = true;
  DayReadings? _readings;
  _ReadingsErrorKind? _errorKind;
  late ReadingsStore _store;
  late bool _ownsStore;
  final ScrollController _scrollController = ScrollController();
  final Map<String, GlobalKey> _anchorKeys = {};
  String? _activeOutlineId;
  int _jumpGeneration = 0;
  double _scrollAccumulator = 0.0;

  @override
  void initState() {
    super.initState();
    _ownsStore = widget.store == null;
    _store = widget.store ?? ReadingsStore();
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
      if (_ownsStore) _store.close();
      _ownsStore = widget.store == null;
      _store = widget.store ?? ReadingsStore();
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
    if (_ownsStore) {
      _store.close();
    }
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
    _activeOutlineId = null;
    _anchorKeys.clear();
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

  Future<void> _jumpToEntry(ReadingsOutlineEntry entry, List<_KatamerosItem> items) async {
    final gen = ++_jumpGeneration;
    if (_activeOutlineId != entry.id) {
      setState(() => _activeOutlineId = entry.id);
    }
    final key = _anchorKeyFor(entry.id);
    final ctx = key.currentContext;
    if (ctx != null) {
      await Scrollable.ensureVisible(
        ctx,
        duration: const Duration(milliseconds: 280),
        curve: Curves.easeOutCubic,
        alignment: 0.08,
      );
      return;
    }

    final targetIndex = items.indexWhere((it) => it.anchorId == entry.id);
    if (targetIndex < 0 || !_scrollController.hasClients) return;

    final pos = _scrollController.position;
    if (pos.maxScrollExtent > 0) {
      final fraction = (targetIndex / items.length).clamp(0.0, 1.0);
      final estimated = (pos.maxScrollExtent * fraction).clamp(pos.minScrollExtent, pos.maxScrollExtent);
      _scrollController.jumpTo(estimated);
      await SchedulerBinding.instance.endOfFrame;
      if (!mounted || gen != _jumpGeneration) return;
    }

    for (var step = 0; step < 12; step++) {
      final foundCtx = key.currentContext;
      if (foundCtx != null && foundCtx.mounted) {
        await Scrollable.ensureVisible(
          foundCtx,
          duration: const Duration(milliseconds: 250),
          curve: Curves.easeOutCubic,
          alignment: 0.08,
        );
        return;
      }
      if (!_scrollController.hasClients) return;
      final currentPos = _scrollController.position;
      int? nearestMountedIndex;
      for (var i = 0; i < items.length; i++) {
        final id = items[i].anchorId;
        if (id != null && _anchorKeys[id]?.currentContext != null) {
          nearestMountedIndex = i;
          break;
        }
      }
      final direction = (nearestMountedIndex == null || nearestMountedIndex < targetIndex) ? 1.0 : -1.0;
      final delta = currentPos.viewportDimension * 0.75 * direction;
      final nextOffset = (currentPos.pixels + delta).clamp(currentPos.minScrollExtent, currentPos.maxScrollExtent);
      if ((nextOffset - currentPos.pixels).abs() < 1.0) break;
      _scrollController.jumpTo(nextOffset);
      await SchedulerBinding.instance.endOfFrame;
      if (!mounted || gen != _jumpGeneration) return;
    }

    final finalCtx = key.currentContext;
    if (finalCtx != null && finalCtx.mounted && gen == _jumpGeneration) {
      await Scrollable.ensureVisible(
        finalCtx,
        duration: const Duration(milliseconds: 250),
        curve: Curves.easeOutCubic,
        alignment: 0.08,
      );
    }
  }

  bool _onScrollNotification(ScrollUpdateNotification n) {
    if (_selectedTab != 0 || n.metrics.axis != Axis.vertical) return false;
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

  DateTime _todayCairoDate() {
    final instant = ref.read(nowProvider).value;
    final now = instant == null ? CairoTime.now() : CairoTime.fromInstant(instant);
    return DateTime.utc(now.year, now.month, now.day);
  }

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
    final picked = await showDatePicker(
      context: context,
      initialDate: initialDate,
      firstDate: firstDate,
      lastDate: lastDate,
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
    router.go(Uri(path: '/readings/$targetIso', queryParameters: qp).toString());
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
    if (_selectedTab == 1 && verse != null) {
      final disp = verse.display(english: !isAr);
      final text = formatVerseShareText(
        verse: disp.text,
        ref: disp.ref,
        path: '/readings/$_currentIso?tab=verse',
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
    final url = canonicalShareUrl(path: '/readings/$_currentIso?tab=$tab');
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
    if (_selectedTab == 1 && verse != null) {
      final disp = verse.display(english: !isAr);
      final text = formatVerseShareText(
        verse: disp.text,
        ref: disp.ref,
        path: '/readings/$_currentIso?tab=verse',
      );
      openUrl(
        whatsappShareUri(
          title: '',
          text: text,
          path: '/readings/$_currentIso?tab=verse',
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
      ).toString(),
    );
  }

  List<_KatamerosItem> _buildKatamerosItems(DayReadings readings, bool isAr) {
    final items = <_KatamerosItem>[];
    final feastTitle = readings.title(isAr);
    if (feastTitle.isNotEmpty) {
      items.add(_CommemorationItem(feastTitle));
    }

    final seenSectionCounts = <String, int>{};
    for (final section in readings.sections) {
      final count = seenSectionCounts[section.key] ?? 0;
      if (section.readings.isNotEmpty) {
        seenSectionCounts[section.key] = count + 1;
      }
      final anchorId = count == 0 ? 'section_${section.key}' : 'section_${section.key}_$count';
      items.add(_SectionHeaderItem(section.key, section, anchorId: anchorId));
      for (var i = 0; i < section.readings.length; i++) {
        items.add(_ReadingCardItem(section.key, i, section.readings[i]));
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
    setDocumentRouteMeta(path: '/readings/$_currentIso', indexable: _dateValid);
    final pal = context.pal;
    final isAr = context.isAr;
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
    final coptic = CopticDate.fromGregorian(_currentDate).format(arabic: isAr);

    final osScale = MediaQuery.textScalerOf(context).scale(16) / 16;
    final effectiveBodyScale = (osScale * textScale).clamp(0.85, 2.5);
    final (todayIso, tomorrowIso) = ref.watch(
      nowProvider.select((asyncNow) {
        final instant = asyncNow.value;
        final now = instant == null ? CairoTime.now() : CairoTime.fromInstant(instant);
        final todayUtc = DateTime.utc(now.year, now.month, now.day);
        return (_formatIso(todayUtc), _formatIso(todayUtc.add(const Duration(days: 1))));
      }),
    );
    final isTomorrow = _currentIso == tomorrowIso;

    final versesLoading =
        !hasFixedVerse && (seasonsLoading || (seasonSet.isEmpty && !versesAsync.hasValue && !versesAsync.hasError));
    return Material(
      color: Colors.transparent,
      child: SafeArea(
        bottom: false,
        child: _selectedTab == 0
            ? _buildKatamerosTab(verse, pal, isAr, textScale, coptic, effectiveBodyScale, todayIso,
                isTomorrow: isTomorrow)
            : _buildVerseTab(verse, pal, isAr, textScale, coptic, effectiveBodyScale, todayIso,
                isTomorrow: isTomorrow, versesLoading: versesLoading),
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
        textScaler: MediaQuery.textScalerOf(context).clamp(maxScaleFactor: 1.5),
      ),
      child: Container(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 4),
        color: pal.background,
        child: _centeredColumn(
          Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _buildDayNavBar(pal, isAr, coptic, isTomorrow: isTomorrow),
              const SizedBox(height: 6),
              _buildTabSelector(pal, isAr),
              const SizedBox(height: 6),
              _buildControlsRow(pal, isAr, textScale, todayIso, verse: verse),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildDayNavBar(OccasionColors pal, bool isAr, String coptic, {bool isTomorrow = false}) {
    final headerDateLabel =
        '${weekdayName(_currentDate.weekday, arabic: isAr)} ${formatDate(_currentDate, arabic: isAr)} • $coptic';
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
      decoration: BoxDecoration(
        color: pal.surface,
        borderRadius: BorderRadius.circular(kPanelRadius),
        border: Border.all(color: pal.hairline),
      ),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          IconButton(
            key: const Key('prevDayButton'),
            icon: const Icon(Icons.arrow_back_rounded),
            tooltip: context.tr('readingsPrevDay'),
            onPressed: () => _shiftDay(-1),
          ),
          Expanded(
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 4),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (isTomorrow)
                    Container(
                      key: const Key('tomorrowReadingsBadge'),
                      margin: const EdgeInsets.only(bottom: 3),
                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                      decoration: BoxDecoration(
                        color: pal.primary,
                        borderRadius: BorderRadius.circular(999),
                      ),
                      child: Text(
                        context.tr('tomorrowReadings'),
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w700,
                          color: pal.onPrimary,
                        ),
                      ),
                    ),
                  Text(
                    headerDateLabel,
                    key: const Key('readingsDateHeaderText'),
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w700,
                      color: pal.ink,
                    ),
                    softWrap: true,
                  ),
                ],
              ),
            ),
          ),
          IconButton(
            key: const Key('pickReadingsDateButton'),
            icon: const Icon(Icons.calendar_today_rounded, size: 18),
            tooltip: context.tr('readingsPickDate'),
            onPressed: _pickDate,
          ),
          IconButton(
            key: const Key('nextDayButton'),
            icon: const Icon(Icons.arrow_forward_rounded),
            tooltip: context.tr('readingsNextDay'),
            onPressed: () => _shiftDay(1),
          ),
        ],
      ),
    );
  }

  Widget _buildTabSelector(OccasionColors pal, bool isAr) {
    return Container(
      decoration: BoxDecoration(
        color: pal.surface,
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: pal.hairline),
      ),
      child: Row(
        children: [
          Expanded(
            child: InkWell(
              key: const Key('katamerosTabButton'),
              borderRadius: BorderRadius.circular(999),
              onTap: () => _selectTab(0),
              child: Container(
                padding: const EdgeInsets.symmetric(vertical: 8),
                decoration: BoxDecoration(
                  color: _selectedTab == 0 ? pal.primary : Colors.transparent,
                  borderRadius: BorderRadius.circular(999),
                ),
                alignment: Alignment.center,
                child: Text(
                  context.tr('readingsTabKatameros'),
                  style: TextStyle(
                    fontSize: 13.5,
                    fontWeight: FontWeight.bold,
                    color: _selectedTab == 0 ? pal.onPrimary : pal.ink,
                  ),
                ),
              ),
            ),
          ),
          Expanded(
            child: InkWell(
              key: const Key('verseTabButton'),
              borderRadius: BorderRadius.circular(999),
              onTap: () => _selectTab(1),
              child: Container(
                padding: const EdgeInsets.symmetric(vertical: 8),
                decoration: BoxDecoration(
                  color: _selectedTab == 1 ? pal.primary : Colors.transparent,
                  borderRadius: BorderRadius.circular(999),
                ),
                alignment: Alignment.center,
                child: Text(
                  context.tr('readingsTabVerse'),
                  style: TextStyle(
                    fontSize: 13.5,
                    fontWeight: FontWeight.bold,
                    color: _selectedTab == 1 ? pal.onPrimary : pal.ink,
                  ),
                ),
              ),
            ),
          ),
        ],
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
    return SizedBox(
      width: double.infinity,
      child: Wrap(
        alignment: WrapAlignment.spaceBetween,
        crossAxisAlignment: WrapCrossAlignment.center,
        spacing: 8,
        runSpacing: 6,
        children: [
          _buildFontSizeControl(pal, isAr, textScale),
          if (isNotToday)
            OutlinedButton.icon(
              key: const Key('readingsHeaderTodayButton'),
              style: OutlinedButton.styleFrom(
                visualDensity: VisualDensity.compact,
                tapTargetSize: MaterialTapTargetSize.padded,
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
              ),
              icon: const Icon(Icons.today_rounded, size: 16),
              label: Text(context.tr('readingsToday')),
              onPressed: _goToToday,
            ),
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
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
              const SizedBox(width: 4),
              IconButton(
                key: const Key('shareReadingButton'),
                tooltip: context.tr('readingsShare'),
                icon: Icon(Icons.share_rounded, color: pal.primary),
                onPressed: () => _shareReading(verse),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildFontSizeControl(OccasionColors pal, bool isAr, double textScale) {
    return Container(
      key: const Key('fontSizeControl'),
      decoration: BoxDecoration(
        color: pal.surface,
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: pal.hairline),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          IconButton(
            key: const Key('fontSizeMinus'),
            tooltip: context.tr('readingsSmallerText'),
            icon: const Icon(Icons.remove_rounded, size: 18),
            visualDensity: VisualDensity.compact,
            onPressed: textScale > 0.85
                ? () => ref.read(readingTextScaleProvider.notifier).decrease()
                : null,
          ),
          InkWell(
            key: const Key('fontSizeReset'),
            borderRadius: BorderRadius.circular(4),
            onTap: textScale != 1.0
                ? () => ref.read(readingTextScaleProvider.notifier).reset()
                : null,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
              child: Text(
                '${(textScale * 100).round()}%',
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.bold,
                  color: textScale != 1.0 ? pal.primary : pal.ink,
                ),
              ),
            ),
          ),
          IconButton(
            key: const Key('fontSizePlus'),
            tooltip: context.tr('readingsLargerText'),
            icon: const Icon(Icons.add_rounded, size: 18),
            visualDensity: VisualDensity.compact,
            onPressed: textScale < 2.0
                ? () => ref.read(readingTextScaleProvider.notifier).increase()
                : null,
          ),
        ],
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
    final sliverHeader = SliverToBoxAdapter(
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
                const SkeletonList(count: 4, itemHeight: 120),
              ),
            ),
          ),
        ],
      );
    }

    if (_errorKind != null || _readings == null) {
      final isNotAvailable = _errorKind == _ReadingsErrorKind.notAvailable;
      final showGoToday = isNotAvailable && _currentIso != todayIso;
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
                    Text(
                      context.tr(isNotAvailable ? 'readingsNotAvailable' : 'readingsNetworkError'),
                      textAlign: TextAlign.center,
                      style: TextStyle(fontSize: 14, color: pal.ink, height: 1.5),
                    ),
                    const SizedBox(height: 16),
                    if (showGoToday)
                      ElevatedButton(
                        key: const Key('readingsGoToTodayButton'),
                        onPressed: _goToToday,
                        child: Wrap(
                          alignment: WrapAlignment.center,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          spacing: 8,
                          children: [
                            const Icon(Icons.today_rounded),
                            Text(context.tr('readingsGoToToday')),
                          ],
                        ),
                      )
                    else
                      ElevatedButton(
                        key: const Key('readingsRetryButton'),
                        onPressed: () => _loadReadings(forceFetch: true),
                        child: Wrap(
                          alignment: WrapAlignment.center,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          spacing: 8,
                          children: [
                            const Icon(Icons.refresh_rounded),
                            Text(context.tr('readingsRetry')),
                          ],
                        ),
                      ),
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
    final headerScale = MediaQuery.textScalerOf(context).clamp(maxScaleFactor: 1.5).scale(16) / 16;
    final jumpBarExtent = (42.0 + (headerScale - 1.0) * 24.0).ceilToDouble().clamp(42.0, 58.0);

    return NotificationListener<ScrollUpdateNotification>(
      onNotification: _onScrollNotification,
      child: CustomScrollView(
        controller: _scrollController,
        scrollCacheExtent: ScrollCacheExtent.pixels(500),
        slivers: [
          sliverHeader,
          if (outline.length >= 2)
            SliverPersistentHeader(
              pinned: true,
              delegate: _SectionJumpBarDelegate(
                entries: outline,
                activeId: activeOutlineId,
                pal: pal,
                isAr: isAr,
                semanticsLabel: context.tr('readingsJumpBarLabel'),
                extent: jumpBarExtent,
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

  Widget _buildKatamerosItemWidget(_KatamerosItem item, OccasionColors pal, bool isAr) {
    return KeyedSubtree(
      key: item.key,
      child: switch (item) {
        _CommemorationItem(:final title) => Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: Container(
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: pal.panel,
                borderRadius: BorderRadius.circular(kPanelRadius),
                border: Border.all(color: pal.ornamentLine),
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
                  Text(
                    title,
                    style: TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.bold,
                      color: pal.primary,
                      height: 1.4,
                    ),
                  ),
                ],
              ),
            ),
          ),
        _SectionHeaderItem(:final section) => Padding(
            padding: const EdgeInsets.only(top: 4, bottom: 6),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(8),
              child: DecoratedBox(
                decoration: BoxDecoration(color: pal.surface),
                child: EdgeAccent(
                  color: pal.primary,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                    child: Text(
                      section.title(isAr),
                      style: TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.bold,
                        color: pal.primary,
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        _ReadingCardItem(:final sectionKey, :final readingIndex, :final reading) => Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: _buildReadingCard(
              reading,
              pal,
              isAr,
              copyKey: ValueKey('copyPassage_${sectionKey}_$readingIndex'),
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
    required Key copyKey,
  }) {
    final ref = item.reference(isAr);
    final intro = item.intro(isAr);
    final text = item.text(isAr);
    final conclusion = item.conclusion(isAr);
    final copyPayload = formatPassageShareText(
      title: item.title(isAr),
      ref: ref,
      intro: intro,
      text: text,
      conclusion: conclusion,
      path: '/readings/$_currentIso?tab=katameros',
    );
    final hasCopyableBody =
        intro.isNotEmpty || text.isNotEmpty || conclusion.isNotEmpty || ref.isNotEmpty;

    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: pal.panel,
        borderRadius: BorderRadius.circular(kPanelRadius),
        border: Border.all(color: pal.hairline),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SelectionArea(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                // Header: Kind & Reference
                Wrap(
                  spacing: 8,
                  runSpacing: 6,
                  alignment: WrapAlignment.spaceBetween,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Text(
                      item.title(isAr),
                      style: TextStyle(
                        fontSize: 14.5,
                        fontWeight: FontWeight.bold,
                        color: pal.primary,
                      ),
                    ),
                    if (ref.isNotEmpty)
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                        decoration: BoxDecoration(
                          color: pal.surface,
                          borderRadius: BorderRadius.circular(999),
                          border: Border.all(color: pal.hairline),
                        ),
                        child: Text(
                          formatBidiScriptureRef(ref, isRtl: isAr),
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                            color: pal.ink,
                          ),
                        ),
                      ),
                  ],
                ),

                // Introduction
                if (intro.isNotEmpty) ...[
                  const SizedBox(height: 8),
                  Text(
                    intro,
                    style: TextStyle(
                      fontSize: 13,
                      fontStyle: FontStyle.italic,
                      color: pal.muted,
                      height: 1.4,
                    ),
                  ),
                ],

                // Main text
                if (text.isNotEmpty) ...[
                  const SizedBox(height: 8),
                  Text(
                    text,
                    style: TextStyle(
                      fontSize: 14.5,
                      height: 1.6,
                      color: pal.ink,
                    ),
                  ),
                ],

                // Conclusion
                if (conclusion.isNotEmpty) ...[
                  const SizedBox(height: 8),
                  Text(
                    conclusion,
                    style: TextStyle(
                      fontSize: 13,
                      fontStyle: FontStyle.italic,
                      color: pal.muted,
                      height: 1.4,
                    ),
                  ),
                ],
              ],
            ),
          ),
          if (hasCopyableBody) ...[
            const SizedBox(height: 8),
            Align(
              alignment: AlignmentDirectional.centerEnd,
              child: TextButton.icon(
                key: copyKey,
                style: TextButton.styleFrom(
                  foregroundColor: pal.primary,
                  minimumSize: const Size(48, 48),
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                ),
                icon: const Icon(Icons.copy_rounded, size: 16),
                label: Text(context.tr('copy')),
                onPressed: () => copyTextWithFeedback(
                  context,
                  text: copyPayload,
                  copiedMessage: context.tr('copied'),
                  copyFailedMessage: context.tr('passageCopyFailed'),
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildInvalidDateView(OccasionColors pal, SliverToBoxAdapter sliverHeader) {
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
                  Icon(Icons.event_busy_rounded, size: 48, color: pal.muted),
                  const SizedBox(height: 12),
                  Text(
                    context.tr('readingsInvalidDate'),
                    key: const Key('readingsInvalidDateNotice'),
                    textAlign: TextAlign.center,
                    style: TextStyle(fontSize: 14, color: pal.ink, height: 1.5),
                  ),
                  const SizedBox(height: 16),
                  ElevatedButton(
                    key: const Key('readingsGoToTodayButton'),
                    onPressed: _goToToday,
                    child: Wrap(
                      alignment: WrapAlignment.center,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      spacing: 8,
                      children: [
                        const Icon(Icons.today_rounded),
                        Text(context.tr('readingsGoToToday')),
                      ],
                    ),
                  ),
                ],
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
    if (!_dateValid) {
      final sliverHeader = SliverToBoxAdapter(
        child: _buildHeader(
          context,
          pal,
          isAr,
          textScale,
          coptic,
          todayIso,
          isTomorrow: isTomorrow,
        ),
      );
      return _buildInvalidDateView(pal, sliverHeader);
    }
    if (verse == null || versesLoading) {
      return Column(
        children: [
          _buildHeader(context, pal, isAr, textScale, coptic, todayIso, isTomorrow: isTomorrow),
          Expanded(
            child: MediaQuery(
              data: MediaQuery.of(context).copyWith(
                textScaler: TextScaler.linear(effectiveBodyScale),
              ),
              child: Center(
                child: versesLoading
                    ? const BootSafeSpinner()
                    : Text(
                        context.tr('readingsNoVerseForDay'),
                        style: TextStyle(fontSize: 14, color: pal.muted),
                      ),
              ),
            ),
          ),
        ],
      );
    }

    final disp = verse.display(english: !isAr);

    return Column(
      children: [
        _buildHeader(context, pal, isAr, textScale, coptic, todayIso, isTomorrow: isTomorrow, verse: verse),
        Expanded(
          child: MediaQuery(
            data: MediaQuery.of(context).copyWith(
              textScaler: TextScaler.linear(effectiveBodyScale),
            ),
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(20),
              child: Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 600),
                  child: Container(
                    padding: const EdgeInsets.all(24),
                    decoration: BoxDecoration(
                      color: pal.panel,
                      borderRadius: BorderRadius.circular(kPanelRadius),
                      border: Border.all(color: pal.ornamentLine),
                      boxShadow: pal.panelShadow,
                    ),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.center,
                      children: [
                        SelectionArea(
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            crossAxisAlignment: CrossAxisAlignment.center,
                            children: [
                              Icon(Icons.format_quote_rounded, size: 36, color: pal.primary),
                              const SizedBox(height: 12),
                              Text(
                                disp.text,
                                textAlign: TextAlign.center,
                                style: TextStyle(
                                  fontSize: 18.5,
                                  height: 1.7,
                                  fontWeight: FontWeight.bold,
                                  color: pal.primary,
                                ),
                              ),
                              const SizedBox(height: 16),
                              Container(
                                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 4),
                                decoration: BoxDecoration(
                                  color: pal.surface,
                                  borderRadius: BorderRadius.circular(999),
                                  border: Border.all(color: pal.hairline),
                                ),
                                child: Text(
                                  formatBidiScriptureRef(disp.ref, isRtl: isAr),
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
                        const SizedBox(height: 24),
                        Wrap(
                          alignment: WrapAlignment.center,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          spacing: 8,
                          runSpacing: 8,
                          children: [
                            OutlinedButton(
                              key: const Key('shareVerseButton'),
                              onPressed: () => _shareReading(verse),
                              child: Wrap(
                                alignment: WrapAlignment.center,
                                crossAxisAlignment: WrapCrossAlignment.center,
                                spacing: 8,
                                children: [
                                  const Icon(Icons.share_rounded, size: 16),
                                  Text(context.tr('readingsShareVerse')),
                                ],
                              ),
                            ),
                            ActionChipButton(
                              key: const Key('verseWhatsappShare'),
                              icon: Icons.chat_rounded,
                              label: context.tr('shareWhatsapp'),
                              color: whatsappGreen,
                              onTap: () => _shareReadingWhatsapp(verse),
                            ),
                          ],
                        ),
                      ],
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

class _SectionJumpBarDelegate extends SliverPersistentHeaderDelegate {
  final List<ReadingsOutlineEntry> entries;
  final String activeId;
  final OccasionColors pal;
  final bool isAr;
  final String semanticsLabel;
  final double extent;
  final ValueChanged<ReadingsOutlineEntry> onSelect;

  const _SectionJumpBarDelegate({
    required this.entries,
    required this.activeId,
    required this.pal,
    required this.isAr,
    required this.semanticsLabel,
    required this.extent,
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
        textScaler: MediaQuery.textScalerOf(context).clamp(maxScaleFactor: 1.5),
      ),
      child: Semantics(
        container: true,
        label: semanticsLabel,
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
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: kReadingsMaxWidth),
              child: SizedBox(
                width: double.infinity,
                child: ListView.separated(
                  scrollDirection: Axis.horizontal,
                  itemCount: entries.length,
                  separatorBuilder: (_, _) => const SizedBox(width: 8),
                  itemBuilder: (context, index) {
                    final entry = entries[index];
                    final selected = entry.id == activeId;
                    return Center(
                      child: Material(
                        color: selected ? pal.primary : pal.surface,
                        shape: StadiumBorder(
                          side: BorderSide(
                            color: selected ? pal.primary : pal.hairline,
                          ),
                        ),
                        clipBehavior: Clip.antiAlias,
                        child: InkWell(
                          key: ValueKey('jumpChip_${entry.id}'),
                          onTap: () => onSelect(entry),
                          child: Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
                            child: Text(
                              entry.label(isAr),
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
                    );
                  },
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  @override
  bool shouldRebuild(_SectionJumpBarDelegate oldDelegate) =>
      entries != oldDelegate.entries ||
      activeId != oldDelegate.activeId ||
      pal != oldDelegate.pal ||
      isAr != oldDelegate.isAr ||
      extent != oldDelegate.extent ||
      semanticsLabel != oldDelegate.semanticsLabel;
}
