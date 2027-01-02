import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show TargetPlatform, defaultTargetPlatform, kIsWeb, visibleForTesting;
import 'package:flutter/services.dart' show rootBundle;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override, ProviderListenable;
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../config/app_config.dart';
import '../core/app_build_info.dart';

import '../data/app_updater.dart';
import '../domain/app_update.dart';

import '../core/connectivity_env.dart';
import '../core/contact_marker_storage.dart';
import '../core/content_ready.dart';
import '../core/deferred_chunk_loader.dart';
import '../core/install_env.dart';
import '../core/locale_storage.dart';
import '../core/push_env.dart';
import '../data/contact_submit_service.dart';
import '../data/content_repository.dart';
import '../data/error_reporting.dart';
import '../data/firebase_bootstrap.dart';
import '../data/media_repository.dart';
import '../data/reminder_store.dart';
import 'app_release_fetch.dart';
import 'synaxarium_fetch.dart';
import 'readings_providers.dart' deferred as readings_providers;
import '../domain/cairo_time.dart';
import '../domain/coptic_calendar.dart';
import '../domain/custom_content.dart';
import '../domain/daily_verse.dart';
import '../domain/error_privacy.dart';
import '../domain/features.dart';
import '../domain/models.dart';
import '../domain/reminders.dart';
import '../domain/rules.dart' show alertsScheduleStateKey, visibleAlerts;
import '../domain/schedule.dart' show NextMassResult, activeSeasonsAt, computeNextMass, seasonsScheduleStateKey;
import '../domain/schedule_index.dart';
import '../domain/season_preset.dart' show SeasonPresetPhase;
import '../domain/today.dart';

export '../core/contact_marker_storage.dart' show contactPendingMarkerKey;

/// Connectivity environment provider (overridable in tests).
final connectivityEnvProvider = Provider<ConnectivityEnv>((ref) => const PlatformConnectivityEnv());

/// Live connectivity hint stream (true when a network interface or browser
/// connection is active, false only when offline).
final connectivityProvider = StreamProvider<bool>((ref) {
  final env = ref.watch(connectivityEnvProvider);
  late final StreamController<bool> controller;
  StreamSubscription<bool>? sub;
  var latest = env.isOnline;
  var sawEvent = false;
  var checkDone = false;
  var streamDone = false;
  var disposed = false;

  void maybeClose() {
    if (checkDone && streamDone && !disposed && !controller.isClosed) {
      controller.close();
    }
  }

  void emit(bool next) {
    if (disposed || controller.isClosed || next == latest) return;
    latest = next;
    controller.add(next);
  }

  controller = StreamController<bool>(
    onListen: () {
      controller.add(latest);
      sub = env.onOnlineChanged.listen(
        (next) {
          sawEvent = true;
          emit(next);
        },
        onError: (Object e, StackTrace st) {
          if (!disposed && !controller.isClosed) controller.addError(e, st);
        },
        onDone: () {
          streamDone = true;
          maybeClose();
        },
      );
      unawaited(
        env.checkOnline().then(
          (checked) {
            checkDone = true;
            if (!sawEvent) emit(checked);
            maybeClose();
          },
          onError: (Object _) {
            checkDone = true;
            maybeClose();
          },
        ),
      );
    },
    onCancel: () async {
      disposed = true;
      await sub?.cancel();
      if (!controller.isClosed) await controller.close();
    },
  );
  ref.onDispose(() {
    disposed = true;
    unawaited(sub?.cancel());
    if (!controller.isClosed) unawaited(controller.close());
  });
  return controller.stream;
});

/// Overridden in main() after bootstrapping.
final firebaseStatusProvider = Provider<FirebaseStatus>((ref) => FirebaseStatus.unavailable);
final repositoryProvider = Provider<ContentRepository>((ref) => throw UnimplementedError('override in main'));

/// Reads (public) and uploads (admin) optional item images; null when
/// Firebase is unavailable (inline images then show their placeholder).
final mediaRepositoryProvider = Provider<MediaRepository?>((ref) => null);

/// Riverpod [Notifier] that hydrates synchronously with [AsyncData] when a
/// prewarmed bootstrap value is already in memory (eliminating the Frame 1
/// `AsyncLoading` spinner on warm web reloads), while immediately subscribing
/// to the live Firestore stream for revalidation, updates, and error handling.
class HydratedStreamNotifier<T> extends Notifier<AsyncValue<T>> {
  final T? Function(ContentRepository repo)? _initial;
  final Stream<T> Function(ContentRepository repo)? _repoStream;
  final Stream<T> Function(Ref ref)? _customStream;
  final AsyncValue<T>? _fixed;

  HydratedStreamNotifier(this._initial, this._repoStream)
      : _customStream = null,
        _fixed = null;

  HydratedStreamNotifier.fromStream(this._customStream)
      : _initial = null,
        _repoStream = null,
        _fixed = null;

  HydratedStreamNotifier.fixed(this._fixed)
      : _initial = null,
        _repoStream = null,
        _customStream = null;

  @override
  AsyncValue<T> build() {
    final fixed = _fixed;
    if (fixed != null) return fixed;

    final Stream<T> source;
    final T? initial;
    try {
      final custom = _customStream;
      if (custom != null) {
        source = custom(ref);
        initial = null;
      } else {
        final repo = ref.watch(repositoryProvider);
        initial = _initial!(repo);
        source = _repoStream!(repo);
      }
    } catch (error, stackTrace) {
      return AsyncError<T>(error, stackTrace);
    }
    return _attachStream(source, initial != null ? AsyncData<T>(initial) : AsyncLoading<T>());
  }

  AsyncValue<T> _attachStream(Stream<T> source, AsyncValue<T> initialState) {
    var building = true;
    var active = true;
    var seed = initialState;
    void apply(AsyncValue<T> next) {
      if (!active) return;
      if (building) {
        seed = next;
      } else {
        state = next;
      }
    }

    final sub = source.listen(
      (data) => apply(AsyncData<T>(data)),
      onError: (Object error, StackTrace stackTrace) => apply(AsyncError<T>(error, stackTrace)),
    );
    building = false;
    ref.onCancel(() => _pauseIfActive(sub, active));
    ref.onResume(() => _resumeIfActive(sub, active));
    ref.onDispose(() {
      active = false;
      unawaited(sub.cancel());
    });
    return seed;
  }

  void _pauseIfActive(StreamSubscription<T> sub, bool active) {
    if (active && !sub.isPaused) sub.pause();
  }

  void _resumeIfActive(StreamSubscription<T> sub, bool active) {
    if (active && sub.isPaused) sub.resume();
  }
}

/// Test override helpers matching [StreamProvider] ergonomics for hydrated
/// bootstrap stream providers ([settingsProvider], [featuresStreamProvider]).
extension HydratedStreamProviderOverrides<T> on NotifierProvider<HydratedStreamNotifier<T>, AsyncValue<T>> {
  Override overrideWithValue(AsyncValue<T> value) => overrideWith(() => HydratedStreamNotifier<T>.fixed(value));

  Override overrideWithStream(Stream<T> Function(Ref ref) create) =>
      overrideWith(() => HydratedStreamNotifier<T>.fromStream(create));
}

/// Completes with the current or next value/error of a hydrated [AsyncValue]
/// provider (replacing `StreamProvider.future`).
Future<T> waitForAsyncProvider<T>(Ref ref, ProviderListenable<AsyncValue<T>> provider) {
  final current = ref.read(provider);
  if (current.hasValue) return Future<T>.value(current.value as T);
  if (current.hasError) return Future<T>.error(current.error!, current.stackTrace);
  final completer = Completer<T>();
  late final ProviderSubscription<AsyncValue<T>> sub;
  sub = ref.listen(provider, (_, next) {
    if (completer.isCompleted) return;
    if (next.hasValue) {
      sub.close();
      completer.complete(next.value as T);
    } else if (next.hasError) {
      sub.close();
      completer.completeError(next.error!, next.stackTrace);
    }
  });
  ref.onDispose(() {
    sub.close();
    if (!completer.isCompleted) {
      completer.completeError(StateError('Provider disposed before emitting a value'));
    }
  });
  return completer.future;
}

final settingsProvider = NotifierProvider<HydratedStreamNotifier<ChurchSettings>, AsyncValue<ChurchSettings>>(
  () => HydratedStreamNotifier<ChurchSettings>((repo) => repo.initialSettings, (repo) => repo.settings()),
);

/// Raw `settings/features` stream (one doc, streamed and cached by Firestore).
final featuresStreamProvider = NotifierProvider<HydratedStreamNotifier<FeatureSettings>, AsyncValue<FeatureSettings>>(
  () => HydratedStreamNotifier<FeatureSettings>((repo) => repo.initialFeatures, (repo) => repo.features()),
);

/// Current feature toggles. Until the doc arrives, everything is on (the
/// bundled defaults), so the first paint never blanks the page.
///
/// The applied season preset is evaluated at the current instant
/// ([FeatureSettings.effectiveAt], ADR-042 / ADR-133): a staged preset
/// overlays only inside its window, a legacy one restores at its end. The
/// clock is watched through the preset's 3-state phase
/// (beforeStart / running / expired), so this rebuilds only at the season's
/// start/end boundaries — including when the preset has no end, where the
/// beforeStart → running transition at `startsAt` still matters.
final featuresProvider = Provider<FeatureSettings>((ref) {
  final f = ref.watch(featuresStreamProvider).value ?? FeatureSettings.defaults;
  final p = f.seasonPreset;
  if (p == null) return f;
  ref.watch(nowProvider.select((n) => p.phaseAt(n.value ?? DateTime.now())));
  return f.effectiveAt(ref.read(nowProvider).value ?? DateTime.now());
});

/// False until `settings/features` (or its seed fallback) has arrived, so
/// gated pages wait one cached read instead of flashing switched-off content.
final featuresReadyProvider = Provider<bool>((ref) {
  final f = ref.watch(featuresStreamProvider);
  return f.hasValue || f.hasError;
});

/// True once the first page content has arrived: settings/church and the
/// section switches and layout (settings/features) — live values or their
/// fallbacks. Until then the HTML loading screen stays up (ADR-038), so
/// visitors never see the defaults flash before the real data. Does not gate on
/// [dailyVersesProvider] so parsing bundled verses never holds the splash (PR 6G).
final contentReadyProvider = Provider<bool>((ref) => firstContentArrived(
      settings: ref.watch(settingsProvider),
      featuresReady: ref.watch(featuresReadyProvider),
    ));

/// [contentReadyProvider]'s rule: settings and features have a value (or
/// failed, which shows their fallback / error state and must not hold the page).
@visibleForTesting
bool firstContentArrived({
  required AsyncValue<ChurchSettings> settings,
  required bool featuresReady,
}) =>
    (settings.hasValue || settings.hasError) && featuresReady;

/// The admin's error-report switch (ADR-034): null until `settings/features`
/// (or its seed fallback) has arrived; a failed stream means the default (on).
///
/// On Firestore, the bundled seed's copy (served while the seeding check cannot
/// answer, or when the doc is missing) does not count: the switch stays
/// unknown, so early events wait for the stored value (or the gate's
/// patience) instead of being let through by the seed's default (CodeRabbit).
final errorReportingSwitchProvider = Provider<bool?>((ref) {
  final repo = ref.watch(repositoryProvider);
  return errorReportingSwitch(ref.watch(featuresStreamProvider),
      seedCopy: repo is FirestoreRepository ? repo.seed?.features : null);
});

/// [errorReportingSwitchProvider]'s rule: the stored value, null while loading
/// or while [f] is only the bundled [seedCopy], true (default) on error.
@visibleForTesting
bool? errorReportingSwitch(AsyncValue<FeatureSettings> f, {FeatureSettings? seedCopy}) {
  if (f.hasValue) {
    final v = f.value!;
    if (seedCopy != null && identical(v, seedCopy)) return null;
    return v.errorReporting;
  }
  if (f.hasError) return true;
  return null;
}

/// True once `settings/features` holds the stored doc, not the bundled seed
/// copy (ADR-046). On a cold, slow load the seeding check can time out and the
/// seed's defaults (every today switch on) are served first; blocks driven by
/// the today switches wait for this so they never flash and then vanish when
/// the stored doc (e.g. `topEvent: false`) arrives. Reads the existing
/// features stream: no new listener. Off Firestore (seed mode, tests) the
/// seed IS the content, so it counts; a failed stream shows the defaults.
///
/// The bundled copy is accepted after [featuresSeedPatience] (Seer review on
/// PR #39): the repository turns a failed stream or a database it cannot
/// reach into that copy, so offline (no cache) or on a failed stream the
/// card still comes back with its defaults instead of never showing. The
/// cold-load flicker had the stored doc ~12 s after the seed copy.
final featuresLiveProvider = Provider<bool>((ref) {
  final repo = ref.watch(repositoryProvider);
  if (repo is! FirestoreRepository) return true;
  final f = ref.watch(featuresStreamProvider);
  if (featuresLive(f, seedCopy: repo.seed?.features)) return true;
  // Only the seed copy so far: start (or read) the patience timer.
  return f.hasValue && ref.watch(_seedPatienceProvider);
});

/// How long the top event waits for the stored `settings/features` once the
/// bundled copy is all there is (ADR-046).
const featuresSeedPatience = Duration(seconds: 30);

/// False until [featuresSeedPatience] after it is first read.
final _seedPatienceProvider = NotifierProvider<_DelayNotifier, bool>(() => _DelayNotifier(featuresSeedPatience));

class _DelayNotifier extends Notifier<bool> {
  final Duration _delay;
  _DelayNotifier(this._delay);

  @override
  bool build() {
    final t = Timer(_delay, () => state = true);
    ref.onDispose(t.cancel);
    return false;
  }
}

/// [featuresLiveProvider]'s rule on Firestore (the same `identical` test as
/// [errorReportingSwitch]): false while loading or while [f] is the bundled
/// [seedCopy]; true for a stored doc or a failed stream.
@visibleForTesting
bool featuresLive(AsyncValue<FeatureSettings> f, {FeatureSettings? seedCopy}) {
  if (f.hasValue) return seedCopy == null || !identical(f.value, seedCopy);
  return f.hasError;
}

/// Public lists: items an admin hid are dropped, the rest sorted by `order`.
Stream<List<T>> _public<T extends Hideable>(Stream<List<T>> s) => s.map(publicItems);

/// Maximum time `NextMassCard` and `MassSchedulePage` wait for [seasonsProvider]
/// before falling back to regular weekly masses (ADR-172).
const seasonsGateTimeout = Duration(milliseconds: 1500);

/// True while [seasonsProvider] has neither a value nor an error and the
/// bounded [seasonsGateTimeout] fallback has not yet elapsed (ADR-172).
final seasonsGateWaitingProvider = Provider<bool>((ref) {
  final seasons = ref.watch(seasonsProvider);
  if (seasons.hasValue || seasons.hasError) return false;
  return !ref.watch(_seasonsGateTimedOutProvider);
});

final _seasonsGateTimedOutProvider =
    NotifierProvider.autoDispose<_DelayNotifier, bool>(() => _DelayNotifier(seasonsGateTimeout));

final alertsProvider = StreamProvider<List<Alert>>(
  (ref) => _public(ref.watch(repositoryProvider).alerts())
      .map((items) => items.where((a) => !isTestOrDraftAlert(a)).toList()),
);
final seasonsProvider = StreamProvider<List<Season>>((ref) => ref.watch(repositoryProvider).seasons());
final liturgiesProvider = StreamProvider<List<Liturgy>>((ref) => _public(ref.watch(repositoryProvider).liturgies()));
final meetingsProvider = StreamProvider<List<Meeting>>(
  (ref) => _public(ref.watch(repositoryProvider).watchCollection('meetings', Meeting.fromMap)),
);
final activitiesProvider = StreamProvider<List<Activity>>(
  (ref) => _public(ref.watch(repositoryProvider).watchCollection('activities', Activity.fromMap)),
);
final facilitiesProvider = StreamProvider<List<Facility>>(
  (ref) => _public(ref.watch(repositoryProvider).watchCollection('facilities', Facility.fromMap)),
);
final priestsProvider = StreamProvider<List<Priest>>(
  (ref) => _public(ref
          .watch(repositoryProvider)
          .watchCollection('priests', Priest.fromMap, sort: (a, b) => a.order.compareTo(b.order)))
      .map((items) => items.where((p) => !isTestOrDraftPriest(p)).toList()),
);
final milestonesProvider = StreamProvider<List<Milestone>>(
  (ref) => ref.watch(repositoryProvider).milestones().map(
        (items) => items.where((m) => m.visible).toList()..sort(compareMilestonesByYear),
      ),
);
final saintsProvider = StreamProvider<List<Saint>>(
  (ref) => _public(ref.watch(repositoryProvider).saints())
      .map((items) => items.where((s) => !isTestOrDraftSaint(s)).toList()),
);

AsyncValue<T> _mapPublic<T>(AsyncValue<T> v, T Function(T) f) =>
    v.hasValue ? AsyncData<T>(f(v.requireValue)) : v;

/// Visible admin-defined categories (including unusable/duplicate slugs so
/// `/section/<slug>` can distinguish unavailable slugs from unknown/hidden 404
/// slugs).
final rawCategoriesProvider =
    StreamProvider<List<CustomCategory>>((ref) => ref.watch(repositoryProvider).categories());

/// Admin-defined categories (ADR-027): public ones (visible, usable slug,
/// unique), sorted by `order`.
final categoriesProvider = Provider<AsyncValue<List<CustomCategory>>>(
    (ref) => _mapPublic(ref.watch(rawCategoriesProvider), publicCategories));

/// Every category item (filtered per category by [entriesOf]).
final entriesProvider = StreamProvider<List<CategoryEntry>>((ref) => ref.watch(repositoryProvider).entries());

/// Visible admin-built pages (including unscheduled/unusable/duplicate slugs so
/// `/page/<slug>` can distinguish unavailable slugs from unknown/hidden 404
/// slugs).
final rawPagesProvider = StreamProvider<List<CustomPage>>((ref) => ref.watch(repositoryProvider).pages());

/// Boundary-aware clock for custom pages only (ADR-202): watches
/// [rawPagesProvider] without opening an [entriesProvider] subscription on
/// built-in or `/page/<slug>` routes.
/// Shared selector for a single public section flag.
ProviderListenable<bool> sectionEnabled(String section) =>
    featuresProvider.select((f) => f.enabled(section));

final customPagesScheduleNowProvider = Provider<DateTime>((ref) {
  final enabled = ref.watch(sectionEnabled(Sections.customPages));
  final pages = enabled ? (ref.watch(rawPagesProvider).value ?? const <CustomPage>[]) : const <CustomPage>[];
  ref.watch(nowProvider.select((n) => (
        hasValue: n.hasValue,
        key: customScheduleStateKey(pages: pages, now: n.value ?? DateTime.now()),
      )));
  return ref.read(nowProvider).value ?? DateTime.now();
});

/// Boundary-aware clock for custom category entries only (ADR-202): watches
/// [entriesProvider] without opening a [rawPagesProvider] subscription.
final customEntriesScheduleNowProvider = Provider<DateTime>((ref) {
  final enabled = ref.watch(sectionEnabled(Sections.customSections));
  final entries = enabled ? (ref.watch(entriesProvider).value ?? const <CategoryEntry>[]) : const <CategoryEntry>[];
  ref.watch(nowProvider.select((n) => (
        hasValue: n.hasValue,
        key: customScheduleStateKey(entries: entries, now: n.value ?? DateTime.now()),
      )));
  return ref.read(nowProvider).value ?? DateTime.now();
});

/// Combined boundary-aware clock for views that watch both custom pages and
/// category entries (#164, ADR-202).
final customScheduleNowProvider = Provider<DateTime>((ref) {
  final pagesOn = ref.watch(sectionEnabled(Sections.customPages));
  final sectionsOn = ref.watch(sectionEnabled(Sections.customSections));
  if (pagesOn) ref.watch(customPagesScheduleNowProvider);
  if (sectionsOn) ref.watch(customEntriesScheduleNowProvider);
  return ref.read(nowProvider).value ?? DateTime.now();
});

/// Public custom pages (visible, usable slug, unique, within schedule), sorted by `order`.
final customPagesProvider = Provider<AsyncValue<List<CustomPage>>>((ref) {
  final raw = ref.watch(rawPagesProvider);
  if (!raw.hasValue) return _mapPublic(raw, publicPages);
  final pages = raw.requireValue;
  final hasScheduled = pages.any((p) => p.startsAt != null || p.endsAt != null);
  final now = hasScheduled ? ref.watch(customPagesScheduleNowProvider) : null;
  return AsyncData<List<CustomPage>>(publicPages(pages, now: now));
});

/// Public custom categories that currently have at least one visible scheduled
/// entry or (when [Sections.customPages] is enabled) at least one visible
/// scheduled section page, backed by [publicNonEmptyCategories].
///
/// Preserves optimistic non-flickering loading semantics: stays loading (so
/// `.value` is `null`) until all required input streams have emitted, and uses
/// boundary-aware schedule clocks only when loaded entries or section pages
/// actually declare `startsAt` or `endsAt` bounds.
final publicNonEmptyCategoriesProvider = Provider<AsyncValue<List<CustomCategory>>>((ref) {
  final cats = ref.watch(categoriesProvider);
  final entries = ref.watch(entriesProvider);
  final pagesOn = ref.watch(sectionEnabled(Sections.customPages));
  final pages = pagesOn ? ref.watch(customPagesProvider) : const AsyncData<List<CustomPage>>([]);

  if (!cats.hasValue) return cats;
  if (!entries.hasValue) {
    return entries.hasError
        ? AsyncError<List<CustomCategory>>(entries.error!, entries.stackTrace!)
        : const AsyncLoading<List<CustomCategory>>();
  }
  if (pagesOn && !pages.hasValue) {
    return pages.hasError
        ? AsyncError<List<CustomCategory>>(pages.error!, pages.stackTrace!)
        : const AsyncLoading<List<CustomCategory>>();
  }

  final catList = cats.requireValue;
  final entryList = entries.requireValue;
  final pageList = pagesOn ? pages.requireValue : const <CustomPage>[];

  final hasScheduledEntries = entryList.any((e) => e.startsAt != null || e.endsAt != null);
  final hasScheduledSectionPages = pagesOn &&
      pageList.any(
        (p) =>
            p.effectivePlacement == PagePlacements.section &&
            p.categoryId.isNotEmpty &&
            (p.startsAt != null || p.endsAt != null),
      );
  if (hasScheduledEntries) {
    ref.watch(customEntriesScheduleNowProvider);
  }
  if (hasScheduledSectionPages) {
    ref.watch(customPagesScheduleNowProvider);
  }
  final now = (hasScheduledEntries || hasScheduledSectionPages)
      ? (ref.read(nowProvider).value ?? DateTime.now())
      : null;
  return AsyncData<List<CustomCategory>>(
    publicNonEmptyCategories(catList, entryList, pageList, now: now),
  );
});

/// Post-`app-content-ready` gate for loading bundled verses on web so the
/// 162.6 KB JSON never competes with first paint or `app-content-ready`
/// (overridable in tests; immediate off-web).
final dailyVersesIdleGateProvider = Provider<Future<void> Function()>(
  (ref) => () => kIsWeb ? ContentReady.whenIdlePriority(IdlePriority.interactive) : Future<void>.value(),
);

/// Post-`app-content-ready` gate for attaching custom navigation Firestore
/// streams (`categories`, `entries`, `pages`) on web so they do not compete
/// with frame-1 above-the-fold data (overridable in tests; returns `null` for
/// immediate synchronous readiness off-web or once already idle).
final customNavIdleGateProvider = Provider<Future<void>? Function()>(
  (ref) => () => ContentReady.isWeb && !ContentReady.idle
      ? ContentReady.whenIdlePriority(IdlePriority.interactive)
      : null,
);

/// True once [customNavIdleGateProvider] has resolved. Immediately true
/// off-web (including widget tests unless overridden) so navigation tests
/// remain deterministic.
final customNavReadyProvider = NotifierProvider<CustomNavReadyNotifier, bool>(CustomNavReadyNotifier.new);

class CustomNavReadyNotifier extends Notifier<bool> {
  @override
  bool build() {
    final pending = ref.watch(customNavIdleGateProvider)();
    if (pending == null) return true;
    var disposed = false;
    ref.onDispose(() => disposed = true);
    unawaited(pending.then((_) {
      if (!disposed) state = true;
    }));
    return false;
  }
}
/// Raw bytes of the bundled verse-of-the-day asset (`assets/verses/daily_verses.json`),
/// loaded at most once after [dailyVersesIdleGateProvider] resolves.
final dailyVersesRawBytesProvider = FutureProvider<Uint8List>((ref) async {
  await ref.read(dailyVersesIdleGateProvider)();
  final data = await rootBundle.load(dailyVersesAsset);
  return data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes);
});

/// Whether [dailyVerseForDayProvider] slices and decodes only the requested
/// day's JSON entry from [dailyVersesRawBytesProvider] instead of decoding all
/// 366 verses. Defaults to `kIsWeb` so Flutter Web avoids full-file UI-thread
/// decoding while native `NotifyPlanner` and existing VM tests keep the full list.
final useSingleDayVerseParserProvider = Provider<bool>((ref) => kIsWeb);

/// The bundled verse-of-the-day list (assets/verses/daily_verses.json).
/// Read as bytes and decoded here (no `compute` isolate) so it also works in
/// widget tests, where it is usually overridden.
final dailyVersesProvider = FutureProvider<List<Verse>>((ref) async {
  final bytes = await ref.watch(dailyVersesRawBytesProvider.future);
  return parseDailyVerses(utf8.decode(bytes));
});

/// Resolves a single bundled verse for 1-based [day] (1–366).
final dailyVerseForDayProvider = FutureProvider.family<Verse?, int>((ref, day) async {
  if (ref.watch(useSingleDayVerseParserProvider)) {
    final bytes = await ref.watch(dailyVersesRawBytesProvider.future);
    return parseDailyVerseAtIndexFromBytes(bytes, day);
  }
  final verses = await ref.watch(dailyVersesProvider.future);
  return verses.isEmpty ? null : verses[(day - 1) % verses.length];
});

/// Ticks every 30 s so time-based UI (next mass, "available today") stays fresh.
final nowProvider = StreamProvider<DateTime>((ref) async* {
  yield DateTime.now();
  yield* Stream.periodic(const Duration(seconds: 30), (_) => DateTime.now());
});

/// Current Cairo calendar date (midnight Cairo wall-clock instant).
///
/// Uses [nowProvider.select] so date-only widgets rebuild only at Cairo
/// midnight instead of on every 30-second clock tick.
final cairoDateProvider = Provider<DateTime>((ref) {
  return ref.watch(nowProvider.select((n) {
    final c = CairoTime.fromInstant(n.value ?? DateTime.now());
    return CairoTime.at(c.year, c.month, c.day);
  }));
});

/// Boundary-aware clock for season-dependent views (`MassSchedulePage`,
/// `siteSearchIndexProvider`): only notifies at Cairo midnight or when `now`
/// crosses an active season's `startsAt`, `endsAt`, or `announceFrom`.
final seasonsScheduleNowProvider = Provider<DateTime>((ref) {
  final seasons = ref.watch(seasonsProvider).value ?? const <Season>[];
  ref.watch(nowProvider.select((n) => (
        hasValue: n.hasValue,
        key: seasonsScheduleStateKey(seasons, n.value ?? DateTime.now()),
      )));
  return ref.read(nowProvider).value ?? DateTime.now();
});

/// Boundary-aware clock for scheduled alerts, matching [customScheduleNowProvider].
final alertsScheduleNowProvider = Provider<DateTime>((ref) {
  final alerts = ref.watch(alertsProvider).value ?? const <Alert>[];
  ref.watch(nowProvider.select((n) => (
        hasValue: n.hasValue,
        key: alertsScheduleStateKey(alerts, n.value ?? DateTime.now()),
      )));
  return ref.read(nowProvider).value ?? DateTime.now();
});

/// Currently visible public alerts, sorted by priority and recency.
///
/// Rebuilds only when [alertsProvider] updates or `now` crosses a scheduled
/// alert's `startsAt` / `endsAt` boundary.
final visibleAlertsProvider = Provider<List<Alert>>((ref) {
  final alerts = ref.watch(alertsProvider).value;
  if (alerts == null || alerts.isEmpty) return const <Alert>[];
  final hasScheduled = alerts.any((a) => a.active && (a.startsAt != null || a.endsAt != null));
  final now = hasScheduled ? ref.watch(alertsScheduleNowProvider) : DateTime.now();
  return visibleAlerts(alerts, now);
});

/// Memoized [ScheduleIndex] built once per loaded `(liturgies, seasons)`
/// snapshot and shared across [nextMassProvider], [topEventProvider],
/// `NextMassCard`, and `MassSchedulePage` so 30 s clock ticks reuse the index
/// instead of rescanning (ADR-202).
final scheduleIndexProvider = Provider<ScheduleIndex>((ref) {
  final liturgies = ref.watch(liturgiesProvider).value ?? const <Liturgy>[];
  final seasons = ref.watch(seasonsProvider).value ?? const <Season>[];
  return ScheduleIndex(liturgies: liturgies, seasons: seasons);
});

/// Shared next-mass computation over the loaded liturgies and seasons.
///
/// Consumers that only need a derived boolean (such as `MassSchedulePage`'s
/// fallback share chip) can use `nextMassProvider.select((r) => r.next == null)`
/// to avoid duplicating [computeNextMass] or rebuilding on idle ticks.
final nextMassProvider = Provider<NextMassResult>((ref) {
  final liturgies = ref.watch(liturgiesProvider).value ?? const <Liturgy>[];
  final seasons = ref.watch(seasonsProvider).value ?? const <Season>[];
  if (liturgies.isEmpty && seasons.isEmpty) return const NextMassResult();
  final index = ref.watch(scheduleIndexProvider);
  final now = ref.watch(nowProvider).value ?? DateTime.now();
  return computeNextMass(liturgies: liturgies, seasons: seasons, now: now, index: index);
});

/// Platform configuration inputs for evaluating whether `/ask` is available.
@visibleForTesting
@immutable
class AssistantPlatformConfig {
  final bool isWeb;
  final bool appCheckActive;
  final String workerUrl;

  const AssistantPlatformConfig({
    required this.isWeb,
    required this.appCheckActive,
    required this.workerUrl,
  });
}

/// Pure platform-availability rule for `/ask`: web requires App Check, while
/// native (Android) builds also require `ASSISTANT_WORKER_URL` so unconfigured
/// APKs hide `/ask` instead of throwing `StateError`.
@visibleForTesting
bool isAssistantAvailableForPlatform(AssistantPlatformConfig config) =>
    config.appCheckActive && (config.isWeb || config.workerUrl.trim().isNotEmpty);

/// Whether the assistant entry points should be shown.
final assistantVisibleProvider = Provider<bool>((ref) {
  final fb = ref.watch(firebaseStatusProvider);
  final s = ref.watch(settingsProvider).value;
  if (!ref.watch(sectionEnabled(Sections.assistant))) return false;
  // Firebase AI Logic is App Check-enforced on web; Android routes through the
  // Cloudflare Worker and requires ASSISTANT_WORKER_URL.
  final configured = isAssistantAvailableForPlatform(
    AssistantPlatformConfig(
      isWeb: kIsWeb,
      appCheckActive: fb.appCheckActive,
      workerUrl: AppConfig.assistantWorkerUrl,
    ),
  );
  return fb.available && configured && (s?.assistantEnabled ?? false);
});

/// Selected language. Two kinds of change, kept apart so the router can sync
/// `?lang=` in the right direction (see `resolveLangSync` in router.dart):
/// - [toggle]/[set] are the visitor's choice: the URL is rewritten to match.
/// - [syncFromUrl] follows the URL (deep link, browser Back/Forward): the URL
///   is left as it is.
class LocaleNotifier extends Notifier<Locale> {
  bool _userChange = false;

  @override
  Locale build() => initialLocale(Uri.base, ref.read(languageStoreProvider).read());

  /// Startup language (plan PR 3, 3.3): an explicit `?lang=` in the URL
  /// (shareable links) → the visitor's saved choice → Arabic.
  static Locale initialLocale(Uri uri, String? saved) {
    final code = switch (uri.queryParameters['lang']) {
      'en' => 'en',
      'ar' => 'ar',
      _ => saved == 'en' ? 'en' : 'ar',
    };
    return Locale(code);
  }

  void toggle() => set(state.languageCode == 'ar' ? const Locale('en') : const Locale('ar'));

  /// The visitor's choice: rewrites `?lang=` and is remembered for next visit.
  void set(Locale l) {
    if (l == state) return;
    _userChange = true;
    state = l;
    ref.read(languageStoreProvider).write(l.languageCode);
  }

  /// The URL asked for [l]; the URL already says so, nothing to rewrite.
  void syncFromUrl(Locale l) {
    if (l != state) state = l;
  }

  /// True once after [toggle]/[set]: the next redirect writes `?lang=`.
  bool consumeUserChange() {
    final v = _userChange;
    _userChange = false;
    return v;
  }
}

/// Where the language choice is remembered (overridden in tests).
final languageStoreProvider = Provider<LanguageStore>((ref) => const PlatformLanguageStore());

final localeProvider = NotifierProvider<LocaleNotifier, Locale>(LocaleNotifier.new);

/// The theme in force (ADR-025).
@immutable
class ActiveTheme {
  final String key;
  final ThemeSource source;
  final ThemePalette palette;
  const ActiveTheme(this.key, this.source, this.palette);

  /// Whether this theme permits hero video and ambient motion (false for Holy Week).
  bool get allowsHeroMotion => !ThemePresets.requiresStaticHero(key);

  @override
  bool operator ==(Object other) =>
      other is ActiveTheme && other.key == key && other.source == source && other.palette == palette;

  @override
  int get hashCode => Object.hash(key, source, palette);
}

/// Resolves `settings/features` (selected theme, admin ranges, the active
/// church season, Coptic Easter on the Vespers liturgical day, colour edits)
/// into the theme in force (ADR-025, ADR-043). Equal values do not notify,
/// so the app rebuilds its theme only when the theme actually changes.
///
/// The active season comes from the `seasons` list (the same stream the
/// home page's next-service card and /mass-schedule already hold) and, until
/// that list has loaded, from the applied season preset in
/// `settings/features.seasonPreset` (no extra read), so a Holy Week visit
/// paints dark from the first frame. Followed only while
/// `occasions.followSeason` is on.
final activeThemeProvider = Provider<ActiveTheme>((ref) {
  final f = ref.watch(featuresProvider);
  final day = ref.watch(liturgicalDayProvider.select((d) => d.date));
  final keys = f.occasions.followSeason ? ref.watch(activeSeasonKeysProvider).split(',') : const <String>[];
  final r = f.themeOn(day, activeSeasonKeys: keys);
  return ActiveTheme(r.theme, r.source, f.occasions.paletteFor(r.theme));
});

/// Effective hero motion flag: respects `settings/features.heroMotion` while
/// enforcing a calm static hero whenever the active theme requires one
/// (e.g. Holy Week via any activation path) without mutating persisted settings.
final effectiveHeroMotionProvider = Provider<bool>((ref) {
  final heroMotion = ref.watch(featuresProvider.select((f) => f.heroMotion));
  final allows = ref.watch(activeThemeProvider.select((t) => t.allowsHeroMotion));
  return heroMotion && allows;
});

/// Keys of the church seasons active now (ADR-043), sorted and joined by
/// ',' (a String compares by value, so the clock tick does not notify):
/// from the loaded seasons list, else from the season preset in force.
final activeSeasonKeysProvider = Provider<String>((ref) {
  final seasons = ref.watch(seasonsProvider);
  if (seasons.hasValue) {
    final now = ref.watch(seasonsScheduleNowProvider);
    return ({for (final s in activeSeasonsAt(seasons.value!, now)) s.key}.toList()..sort()).join(',');
  }
  final p = ref.watch(featuresStreamProvider.select((fs) => fs.value?.seasonPreset));
  if (p == null || p.seasonKey.isEmpty) return '';
  final running = ref.watch(
    nowProvider.select((n) => p.phaseAt(n.value ?? DateTime.now()) == SeasonPresetPhase.running),
  );
  return running ? p.seasonKey : '';
});

// ------------------------- today layer (ADR-039 / ADR-040) -------------------------
// Everything below reads settings/features (already streamed for every
// visit) and the bundled / hosted data: no extra Firestore listener or read.

/// "Today" settings (top-level keys of settings/features).
final todaySettingsProvider = Provider<TodaySettings>((ref) => ref.watch(featuresProvider.select((f) => f.today)));

/// The liturgical day now (rolls at 18:00 by default; boundary-aware selector
/// recomputes only when the liturgical day actually changes).
final liturgicalDayProvider = Provider<LiturgicalDay>((ref) {
  final today = ref.watch(todaySettingsProvider);
  final coords = ref.watch(settingsProvider.select((s) => (lat: s.value?.lat, lng: s.value?.lng)));
  return ref.watch(
    nowProvider.select((n) => today.liturgicalDay(n.value ?? DateTime.now(), lat: coords.lat, lng: coords.lng)),
  );
});

/// True on platforms that run foreground idle readings prefetch
/// (web, iOS, and Android, ADR-168).
@visibleForTesting
bool shouldRunForegroundReadingsPrefetch({
  bool isWeb = kIsWeb,
  TargetPlatform? platform,
}) {
  if (isWeb) return true;
  final target = platform ?? defaultTargetPlatform;
  return target == TargetPlatform.iOS || target == TargetPlatform.android;
}

/// Overridable platform check for [readingsIdlePrefetchProvider].
final readingsPrefetchPlatformSupportedProvider = Provider<bool>(
  (ref) => shouldRunForegroundReadingsPrefetch(),
);

/// Post-`app-content-ready` idle gate for foreground readings prefetch
/// (overridable in tests).
final readingsPrefetchIdleGateProvider = Provider<Future<void> Function()>(
  (ref) => () => ContentReady.whenIdlePriority(IdlePriority.background),
);

void _refreshSynaxariumIfEmpty(Ref ref, DateTime today) {
  if (!ref.mounted || !ref.exists(synaxariumProvider)) return;
  final state = ref.read(synaxariumProvider);
  if (!state.isLoading) {
    if (state.value?.dayOf(today) == null) ref.invalidate(synaxariumProvider);
    return;
  }
  void recheckAfterSettle() {
    if (!ref.mounted || !ref.exists(synaxariumProvider)) return;
    final latest = ref.read(synaxariumProvider);
    if (!latest.isLoading && latest.value?.dayOf(today) == null) {
      ref.invalidate(synaxariumProvider);
    }
  }

  unawaited(
    ref.read(synaxariumProvider.future).then((_) => recheckAfterSettle(), onError: (_, _) => recheckAfterSettle()),
  );
}

/// Bounded once-per-Cairo-day 7-day foreground readings prefetch on web, iOS,
/// and Android after [ContentReady.whenIdle] when online (ADR-168, ADR-201).
final readingsIdlePrefetchProvider = FutureProvider<bool>((ref) async {
  if (!ref.watch(readingsPrefetchPlatformSupportedProvider)) return false;
  if (!ref.watch(repositoryProvider).isLive) return false;
  final online = ref.watch(connectivityProvider).value ?? ref.read(connectivityEnvProvider).isOnline;
  if (!online) return false;
  final today = ref.watch(cairoDateProvider);
  await ref.read(readingsPrefetchIdleGateProvider)();
  if (!ref.mounted) return false;
  final loaded = await loadHeadlessDeferredChunk(
    loadLibrary: readings_providers.loadLibrary,
    section: 'readings_prefetch',
  );
  if (!loaded || !ref.mounted) return false;
  final prefetched =
      await ref.read(readings_providers.readingsStoreProvider).prefetchForegroundWindow(todayCairo: today);
  if (!ref.mounted) return prefetched;
  try {
    final warmed = await loadSynaxariumData(
      date: today,
      allowFirestoreFallback: true,
      isOffline: () {
        final currentlyOnline = ref.read(connectivityProvider).value ?? ref.read(connectivityEnvProvider).isOnline;
        return !currentlyOnline;
      },
      now: () => today,
      isMounted: () => ref.mounted,
    );
    if (warmed.dayOf(today) != null) {
      _refreshSynaxariumIfEmpty(ref, today);
    }
  } catch (_) {
    // Best-effort: never fail Katameros prefetch if Synaxarium warming fails.
  }
  return prefetched;
});

/// The Katameros commemoration (/data/today.json), loaded after the page is
/// complete and idle; reads cached `today.json` even in seed/offline mode and
/// gates Firestore single-day fallback on `repositoryProvider.isLive`.
final synaxariumProvider = FutureProvider<SynaxariumData>((ref) async {
  final isLive = ref.watch(repositoryProvider).isLive;
  final date = ref.watch(liturgicalDayProvider.select((d) => d.date));
  var lastKnownOnline = ref.read(connectivityProvider).value ?? ref.read(connectivityEnvProvider).isOnline;
  var resolved = SynaxariumData.empty;
  var hasResolved = false;
  var reconnectedWhilePending = false;
  ref.listen<AsyncValue<bool>>(connectivityProvider, (_, next) {
    if (!next.hasValue) return;
    final wasOnline = lastKnownOnline;
    final isNowOnline = next.requireValue;
    lastKnownOnline = isNowOnline;
    if (!isNowOnline || wasOnline) return;
    if (!hasResolved) {
      reconnectedWhilePending = true;
    } else if (resolved.dayOf(date) == null) {
      ref.invalidateSelf();
    }
  });
  if (ContentReady.isWeb) {
    await ContentReady.whenIdlePriority(IdlePriority.background);
  }
  if (!ref.mounted) return SynaxariumData.empty;
  final data = await loadSynaxariumData(
    date: date,
    allowFirestoreFallback: isLive,
    isOffline: () {
      final online = ref.read(connectivityProvider).value ?? ref.read(connectivityEnvProvider).isOnline;
      return !online;
    },
    now: () => ref.read(cairoDateProvider),
    isMounted: () => ref.mounted,
  );
  resolved = data;
  hasResolved = true;
  if (reconnectedWhilePending && data.dayOf(date) == null && ref.mounted) {
    Future<void>.microtask(() {
      if (ref.mounted) ref.invalidateSelf();
    });
  }
  return data;
});

/// The home page's top event (church event > today's programme service >
/// Katameros > computed feasts; ADR-040, ADR-045).
final topEventProvider = Provider<TopEvent?>((ref) {
  // Only on the stored today switches, never the seed's defaults (ADR-046).
  if (!ref.watch(featuresLiveProvider)) return null;
  final f = ref.watch(featuresProvider);
  if (!f.today.topEvent) return null;
  final day = ref.watch(liturgicalDayProvider);
  final coords = ref.watch(settingsProvider.select((s) => (lat: s.value?.lat, lng: s.value?.lng)));
  // The programme-service step reads the liturgies / seasons listeners only
  // while Home already holds them for the next-service card (+0 listeners,
  // ADR-045); otherwise it is skipped.
  final services = f.today.topEventServices && f.visibleHomeBlocks.contains(HomeBlocks.nextMass);
  final liturgies = services ? (ref.watch(liturgiesProvider).value ?? const <Liturgy>[]) : const <Liturgy>[];
  final seasons = services ? (ref.watch(seasonsProvider).value ?? const <Season>[]) : const <Season>[];
  final index = services ? ref.watch(scheduleIndexProvider) : null;
  final seasonNow = services ? ref.watch(seasonsScheduleNowProvider) : null;
  final transitions = topEventTransitionInstants(
    day: day,
    events: f.dayEvents,
    referenceNow: seasonNow,
    liturgies: liturgies,
    seasons: seasons,
    index: index,
  );
  if (transitions.isNotEmpty) {
    ref.watch(nowProvider.select((n) {
      final t = n.value ?? DateTime.now();
      var passed = 0;
      for (final b in transitions) {
        if (!t.isBefore(b)) passed++;
      }
      return passed;
    }));
  }
  final now = ref.read(nowProvider).value ?? DateTime.now();
  return resolveTopEvent(
    now: now,
    settings: f.today,
    events: f.dayEvents,
    liturgies: liturgies,
    seasons: seasons,
    index: index,
    synaxarium: ref.watch(synaxariumProvider).value ?? SynaxariumData.empty,
    lat: coords.lat,
    lng: coords.lng,
  );
});

// ------------------- App Install & Push Notifications (ADR-057) -------------------

/// App install banner settings (ADR-057).
final installSettingsProvider = Provider<InstallSettings>((ref) {
  return ref.watch(featuresProvider.select((f) => f.install));
});

/// Push notifications settings (ADR-057).
final pushSettingsProvider = Provider<PushSettings>((ref) {
  return ref.watch(featuresProvider.select((f) => f.pushSettings));
});

/// Install environment provider (overridable in tests).
final installEnvProvider = Provider<InstallEnv>((ref) => const PlatformInstallEnv());

/// Push environment provider (overridable in tests).
final pushEnvProvider = Provider<PushEnv>((ref) => const PlatformPushEnv());

/// The browser's notification permission ('default' / 'granted' /
/// 'denied'). Invalidated after a permission request: the value is re-read,
/// and a changed string (e.g. 'default' -> 'denied') rebuilds its readers.
final pushPermissionProvider = Provider<String>((ref) => ref.watch(pushEnvProvider).permission);

/// Device reminder store provider (overridable in tests).
final reminderStoreProvider = Provider<ReminderStore>((ref) {
  return ReminderStore(env: ref.watch(installEnvProvider));
});

/// Policy for carrying over stored push preferences for notification types an
/// admin has temporarily hidden.
enum _UnofferedTypes { keep, drop }

/// Push preferences state notifier and provider.
final pushPrefsProvider = NotifierProvider<PushPrefsNotifier, PushPrefs>(PushPrefsNotifier.new);

class PushPrefsNotifier extends Notifier<PushPrefs> {
  @override
  PushPrefs build() {
    final env = ref.watch(installEnvProvider);
    final pushSettings = ref.watch(pushSettingsProvider);
    return PushPrefs.fromJson(env.readJson(pushStorageKey), offered: pushSettings.offered);
  }

  void toggleType(NotifyType type) {
    final nextTypes = Set<NotifyType>.of(state.types);
    if (!nextTypes.remove(type)) nextTypes.add(type);
    _update(state.copyWith(types: nextTypes));
  }

  void firstOptIn() {
    final offered = ref.read(pushSettingsProvider).offered;
    _update(state.copyWith(types: PushPrefs.firstOptInTypes.where(offered.contains).toSet()));
  }

  /// Unsubscribe from everything, including types not offered right now.
  void clearAll() => _update(state.copyWith(types: const {}), unoffered: _UnofferedTypes.drop);

  void setLang(String lang) => _update(state.copyWith(lang: lang));

  void setQuietHoursEnabled(bool enabled) => _update(state.copyWith(quietHoursEnabled: enabled));

  void setQuietHours(QuietHours quiet) => _update(state.copyWith(quiet: quiet));

  void setRemindersRespectQuietHours(bool respect) =>
      _update(state.copyWith(remindersRespectQuietHours: respect));

  /// Publishes [next] and stores it. The state only holds offered types, so
  /// with [_UnofferedTypes.keep] the stored choices for types an admin has
  /// hidden for now are carried over, and come back when the type is offered
  /// again.
  void _update(PushPrefs next, {_UnofferedTypes unoffered = _UnofferedTypes.keep}) {
    final stamped = next.copyWith(updatedAt: DateTime.now().toUtc());
    state = stamped;
    try {
      final env = ref.read(installEnvProvider);
      var stored = stamped;
      if (unoffered == _UnofferedTypes.keep) {
        final offered = ref.read(pushSettingsProvider).offered;
        final hidden = PushPrefs.fromJson(env.readJson(pushStorageKey)).types.where((t) => !offered.contains(t));
        if (hidden.isNotEmpty) stored = stamped.copyWith(types: {...stamped.types, ...hidden});
      }
      env.writeJson(pushStorageKey, stored.toJson());
    } catch (_) {}
  }
}

/// User's device reminders notifier and provider.
final userRemindersProvider = NotifierProvider<UserRemindersNotifier, List<Reminder>>(UserRemindersNotifier.new);

class UserRemindersNotifier extends Notifier<List<Reminder>> {
  @override
  List<Reminder> build() {
    final store = ref.watch(reminderStoreProvider);
    return store.load();
  }

  ReminderPutResult put(Reminder reminder, {Reminder? replacing}) {
    final store = ref.read(reminderStoreProvider);
    final result = store.put(reminder, replacing: replacing);
    if (result == ReminderPutResult.ok) {
      state = store.load();
    }
    return result;
  }

  void remove(String eventKey, {String? occurrence}) {
    final store = ref.read(reminderStoreProvider);
    store.remove(eventKey, occurrence: occurrence);
    state = store.load();
  }

  void clearExpired(DateTime now, {Iterable<Reminder>? only}) {
    final store = ref.read(reminderStoreProvider);
    store.clearExpired(now, only: only);
    state = store.load();
  }
}

// ------------------- In-App Updates (ADR-058 / PR B §3.3) -------------------

/// In-app updater service provider (IO on Android / stub on web).
final appUpdaterProvider = Provider<AppUpdater>((ref) => AppUpdater());

/// Current installed application build number (defaults to 1).
final currentAppBuildProvider = FutureProvider<int>((ref) async {
  if (kIsWeb) return 1;
  return readCurrentAppBuild();
});

/// Evaluates whether an in-app update is available for the current Android client.
final updateDecisionProvider = FutureProvider<UpdateDecision?>((ref) async {
  if (kIsWeb) return null;
  final updater = ref.watch(appUpdaterProvider);
  if (!updater.isSupported) return null;

  final currentBuild = await ref.watch(currentAppBuildProvider.future);

  final decision = await updater.checkForUpdate(currentBuild: currentBuild);
  if (decision != null && !decision.hasUpdate) {
    final activeBuild = updater.activeDownloadBuild;
    unawaited(
      Future<void>.sync(
        () => updater.cleanupStaleUpdates(
          keepBuild: activeBuild,
          maxBuild: currentBuild,
        ),
      ).catchError((Object _) {}),
    );
  }
  return decision;
});

/// Deferred loader for the live `/app/android/version.json` release manifest.
/// Overridable in tests so widget tests never perform live HTTP calls.
final appReleaseLoaderProvider = Provider<Future<UpdateManifest> Function()>((ref) {
  return fetchLatestAppRelease;
});

/// Single-source live Android release manifest fetched from `/app/android/version.json`.
/// Disables Riverpod 3 background retry backoff so error states render immediately
/// with a manual retry button.
final appReleaseManifestProvider = FutureProvider<UpdateManifest>(
  (ref) => ref.watch(appReleaseLoaderProvider)(),
  retry: (_, _) => null,
);



// ------------------- Focus Reader -------------------

final readerFocusModeProvider =
    NotifierProvider<ReaderFocusModeNotifier, bool>(ReaderFocusModeNotifier.new);

class ReaderFocusModeNotifier extends Notifier<bool> {
  @override
  bool build() => false;

  void setFocus(bool active) {
    if (state != active) state = active;
  }
}

// ------------------- Offline Contact Queue (PR 6F-2) -------------------

/// Preserved form draft for an offline-queued contact message so a later
/// Firestore rules/throttle rejection in the current session keeps the
/// visitor's text.
@immutable
class ContactDraft {
  final String name;
  final String phone;
  final String email;
  final String message;
  final String preferredDate;
  final String preferredTime;
  final String deceasedName;
  final String? slot;
  final String bookingType;
  final bool anonymous;
  final bool consented;

  const ContactDraft({
    this.name = '',
    this.phone = '',
    this.email = '',
    this.message = '',
    this.preferredDate = '',
    this.preferredTime = '',
    this.deceasedName = '',
    this.slot,
    this.bookingType = '',
    this.anonymous = false,
    this.consented = false,
  });
}

/// Non-PII submission metadata preserved across [ContactQueueState] transitions
/// so post-submit confirmation copy reflects anonymous and booking flows
/// without retaining visitor identity or message text (ADR-034, ADR-180).
@immutable
class ContactSubmissionSummary {
  final bool anonymous;
  final String? slot;
  final String bookingType;
  final String preferredDate;
  final String preferredTime;

  const ContactSubmissionSummary({
    this.anonymous = false,
    this.slot,
    this.bookingType = '',
    this.preferredDate = '',
    this.preferredTime = '',
  });

  factory ContactSubmissionSummary.fromDraft(ContactDraft draft) => ContactSubmissionSummary(
        anonymous: draft.anonymous,
        slot: draft.slot,
        bookingType: draft.bookingType,
        preferredDate: draft.preferredDate,
        preferredTime: draft.preferredTime,
      );

  @override
  bool operator ==(Object other) =>
      other is ContactSubmissionSummary &&
      other.anonymous == anonymous &&
      other.slot == slot &&
      other.bookingType == bookingType &&
      other.preferredDate == preferredDate &&
      other.preferredTime == preferredTime;

  @override
  int get hashCode => Object.hash(anonymous, slot, bookingType, preferredDate, preferredTime);
}

enum ContactQueuePhase { idle, pending, sent, failed }

enum UnverifiedNoticeStatus { shown, cleared }

@immutable
class ContactQueueState {
  final ContactQueuePhase phase;
  final ContactDraft? draft;
  final ContactSubmissionSummary? summary;
  final bool hasPendingWrites;
  final bool hasUnverifiedPrevious;
  final bool presentedOnContactPage;
  final Object? error;

  const ContactQueueState({
    this.phase = ContactQueuePhase.idle,
    this.draft,
    this.summary,
    this.hasPendingWrites = false,
    this.hasUnverifiedPrevious = false,
    this.presentedOnContactPage = false,
    this.error,
  });

  ContactQueueState asSent([ContactSubmissionSummary? summary, bool presentedOnContactPage = false]) =>
      ContactQueueState(
        phase: ContactQueuePhase.sent,
        summary: summary,
        presentedOnContactPage: presentedOnContactPage,
      );

  ContactQueueState asPending(ContactDraft draft, [ContactSubmissionSummary? summary]) => ContactQueueState(
        phase: ContactQueuePhase.pending,
        draft: draft,
        summary: summary ?? ContactSubmissionSummary.fromDraft(draft),
        hasPendingWrites: true,
      );

  ContactQueueState asFailed(ContactDraft draft, Object error) => ContactQueueState(
        phase: ContactQueuePhase.failed,
        draft: draft,
        error: error,
      );

  ContactQueueState withUnverifiedPrevious(UnverifiedNoticeStatus status) => ContactQueueState(
        phase: phase,
        draft: draft,
        summary: summary,
        hasPendingWrites: hasPendingWrites,
        hasUnverifiedPrevious: status == UnverifiedNoticeStatus.shown,
        presentedOnContactPage: presentedOnContactPage,
        error: error,
      );

  ContactQueueState markOutcomePresentedOnContactPage() => ContactQueueState(
        phase: phase,
        draft: draft,
        summary: summary,
        hasPendingWrites: hasPendingWrites,
        hasUnverifiedPrevious: hasUnverifiedPrevious,
        presentedOnContactPage: true,
        error: error,
      );
}

@immutable
class ContactSubmissionRequest {
  final Map<String, dynamic> payload;
  final String lang;
  final ContactDraft draft;
  final ContactSubmissionSummary? summary;
  final VoidCallback? onSynced;
  final VoidCallback? onRejected;

  const ContactSubmissionRequest({
    required this.payload,
    required this.lang,
    required this.draft,
    this.summary,
    this.onSynced,
    this.onRejected,
  });

  ContactSubmissionSummary get resolvedSummary => summary ?? ContactSubmissionSummary.fromDraft(draft);
}

@visibleForTesting
class PendingContactMarkerStore {
  final Future<SharedPreferences> Function() _loadPrefs;
  final bool _useWebFastPath;
  final String? Function(String key) _readWebRaw;
  Future<SharedPreferences>? _prefsFuture;

  PendingContactMarkerStore([Future<SharedPreferences> Function()? loadPrefs])
      : _loadPrefs = loadPrefs ?? SharedPreferences.getInstance,
        _useWebFastPath = kIsWeb && loadPrefs == null,
        _readWebRaw = readWebContactMarkerRaw;

  @visibleForTesting
  PendingContactMarkerStore.forTest({
    Future<SharedPreferences> Function()? loadPrefs,
    bool isWeb = kIsWeb,
    String? Function(String key)? readWebRaw,
  })  : _loadPrefs = loadPrefs ?? SharedPreferences.getInstance,
        _useWebFastPath = isWeb,
        _readWebRaw = readWebRaw ?? readWebContactMarkerRaw;

  Future<SharedPreferences> _prefs() async {
    final existing = _prefsFuture;
    if (existing != null) return existing;
    final future = _loadPrefs();
    _prefsFuture = future;
    try {
      return await future;
    } catch (_) {
      if (identical(_prefsFuture, future)) _prefsFuture = null;
      rethrow;
    }
  }

  Future<void> save(String? msgId) async {
    try {
      final sp = await _prefs();
      await sp.setString(
        contactPendingMarkerKey,
        jsonEncode(<String, Object>{
          'msgId': msgId ?? '',
          'timestamp': DateTime.now().toUtc().millisecondsSinceEpoch,
        }),
      );
    } catch (_) {}
  }

  Future<void> clear() async {
    try {
      final sp = await _prefs();
      await sp.remove(contactPendingMarkerKey);
    } catch (_) {}
  }

  Future<String?> _readRaw() async {
    if (_useWebFastPath) {
      try {
        final raw = _readWebRaw(contactPendingMarkerKey);
        if (raw == null || raw.isEmpty) return null;
      } catch (_) {
        return null;
      }
    }
    try {
      final sp = await _prefs();
      final raw = sp.getString(contactPendingMarkerKey);
      return (raw != null && raw.isNotEmpty) ? raw : null;
    } catch (_) {
      return null;
    }
  }

  Future<bool> has() async => await _readRaw() != null;

  Future<String?> readMsgId() async {
    final raw = await _readRaw();
    if (raw == null) return null;
    try {
      final decoded = jsonDecode(raw);
      if (decoded is Map) {
        final id = decoded['msgId'];
        if (id is String && id.trim().isNotEmpty) return id.trim();
      }
    } catch (_) {}
    return null;
  }
}

/// Coordinates contact submission, persists a minimal restart marker
/// (`msgId` + `timestamp` only) for offline-queued sends, and watches queued
/// offline batch commits so server rejections surface a persistent notice.
final contactQueueProvider =
    NotifierProvider<ContactQueueNotifier, ContactQueueState>(ContactQueueNotifier.new);

/// Opaque token identifying a [ContactQueueNotifier] submission generation so
/// superseded async operations can detect staleness without raw counters.
class _QueueToken {}

/// Context for verifying whether a previously persisted contact marker was
/// flushed to Firestore for a specific queue generation.
@immutable
class _MarkerCheck {
  final _QueueToken token;
  final String? msgId;

  const _MarkerCheck(this.token, this.msgId);
}

class ContactQueueNotifier extends Notifier<ContactQueueState> {
  final _markerStore = PendingContactMarkerStore();
  _QueueToken _token = _QueueToken();
  bool _verifyingMarker = false;
  bool _markerWrittenInSession = false;

  @override
  ContactQueueState build() {
    ref.listen<AsyncValue<bool>>(connectivityProvider, (prev, next) {
      if (_shouldVerifyOnReconnect(prev, next)) {
        unawaited(_restoreAndVerifyMarker());
      }
    });
    unawaited(_restoreAndVerifyMarker());
    return const ContactQueueState();
  }

  bool _isStale(_QueueToken token) => !ref.mounted || !identical(token, _token);

  bool _shouldVerifyOnReconnect(AsyncValue<bool>? prev, AsyncValue<bool> next) {
    if (prev?.value != false || next.value != true) return false;
    return state.hasUnverifiedPrevious && state.phase == ContactQueuePhase.idle;
  }

  Future<bool> _isOnlineSafe() async {
    try {
      return await ref.read(connectivityEnvProvider).checkOnline();
    } catch (_) {
      return false;
    }
  }

  Future<void> _restoreAndVerifyMarker() async {
    if (_verifyingMarker) return;
    _verifyingMarker = true;
    final token = _token;
    try {
      await _runMarkerVerification(token);
    } finally {
      _verifyingMarker = false;
    }
  }

  Future<void> _runMarkerVerification(_QueueToken token) async {
    final hasMarker = await _markerStore.has();
    if (_isStale(token) || !hasMarker) return;
    final msgId = await _markerStore.readMsgId();
    if (_isStale(token)) return;
    _markUnverifiedIfIdle();
    if (!await _verifyServerFlush(_MarkerCheck(token, msgId))) return;
    await _markerStore.clear();
    if (_isStale(token)) return;
    if (state.phase == ContactQueuePhase.idle) {
      state = state.withUnverifiedPrevious(UnverifiedNoticeStatus.cleared);
    }
  }

  void _markUnverifiedIfIdle() {
    if (state.phase == ContactQueuePhase.idle && !state.hasUnverifiedPrevious) {
      state = state.withUnverifiedPrevious(UnverifiedNoticeStatus.shown);
    }
  }

  Future<bool> _verifyServerFlush(_MarkerCheck check) async {
    if (!await _isOnlineSafe() || _isStale(check.token)) return false;
    final verified = await ref.read(contactSubmitServiceProvider).verifyPendingContactWrites(msgId: check.msgId);
    if (_isStale(check.token) || !verified) return false;
    if (!await _isOnlineSafe() || _isStale(check.token)) return false;
    return true;
  }

  Future<void> dismissUnverifiedNotice() async {
    await _markerStore.clear();
    if (!ref.mounted) return;
    state = state.withUnverifiedPrevious(UnverifiedNoticeStatus.cleared);
  }

  Future<void> acknowledgeFailedNotice() async {
    if (state.phase != ContactQueuePhase.failed) return;
    _markerWrittenInSession = false;
    await _markerStore.clear();
  }

  void markOutcomePresentedOnContactPage() {
    if (state.phase != ContactQueuePhase.sent && state.phase != ContactQueuePhase.failed) return;
    if (state.presentedOnContactPage) return;
    state = state.markOutcomePresentedOnContactPage();
  }

  void clearNotice() {
    if (state.phase == ContactQueuePhase.pending) return;
    if (state.phase == ContactQueuePhase.failed) {
      _markerWrittenInSession = false;
      unawaited(_markerStore.clear());
    }
    state = ContactQueueState(hasUnverifiedPrevious: state.hasUnverifiedPrevious);
  }

  Future<ContactSubmitResult> submit(ContactSubmissionRequest request) async {
    final token = _QueueToken();
    _token = token;
    final result = await ref.read(contactSubmitServiceProvider).submitContact(
          request.payload,
          lang: request.lang,
        );
    if (_isStale(token)) {
      result.pendingCommit?.ignore();
      return result;
    }
    if (result.isSent) {
      await _completeImmediateSend(request, token);
      return result;
    }
    await _queueOfflineSubmission(request, result, token);
    return result;
  }

  Future<void> _completeImmediateSend(ContactSubmissionRequest request, _QueueToken token) async {
    if (_markerWrittenInSession || state.hasUnverifiedPrevious) {
      await _markerStore.clear();
      _markerWrittenInSession = false;
    } else {
      unawaited(_markerStore.clear());
    }
    request.onSynced?.call();
    if (_isStale(token)) return;
    state = state.asSent(request.resolvedSummary, true);
  }

  Future<void> _queueOfflineSubmission(
    ContactSubmissionRequest request,
    ContactSubmitResult result,
    _QueueToken token,
  ) async {
    _markerWrittenInSession = true;
    await _markerStore.save(result.msgId);
    if (_isStale(token)) {
      result.pendingCommit?.ignore();
      return;
    }
    state = state.asPending(request.draft, request.resolvedSummary);
    final pending = result.pendingCommit;
    if (pending != null) {
      unawaited(_observePendingCommit(pending, request, token));
    }
  }

  Future<void> _observePendingCommit(
    Future<void> pending,
    ContactSubmissionRequest request,
    _QueueToken token,
  ) async {
    try {
      await pending;
    } catch (e, st) {
      ErrorReporting.capture(
        ContactSubmitFailure.from(e),
        st,
        section: 'contact',
        source: '$e'.contains('permission-denied') ? 'permission-denied' : null,
      );
      request.onRejected?.call();
      if (_isStale(token)) return;
      state = state.asFailed(request.draft, e);
      return;
    }
    await _markerStore.clear();
    if (_isStale(token)) return;
    request.onSynced?.call();
    state = state.asSent(request.resolvedSummary);
  }
}
