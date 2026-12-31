import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../core/l10n.dart';
import '../../core/theme.dart';
import '../../data/admin_repository.dart';
import '../../domain/cairo_time.dart';
import '../../domain/features.dart';
import '../../domain/models.dart';
import '../../domain/season_mode.dart' show inclusiveSeasonEndDate;
import '../../domain/season_preset.dart';
import '../../domain/time_format.dart';
import '../widgets/common.dart' show localDigits;
import 'admin_action_guard.dart';
import 'admin_schema.dart';
import 'admin_stream_error.dart';
import 'admin_validators.dart';
import 'admin_strings.dart';
import 'collection_list.dart';
import 'doc_editor.dart' show choiceLabel;
import 'schedule_date_preview.dart';
import 'screen_header.dart';
import 'unsaved_guard.dart';

/// Unified «المواسم» screen: renders a single Seasons list where creating or
/// editing any season opens the unified Season Workspace with inline behavior
/// toggles, theme swatch preview, and atomic save.
class SeasonsHubScreen extends StatefulWidget {
  final AdminBackend repo;
  final int initialTab;
  final DateTime Function()? now;
  const SeasonsHubScreen({super.key, required this.repo, this.initialTab = 0, this.now});

  @override
  State<SeasonsHubScreen> createState() => _SeasonsHubScreenState();
}

class _SeasonsHubScreenState extends State<SeasonsHubScreen> {
  final AdminActionGuard _actionGuard = AdminActionGuard();

  void _onGuardChanged() {
    if (mounted) setState(() {});
  }

  @override
  void initState() {
    super.initState();
    _actionGuard.addListener(_onGuardChanged);
  }

  @override
  void dispose() {
    _actionGuard.removeListener(_onGuardChanged);
    _actionGuard.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    registerAdminStrings();
    final def = collectionById('seasons')!;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        AdminScreenHeader(
          title: context.pick(def.labelAr, def.labelEn),
          help: context.pick(def.helpAr, def.helpEn),
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 8),
          child: Align(
            alignment: AlignmentDirectional.centerStart,
            child: TextButton.icon(
              key: const Key('admin-previewScheduleDate'),
              style: TextButton.styleFrom(minimumSize: const Size(48, 48)),
              icon: const Icon(Icons.visibility_outlined),
              label: Text(context.tr('previewScheduleDate')),
              onPressed: (_actionGuard.isBusy || _actionGuard.isDialogOpen)
                  ? null
                  : () => _actionGuard.runDialog(
                        () => showScheduleDatePreview(context, repo: widget.repo),
                      ),
            ),
          ),
        ),
        Expanded(
          child: CollectionListScreen(
            key: const ValueKey('seasons-list'),
            repo: widget.repo,
            def: def,
            showHeader: false,
            now: widget.now,
          ),
        ),
      ],
    );
  }
}

/// /admin → «تجهيز الموسم» / "Season preparation" (ADR-042): the owner's
/// pre-season checklist as one explicit, confirmed action, and its
/// «استرجاع الإعدادات السابقة» undo. Reads the two streams the dashboard
/// already uses (`seasons`, `settings/features`); each apply / restore is
/// ONE batched write of at most two documents (`settings/features` and the
/// season).
class SeasonPresetScreen extends StatefulWidget {
  final AdminBackend repo;

  /// The clock (tests pin it).
  final DateTime Function()? now;
  final bool showHeader;
  const SeasonPresetScreen({super.key, required this.repo, this.now, this.showHeader = true});

  @override
  State<SeasonPresetScreen> createState() => _SeasonPresetScreenState();
}

class _SeasonPresetScreenState extends State<SeasonPresetScreen> with AutomaticKeepAliveClientMixin {
  @override
  bool get wantKeepAlive => true;

  late Stream<List<AdminDoc>> _seasons = widget.repo.watchActive('seasons');
  late Stream<AdminDoc?> _features = widget.repo.watchDoc('settings/features');

  String? _seasonId;
  Set<String> _options = {};
  final _liveUrl = TextEditingController();
  final _pdfUrl = TextEditingController();
  final _pdfLabelAr = TextEditingController();
  final _pdfLabelEn = TextEditingController();
  final AdminActionGuard _actionGuard = AdminActionGuard();
  bool _saving = false;
  String? _problem;

  void _onGuardChanged() {
    if (mounted) setState(() {});
  }

  @override
  void initState() {
    super.initState();
    _actionGuard.addListener(_onGuardChanged);
  }

  /// The live banner's end the apply writes (ADR-051, issue 10): tonight's
  /// default ([presetLiveEnd]) until the admin picks another one.
  DateTime? _liveEnd;
  bool _liveEndEdited = false;

  /// The services, read when a season is picked: the first snapshots for a
  /// few seconds (a cached one, then the server's), then the listener is
  /// closed (CodeRabbit on PR #44).
  List<Liturgy> _liturgies = const [];
  StreamSubscription<List<AdminDoc>>? _liturgySub;
  Timer? _liturgyStop;
  Timer? _phaseTimer;
  DateTime? _phaseTarget;
  bool _liturgiesLoading = false;

  void _schedulePhaseRebuild(SeasonPreset? p, DateTime now) {
    final target = p == null || !p.isStaged
        ? p?.endsAt
        : (p.startsAt != null && now.isBefore(p.startsAt!) ? p.startsAt : p.endsAt);
    final next = target != null && now.isBefore(target) ? target : null;
    if (next == _phaseTarget) return;
    _phaseTimer?.cancel();
    _phaseTarget = next;
    if (next == null) return;
    _phaseTimer = Timer(next.difference(now) + const Duration(milliseconds: 50), () {
      if (!mounted) return;
      _phaseTarget = null;
      setState(() {});
    });
  }

  DateTime _now() => (widget.now ?? DateTime.now)();

  @override
  void didUpdateWidget(covariant SeasonPresetScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.repo != oldWidget.repo) {
      _seasons = widget.repo.watchActive('seasons');
      _features = widget.repo.watchDoc('settings/features');
    }
  }

  @override
  void dispose() {
    _actionGuard.removeListener(_onGuardChanged);
    _actionGuard.dispose();
    for (final c in [_liveUrl, _pdfUrl, _pdfLabelAr, _pdfLabelEn]) {
      c.dispose();
    }
    _liturgySub?.cancel();
    _liturgyStop?.cancel();
    _phaseTimer?.cancel();
    super.dispose();
  }

  /// Seasons not over yet first (by start), then the past ones.
  List<Season> _sorted(List<AdminDoc> docs, DateTime now) {
    final all = [for (final d in docs) if (!isSoftDeleted(d.data)) Season.fromMap(d.id, d.data)];
    bool over(Season s) => s.endsAt != null && !now.isBefore(s.endsAt!);
    int byStart(Season a, Season b) =>
        (a.startsAt ?? DateTime(9999)).compareTo(b.startsAt ?? DateTime(9999));
    return [
      ...all.where((s) => !over(s)).toList()..sort(byStart),
      ...all.where(over).toList()..sort((a, b) => byStart(b, a)),
    ];
  }

  void _pick(Season s, OccasionConfig occ) => setState(() {
        _seasonId = s.id;
        _options = {
          ...PresetRequest.defaultsFor(s.key),
          // The season's theme by hand only when the theme does not already
          // follow the season (ADR-043).
          if (!occ.followSeason && occ.themeForSeason(s.key) != null) PresetOption.theme,
        };
        _pdfUrl.text = s.program.attachmentUrl;
        _pdfLabelAr.text = s.program.attachmentLabelAr;
        _pdfLabelEn.text = s.program.attachmentLabelEn;
        _liveUrl.text = ''; // never carry one season's link to another (CodeRabbit review)
        _problem = null;
        _liveEndEdited = false;
        _liveEnd = presetLiveEnd(season: s, liturgies: _liturgies, now: _now());
        _loadLiturgies(s);
      });

  /// Reads `liturgies` to work out tonight's last service for the live
  /// banner's default end: every snapshot for 8 seconds (the offline cache's
  /// first, then the server's), then the listener is closed.
  void _loadLiturgies(Season s) {
    _liturgySub?.cancel();
    _liturgyStop?.cancel();
    _liturgiesLoading = true;
    void done() {
      if (mounted && _liturgiesLoading) setState(() => _liturgiesLoading = false);
    }

    _liturgySub = widget.repo.watchActiveAll('liturgies').listen((docs) {
      if (!mounted) return;
      setState(() {
        _liturgies = [for (final d in docs) if (!isSoftDeleted(d.data)) Liturgy.fromMap(d.id, d.data)];
        _liturgiesLoading = false;
        if (_seasonId == s.id && !_liveEndEdited) {
          _liveEnd = presetLiveEnd(season: s, liturgies: _liturgies, now: _now());
        }
      });
    }, onError: (Object _) => done()); // the 23:59 fallback stays
    _liturgyStop = Timer(const Duration(seconds: 8), () {
      _liturgySub?.cancel();
      _liturgySub = null;
      done();
    });
  }

  String _liveEndText(BuildContext context, DateTime d) {
    final c = CairoTime.fromInstant(d);
    final hm = '${c.hour.toString().padLeft(2, '0')}:${c.minute.toString().padLeft(2, '0')}';
    return '${context.isAr ? formatTimeArabic(hm) : formatTimeLatin(hm)} — ${formatDate(CairoTime.calendarDate(d), arabic: context.isAr)}';
  }

  Future<void> _editLiveEnd(BuildContext context) => _actionGuard.runExclusive(() async {
        final cur = CairoTime.fromInstant(_liveEnd ?? _now());
        final d = await showDatePicker(
          context: context,
          initialDate: DateTime(cur.year, cur.month, cur.day),
          firstDate: DateTime(2000),
          lastDate: DateTime(2100, 12, 31),
        );
        if (d == null || !context.mounted) return;
        // 12-hour AM/PM like every admin time picker (ADR-049), whatever the device setting.
        final t = await showTimePicker(
          context: context,
          initialTime: TimeOfDay(hour: cur.hour, minute: cur.minute),
          builder: (ctx, child) =>
              MediaQuery(data: MediaQuery.of(ctx).copyWith(alwaysUse24HourFormat: false), child: child!),
        );
        if (t == null || !mounted) return;
        final at = CairoTime.at(d.year, d.month, d.day, t.hour * 60 + t.minute);
        setState(() {
          _liveEnd = DateTime.fromMillisecondsSinceEpoch(at.millisecondsSinceEpoch, isUtc: true);
          _liveEndEdited = true;
        });
      });

  String _seasonName(BuildContext context, Season s) =>
      context.pick(s.nameAr, s.nameEn.isEmpty ? s.nameAr : s.nameEn);

  /// The name with its year (two seasons can share a name: Holy Week 2026 /
  /// 2027 — sim B5), unless the name already says it.
  String _seasonLabel(BuildContext context, Season s) {
    final name = _seasonName(context, s);
    final start = s.startsAt;
    if (start == null) return name;
    final y = '${CairoTime.calendarDate(start).year}';
    final yl = localDigits(context, y);
    return name.contains(y) || name.contains(yl) ? name : '$name $yl';
  }

  String _ymdLabel(BuildContext context, String ymd) {
    final p = ymd.split('-');
    if (p.length != 3) return ymd;
    return formatDate(DateTime(int.parse(p[0]), int.parse(p[1]), int.parse(p[2])), arabic: context.isAr);
  }

  String _date(BuildContext context, DateTime? d) =>
      d == null ? '—' : formatDate(CairoTime.calendarDate(d), arabic: context.isAr);

  String _endDate(BuildContext context, DateTime? d) =>
      d == null ? '—' : formatDate(inclusiveSeasonEndDate(d), arabic: context.isAr);

  Future<bool> _confirm(BuildContext context, String title, List<String> lines, String action,
      {Key? key, List<({Key key, String text})> warnings = const []}) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        key: key,
        title: Text(title),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              for (final l in lines) Padding(padding: const EdgeInsets.only(bottom: 6), child: Text('• $l')),
              for (final w in warnings)
                Container(
                  key: w.key,
                  margin: const EdgeInsets.only(top: 6),
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: context.pal.alert.withValues(alpha: 0.08),
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(color: context.pal.alert),
                  ),
                  child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Icon(Icons.warning_amber_rounded, color: context.pal.alert, size: 20),
                    const SizedBox(width: 8),
                    Expanded(
                        child: Text(w.text,
                            style: TextStyle(color: context.pal.alert, fontWeight: FontWeight.w700, height: 1.5))),
                  ]),
                ),
            ],
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(context.tr('cancel'))),
          FilledButton(
            key: const Key('presetConfirm'),
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(action),
          ),
        ],
      ),
    );
    return ok == true;
  }

  /// Writes what [plan] makes of the current `settings/features` and season
  /// documents, read in the same transaction (CodeRabbit review on PR #33).
  Future<void> _write(String seasonId, PresetWrites Function(Map<String, dynamic>? features, Map<String, dynamic>? season) plan,
      {List<String> extraPaths = const []}) async {
    final messenger = ScaffoldMessenger.of(context);
    final done = context.tr('saved');
    final conflict = context.tr('presetConflict');
    final replaceChanged = context.tr('presetReplaceChanged');
    String failed(Object e) => context.tr('saveFailed', {'e': formatAdminError(e, isAr: context.isAr)});
    setState(() => _saving = true);
    try {
      final seasonPath = 'seasons/$seasonId';
      await widget.repo.saveDocsFresh(['settings/features', seasonPath, ...extraPaths], (cur) {
        final w = plan(cur['settings/features'], cur[seasonPath]);
        return {
          'settings/features': w.features,
          // Never create or mutate a deleted season (its rules need a key and a name).
          if (w.season.isNotEmpty && cur[seasonPath] != null && !isSoftDeleted(cur[seasonPath])) seasonPath: w.season,
          // ADR-141: an expired preset's season restored by the same batch.
          for (final e in w.restoredSeasons.entries)
            if (e.value.isNotEmpty && cur['seasons/${e.key}'] != null && !isSoftDeleted(cur['seasons/${e.key}']))
              'seasons/${e.key}': e.value,
        };
      });
      if (mounted) {
        setState(() => _seasonId = null);
        messenger.showSnackBar(SnackBar(content: Text(done)));
      }
    } on PresetConflict catch (e) {
      if (mounted) messenger.showSnackBar(SnackBar(content: Text(e.replaceChanged ? replaceChanged : conflict)));
    } catch (e) {
      if (mounted) messenger.showSnackBar(SnackBar(content: Text(failed(e))));
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _apply(BuildContext context, Season season, Map<String, dynamic>? raw) =>
      _actionGuard.runExclusive(() async {
        final r = PresetRequest(
          options: _options,
          liveUrl: _liveUrl.text,
          attachmentUrl: _pdfUrl.text,
          attachmentLabelAr: _pdfLabelAr.text,
          attachmentLabelEn: _pdfLabelEn.text,
        );
        final problem = presetProblem(r, season);
        setState(() => _problem = problem);
        if (problem != null) return;
        final lines = [
          context.tr('presetLineActivate', {'s': _seasonName(context, season)}),
          for (final o in PresetOption.all)
            if (_options.contains(o)) context.tr('presetOpt_$o'),
          if (_options.contains(PresetOption.live) && _liveEnd != null)
            context.tr('presetLiveEnd', {'t': _liveEndText(context, _liveEnd!)}),
          context.tr('presetAutoRevert', {'d': _endDate(context, season.endsAt)}),
        ];
        final liveEnd = _liveEnd;
        // ADR-054 (sims r3 O-3) + shared replace guardrails: hard-block 0-prayer
        // weekly schedule replacement and warn for >3-day non-Holy-Week windows.
        final replaces = _options.contains(PresetOption.replaceRegular) || season.replacesRegular;
        final linkedPrayerCount = countEffectiveSeasonPrayers(season, _liturgies);
        final guard = evaluateSeasonReplaceGuardrails(
          season: season,
          replacesRegular: replaces,
          linkedPrayerCount: linkedPrayerCount,
          now: _now(),
        );
        if (guard.zeroPrayersBlocked) {
          setState(() => _problem = 'zeroPrayers');
          return;
        }
        final replaceDays = guard.longReplaceDays;
        final warnings = <({Key key, String text})>[
          if (replaceDays != null)
            (
              key: const Key('presetReplaceLongWarn'),
              text: context.tr(season.replacesRegular ? 'presetReplaceLongWarnStored' : 'presetReplaceLongWarn',
                  {'d': context.dayCount(replaceDays), 'n': '$replaceDays'}),
            ),
        ];
        final ok = await _confirm(context, context.tr('presetApplyConfirmTitle'), lines, context.tr('presetApply'),
            key: const Key('presetApplyDialog'), warnings: warnings);
        if (!ok || !mounted) return;
        final now = _now();
        final edited = _liveEndEdited;
        final liturgies = _liturgies;
        // ADR-141: applying over an expired preset of another season restores
        // that season in the same batch; read its document in the transaction.
        final existingOnScreen = SeasonPreset.fromMap(raw?['seasonPreset']);
        final overExpiredOnScreen =
            existingOnScreen != null && existingOnScreen.seasonId != season.id && existingOnScreen.expiredAt(now);
        await _write(season.id, (stored, seasonDoc) {
          // Another admin applied a preset meanwhile, or deleted the season: write nothing.
          // A staged/running preset (or the same season) still blocks; only an
          // expired preset of another season may be replaced (ADR-141).
          final existing = SeasonPreset.fromMap(stored?['seasonPreset']);
          final sameExpiredTarget = overExpiredOnScreen &&
              existing != null &&
              existing.seasonId == existingOnScreen.seasonId &&
              existing.appliedAt == existingOnScreen.appliedAt;
          if (seasonDoc == null ||
              isSoftDeleted(seasonDoc) ||
              (existing != null && (!sameExpiredTarget || existing.seasonId == season.id || !existing.expiredAt(now)))) {
            throw const PresetConflict();
          }
          // The long-replace warning confirmed must still hold for the fresh
          // season (another admin may have moved its dates or switched its
          // replacement meanwhile; CodeRabbit on PR #48).
          final fresh = Season.fromMap(season.id, seasonDoc);
          if (presetReplaceDays(fresh, r.options, now) != presetReplaceDays(season, r.options, now) ||
              (replaceDays != null && fresh.replacesRegular != season.replacesRegular)) {
            throw const PresetConflict(replaceChanged: true);
          }
          final f = FeatureSettings.fromMap(stored);
          final enabledSections = {for (final k in Sections.all) k: f.enabled(k)};
          final applied = planApply(
            r: r,
            season: fresh,
            sections: enabledSections,
            sectionKeys: Sections.all,
            heroMotion: f.heroMotion,
            weddingBookingOff: f.weddingBookingOff,
            liveUrl: f.today.liveUrl,
            liveEndsAt: f.today.liveEndsAt,
            now: now,
            storedTheme: stored?['theme'] is String ? stored!['theme'] as String : '',
            seasonTheme: f.occasions.themeForSeason(season.key),
            // An unedited default is worked out again from the fresh season and
            // the current time (the screen may have stayed open; CodeRabbit on PR #44).
            liveEnd: edited || liveEnd == null
                ? liveEnd
                : presetLiveEnd(season: Season.fromMap(season.id, seasonDoc), liturgies: liturgies, now: now),
          );
          return planApplyOverExpired(applied, existing, now: now, sections: enabledSections);
        }, extraPaths: [
          if (overExpiredOnScreen) 'seasons/${existingOnScreen.seasonId}',
        ]);
      });

  /// Moves the preset's window to the season's current dates (ADR-141:
  /// `startsAt` as well as `endsAt`; a shortened end only pulls the staged
  /// live end in, see [planSyncDates]).
  Future<void> _syncDates(SeasonPreset p) => _actionGuard.runExclusive(() => _write(p.seasonId, (stored, seasonDoc) {
        final freshPreset = SeasonPreset.fromMap(stored?['seasonPreset']);
        final freshSeason =
            seasonDoc == null || isSoftDeleted(seasonDoc) ? null : Season.fromMap(p.seasonId, seasonDoc);
        if (freshPreset == null ||
            freshPreset.seasonId != p.seasonId ||
            freshPreset.appliedAt != p.appliedAt ||
            freshSeason == null) {
          throw const PresetConflict();
        }
        return planSyncDates(
          freshPreset,
          startsAt: freshSeason.startsAt,
          endsAt: freshSeason.endsAt,
          storedLiveEndsAt: FeatureSettings.fromMap(stored).today.liveEndsAt,
        );
      }));

  Future<void> _restore(BuildContext context, SeasonPreset p) => _actionGuard.runExclusive(() async {
        final ok = await _confirm(
            context,
            context.tr('presetRestoreConfirmTitle'),
            [
              for (final o in PresetOption.all)
                if (p.has(o)) context.tr('presetUndo_$o'),
              if (p.prevBool(PresetPrev.seasonActive) == false) context.tr('presetUndoActive'),
            ],
            context.tr('presetRestore'),
            key: const Key('presetRestoreDialog'));
        if (!ok || !mounted) return;
        await _write(p.seasonId, (stored, _) {
          // Restored (or replaced) by another admin meanwhile: write nothing.
          final fresh = SeasonPreset.fromMap(stored?['seasonPreset']);
          if (fresh == null || fresh.seasonId != p.seasonId || fresh.appliedAt != p.appliedAt) throw const PresetConflict();
          final f = FeatureSettings.fromMap(stored);
          return planRestore(fresh, sections: {for (final k in Sections.all) k: f.enabled(k)}, sectionKeys: Sections.all);
        });
      });

  void _retry() {
    setState(() {
      _seasons = widget.repo.watchActive('seasons');
      _features = widget.repo.watchDoc('settings/features');
    });
  }

  /// Discards an unapplied draft (browser-back confirmed in [UnsavedGuard]).
  void _resetDraft() {
    if (!mounted) return;
    setState(() {
      _seasonId = null;
      _options = {};
      _liveEnd = null;
      _liveEndEdited = false;
      _problem = null;
      for (final c in [_liveUrl, _pdfUrl, _pdfLabelAr, _pdfLabelEn]) {
        c.clear();
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    registerAdminStrings();
    // Internal hub tab switches never pop (handlePop: false); leaving the
    // section or closing the tab still prompts while a draft is unapplied.
    return UnsavedGuard(
      dirty: _seasonId != null,
      handlePop: false,
      onBrowserBackDiscard: _resetDraft,
      child: _presetBody(),
    );
  }

  Widget _presetBody() {
    return StreamBuilder<List<AdminDoc>>(
      key: ObjectKey(_seasons),
      stream: _seasons,
      builder: (context, seasonsSnap) => StreamBuilder<AdminDoc?>(
        key: ObjectKey(_features),
        stream: _features,
        builder: (context, featuresSnap) {
          if (seasonsSnap.hasError || featuresSnap.hasError) {
            final error = (seasonsSnap.error ?? featuresSnap.error)!;
            final stackTrace = seasonsSnap.hasError ? seasonsSnap.stackTrace : featuresSnap.stackTrace;
            return AdminStreamErrorView(
              error: error,
              stackTrace: stackTrace,
              section: 'admin_season_preset',
              source: seasonsSnap.hasError ? 'seasons_stream' : 'features_stream',
              onRetry: _retry,
            );
          }
          if (!seasonsSnap.hasData || featuresSnap.connectionState == ConnectionState.waiting) {
            return const Center(child: CircularProgressIndicator());
          }
          final now = _now();
          final raw = featuresSnap.data?.data;
          final seasons = _sorted(seasonsSnap.data!, now);
          final preset = SeasonPreset.fromMap(raw?['seasonPreset']);
          _schedulePhaseRebuild(preset, now);
          return ListView(
            padding: const EdgeInsets.all(12),
            children: [
              if (widget.showHeader)
                AdminScreenHeader(
                  title: context.tr('tab_seasonPreset'),
                  help: context.tr('help_seasonPreset'),
                  padding: const EdgeInsets.only(bottom: 12),
                ),
              Text(context.tr('presetIntro'), style: TextStyle(color: context.pal.muted)),
              const SizedBox(height: 12),
              if (preset != null) ...[
                _appliedCard(context, preset, seasons, raw, now),
                // ADR-141: an expired preset can be replaced by a new one
                // (the old season is restored in the same batch).
                if (preset.expiredAt(now)) ...[
                  const SizedBox(height: 12),
                  _applyCard(context, seasons, raw),
                ],
              ] else
                _applyCard(context, seasons, raw),
            ],
          );
        },
      ),
    );
  }

  Widget _appliedCard(
      BuildContext context, SeasonPreset p, List<Season> seasons, Map<String, dynamic>? raw, DateTime now) {
    final season = seasons.where((s) => s.id == p.seasonId).firstOrNull;
    final name = season != null ? _seasonName(context, season) : choiceLabel(context, p.seasonKey);
    // ADR-141 three states: staged (before startsAt), running, expired.
    final staged = p.isStaged && !p.seasonRunningAt(now) && !p.expiredAt(now);
    final expired = p.expiredAt(now);
    final datesChanged = season != null && (season.startsAt != p.startsAt || season.endsAt != p.endsAt);
    final busy = _saving || _actionGuard.isBusy;
    return Card(
      key: const Key('presetApplied'),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text(context.tr('presetAppliedTitle', {'s': name}),
              style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 16)),
          const SizedBox(height: 6),
          Text(context.tr('presetAppliedOn', {'a': _date(context, p.appliedAt), 'e': _endDate(context, p.endsAt)})),
          // The season's dates changed after the apply: offer to move the
          // preset window to the new dates (Sentry review on PR #33; ADR-141
          // also syncs a moved startsAt).
          if (datesChanged) ...[
            const SizedBox(height: 8),
            Text(context.tr('presetDatesChanged', {'s': _date(context, season.startsAt), 'e': _endDate(context, season.endsAt)}),
                style: TextStyle(color: context.pal.alert, fontSize: 12)),
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: TextButton.icon(
                key: const Key('presetSyncEnd'),
                icon: const Icon(Icons.event_repeat_rounded),
                label: Text(context.tr('presetSyncEnd')),
                onPressed: busy ? null : () => _syncDates(p),
              ),
            ),
          ],
          const SizedBox(height: 8),
          for (final o in PresetOption.all)
            if (p.has(o)) Text('• ${context.tr('presetOpt_$o')}'),
          const SizedBox(height: 10),
          Container(
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(
              color: (expired ? context.pal.success : context.pal.ornament).withValues(alpha: 0.12),
              borderRadius: BorderRadius.circular(8),
            ),
            child: Text(
              context.tr(expired
                  ? 'presetExpiredNote'
                  : staged
                      ? 'presetStagedNote'
                      : 'presetActiveNote', {
                'd': _date(context, p.startsAt),
              }),
              key: Key(expired ? 'presetExpired' : staged ? 'presetStaged' : 'presetActive'),
            ),
          ),
          const SizedBox(height: 12),
          FilledButton.icon(
            key: const Key('presetRestore'),
            icon: const Icon(Icons.restore_rounded),
            label: Text(context.tr('presetRestore')),
            onPressed: busy ? null : () => _restore(context, p),
          ),
        ]),
      ),
    );
  }

  Widget _applyCard(BuildContext context, List<Season> seasons, Map<String, dynamic>? raw) {
    if (seasons.isEmpty) {
      return Card(child: Padding(padding: const EdgeInsets.all(16), child: Text(context.tr('presetNoSeasons'))));
    }
    final season = seasons.where((s) => s.id == _seasonId).firstOrNull;
    final ended = season?.endsAt != null && !_now().isBefore(season!.endsAt!);
    final features = FeatureSettings.fromMap(raw);
    final occ = features.occasions;
    final englishEnabled = features.englishEnabled;
    final seasonTheme = season == null ? null : occ.themeForSeason(season.key);
    final err = _problem;
    final busy = _saving || _actionGuard.isBusy;
    final replaces = season != null && (_options.contains(PresetOption.replaceRegular) || season.replacesRegular);
    final replacesAny = season != null && (replaces || season.replaceWeekdays.isNotEmpty || season.replaceDates.isNotEmpty);
    final linkedPrayerCount = season == null ? 0 : countEffectiveSeasonPrayers(season, _liturgies);
    final zeroPrayersBlocked = season != null &&
        !_liturgiesLoading &&
        evaluateSeasonReplaceGuardrails(
          season: season,
          replacesRegular: replaces,
          linkedPrayerCount: linkedPrayerCount,
          now: _now(),
        ).zeroPrayersBlocked;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          DropdownButtonFormField<String>(
            key: const Key('presetSeason'),
            initialValue: season?.id,
            isExpanded: true,
            decoration: InputDecoration(labelText: context.tr('presetSeason')),
            items: [
              for (final s in seasons)
                DropdownMenuItem(
                  value: s.id,
                  child: Text('${_seasonLabel(context, s)} (${_date(context, s.startsAt)} – ${_endDate(context, s.endsAt)})',
                      key: ValueKey('presetSeasonItem-${s.id}'), overflow: TextOverflow.ellipsis),
                ),
            ],
            onChanged: busy ? null : (id) => _pick(seasons.firstWhere((s) => s.id == id), occ),
          ),
          if (season != null) ...[
            const SizedBox(height: 8),
            // ADR-051 (issue 11): the feast night(s) of an additive season.
            if (!season.replacesRegular && season.replaceDates.isNotEmpty)
              Padding(
                key: const Key('presetReplaceDates'),
                padding: const EdgeInsets.only(bottom: 8),
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(context.tr('presetReplaceDates'), style: const TextStyle(fontWeight: FontWeight.w700)),
                  const SizedBox(height: 4),
                  Wrap(spacing: 6, runSpacing: 6, children: [
                    for (final d in season.replaceDates)
                      Chip(
                        avatar: Icon(Icons.event_rounded, size: 16, color: context.pal.primary),
                        label: Text(_ymdLabel(context, d)),
                      ),
                  ]),
                  const SizedBox(height: 2),
                  Text(context.tr('presetReplaceDatesHint'), style: TextStyle(fontSize: 12, color: context.pal.muted)),
                ]),
              ),
            if (season.endsAt == null)
              Text(context.tr('presetNoEnd'), style: TextStyle(color: context.pal.alert, fontSize: 12)),
            if (ended)
              Text(context.tr('presetEnded'),
                  key: const Key('presetEnded'), style: TextStyle(color: context.pal.alert, fontSize: 12)),
            for (final o in PresetOption.all)
              // The theme item only for a season key that brings a theme.
              if (o != PresetOption.theme || seasonTheme != null) ...[
              CheckboxListTile(
                key: Key('presetOpt-$o'),
                contentPadding: EdgeInsets.zero,
                controlAffinity: ListTileControlAffinity.leading,
                value: _options.contains(o),
                title: Text(o == PresetOption.theme
                    ? '${context.tr('presetOpt_theme')} — ${context.pick(ThemePresets.labels[seasonTheme]![0], ThemePresets.labels[seasonTheme]![1])}'
                    : context.tr('presetOpt_$o')),
                subtitle: Text(
                    o == PresetOption.theme && occ.followSeason
                        ? context.tr('presetHint_themeFollowing')
                        : context.tr('presetHint_$o'),
                    style: const TextStyle(fontSize: 12)),
                onChanged: busy
                    ? null
                    : (v) => setState(() => v == true ? _options.add(o) : _options.remove(o)),
              ),
              if (o == PresetOption.live && _options.contains(o) && _liveEnd != null)
                ListTile(
                  key: const Key('presetLiveEnd'),
                  contentPadding: EdgeInsets.zero,
                  leading: Icon(Icons.timer_off_outlined, color: context.pal.primary),
                  title: Text(context.tr('presetLiveEnd', {'t': _liveEndText(context, _liveEnd!)})),
                  subtitle: Text(context.tr('presetLiveEndHint'), style: const TextStyle(fontSize: 12)),
                  trailing: IconButton(
                    key: const Key('presetLiveEndEdit'),
                    tooltip: context.tr('presetLiveEndEdit'),
                    icon: const Icon(Icons.edit_calendar_rounded),
                    onPressed: busy ? null : () => _editLiveEnd(context),
                  ),
                ),
              if (o == PresetOption.live && _options.contains(o))
                TextField(
                  key: const Key('presetLiveUrl'),
                  controller: _liveUrl,
                  keyboardType: TextInputType.url,
                  textDirection: TextDirection.ltr,
                  decoration: InputDecoration(
                    labelText: context.tr('presetLiveUrl'),
                    errorText: err == 'liveUrl' ? context.tr('invalidUrl') : null,
                  ),
                ),
              if (o == PresetOption.pdf && _options.contains(o)) ...[
                TextField(
                  key: const Key('presetPdfUrl'),
                  controller: _pdfUrl,
                  keyboardType: TextInputType.url,
                  textDirection: TextDirection.ltr,
                  decoration: InputDecoration(
                    labelText: context.tr('presetPdfUrl'),
                    errorText: err == 'attachmentUrl' ? context.tr('invalidUrl') : null,
                  ),
                ),
                TextField(
                    controller: _pdfLabelAr,
                    maxLength: 80,
                    decoration: InputDecoration(labelText: context.tr('presetPdfLabelAr'))),
                if (englishEnabled)
                  TextField(
                      key: const Key('presetPdfLabelEn'),
                      controller: _pdfLabelEn,
                      textDirection: TextDirection.ltr,
                      maxLength: 80,
                      decoration: InputDecoration(labelText: context.tr('presetPdfLabelEn'))),
              ],
            ],
            if (zeroPrayersBlocked) ...[
              const SizedBox(height: 10),
              Container(
                key: const Key('seasonZeroPrayersBlocked'),
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: context.pal.alert.withValues(alpha: 0.08),
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: context.pal.alert),
                ),
                child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Icon(Icons.error_outline_rounded, color: context.pal.alert, size: 20),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      context.tr('seasonZeroPrayersPresetBlocked'),
                      style: TextStyle(color: context.pal.alert, fontWeight: FontWeight.w700, height: 1.5),
                    ),
                  ),
                ]),
              ),
            ],
            const SizedBox(height: 12),
            FilledButton.icon(
              key: const Key('presetApply'),
              icon: const Icon(Icons.auto_awesome_rounded),
              label: Text(context.tr('presetApply')),
              // An ended season is never applied: `active` would stay on (CodeRabbit review).
              // Wait for the services before the live end or 0-prayer replace guard can be evaluated.
              onPressed: busy ||
                      ended ||
                      zeroPrayersBlocked ||
                      (_liturgiesLoading && (_options.contains(PresetOption.live) || replacesAny))
                  ? null
                  : () => _apply(context, season, raw),
            ),
          ],
        ]),
      ),
    );
  }
}
