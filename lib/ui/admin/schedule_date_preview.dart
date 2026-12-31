import 'package:material_ui/material_ui.dart';

import '../../core/l10n.dart';
import '../../core/theme.dart';
import '../../data/admin_repository.dart';
import '../../data/error_reporting.dart';
import '../../domain/booking_policy.dart';
import '../../domain/cairo_time.dart';
import '../../domain/features.dart';
import '../../domain/models.dart';
import '../../domain/program.dart' show isValidAttachmentUrl;
import '../../domain/schedule.dart';
import '../../domain/schedule_snapshot.dart';
import '../../domain/time_format.dart';
import '../../domain/today.dart';
import '../widgets/deferred_date_localizations.dart';
import 'admin_strings.dart';
import 'admin_validators.dart' show formatAdminError;
import 'state_switch.dart';
import 'visitor_visual_summary_card.dart';

/// The quick church moments an administrator checks most (minutes of day).
const _quickTimes = [6 * 60, 8 * 60, 18 * 60, 23 * 60 + 30];

/// Bounded timeout for the non-blocking `settings/features` preview pre-read,
/// matching sibling non-blocking `watchDoc(...).first.timeout(...)` calls.
const _defaultPreviewFeaturesTimeout = Duration(seconds: 5);

/// Per-navigator in-flight guard so rapid taps on preview buttons or the
/// `SnackBarAction` retry button cannot overlap loads or stack bottom sheets.
final _inFlightPreviewByNavigator = Expando<bool>('scheduleDatePreviewInFlight');

/// Loads liturgies, seasons and `settings/features`, then opens
/// [ScheduleDatePreviewSheet] (ADR-142).
Future<void> showScheduleDatePreview(
  BuildContext context, {
  required AdminBackend repo,
  Duration featuresTimeout = _defaultPreviewFeaturesTimeout,
}) async {
  final navigator = Navigator.maybeOf(context);
  if (navigator != null && _inFlightPreviewByNavigator[navigator] == true) {
    return;
  }
  if (navigator != null) _inFlightPreviewByNavigator[navigator] = true;
  try {
    registerAdminStrings();
    final messenger = ScaffoldMessenger.maybeOf(context);
    final isAr = context.isAr;
    final retryLabel = context.tr('retry');
    late final List<Liturgy> liturgies;
    late final List<Season> seasons;
    try {
      liturgies = await _loadLiturgies(repo);
      seasons = await _loadSeasons(repo);
    } catch (e, st) {
      ErrorReporting.capture(e, st, section: 'admin_schedule_preview', source: 'load');
      messenger?.showSnackBar(
        SnackBar(
          content: Text(formatAdminError(e, isAr: isAr)),
          action: SnackBarAction(
            label: retryLabel,
            onPressed: () {
              if (context.mounted) {
                showScheduleDatePreview(context, repo: repo, featuresTimeout: featuresTimeout);
              }
            },
          ),
        ),
      );
      return;
    }
    final features = await _loadFeatures(repo, timeout: featuresTimeout);
    if (!context.mounted) return;
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (ctx) => DeferredDateLocalizationsScope(
        child: ScheduleDatePreviewSheet(liturgies: liturgies, seasons: seasons, features: features),
      ),
    );
  } finally {
    if (navigator != null) _inFlightPreviewByNavigator[navigator] = null;
  }
}

Future<List<Liturgy>> _loadLiturgies(AdminBackend repo) async => [
      for (final d in await repo.getActiveOnce('liturgies'))
        if (!isSoftDeleted(d.data)) Liturgy.fromMap(d.id, d.data),
    ].where((l) => l.visible).toList();

Future<List<Season>> _loadSeasons(AdminBackend repo) async => [
      for (final d in await repo.getActiveOnce('seasons'))
        if (!isSoftDeleted(d.data)) Season.fromMap(d.id, d.data),
    ];

/// A failed or timed-out read of the feature switches must never block the
/// preview: it simply falls back to the defaults visitors get before the doc
/// loads.
Future<FeatureSettings> _loadFeatures(
  AdminBackend repo, {
  Duration timeout = _defaultPreviewFeaturesTimeout,
}) async {
  try {
    final doc = await repo.watchDoc('settings/features').first.timeout(timeout);
    return doc == null ? const FeatureSettings() : FeatureSettings.fromMap(doc.data);
  } catch (_) {
    return const FeatureSettings();
  }
}

/// Admin sheet: the public schedule as a visitor would see it on a chosen
/// Cairo date and moment, with inactive seasons optionally forced on (#159).
class ScheduleDatePreviewSheet extends StatefulWidget {
  final List<Liturgy> liturgies;
  final List<Season> seasons;
  final FeatureSettings features;
  final DateTime? initialDate;
  final DateTime? initialInstant;
  final DateTime? now;

  const ScheduleDatePreviewSheet({
    super.key,
    required this.liturgies,
    required this.seasons,
    this.features = const FeatureSettings(),
    this.initialDate,
    this.initialInstant,
    this.now,
  });

  @override
  State<ScheduleDatePreviewSheet> createState() => _ScheduleDatePreviewSheetState();
}

class _ScheduleDatePreviewSheetState extends State<ScheduleDatePreviewSheet> {
  late DateTime _day;
  late TimeOfDay _time;
  DateTime? _exactInstant;
  bool _includeInactive = false;

  // Cached per (liturgies, seasons, includeInactive) so date/time switches reuse one ScheduleIndex.
  List<Liturgy>? _indexLiturgies;
  List<Season>? _indexSeasons;
  bool? _indexIncludeInactive;
  List<Season>? _previewSeasons;
  ScheduleIndex? _scheduleIndex;

  // Memoized _PreviewData per (_day, _time, _exactInstant, _includeInactive, liturgies, seasons, features).
  DateTime? _memoDay;
  TimeOfDay? _memoTime;
  DateTime? _memoExactInstant;
  bool? _memoIncludeInactive;
  List<Liturgy>? _memoLiturgies;
  List<Season>? _memoSeasons;
  FeatureSettings? _memoFeatures;
  _PreviewData? _memoData;

  @override
  void initState() {
    super.initState();
    registerAdminStrings();
    final cairoNow = widget.now != null ? CairoTime.fromInstant(widget.now!) : CairoTime.now();
    if (widget.initialInstant != null) {
      final initial = CairoTime.fromInstant(widget.initialInstant!);
      _exactInstant = initial;
      _day = DateTime(initial.year, initial.month, initial.day);
      _time = TimeOfDay(hour: initial.hour, minute: initial.minute);
    } else {
      _day = widget.initialDate != null
          ? CairoTime.calendarDate(widget.initialDate!)
          : DateTime(cairoNow.year, cairoNow.month, cairoNow.day);
      // The simulated clock starts at the caller's moment (tests) or Cairo now,
      // so «يُقام الآن» is right on the first frame.
      _time = TimeOfDay(hour: cairoNow.hour, minute: cairoNow.minute);
    }
  }

  ScheduleIndex _ensureScheduleIndex() {
    if (_scheduleIndex != null &&
        identical(_indexLiturgies, widget.liturgies) &&
        identical(_indexSeasons, widget.seasons) &&
        _indexIncludeInactive == _includeInactive) {
      return _scheduleIndex!;
    }
    final previewSeasons = seasonsForVisitorPreview(widget.seasons, includeInactive: _includeInactive);
    final idx = ScheduleIndex(liturgies: widget.liturgies, seasons: previewSeasons);
    _indexLiturgies = widget.liturgies;
    _indexSeasons = widget.seasons;
    _indexIncludeInactive = _includeInactive;
    _previewSeasons = previewSeasons;
    _scheduleIndex = idx;
    return idx;
  }

  _PreviewData _resolve() {
    final cached = _memoData;
    if (cached != null &&
        _memoDay == _day &&
        _memoTime == _time &&
        _memoExactInstant == _exactInstant &&
        _memoIncludeInactive == _includeInactive &&
        identical(_memoLiturgies, widget.liturgies) &&
        identical(_memoSeasons, widget.seasons) &&
        identical(_memoFeatures, widget.features)) {
      return cached;
    }
    final idx = _ensureScheduleIndex();
    final dayStart = CairoTime.at(_day.year, _day.month, _day.day);
    final simInstant = _exactInstant ?? CairoTime.at(_day.year, _day.month, _day.day, _time.hour * 60 + _time.minute);
    final source = ScheduleSource(
      liturgies: widget.liturgies,
      seasons: _previewSeasons!,
      opts: widget.features.programOptions,
      includeUnannounced: true,
    );
    final snapshot = resolveDayScheduleSnapshot(
      source,
      day: dayStart,
      simInstant: simInstant,
      storedSeasons: widget.seasons,
      index: idx,
    );
    final effectiveFeatures = widget.features.effectiveAt(simInstant);
    final effectiveWeddingBookingOff = isWeddingBookingEffectivelyOff(
      weddingBookingOff: effectiveFeatures.weddingBookingOff,
      seasons: _previewSeasons!,
      now: simInstant,
    );
    final data = _PreviewData(
      snapshot: snapshot,
      features: effectiveFeatures,
      effectiveWeddingBookingOff: effectiveWeddingBookingOff,
      opts: widget.features.programOptions,
      time: _time,
      visualSummary: _buildVisualSummary(
        snapshot: snapshot,
        effectiveFeatures: effectiveFeatures,
        simInstant: simInstant,
        index: idx,
      ),
    );
    _memoDay = _day;
    _memoTime = _time;
    _memoExactInstant = _exactInstant;
    _memoIncludeInactive = _includeInactive;
    _memoLiturgies = widget.liturgies;
    _memoSeasons = widget.seasons;
    _memoFeatures = widget.features;
    _memoData = data;
    return data;
  }

  VisitorVisualSummary _buildVisualSummary({
    required DayScheduleSnapshot snapshot,
    required FeatureSettings effectiveFeatures,
    required DateTime simInstant,
    required ScheduleIndex index,
  }) {
    final liturgicalDay = effectiveFeatures.today.liturgicalDay(simInstant);
    final activeSeasonKeys = [for (final s in activeSeasonsAt(_previewSeasons!, simInstant)) s.key];
    final themeResolution = effectiveFeatures.themeOn(liturgicalDay.date, activeSeasonKeys: activeSeasonKeys);
    final themePalette = effectiveFeatures.occasions.paletteFor(themeResolution.theme);
    final effectiveHeroMotion =
        effectiveFeatures.heroMotion && !ThemePresets.requiresStaticHero(themeResolution.theme);
    final topEvent = resolveTopEvent(
      now: simInstant,
      settings: effectiveFeatures.today,
      events: effectiveFeatures.dayEvents,
      liturgies: widget.liturgies,
      seasons: _previewSeasons!,
      index: index,
    );
    final pdfSeasons = [
      for (final s in snapshot.seasonsInEffect)
        if (isValidAttachmentUrl(s.program.attachmentUrl)) s,
    ];
    return VisitorVisualSummary(
      themeResolution: themeResolution,
      themePalette: themePalette,
      effectiveHeroMotion: effectiveHeroMotion,
      today: effectiveFeatures.today,
      simInstant: simInstant,
      topEvent: topEvent,
      pdfSeasons: pdfSeasons,
    );
  }

  Future<void> _pickDate() async {
    final picked = await showDatePicker(
      context: context,
      initialDate: _day,
      firstDate: DateTime(_day.year - 2),
      lastDate: DateTime(_day.year + 3),
    );
    if (picked != null && mounted) {
      setState(() {
        _day = DateTime(picked.year, picked.month, picked.day);
        _exactInstant = null;
      });
    }
  }

  Future<void> _pickTime() async {
    final picked = await showTimePicker(
      context: context,
      initialTime: _time,
      builder: (ctx, child) => MediaQuery(
        data: MediaQuery.of(ctx).copyWith(alwaysUse24HourFormat: false),
        child: child!,
      ),
    );
    if (picked != null && mounted) {
      setState(() {
        _time = picked;
        _exactInstant = null;
      });
    }
  }

  void _setQuickTime(int minutes) => setState(() {
        _time = TimeOfDay(hour: minutes ~/ 60, minute: minutes % 60);
        _exactInstant = null;
      });

  void _toggleInactive(bool value) => setState(() => _includeInactive = value);

  @override
  Widget build(BuildContext context) {
    registerAdminStrings();
    final data = _resolve();
    final actions = _HeaderActions(
      pickDate: _pickDate,
      pickTime: _pickTime,
      quick: _setQuickTime,
      inactive: _toggleInactive,
    );
    return SafeArea(
      child: SizedBox(
        height: MediaQuery.sizeOf(context).height * 0.85,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _PreviewHeader(data: data, actions: actions, includeInactive: _includeInactive),
              Expanded(child: _PreviewList(data: data)),
            ],
          ),
        ),
      ),
    );
  }
}

/// Everything a section needs, resolved once per frame.
class _PreviewData {
  final DayScheduleSnapshot snapshot;
  final FeatureSettings features;
  final bool effectiveWeddingBookingOff;
  final ProgramOptions opts;
  final TimeOfDay time;
  final VisitorVisualSummary visualSummary;

  const _PreviewData({
    required this.snapshot,
    required this.features,
    required this.effectiveWeddingBookingOff,
    required this.opts,
    required this.time,
    required this.visualSummary,
  });

  String timeLabel(BuildContext context) =>
      context.isAr ? formatTimeArabic(_hm(time)) : formatTimeLatin(_hm(time));
}

/// The header's callbacks, grouped so the header stays a small widget.
class _HeaderActions {
  final VoidCallback pickDate;
  final VoidCallback pickTime;
  final ValueChanged<int> quick;
  final ValueChanged<bool> inactive;

  const _HeaderActions({
    required this.pickDate,
    required this.pickTime,
    required this.quick,
    required this.inactive,
  });
}

class _PreviewHeader extends StatelessWidget {
  final _PreviewData data;
  final _HeaderActions actions;
  final bool includeInactive;

  const _PreviewHeader({required this.data, required this.actions, required this.includeInactive});

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          context.tr('previewScheduleDateTitle'),
          style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800, color: context.pal.primary),
        ),
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            _dateButton(context),
            _timeButton(context),
            for (final minutes in _quickTimes) _quickChip(context, minutes),
          ],
        ),
        AdminStateSwitch(
          key: const Key('preview-include-inactive'),
          contentPadding: EdgeInsets.zero,
          title: Text(context.tr('previewIncludeInactiveSeasons')),
          value: includeInactive,
          onLabel: context.tr('switch_enabled'),
          offLabel: context.tr('switch_disabled'),
          onChanged: actions.inactive,
        ),
      ],
    );
  }

  Widget _dateButton(BuildContext context) => _button(
        context,
        const Key('preview-pick-date'),
        '${context.tr('previewPickDate')}: ${formatDate(data.snapshot.dayStart, arabic: context.isAr)}',
        actions.pickDate,
      );

  Widget _timeButton(BuildContext context) => _button(
        context,
        const Key('preview-pick-time'),
        '${context.tr('previewPickTime')}: ${data.timeLabel(context)}',
        actions.pickTime,
      );

  Widget _button(BuildContext context, Key key, String label, VoidCallback onPressed) => OutlinedButton(
        key: key,
        style: OutlinedButton.styleFrom(minimumSize: const Size(48, 48)),
        onPressed: onPressed,
        child: Text(label, textAlign: TextAlign.center),
      );

  Widget _quickChip(BuildContext context, int minutes) => OutlinedButton(
        key: Key('preview-quick-${_hm(TimeOfDay(hour: minutes ~/ 60, minute: minutes % 60)).replaceAll(':', '')}'),
        style: OutlinedButton.styleFrom(minimumSize: const Size(48, 44), padding: const EdgeInsets.symmetric(horizontal: 12)),
        onPressed: () => actions.quick(minutes),
        child: _LtrText(_hm(TimeOfDay(hour: minutes ~/ 60, minute: minutes % 60))),
      );
}

class _PreviewList extends StatelessWidget {
  final _PreviewData data;

  const _PreviewList({required this.data});

  @override
  Widget build(BuildContext context) {
    return SingleChildScrollView(
      padding: const EdgeInsets.only(top: 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _FeaturePills(data: data),
          VisitorVisualSummaryCard(summary: data.visualSummary),
          _NowSection(data: data),
          _NextSection(data: data),
          _SeasonsSection(data: data),
          _ServicesSection(data: data),
          _SuppressedSection(data: data),
          const SizedBox(height: 8),
        ],
      ),
    );
  }
}

/// The switches a visitor would actually get at the simulated moment, as
/// small pills (a staged season preset changes them inside its window).
class _FeaturePills extends StatelessWidget {
  final _PreviewData data;

  const _FeaturePills({required this.data});

  @override
  Widget build(BuildContext context) {
    final pills = _pills(context);
    if (pills.isEmpty) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(top: 8, bottom: 4),
      child: Wrap(spacing: 8, runSpacing: 6, children: pills),
    );
  }

  List<Widget> _pills(BuildContext context) {
    final f = data.features;
    final theme = data.visualSummary.themeResolution.theme;
    return [
      if (theme != ThemePresets.goldenHour)
        _pill(context, const Key('preview-feature-theme'), context.tr('previewFeatureTheme', {'theme': _themeLabel(context, theme)})),
      if (!f.enabled(Sections.meetings))
        _pill(context, const Key('preview-feature-meetings-off'), context.tr('previewFeatureMeetingsOff')),
      if (!data.visualSummary.effectiveHeroMotion)
        _pill(context, const Key('preview-feature-hero-motion-off'), context.tr('previewFeatureHeroMotionOff')),
      if (data.effectiveWeddingBookingOff)
        _pill(context, const Key('preview-feature-wedding-off'), context.tr('previewFeatureWeddingOff')),
      if (!f.englishEnabled) _pill(context, const Key('preview-feature-english-off'), context.tr('previewFeatureEnglishOff')),
    ];
  }

  Widget _pill(BuildContext context, Key key, String label) => Container(
        key: key,
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
        decoration: BoxDecoration(
          color: context.pal.goldText.withValues(alpha: 0.14),
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: context.pal.goldText.withValues(alpha: 0.5)),
        ),
        child: Text(label, style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: context.pal.goldText)),
      );
}

class _NowSection extends StatelessWidget {
  final _PreviewData data;

  const _NowSection({required this.data});

  @override
  Widget build(BuildContext context) {
    final presentation = data.snapshot.nextPresentation;
    final now = presentation.result.happeningNow;
    return _Section(
      sectionKey: const Key('preview-now'),
      label: context.tr('previewNow'),
      child: now == null
          ? _muted(context, context.tr('previewNothingNow'))
          : _nowLine(context, now, presentation.nowParallel),
    );
  }

  Widget _nowLine(BuildContext context, LiturgyOccurrence occurrence, List<Liturgy> parallels) {
    final line = _sameTimeLine(context, data.opts, parallels);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Wrap(
          spacing: 8,
          runSpacing: 4,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            if (occurrence.start.isBefore(data.snapshot.dayStart)) _startedYesterday(context),
            Text(context.pick(occurrence.liturgy.nameAr, occurrence.liturgy.nameEn), style: _nameStyle),
          ],
        ),
        _RangeText(occurrence.liturgy, style: _timeStyle(context)),
        if (line.isNotEmpty) Text(line, style: _mutedStyle(context)),
      ],
    );
  }
}

class _NextSection extends StatelessWidget {
  final _PreviewData data;

  const _NextSection({required this.data});

  @override
  Widget build(BuildContext context) {
    final presentation = data.snapshot.nextPresentation;
    final next = presentation.result.next;
    if (next == null) {
      return _Section(
        sectionKey: const Key('preview-next-none'),
        label: context.tr('previewNext'),
        child: _muted(context, context.tr('previewNoNext')),
      );
    }
    return _Section(
      sectionKey: ValueKey('preview-next-${next.liturgy.id}'),
      label: context.tr('previewNext'),
      child: _nextLine(context, next, presentation),
    );
  }

  Widget _nextLine(BuildContext context, LiturgyOccurrence next, NextMassPresentation presentation) {
    final line = _sameTimeLine(context, data.opts, presentation.nextParallelSameTime);
    final dateLabel = _otherDayLabel(context.isAr, next.start, data.snapshot.dayStart);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Wrap(
          spacing: 8,
          runSpacing: 4,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            if (next.start.isBefore(data.snapshot.dayStart)) _startedYesterday(context),
            Text(context.pick(next.liturgy.nameAr, next.liturgy.nameEn), style: _nameStyle),
          ],
        ),
        _RangeText(next.liturgy, style: _timeStyle(context)),
        if (dateLabel.isNotEmpty) Text(dateLabel, key: const Key('preview-next-date'), style: _timeStyle(context)),
        if (line.isNotEmpty) Text(line, style: _mutedStyle(context)),
        for (final o in presentation.nextParallelThen) Text(_thenLine(context, o), style: _mutedStyle(context)),
      ],
    );
  }

  String _thenLine(BuildContext context, LiturgyOccurrence o) {
    final venue = _venueLabel(context, data.opts, o.liturgy);
    final time = _rangeText(o.liturgy, context.isAr);
    return '${context.tr('previewThen')} $time${venue.isEmpty ? '' : ': $venue'}';
  }
}

class _SeasonsSection extends StatelessWidget {
  final _PreviewData data;

  const _SeasonsSection({required this.data});

  @override
  Widget build(BuildContext context) {
    final seasons = data.snapshot.seasonsInEffect;
    return _Section(
      label: context.tr('previewSeasonsInEffect'),
      child: seasons.isEmpty
          ? _muted(context, context.tr('previewNoSeasonsInEffect'), key: const Key('preview-no-seasons'))
          : Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [for (final s in seasons) _seasonLine(context, s)],
            ),
    );
  }

  Widget _seasonLine(BuildContext context, Season s) {
    final unannounced = data.snapshot.announcedBySeasonId[s.id] == false;
    return Padding(
      key: ValueKey('preview-season-${s.id}'),
      padding: const EdgeInsets.only(bottom: 8),
      child: Wrap(
        spacing: 8,
        runSpacing: 4,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          Text(context.pick(s.nameAr, s.nameEn), style: _nameStyle),
          if (unannounced) _unannouncedBadge(context, s),
        ],
      ),
    );
  }

  Widget _unannouncedBadge(BuildContext context, Season s) => Container(
        key: ValueKey('preview-unannounced-${s.id}'),
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
        decoration: BoxDecoration(
          color: context.pal.goldText.withValues(alpha: 0.14),
          borderRadius: BorderRadius.circular(8),
          border: Border.all(color: context.pal.goldText.withValues(alpha: 0.6)),
        ),
        child: Text(
          context.tr('previewUnannouncedSeason'),
          style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: context.pal.goldText),
        ),
      );
}

class _ServicesSection extends StatelessWidget {
  final _PreviewData data;

  const _ServicesSection({required this.data});

  @override
  Widget build(BuildContext context) {
    final ongoing = data.snapshot.ongoingFromPreviousDay;
    final occurrences = data.snapshot.occurrences;
    return _Section(
      label: context.tr('previewDaysServices'),
      child: ongoing.isEmpty && occurrences.isEmpty
          ? _muted(context, context.tr('previewNoServices'), key: const Key('preview-no-services'))
          : Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                for (final o in ongoing) _PreviewServiceLine(data: data, occurrence: o, startedYesterday: true),
                for (final o in occurrences) _PreviewServiceLine(data: data, occurrence: o),
              ],
            ),
    );
  }
}

class _PreviewServiceLine extends StatelessWidget {
  final _PreviewData data;
  final LiturgyOccurrence occurrence;
  final bool startedYesterday;

  const _PreviewServiceLine({required this.data, required this.occurrence, this.startedYesterday = false});

  @override
  Widget build(BuildContext context) {
    final parallels = data.snapshot.parallelByOccurrenceKey[occurrenceSnapshotKey(occurrence)] ?? const [];
    final line = _occurrenceSameTimeLine(context, data.opts, parallels);
    return Padding(
      key: ValueKey('preview-hit-${occurrence.liturgy.id}-${occurrence.start.millisecondsSinceEpoch}'),
      padding: const EdgeInsets.only(bottom: 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Wrap(
            spacing: 8,
            runSpacing: 4,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              if (startedYesterday) _startedYesterday(context),
              Text(context.pick(occurrence.liturgy.nameAr, occurrence.liturgy.nameEn), style: _nameStyle),
            ],
          ),
          _RangeText(occurrence.liturgy, style: _timeStyle(context)),
          if (line.isNotEmpty) Text(line, style: _mutedStyle(context)),
        ],
      ),
    );
  }
}

class _SuppressedSection extends StatelessWidget {
  final _PreviewData data;

  const _SuppressedSection({required this.data});

  @override
  Widget build(BuildContext context) {
    final list = data.snapshot.supersededRegular;
    if (list.isEmpty) return const SizedBox.shrink();
    return ExpansionTile(
      key: const Key('preview-suppressed-regular'),
      tilePadding: EdgeInsets.zero,
      childrenPadding: const EdgeInsets.only(bottom: 8),
      title: Text(context.tr('previewSuppressedRegular'), style: _sectionStyle(context)),
      children: [
        for (final l in list)
          ListTile(
            contentPadding: const EdgeInsets.symmetric(horizontal: 8),
            dense: true,
            leading: Icon(Icons.block_outlined, color: context.pal.muted),
            title: Text(context.pick(l.nameAr, l.nameEn), style: _nameStyle),
            subtitle: _RangeText(l, style: _timeStyle(context)),
          ),
      ],
    );
  }
}

/// A labelled block of the preview (kept small so it wraps cleanly at 320 px).
class _Section extends StatelessWidget {
  final Key? sectionKey;
  final String label;
  final Widget child;

  const _Section({this.sectionKey, required this.label, required this.child});

  @override
  Widget build(BuildContext context) => Padding(
        key: sectionKey,
        padding: const EdgeInsets.only(top: 14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(label, style: _sectionStyle(context)),
            const SizedBox(height: 6),
            child,
          ],
        ),
      );
}

/// A run of text that must stay left-to-right (times with Western digits).
class _LtrText extends StatelessWidget {
  final String text;
  const _LtrText(this.text);

  @override
  Widget build(BuildContext context) => Directionality(
        textDirection: TextDirection.ltr,
        child: Text(text, textAlign: TextAlign.left),
      );
}

/// A formatted service time range keeping Arabic ranges RTL-isolated and
/// English ranges LTR-isolated so endpoints never flip under BiDi.
class _RangeText extends StatelessWidget {
  final Liturgy liturgy;
  final TextStyle? style;

  const _RangeText(this.liturgy, {this.style});

  @override
  Widget build(BuildContext context) {
    final ar = context.isAr;
    final raw = _rangeText(liturgy, ar);
    final text = raw.isEmpty ? '' : (ar ? '\u2067$raw\u2069' : '\u2066$raw\u2069');
    return Text(text, textDirection: ar ? TextDirection.rtl : TextDirection.ltr, style: style);
  }
}

String _hm(TimeOfDay time) => '${time.hour.toString().padLeft(2, '0')}:${time.minute.toString().padLeft(2, '0')}';

String _rangeText(Liturgy liturgy, bool arabic) =>
    arabic ? formatRangeArabic(liturgy.start, liturgy.end) : formatRangeLatin(liturgy.start, liturgy.end);

/// The next service's date, only when it falls on another Cairo day than the
/// previewed one (empty for a same-day «التالي»).
String _otherDayLabel(bool arabic, DateTime start, DateTime dayStart) =>
    CairoTime.isSameDay(start, dayStart) ? '' : formatDate(start, arabic: arabic);

String _themeLabel(BuildContext context, String key) {
  final pair = ThemePresets.labels[key] ?? ThemePresets.labels[ThemePresets.goldenHour]!;
  return context.pick(pair[0], pair[1]);
}

String _venueLabel(BuildContext context, ProgramOptions opts, Liturgy liturgy) {
  final venue = opts.venue(liturgy.program.venue);
  if (venue != null) return context.pick(venue.labelAr, venue.labelEn);
  return context.pick(liturgy.placeAr, liturgy.placeEn).trim();
}

String _sameTimeLine(BuildContext context, ProgramOptions opts, Iterable<Liturgy> liturgies) {
  final names = [for (final l in liturgies) if (_venueLabel(context, opts, l).isNotEmpty) _venueLabel(context, opts, l)];
  return names.isEmpty ? '' : '${context.tr('previewSameTime')}: ${names.join(context.isAr ? '، ' : ', ')}';
}

String _occurrenceSameTimeLine(BuildContext context, ProgramOptions opts, Iterable<LiturgyOccurrence> list) =>
    _sameTimeLine(context, opts, [for (final o in list) o.liturgy]);

Widget _startedYesterday(BuildContext context) => Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
      decoration: BoxDecoration(
        color: context.pal.primary.withValues(alpha: 0.10),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Text(
        context.tr('previewStartedYesterday'),
        style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: context.pal.primary),
      ),
    );

Widget _muted(BuildContext context, String text, {Key? key}) =>
    Text(text, key: key, style: _mutedStyle(context));

TextStyle get _nameStyle => const TextStyle(fontWeight: FontWeight.w700);

TextStyle _sectionStyle(BuildContext context) =>
    TextStyle(fontWeight: FontWeight.w800, fontSize: 15, color: context.pal.primary);

TextStyle _timeStyle(BuildContext context) => TextStyle(fontSize: 13, color: context.pal.muted);

TextStyle _mutedStyle(BuildContext context) => TextStyle(color: context.pal.muted, height: 1.5);
