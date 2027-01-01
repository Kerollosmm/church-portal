import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/l10n.dart';
import '../../core/launch.dart';
import '../../core/theme.dart';
import '../../data/admin_repository.dart';
import '../../domain/attention.dart';
import '../../domain/cairo_time.dart';
import '../../domain/contact_categories.dart';
import '../../domain/features.dart';
import '../../domain/models.dart';
import '../../domain/rules.dart' show isAlertVisible, normalizeDigits, normalizeEgyptianPhone, usableWhatsappLink;
import '../../domain/season_preset.dart';
import '../../domain/time_format.dart';
import '../../domain/today.dart';
import '../widgets/cards.dart' show whatsappGreen;
import '../widgets/poster_system.dart';
import 'admin_access.dart';
import 'admin_action_guard.dart';
import 'admin_schema.dart';
import 'admin_stale_doc_banner.dart';
import 'admin_stream_error.dart';
import 'admin_strings.dart';
import 'admin_validators.dart';
import 'confirm_named.dart';
import 'doc_editor.dart';
import 'freshness_stamp.dart';
import 'pending_delete.dart';
import 'responsive_layout.dart';
import 'save_diff.dart';
import 'screen_header.dart';
import 'state_switch.dart';

/// Optional test hook overriding external `wa.me` URL launch from Inbox.
@visibleForTesting
Future<bool> Function(String url)? debugLaunchInboxWhatsAppUrl;

String _cleanReplyField(String? raw, {int maxChars = 80}) {
  if (raw == null) return '';
  final normalized = raw.replaceAll(RegExp(r'\s+'), ' ').trim();
  if (normalized.length <= maxChars) return normalized;
  return normalized.substring(0, maxChars).trimRight();
}

/// Builds a warm, context-aware Arabic pre-filled WhatsApp reply for an Inbox
/// message, differentiating condolence hall bookings, wedding/other hall
/// bookings, and general inquiries while cleanly omitting anonymous/empty
/// fields.
@visibleForTesting
String buildInboxWhatsAppReplyText({
  String? senderName,
  bool anonymous = false,
  bool isBooking = false,
  String? bookingType,
  String? subtypeLabel,
  String? date,
  String? timeLabel,
  String? deceasedName,
  String? categoryLabel,
}) {
  final cleanName = anonymous ? '' : _cleanReplyField(senderName);
  final cleanType = (bookingType ?? '').trim().toLowerCase();
  final cleanSubtype = _cleanReplyField(subtypeLabel);
  final cleanDate = _cleanReplyField(date, maxChars: 40);
  final cleanTime = _cleanReplyField(timeLabel, maxChars: 30);
  final cleanDeceased = _cleanReplyField(deceasedName);
  final cleanCategory = _cleanReplyField(categoryLabel);

  final isCondolence = cleanType == ContactSettings.condolenceSubtype || cleanDeceased.isNotEmpty;
  if (isCondolence) {
    final greeting = cleanName.isNotEmpty
        ? 'خالص العزاء لكم يا $cleanName، الرب يعزّيكم.'
        : 'خالص العزاء لكم، الرب يعزّيكم.';
    final buf = StringBuffer('بخصوص طلب حجز قاعة العزاء');
    if (cleanDeceased.isNotEmpty) buf.write(' عن نفس $cleanDeceased');
    if (cleanDate.isNotEmpty) buf.write(' يوم $cleanDate');
    if (cleanTime.isNotEmpty) buf.write(' الساعة $cleanTime');
    return '$greeting\n$buf.';
  }

  final greeting = cleanName.isNotEmpty ? 'سلام ونعمة يا $cleanName،' : 'سلام ونعمة،';
  if (isBooking) {
    final buf = StringBuffer('بخصوص طلب حجز القاعة');
    if (cleanSubtype.isNotEmpty) buf.write(' ($cleanSubtype)');
    if (cleanDate.isNotEmpty) buf.write(' يوم $cleanDate');
    if (cleanTime.isNotEmpty) buf.write(' الساعة $cleanTime');
    return '$greeting\n$buf.';
  }

  final subject = cleanCategory.isNotEmpty
      ? 'بخصوص رسالتكم ($cleanCategory) عبر موقع الكنيسة،'
      : 'بخصوص رسالتكم عبر موقع الكنيسة،';
  return '$greeting\n$subject';
}

/// Night-2 clearing (ADR-141): a Today save that edited `liveUrl` /
/// `liveEndsAt` also drops that field from a staged preset's `staged` copy,
/// so a manual live edit is never shadowed when the season starts. The
/// cleared `staged` map stays valid (`validSeasonPresetStaged`: omitted keys,
/// or `{}` when both are gone). [stored] is the loaded document the save's
/// freshness check is anchored to.
@visibleForTesting
Map<String, dynamic> todaySaveWithStagedLiveCleared(
  Map<String, dynamic> data,
  Map<String, dynamic>? stored, {
  DateTime? now,
}) {
  final preset = SeasonPreset.fromMap(stored?['seasonPreset']);
  if (preset == null) return data;
  if (preset.phaseAt(now ?? DateTime.now()) == SeasonPresetPhase.expired) return data;
  final storedToday = FeatureSettings.fromMap(stored).today;
  final nextToday = FeatureSettings.fromMap({...?stored, ...data}).today;
  final cleared = planClearStagedLive(
    preset,
    clearLiveUrl: nextToday.liveUrl != storedToday.liveUrl,
    // Compare instants, not DateTime equality: the editor's collected value
    // is a TZDateTime, which never == a stored UTC DateTime at the same
    // moment, so an untouched end would otherwise look edited on every save.
    clearLiveEndsAt: nextToday.liveEndsAt?.microsecondsSinceEpoch != storedToday.liveEndsAt?.microsecondsSinceEpoch,
  );
  if (cleared == null) return data;
  return {...data, ...cleared.features};
}

/// Side-effect diff row(s) shown in the Today save confirmation dialog whenever
/// [todaySaveWithStagedLiveCleared] will clear staged live-stream fields from
/// `seasonPreset` (empty when no staged live-stream field is cleared).
@visibleForTesting
List<SaveDiffRow> todayStagedLiveClearDiffRows(
  Map<String, dynamic>? stored,
  Map<String, dynamic> transformedData, {
  required bool isAr,
  String Function(String key)? tr,
}) {
  final storedPreset = SeasonPreset.fromMap(stored?['seasonPreset']);
  if (storedPreset == null || !storedPreset.isStaged) return const [];
  if (!transformedData.containsKey('seasonPreset')) return const [];
  final nextPreset = SeasonPreset.fromMap(transformedData['seasonPreset']);
  if (nextPreset == null) return const [];
  final urlCleared = storedPreset.stagedLiveUrl.isNotEmpty && nextPreset.stagedLiveUrl.isEmpty;
  final endCleared = storedPreset.stagedLiveEndsAt != null && nextPreset.stagedLiveEndsAt == null;
  if (!urlCleared && !endCleared) return const [];
  String t(String key) {
    if (tr != null) return tr(key);
    final pair = adminStrings[key];
    return pair == null ? key : pair[isAr ? 0 : 1];
  }

  final affectedKey = urlCleared && endCleared
      ? 'todayStagedLiveDiffBoth'
      : urlCleared
          ? 'todayStagedLiveDiffUrl'
          : 'todayStagedLiveDiffEnd';
  return [
    SaveDiffRow(
      label: t('todayStagedLiveDiffLabel'),
      oldValue: t(affectedKey),
      newValue: t('todayStagedLiveDiffCleared'),
    ),
  ];
}

/// Counts open (new), non-soft-deleted messages in a snapshot.
int countUnreadMessages(Iterable<AdminDoc> docs) =>
    docs.where((d) => !isSoftDeleted(d.data) && messageIsOpen(d.data)).length;

/// Shared bounded live feeds for `contact_messages` so the nav badge,
/// [OverviewScreen], and [MessagesScreen] share one open-messages listener
/// (limit 100) and one recent-messages listener (limit 50). Soft-deleted
/// messages are filtered client-side while paging stays anchored to raw
/// snapshot lengths.
class MessagesFeed extends ChangeNotifier {
  static const int pageSize = 50;
  static const int openPageSize = 100;
  static const int maxAutoExpandLimit = 200;

  final AdminBackend repo;
  int _limit;
  int _openLimit;
  StreamSubscription<List<AdminDoc>>? _sub;
  StreamSubscription<List<AdminDoc>>? _openSub;
  List<AdminDoc>? _docs;
  List<AdminDoc>? _openDocs;
  Object? _error;
  StackTrace? _errorStackTrace;
  Object? _openError;
  StackTrace? _openErrorStackTrace;
  bool _loadingMore = false;
  bool _loadingMoreOpen = false;
  bool _autoExpandedLatest = false;
  bool _autoExpandedOpen = false;
  bool _latestSubscribed = false;
  bool _disposed = false;

  MessagesFeed(
    this.repo, {
    int initialLimit = pageSize,
    int initialOpenLimit = openPageSize,
  })  : _limit = initialLimit,
        _openLimit = initialOpenLimit {
    _subscribeOpen();
  }

  int get limit => _limit;
  bool get isLatestSubscribed => _latestSubscribed;
  List<AdminDoc>? get docs => _docs;
  List<AdminDoc>? get openDocs => _openDocs;
  Object? get error => _openError ?? _error;
  StackTrace? get errorStackTrace => _openError != null ? _openErrorStackTrace : _errorStackTrace;
  Object? get latestError => _error;
  Object? get openError => _openError;
  bool get hasData => _docs != null && _openDocs != null;
  bool get hasOpenData => _openDocs != null;
  bool get hasError => _error != null || _openError != null;
  bool get hasOpenError => _openError != null;
  bool get loadingMore => _loadingMore;
  bool get loadingMoreOpen => _loadingMoreOpen;
  bool get canLoadMore => _docs != null && _docs!.length >= _limit;
  bool get canLoadMoreOpen => _openDocs != null && _openDocs!.length >= _openLimit;
  int get unreadCount => countUnreadMessages(_openDocs ?? const <AdminDoc>[]);
  bool get isOpenCapped => _openDocs != null && _openDocs!.length >= _openLimit;
  String get unreadBadgeLabel => isOpenCapped ? '$unreadCount+' : '$unreadCount';

  void _subscribeLatest() {
    _sub?.cancel();
    _sub = repo.watchLatest('contact_messages', limit: _limit).listen(
      (data) {
        if (_disposed) return;
        _docs = data;
        _error = null;
        _errorStackTrace = null;
        _loadingMore = false;
        if (!_autoExpandedLatest &&
            _limit < maxAutoExpandLimit &&
            data.length >= _limit &&
            data.every((d) => isSoftDeleted(d.data))) {
          _autoExpandedLatest = true;
          final next = _limit + pageSize;
          _limit = next > maxAutoExpandLimit ? maxAutoExpandLimit : next;
          _loadingMore = true;
          notifyListeners();
          _subscribeLatest();
          return;
        }
        notifyListeners();
      },
      onError: (Object err, StackTrace st) {
        if (_disposed) return;
        if (_loadingMore) {
          _limit = (_limit - pageSize).clamp(pageSize, _limit);
        }
        _error = err;
        _errorStackTrace = st;
        _loadingMore = false;
        notifyListeners();
      },
    );
  }

  void _subscribeOpen() {
    _openSub?.cancel();
    _openSub = repo.watchOpenMessages(limit: _openLimit).listen(
      (data) {
        if (_disposed) return;
        _openDocs = data;
        _openError = null;
        _openErrorStackTrace = null;
        _loadingMoreOpen = false;
        if (!_autoExpandedOpen &&
            _openLimit < maxAutoExpandLimit &&
            data.length >= _openLimit &&
            countUnreadMessages(data) == 0) {
          _autoExpandedOpen = true;
          final next = _openLimit + openPageSize;
          _openLimit = next > maxAutoExpandLimit ? maxAutoExpandLimit : next;
          _loadingMoreOpen = true;
          notifyListeners();
          _subscribeOpen();
          return;
        }
        notifyListeners();
      },
      onError: (Object err, StackTrace st) {
        if (_disposed) return;
        if (_loadingMoreOpen) {
          _openLimit = (_openLimit - openPageSize).clamp(openPageSize, _openLimit);
        }
        _openError = err;
        _openErrorStackTrace = st;
        _loadingMoreOpen = false;
        notifyListeners();
      },
    );
  }

  /// Idempotently attaches the bounded `watchLatest` listener when the
  /// Messages inbox is opened so logins that never visit Messages avoid
  /// reading up to 50 recent messages.
  void ensureLatestSubscribed() {
    if (_disposed || _latestSubscribed) return;
    _latestSubscribed = true;
    _subscribeLatest();
  }

  void loadMore() {
    if (_disposed || _loadingMore) return;
    if (!_latestSubscribed) {
      ensureLatestSubscribed();
      return;
    }
    if (!canLoadMore) return;
    _limit += pageSize;
    _loadingMore = true;
    _error = null;
    _errorStackTrace = null;
    notifyListeners();
    _subscribeLatest();
  }

  void loadMoreOpen() {
    if (_disposed || _loadingMoreOpen || !canLoadMoreOpen) return;
    _openLimit += openPageSize;
    _loadingMoreOpen = true;
    _openError = null;
    _openErrorStackTrace = null;
    notifyListeners();
    _subscribeOpen();
  }

  void retry() {
    if (_disposed) return;
    _docs = null;
    _openDocs = null;
    _error = null;
    _errorStackTrace = null;
    _openError = null;
    _openErrorStackTrace = null;
    _loadingMore = false;
    _loadingMoreOpen = false;
    _autoExpandedLatest = false;
    _autoExpandedOpen = false;
    notifyListeners();
    _subscribeOpen();
    if (_latestSubscribed) _subscribeLatest();
  }

  @override
  void dispose() {
    _disposed = true;
    _sub?.cancel();
    _sub = null;
    _openSub?.cancel();
    _openSub = null;
    super.dispose();
  }
}

/// Exposes a shared [MessagesFeed] down the admin dashboard widget tree.
class MessagesFeedScope extends InheritedNotifier<MessagesFeed> {
  const MessagesFeedScope({super.key, required MessagesFeed feed, required super.child}) : super(notifier: feed);

  static MessagesFeed? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<MessagesFeedScope>()?.notifier;
}

/// Dashboard home: "Needs your attention" summary, 6 quick task buttons, latest edits.
class OverviewScreen extends StatefulWidget {
  final AdminBackend repo;
  final String role;
  final void Function(String screenId) onOpen;
  final DateTime Function()? now;
  const OverviewScreen({
    super.key,
    required this.repo,
    required this.role,
    required this.onOpen,
    this.now,
  });

  @override
  State<OverviewScreen> createState() => _OverviewScreenState();
}

class _OverviewScreenState extends State<OverviewScreen> {
  static final Set<String> _watchedCollections = {
    for (final c in adminCollections) c.name,
  };
  static const _maxRefreshInterval = Duration(minutes: 1);
  static const _minRefreshDelay = Duration(milliseconds: 50);
  static const _streamTimeout = Duration(seconds: 10);

  /// Latest docs per collection (null = still loading / failed).
  final Map<String, List<AdminDoc>?> _docs = {};
  final Set<String> _failed = {};
  final Set<String> _timedOut = {};
  final Map<String, Timer> _streamTimers = {};
  AdminDoc? _features;
  bool _featuresLoaded = false;
  bool _initializing = false;
  final List<StreamSubscription<Object?>> _subs = [];
  StreamSubscription<List<AdminDoc>>? _localMessagesSub;
  MessagesFeed? _sharedFeed;
  Timer? _refreshTimer;

  void _safeSetState(VoidCallback fn) {
    if (_initializing) {
      fn();
      return;
    }
    if (!mounted) return;
    setState(fn);
  }

  @override
  void initState() {
    super.initState();
    _initializing = true;
    try {
      _subscribeCollections();
      _rescheduleRefresh();
    } finally {
      _initializing = false;
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final shared = MessagesFeedScope.maybeOf(context);
    if (!identical(shared, _sharedFeed)) {
      _sharedFeed?.removeListener(_onSharedFeedChanged);
      _sharedFeed = shared;
      if (shared != null) {
        _localMessagesSub?.cancel();
        _localMessagesSub = null;
        shared.addListener(_onSharedFeedChanged);
        _syncSharedFeedWatch(shared);
      } else {
        _subscribeLocalMessagesWithInitGuard();
      }
    } else if (shared != null) {
      _syncSharedFeedWatch(shared);
    } else if (_localMessagesSub == null) {
      _subscribeLocalMessagesWithInitGuard();
    }
  }

  void _subscribeLocalMessagesWithInitGuard() {
    _initializing = true;
    try {
      _subscribeLocalMessages();
    } finally {
      _initializing = false;
    }
  }

  void _syncSharedFeedWatch(MessagesFeed shared) {
    if (shared.hasOpenData || shared.hasOpenError) {
      _clearStreamWatch('contact_messages');
    } else if (!_timedOut.contains('contact_messages') && !_streamTimers.containsKey('contact_messages')) {
      _startStreamTimer('contact_messages');
    }
  }

  void _onSharedFeedChanged() {
    if (!mounted) return;
    final shared = _sharedFeed;
    if (shared == null) return;
    if (shared.hasOpenData || shared.hasOpenError) {
      _clearStreamWatch('contact_messages');
    }
    setState(() {});
  }

  @override
  void didUpdateWidget(covariant OverviewScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    // A different backend (e.g. after re-sign-in): re-bind every stream.
    if (widget.repo != oldWidget.repo) {
      _cancel();
      _docs.clear();
      _failed.clear();
      _timedOut.clear();
      _features = null;
      _featuresLoaded = false;
      _initializing = true;
      try {
        _subscribeCollections();
        if (_sharedFeed == null) {
          _subscribeLocalMessages();
        }
      } finally {
        _initializing = false;
      }
    }
    _rescheduleRefresh();
  }

  void _cancel() {
    for (final s in _subs) {
      s.cancel();
    }
    _subs.clear();
    _localMessagesSub?.cancel();
    _localMessagesSub = null;
    for (final t in _streamTimers.values) {
      t.cancel();
    }
    _streamTimers.clear();
    _refreshTimer?.cancel();
    _refreshTimer = null;
  }

  void _startStreamTimer(String key) {
    _streamTimers.remove(key)?.cancel();
    _streamTimers[key] = Timer(_streamTimeout, () {
      _streamTimers.remove(key);
      if (!mounted) return;
      setState(() => _timedOut.add(key));
    });
  }

  void _clearStreamWatch(String key) {
    _streamTimers.remove(key)?.cancel();
    _timedOut.remove(key);
  }

  void _subscribeCollections() {
    for (final n in _watchedCollections) {
      _startStreamTimer(n);
      _subs.add(widget.repo.watchActive(n).listen(
            (d) => _safeSetState(() {
              _docs[n] = d;
              _failed.remove(n);
              _clearStreamWatch(n);
              if (n == 'alerts') _rescheduleRefresh();
            }),
            onError: (_) => _safeSetState(() {
              _failed.add(n);
              _clearStreamWatch(n);
            }),
            onDone: () {
              if (_docs.containsKey(n) || _failed.contains(n)) return;
              _safeSetState(() {
                _failed.add(n);
                _clearStreamWatch(n);
              });
            },
          ));
    }
    const featuresKey = 'settings/features';
    _startStreamTimer(featuresKey);
    _subs.add(widget.repo.watchDoc(featuresKey).listen(
          (d) => _safeSetState(() {
            _features = d;
            _featuresLoaded = true;
            _failed.remove(featuresKey);
            _clearStreamWatch(featuresKey);
            _rescheduleRefresh();
          }),
          onError: (_) => _safeSetState(() {
            _failed.add(featuresKey);
            _clearStreamWatch(featuresKey);
          }),
          onDone: () {
            if (_featuresLoaded || _failed.contains(featuresKey)) return;
            _safeSetState(() {
              _failed.add(featuresKey);
              _clearStreamWatch(featuresKey);
            });
          },
        ));
  }

  void _subscribeLocalMessages() {
    _localMessagesSub?.cancel();
    const key = 'contact_messages';
    _startStreamTimer(key);
    _localMessagesSub = widget.repo.watchOpenMessages(limit: MessagesFeed.openPageSize).listen(
          (d) => _safeSetState(() {
            _docs[key] = d;
            _failed.remove(key);
            _clearStreamWatch(key);
          }),
          onError: (_) => _safeSetState(() {
            _failed.add(key);
            _clearStreamWatch(key);
          }),
          onDone: () {
            if (_docs.containsKey(key) || _failed.contains(key)) return;
            _safeSetState(() {
              _failed.add(key);
              _clearStreamWatch(key);
            });
          },
        );
  }

  void _retry() {
    _cancel();
    setState(() {
      _docs.clear();
      _failed.clear();
      _timedOut.clear();
      _features = null;
      _featuresLoaded = false;
    });
    _subscribeCollections();
    if (_sharedFeed != null) {
      _sharedFeed!.retry();
      _startStreamTimer('contact_messages');
    } else {
      _subscribeLocalMessages();
    }
    _rescheduleRefresh();
  }

  List<Alert> _currentAlerts() => [
        for (final d in _docs['alerts'] ?? const <AdminDoc>[])
          if (!isSoftDeleted(d.data)) Alert.fromMap(d.id, d.data),
      ];

  void _rescheduleRefresh() {
    _refreshTimer?.cancel();
    _refreshTimer = null;
    if (!mounted) return;
    final nowUtc = (widget.now?.call() ?? DateTime.now()).toUtc();
    var delay = _maxRefreshInterval;
    void consider(DateTime? target) {
      if (target == null || !target.isAfter(nowUtc)) return;
      final d = target.difference(nowUtc);
      if (d < delay) delay = d;
    }

    for (final a in _currentAlerts()) {
      if (!a.visible || !a.active) continue;
      consider(a.startsAt?.toUtc());
      final ends = a.endsAt?.toUtc();
      if (ends != null) {
        consider(ends.subtract(const Duration(hours: 48)));
        consider(ends.add(const Duration(milliseconds: 1)));
      }
    }
    final features = FeatureSettings.fromMap(_features?.data);
    final preset = features.seasonPreset;
    if (preset != null) {
      consider(preset.startsAt?.toUtc());
      consider(preset.endsAt?.toUtc());
    }
    final liveEnds = features.effectiveAt(nowUtc).today.liveEndsAt?.toUtc();
    if (liveEnds != null) {
      consider(liveEnds.add(const Duration(milliseconds: 1)));
    }
    if (delay < _minRefreshDelay) delay = _minRefreshDelay;
    _refreshTimer = Timer(delay, () {
      if (!mounted) return;
      setState(() {});
      _rescheduleRefresh();
    });
  }

  @override
  void dispose() {
    _sharedFeed?.removeListener(_onSharedFeedChanged);
    _cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    registerAdminStrings();
    final onOpen = widget.onOpen;
    final sharedFeed = _sharedFeed;
    final openMessages = sharedFeed != null ? sharedFeed.openDocs : _docs['contact_messages'];
    final newMessages = sharedFeed != null ? sharedFeed.unreadCount : countUnreadMessages(openMessages ?? const <AdminDoc>[]);
    final newMessagesCapped = sharedFeed != null
        ? sharedFeed.isOpenCapped
        : (openMessages != null && openMessages.length >= MessagesFeed.openPageSize);
    final f = FeatureSettings.fromMap(_features?.data);
    final alertsList = _currentAlerts();
    var unconfirmed = 0;
    String? unconfirmedTarget;
    final unconfirmedByCollection = <String, ({int count, String label})>{};
    var missingEnglish = 0;
    String? missingEnglishTarget;
    for (final c in adminCollections) {
      final list = _docs[c.name];
      if (list == null) continue;
      final pairs = f.englishEnabled ? englishFieldPairs(c.fields) : const <(String, String)>[];
      for (final d in list) {
        if (!c.matches(d.data) || isSoftDeleted(d.data)) continue;
        if (d.data['sample'] == true) {
          unconfirmed++;
          unconfirmedTarget ??= c.id;
          final existing = unconfirmedByCollection[c.id];
          unconfirmedByCollection[c.id] = (
            count: (existing?.count ?? 0) + 1,
            label: context.pick(c.labelAr, c.labelEn),
          );
        }
        if (f.englishEnabled && docMissingEnglish(d.data, pairs)) {
          missingEnglish++;
          missingEnglishTarget ??= c.id;
        }
      }
    }
    String? unconfirmedSubtitle;
    if (unconfirmedByCollection.length > 1) {
      final sorted = unconfirmedByCollection.values.toList()..sort((a, b) => b.count.compareTo(a.count));
      final top = sorted.first;
      unconfirmedSubtitle = context.tr('att_unconfirmedBreakdown', {'c': '${top.count}', 'sec': top.label});
    }
    final currentNow = widget.now?.call() ?? DateTime.now();
    final effective = f.effectiveAt(currentNow);
    final attention = withCappedNewMessages(
      attentionItems(
        newMessages: newMessages,
        alerts: alertsList,
        unconfirmed: unconfirmed,
        streamOn: effective.today.liveEnabled,
        streamUrl: effective.today.liveUrl,
        englishOn: f.englishEnabled,
        missingEnglish: missingEnglish,
        now: currentNow,
        unconfirmedTarget: unconfirmedTarget ?? 'liturgies',
        missingEnglishTarget: missingEnglishTarget ?? 'liturgies',
      ),
      capped: newMessagesCapped,
    );
    final messagesFailed = sharedFeed != null ? sharedFeed.hasOpenError : _failed.contains('contact_messages');
    final messagesTimedOut = _timedOut.contains('contact_messages') &&
        !(sharedFeed?.hasOpenData ?? false) &&
        !(sharedFeed?.hasOpenError ?? false);
    final hasError = _failed.isNotEmpty || _timedOut.isNotEmpty || messagesFailed || messagesTimedOut;
    final featuresFailed =
        _failed.contains('settings/features') || _timedOut.contains('settings/features');
    final messagesReady = sharedFeed != null ? sharedFeed.hasOpenData : _docs.containsKey('contact_messages');
    final collectionsReady = _watchedCollections.every(_docs.containsKey);
    final hasAnyData = _featuresLoaded || _docs.isNotEmpty || messagesReady;
    final isInitialLoading = !hasAnyData && !hasError;
    final ready = !hasError && _featuresLoaded && collectionsReady && messagesReady;

    final edited = <(String, AdminDoc)>[
      for (final e in _docs.entries)
        if (e.key != 'contact_messages')
          for (final d in e.value ?? const <AdminDoc>[])
            if (d.updatedAt != null && !isSoftDeleted(d.data)) (e.key, d),
    ]..sort((a, b) => b.$2.updatedAt!.compareTo(a.$2.updatedAt!));

    return Scaffold(
      backgroundColor: context.pal.background,
      body: SingleChildScrollView(
        padding: const EdgeInsets.all(16),
        child: Center(
          child: ConstrainedBox(
            key: const ValueKey('overview-content-max-width'),
            constraints: const BoxConstraints(maxWidth: 1040),
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        AdminScreenHeader(
          title: context.tr('overviewTitle'),
          help: context.tr('help_overview'),
        ),
        const SizedBox(height: 16),
        if (isInitialLoading)
          _buildLoadingSkeleton(context)
        else ...[
        Text(
          context.tr('attentionTitle'),
          style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 16),
        ),
        const SizedBox(height: 8),
        if (attention.isNotEmpty) ...[
          Card(
            key: const ValueKey('attention-section'),
            margin: EdgeInsets.zero,
            child: Column(
              children: [
                for (var i = 0; i < attention.length; i++) ...[
                  if (i > 0) const Divider(height: 1),
                  _attentionTile(
                    context,
                    attention[i],
                    onOpen,
                    subtitle: attention[i].kind == AttentionKind.unconfirmedData ? unconfirmedSubtitle : null,
                  ),
                ],
              ],
            ),
          ),
          if (hasError) const SizedBox(height: 8),
        ],
        if (hasError)
          Card(
            key: const ValueKey('attention-error'),
            margin: EdgeInsets.zero,
            color: context.pal.surfaceAlt,
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: LayoutBuilder(
                builder: (context, constraints) {
                  final retryBtn = TextButton.icon(
                    key: const ValueKey('attention-retry'),
                    style: TextButton.styleFrom(minimumSize: const Size(48, 48)),
                    onPressed: _retry,
                    icon: const Icon(Icons.refresh, size: 18),
                    label: Text(context.tr('retry')),
                  );
                  final msgRow = Row(
                    children: [
                      Icon(Icons.error_outline, color: context.pal.alert),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          context.tr('attentionLoadError'),
                          style: TextStyle(color: context.pal.alert, fontWeight: FontWeight.w700),
                        ),
                      ),
                    ],
                  );
                  if (constraints.maxWidth < 340) {
                    return Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        msgRow,
                        const SizedBox(height: 4),
                        Align(alignment: AlignmentDirectional.centerEnd, child: retryBtn),
                      ],
                    );
                  }
                  return Row(
                    children: [
                      Expanded(child: msgRow),
                      const SizedBox(width: 8),
                      retryBtn,
                    ],
                  );
                },
              ),
            ),
          )
        else if (attention.isEmpty && ready)
          Card(
            key: const ValueKey('attention-all-clear'),
            margin: EdgeInsets.zero,
            color: context.pal.surfaceAlt,
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: Row(
                children: [
                  Icon(Icons.check_circle_outline, color: context.pal.success),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      context.tr('attentionAllClear'),
                      style: TextStyle(color: context.pal.success, fontWeight: FontWeight.w700),
                    ),
                  ),
                ],
              ),
            ),
          )
        else if (attention.isEmpty)
          const Card(
            key: ValueKey('attention-loading'),
            margin: EdgeInsets.zero,
            child: Padding(
              padding: EdgeInsets.all(14),
              child: LinearProgressIndicator(),
            ),
          ),
        const SizedBox(height: 20),
        Text(
          context.tr('quickTasksTitle'),
          style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 16),
        ),
        const SizedBox(height: 8),
        _buildQuickTasks(
          context,
          _OverviewTaskState(
            features: effective,
            alerts: alertsList,
            newMessages: newMessages,
            newMessagesCapped: newMessagesCapped,
            now: currentNow,
          ),
        ),
        const SizedBox(height: 20),
        Card(
          key: const ValueKey('sections-summary'),
          margin: EdgeInsets.zero,
          child: LayoutBuilder(
            builder: (context, constraints) {
              final narrow = constraints.maxWidth < 360 || MediaQuery.textScalerOf(context).scale(14) > 20;
              final openSiteBtn = TextButton.icon(
                icon: const Icon(Icons.open_in_new, size: 18),
                label: Text(context.tr('openSite')),
                onPressed: () => openUrl(Uri.base.resolve('/').toString()),
              );
              return Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  ListTile(
                    leading: Icon(Icons.toggle_on_outlined, color: context.pal.primary),
                    title: Text(context.tr('sectionsSummary'), style: const TextStyle(fontWeight: FontWeight.w700)),
                    subtitle: Text(
                      featuresFailed
                          ? '—'
                          : (_featuresLoaded
                              ? '${context.tr('sectionsOn')}: ${Sections.all.length - effective.disabledCount}/${Sections.all.length}'
                              : '…'),
                    ),
                    trailing: narrow ? null : openSiteBtn,
                    onTap: () => onOpen('features'),
                  ),
                  if (narrow || featuresFailed) ...[
                    const Divider(height: 1),
                    Align(
                      alignment: AlignmentDirectional.centerEnd,
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                        child: Wrap(
                          spacing: 8,
                          runSpacing: 4,
                          alignment: WrapAlignment.end,
                          children: [
                            if (narrow) openSiteBtn,
                            if (featuresFailed)
                              TextButton.icon(
                                key: const ValueKey('sections-retry'),
                                style: TextButton.styleFrom(minimumSize: const Size(48, 48)),
                                onPressed: _retry,
                                icon: const Icon(Icons.refresh, size: 18),
                                label: Text(context.tr('retry')),
                              ),
                          ],
                        ),
                      ),
                    ),
                  ],
                ],
              );
            },
          ),
        ),
        const SizedBox(height: 20),
        Text(context.tr('recentEdits'), style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 16)),
        const SizedBox(height: 8),
        _buildRecentEdits(context, edited, collectionsReady: collectionsReady, hasError: hasError),
        ],
            ]),
          ),
        ),
      ),
    );
  }

  Widget _buildLoadingSkeleton(BuildContext context) {
    final pal = context.pal;
    final barColor = pal.surfaceAlt;
    final border = Border.all(color: pal.hairline);
    Widget box(double width, double height, {double radius = 8}) => Container(
          width: width,
          height: height,
          decoration: BoxDecoration(
            color: barColor,
            borderRadius: BorderRadius.circular(radius),
            border: border,
          ),
        );
    return Semantics(
      label: context.tr('overviewLoading'),
      child: Column(
        key: const ValueKey('overview-loading-skeleton'),
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Card(
            key: const ValueKey('attention-loading'),
            margin: EdgeInsets.zero,
            color: pal.surface,
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    context.tr('overviewLoading'),
                    style: TextStyle(color: pal.muted, fontWeight: FontWeight.w600),
                  ),
                  const SizedBox(height: 10),
                  const LinearProgressIndicator(),
                ],
              ),
            ),
          ),
          const SizedBox(height: 20),
          Align(alignment: AlignmentDirectional.centerStart, child: box(140, 18)),
          const SizedBox(height: 10),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final w in const [132.0, 118.0, 146.0, 128.0, 140.0, 116.0]) box(w, 48, radius: 24),
            ],
          ),
          const SizedBox(height: 20),
          Card(
            margin: EdgeInsets.zero,
            color: pal.surface,
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [box(180, 16), const SizedBox(height: 8), box(120, 14)],
              ),
            ),
          ),
          const SizedBox(height: 20),
          Card(
            margin: EdgeInsets.zero,
            color: pal.surface,
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  box(160, 16),
                  const SizedBox(height: 12),
                  box(double.infinity, 14),
                  const SizedBox(height: 8),
                  box(double.infinity, 14),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  String? _sectionIdForRecentEdit(String col, AdminDoc doc) {
    for (final c in adminCollections) {
      if (c.name == col && c.matches(doc.data)) {
        return c.id == 'entries' ? 'categories' : c.id;
      }
    }
    if (col == donationsCollectionDef.name &&
        donationsCollectionDef.matches(doc.data) &&
        widget.role == AdminRoles.owner) {
      return donationsCollectionDef.id;
    }
    return null;
  }

  Widget _buildRecentEdits(
    BuildContext context,
    List<(String, AdminDoc)> edited, {
    required bool collectionsReady,
    required bool hasError,
  }) {
    if (edited.isNotEmpty) {
      final items = edited.take(8).toList(growable: false);
      return Card(
        margin: EdgeInsets.zero,
        child: Column(children: [
          for (var i = 0; i < items.length; i++) ...[
            if (i > 0) const Divider(height: 1),
            Builder(
              builder: (context) {
                final e = items[i];
                final targetId = _sectionIdForRecentEdit(e.$1, e.$2);
                return ListTile(
                  key: ValueKey('recent-edit-${e.$1}-${e.$2.id}'),
                  minTileHeight: 48,
                  leading: Icon(adminIcon(_iconFor(e.$1)), color: context.pal.primary),
                  title: Text(_titleOf(e.$2), overflow: TextOverflow.ellipsis),
                  subtitle: Text(
                    context.tr('updatedBy', {'t': ltrIsolate(fmtDateTime(e.$2.updatedAt!)), 'u': ltrIsolate(e.$2.updatedBy)}),
                  ),
                  trailing: targetId == null ? null : const Icon(Icons.chevron_right),
                  onTap: targetId == null ? null : () => widget.onOpen(targetId),
                );
              },
            ),
          ],
        ]),
      );
    }
    if (!collectionsReady && !hasError) {
      return const Card(
        key: ValueKey('recent-edits-loading'),
        margin: EdgeInsets.zero,
        child: Padding(
          padding: EdgeInsets.all(14),
          child: LinearProgressIndicator(),
        ),
      );
    }
    if (hasError) {
      return Text(context.tr('attentionLoadError'), style: TextStyle(color: context.pal.muted));
    }
    return Text(context.tr('noRecentEdits'), style: TextStyle(color: context.pal.muted));
  }

  Widget _attentionTile(BuildContext context, AttentionItem item, void Function(String) onOpen, {String? subtitle}) {
    final (IconData icon, Color color, String label) = switch (item.kind) {
      AttentionKind.newMessages => (
          Icons.mail_outline,
          context.pal.alert,
          context.tr('att_newMessages', {'n': item.countLabel}),
        ),
      AttentionKind.expiringAlerts => (
          Icons.campaign_outlined,
          context.pal.goldText,
          context.tr('att_expiringAlerts', {'n': '${item.count}'}),
        ),
      AttentionKind.unconfirmedData => (
          Icons.fact_check_outlined,
          context.pal.goldText,
          context.tr('att_unconfirmedData', {'n': '${item.count}'}),
        ),
      AttentionKind.streamWithoutLink => (
          Icons.live_tv_outlined,
          context.pal.alert,
          context.tr('att_streamWithoutLink'),
        ),
      AttentionKind.missingEnglish => (
          Icons.translate_outlined,
          context.pal.primary,
          context.tr('att_missingEnglish', {'n': '${item.count}'}),
        ),
    };
    return ListTile(
      key: ValueKey('attention-${item.kind.name}'),
      leading: Icon(icon, color: color),
      title: Text(label, style: const TextStyle(fontWeight: FontWeight.w600)),
      subtitle: subtitle == null ? null : Text(subtitle, style: TextStyle(color: context.pal.muted, fontSize: 12)),
      trailing: const Icon(Icons.chevron_right),
      onTap: () => onOpen(item.targetScreenId),
    );
  }

  static int _countActiveAlerts(List<Alert> alerts, DateTime now) =>
      alerts.where((a) => a.visible && isAlertVisible(a, now)).length;

  static String? _formatInboxBadge(int unread, {required bool capped}) {
    if (unread <= 0) return null;
    if (unread > 50) return '50+';
    return capped ? '$unread+' : '$unread';
  }

  Map<String, _TaskBadge> _buildTaskBadges(BuildContext context, _OverviewTaskState state) {
    final pal = context.pal;
    final badges = <String, _TaskBadge>{};
    if (state.features.today.liveOn(state.now)) {
      badges['live'] = _TaskBadge(
        key: const ValueKey('task-live-badge'),
        text: context.tr('overviewTaskLiveOn'),
        background: pal.live,
        foreground: pal.onLive,
      );
    }
    final activeAlerts = _countActiveAlerts(state.alerts, state.now);
    if (activeAlerts > 0) {
      badges['alerts'] = _TaskBadge(
        key: const ValueKey('task-alerts-badge'),
        text: '$activeAlerts',
        semanticsLabel: context.tr('overviewTaskAlertsActive', {'n': '$activeAlerts'}),
        background: pal.alert,
        foreground: pal.onAlert,
        ltr: true,
      );
    }
    if (state.features.showHomeBlock(HomeBlocks.banner)) {
      badges['banner'] = _TaskBadge(
        key: const ValueKey('task-banner-badge'),
        text: context.tr('overviewTaskBannerOn'),
        background: pal.onPrimary,
        foreground: pal.primary,
      );
    }
    final inboxBadge = _formatInboxBadge(state.newMessages, capped: state.newMessagesCapped);
    if (inboxBadge != null) {
      badges['inbox'] = _TaskBadge(
        key: const ValueKey('task-inbox-badge'),
        text: inboxBadge,
        semanticsLabel: context.tr('overviewTaskInboxUnread', {'n': inboxBadge}),
        background: pal.alert,
        foreground: pal.onAlert,
        ltr: true,
      );
    }
    return badges;
  }

  Widget _buildQuickTasks(BuildContext context, _OverviewTaskState state) {
    final onOpen = widget.onOpen;
    final badges = _buildTaskBadges(context, state);
    final tasks = <_OverviewTaskSpec>[
      _OverviewTaskSpec(const ValueKey('task-live'), Icons.live_tv_outlined, context.tr('task_live'), () => onOpen('today'), badges['live']),
      _OverviewTaskSpec(const ValueKey('task-alerts'), Icons.notification_important_outlined, context.tr('task_alerts'), () => onOpen('alerts'), badges['alerts']),
      _OverviewTaskSpec(const ValueKey('task-banner'), Icons.announcement_outlined, context.tr('task_banner'), () => onOpen('banner'), badges['banner']),
      _OverviewTaskSpec(const ValueKey('task-schedules'), Icons.access_time_outlined, context.tr('task_schedules'), () => onOpen('liturgies')),
      _OverviewTaskSpec(const ValueKey('task-announcement'), Icons.campaign_outlined, context.tr('task_announcement'), () => onOpen('app')),
      _OverviewTaskSpec(const ValueKey('task-inbox'), Icons.mark_email_unread_outlined, context.tr('task_inbox'), () => onOpen('messages'), badges['inbox']),
      _OverviewTaskSpec(const ValueKey('task-service'), Icons.volunteer_activism_outlined, context.tr('task_service'), () => onOpen('facilities')),
      _OverviewTaskSpec(const ValueKey('task-priest'), Icons.person_add_alt_1_outlined, context.tr('task_priest'), () => onOpen('priests')),
      if (widget.role == AdminRoles.owner)
        _OverviewTaskSpec(const ValueKey('task-donations'), Icons.card_giftcard_outlined, context.tr('task_donations'), () => onOpen('donations')),
    ];

    return LayoutBuilder(
      key: const ValueKey('quick-tasks'),
      builder: (context, constraints) {
        final cols = constraints.maxWidth >= 760
            ? 3
            : (constraints.maxWidth >= 420 ? 2 : 1);
        final rows = <Widget>[];
        for (var i = 0; i < tasks.length; i += cols) {
          if (rows.isNotEmpty) rows.add(const SizedBox(height: 10));
          final rowChildren = <Widget>[];
          for (var j = 0; j < cols; j++) {
            if (j > 0) rowChildren.add(const SizedBox(width: 10));
            final idx = i + j;
            if (idx < tasks.length) {
              rowChildren.add(Expanded(child: _taskCard(context, tasks[idx])));
            } else {
              rowChildren.add(const Expanded(child: SizedBox.shrink()));
            }
          }
          rows.add(
            IntrinsicHeight(
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: rowChildren,
              ),
            ),
          );
        }
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: rows,
        );
      },
    );
  }

  Widget _taskCard(BuildContext context, _OverviewTaskSpec spec) {
    final pal = context.pal;
    final borderRadius = BorderRadius.circular(14);
    return Material(
      color: pal.surface,
      shape: RoundedRectangleBorder(
        borderRadius: borderRadius,
        side: BorderSide(color: pal.hairline),
      ),
      clipBehavior: Clip.antiAlias,
      child: Semantics(
        button: true,
        enabled: true,
        child: InkWell(
          key: spec.key,
          borderRadius: borderRadius,
          onTap: spec.onTap,
          child: ConstrainedBox(
            constraints: const BoxConstraints(minWidth: 48, minHeight: 56),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
              child: Row(
                children: [
                  Container(
                    width: 36,
                    height: 36,
                    decoration: BoxDecoration(
                      color: pal.primary.withValues(alpha: 0.1),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Icon(spec.icon, size: 20, color: pal.primary),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: spec.badge == null
                        ? Text(
                            spec.label,
                            style: TextStyle(
                              fontWeight: FontWeight.w700,
                              color: pal.ink,
                              fontSize: 14,
                            ),
                          )
                        : Wrap(
                            spacing: 8,
                            runSpacing: 4,
                            crossAxisAlignment: WrapCrossAlignment.center,
                            alignment: WrapAlignment.spaceBetween,
                            children: [
                              Text(
                                spec.label,
                                style: TextStyle(
                                  fontWeight: FontWeight.w700,
                                  color: pal.ink,
                                  fontSize: 14,
                                ),
                              ),
                              _taskBadge(spec.badge!),
                            ],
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

  Widget _taskBadge(_TaskBadge badge) => Container(
        key: badge.key,
        padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
        decoration: BoxDecoration(
          color: badge.background,
          borderRadius: BorderRadius.circular(12),
        ),
        child: Text(
          badge.text,
          textDirection: badge.ltr ? TextDirection.ltr : null,
          semanticsLabel: badge.semanticsLabel,
          style: TextStyle(
            color: badge.foreground,
            fontSize: 12,
            fontWeight: FontWeight.w800,
          ),
        ),
      );

  static String _iconFor(String col) {
    for (final c in adminCollections) {
      if (c.name == col) return c.icon;
    }
    return 'list';
  }

  static String _titleOf(AdminDoc d) {
    for (final k in ['titleAr', 'nameAr', 'name', 'titleEn', 'nameEn']) {
      final v = d.data[k];
      if (v is String && v.isNotEmpty) return v;
    }
    return d.id;
  }
}

class _OverviewTaskState {
  final FeatureSettings features;
  final List<Alert> alerts;
  final int newMessages;
  final bool newMessagesCapped;
  final DateTime now;

  const _OverviewTaskState({
    required this.features,
    required this.alerts,
    required this.newMessages,
    required this.newMessagesCapped,
    required this.now,
  });
}

class _TaskBadge {
  final Key key;
  final String text;
  final String? semanticsLabel;
  final Color background;
  final Color foreground;
  final bool ltr;

  const _TaskBadge({
    required this.key,
    required this.text,
    this.semanticsLabel,
    required this.background,
    required this.foreground,
    this.ltr = false,
  });
}

class _OverviewTaskSpec {
  final Key key;
  final IconData icon;
  final String label;
  final VoidCallback onTap;
  final _TaskBadge? badge;

  const _OverviewTaskSpec(this.key, this.icon, this.label, this.onTap, [this.badge]);
}

IconData adminIcon(String name) => switch (name) {
      'alerts' => Icons.campaign_outlined,
      'seasons' => Icons.event_note_outlined,
      'liturgies' => Icons.access_time_outlined,
      'meetings' => Icons.school_outlined,
      'services' => Icons.volunteer_activism_outlined,
      'activities' => Icons.groups_outlined,
      'priests' => Icons.person_outline,
      'departed' => Icons.local_florist_outlined,
      'saints' => Icons.auto_awesome_outlined,
      'milestones' => Icons.history_edu_outlined,
      'categories' => Icons.category_outlined,
      'entries' => Icons.view_list_outlined,
      'pages' => Icons.article_outlined,
      'donations' => Icons.card_giftcard_outlined,
      'contactCats' => Icons.forum_outlined,
      _ => Icons.list_alt,
    };

/// A settings document as a form: settings/church by default, also
/// settings/assistant (ADR-029). A newer stored version replaces the form only
/// when it has no unsaved edits; otherwise a banner offers a reload.
class ChurchInfoScreen extends StatefulWidget {
  final AdminBackend repo;
  final DocDef doc;

  /// Optional widget above the form (e.g. the assistant's status card).
  final Widget? header;

  /// Whether to render the screen title and one-line help header (P2-19).
  final bool showHeader;

  /// Whether the signed-in admin holds the `owner` role (#160).
  final bool isOwner;

  /// Optional clock override for deterministic phase evaluation in tests.
  final DateTime Function()? now;

  const ChurchInfoScreen({
    super.key,
    required this.repo,
    this.doc = churchInfoDoc,
    this.header,
    this.showHeader = true,
    this.isOwner = true,
    this.now,
  });

  @override
  State<ChurchInfoScreen> createState() => _ChurchInfoScreenState();
}

class _ChurchInfoScreenState extends State<ChurchInfoScreen> {
  static const _maxPhaseDelay = Duration(days: 1);
  late Stream<AdminDoc?> _stream = widget.repo.watchDoc(widget.doc.path);
  StreamSubscription<AdminDoc?>? _featuresSub;
  Timer? _phaseTimer;
  DateTime? _phaseTarget;
  bool _englishEnabled = true;

  void _cancelPhaseTimer() {
    _phaseTimer?.cancel();
    _phaseTimer = null;
    _phaseTarget = null;
  }

  DateTime? _nextBannerBoundary(SeasonPreset? stagedLive, TodaySettings effectiveToday, DateTime now) {
    if (stagedLive == null) return null;
    DateTime? earliest;
    void consider(DateTime? target) {
      if (target == null || !now.isBefore(target)) return;
      final utc = target.toUtc();
      if (earliest == null || utc.isBefore(earliest!)) earliest = utc;
    }

    final phase = stagedLive.phaseAt(now);
    if (phase == SeasonPresetPhase.beforeStart) {
      consider(stagedLive.startsAt);
      consider(stagedLive.endsAt);
    } else if (phase == SeasonPresetPhase.running) {
      consider(stagedLive.endsAt);
      if (effectiveToday.liveEnabled) consider(effectiveToday.liveEndsAt);
    }
    return earliest;
  }

  void _schedulePhaseRebuild(SeasonPreset? stagedLive, TodaySettings effectiveToday, DateTime now) {
    final next = _nextBannerBoundary(stagedLive, effectiveToday, now);
    if (next == _phaseTarget) return;
    _cancelPhaseTimer();
    if (next == null) return;
    _phaseTarget = next;
    final rawDelay = next.difference(now) + const Duration(milliseconds: 50);
    final delay = rawDelay > _maxPhaseDelay ? _maxPhaseDelay : rawDelay;
    _phaseTimer = Timer(delay, () {
      if (!mounted) return;
      _phaseTarget = null;
      setState(() {});
    });
  }

  @override
  void initState() {
    super.initState();
    _bindFeatures();
  }

  void _bindFeatures() {
    _featuresSub?.cancel();
    _featuresSub = null;
    _englishEnabled = true;
    if (widget.doc.path == 'settings/features') return;
    _featuresSub = widget.repo.watchDoc('settings/features').listen(
      (d) {
        if (!mounted) return;
        final next = FeatureSettings.fromMap(d?.data).englishEnabled;
        if (next != _englishEnabled) setState(() => _englishEnabled = next);
      },
      onError: (_) {},
    );
  }

  @override
  void didUpdateWidget(covariant ChurchInfoScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    // A different backend or document definition: re-bind the stream and
    // rebuild the form from it. Two definitions may share a path with
    // different fields (settings/features: today vs season settings), and
    // DocEditor builds its per-field state only once.
    if (widget.repo != oldWidget.repo ||
        widget.doc.path != oldWidget.doc.path ||
        !identical(widget.doc, oldWidget.doc)) {
      _cancelPhaseTimer();
      _stream = widget.repo.watchDoc(widget.doc.path);
      _shown = null;
      _loaded = false;
      _editorKey = GlobalKey<DocEditorState>();
      _bindFeatures();
    }
  }

  @override
  void dispose() {
    _cancelPhaseTimer();
    _featuresSub?.cancel();
    super.dispose();
  }

  GlobalKey<DocEditorState> _editorKey = GlobalKey<DocEditorState>();
  AdminDoc? _shown;
  bool _loaded = false;

  void _retry() {
    _cancelPhaseTimer();
    setState(() {
      _stream = widget.repo.watchDoc(widget.doc.path);
      _shown = null;
      _loaded = false;
      _editorKey = GlobalKey<DocEditorState>();
    });
    _bindFeatures();
  }

  @override
  Widget build(BuildContext context) {
    registerAdminStrings();
    return StreamBuilder<AdminDoc?>(
      // A new stream (another backend) gets a fresh StreamBuilder: a reused one
      // keeps the old backend's last snapshot while waiting, and that stale
      // document would then be marked as loaded.
      key: ObjectKey(_stream),
      stream: _stream,
      builder: (context, snap) {
        if (snap.hasError) {
          final errView = AdminStreamErrorView(
            error: snap.error!,
            stackTrace: snap.stackTrace,
            section: 'admin_doc',
            source: widget.doc.path,
            onRetry: _retry,
          );
          if (widget.header == null) return errView;
          return ListView(
            padding: const EdgeInsets.all(16),
            children: [
              widget.header!,
              const SizedBox(height: 12),
              errView,
            ],
          );
        }
        if (!snap.hasData && snap.connectionState == ConnectionState.waiting) {
          final loadingCard = Center(
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 440),
                child: PosterStateCard.loading(semanticLabel: context.tr('loading')),
              ),
            ),
          );
          if (widget.header == null) return loadingCard;
          return ListView(
            padding: const EdgeInsets.all(16),
            children: [
              widget.header!,
              const SizedBox(height: 12),
              loadingCard,
            ],
          );
        }
        final latest = snap.data;
        final changed = !_loaded || latest?.updatedAt != _shown?.updatedAt || (latest == null) != (_shown == null);
        final editor = _editorKey.currentState;
        final saving = editor?.saving ?? false;
        final reverting = editor?.reverting ?? false;
        final dirty = editor?.dirty ?? false;
        final locked = editor?.isBusy ?? false;
        final echo = _loaded &&
            editor != null &&
            isEchoOfEditor(_shown?.data ?? const {}, latest?.data, editor.collectForEcho(stored: _shown?.data));
        if (changed && (!dirty && !saving && !reverting || echo)) {
          // The snapshot of our own save (only metadata or the values the form
          // already holds changed) keeps the form and its scroll position.
          if (_loaded && !echo) _editorKey = GlobalKey<DocEditorState>();
          _shown = latest;
          _loaded = true;
        }
        final stale = changed && (dirty || saving) && !echo;
        final doc = _shown;
        final englishEnabled = widget.doc.path == 'settings/features'
            ? FeatureSettings.fromMap(doc?.data).englishEnabled
            : _englishEnabled;
        final title = widget.showHeader ? context.pick(widget.doc.labelAr, widget.doc.labelEn) : '';
        final help = widget.showHeader ? context.pick(widget.doc.helpAr, widget.doc.helpEn) : '';
        final stagedPreset = identical(widget.doc, todaySettingsDoc) ? SeasonPreset.fromMap(doc?.data['seasonPreset']) : null;
        final stagedLive = stagedPreset != null &&
                stagedPreset.isStaged &&
                (stagedPreset.stagedLiveUrl.isNotEmpty || stagedPreset.stagedLiveEndsAt != null)
            ? stagedPreset
            : null;
        final nowInstant = widget.now?.call() ?? DateTime.now();
        final stagedPhase = stagedLive?.phaseAt(nowInstant);
        final effectiveToday = stagedLive == null
            ? const TodaySettings()
            : FeatureSettings.fromMap(doc?.data).effectiveAt(nowInstant).today;
        final broadcastActive = effectiveToday.liveOn(nowInstant);
        _schedulePhaseRebuild(stagedLive, effectiveToday, nowInstant);
        final headerItems = <Widget>[
          if (widget.header != null) widget.header!,
          if (stale)
            AdminStaleDocBanner(
              locked: locked,
              onReload: () {
                if (_editorKey.currentState?.isBusy ?? false) return;
                setState(() {
                  _shown = latest;
                  _editorKey = GlobalKey<DocEditorState>();
                });
              },
            ),
          if (doc != null)
            Container(
              width: double.infinity,
              decoration: BoxDecoration(
                color: context.pal.surfaceAlt,
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: context.pal.ornament.withValues(alpha: 0.25)),
              ),
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
              child: AdminFreshnessStamp(
                key: ValueKey('doc-freshness-${widget.doc.path}'),
                updatedAt: doc.updatedAt,
                updatedBy: doc.updatedBy,
                fontSize: 12,
              ),
            ),
          if (stagedLive != null && stagedPhase != null && stagedPhase != SeasonPresetPhase.expired)
            _buildStagedLiveBanner(context, stagedLive, stagedPhase, broadcastActive: broadcastActive),
        ];
        return DocEditor(
          key: _editorKey,
          title: widget.showHeader ? title : '',
          help: widget.showHeader ? help : '',
          header: headerItems.isEmpty
              ? null
              : Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    for (var i = 0; i < headerItems.length; i++) ...[
                      if (i > 0) const SizedBox(height: 10),
                      headerItems[i],
                    ],
                  ],
                ),
          fields: widget.doc.fields,
          data: doc?.data ?? const {},
          popOnSave: false,
          englishEnabled: englishEnabled,
          confirmSave: identical(widget.doc, churchInfoDoc) || identical(widget.doc, todaySettingsDoc),
          repo: widget.repo,
          revisionPath: widget.doc.path,
          docExists: doc != null,
          isOwner: widget.isOwner,
          // ADR-141 Night-2: manual live edits clear the staged copy
          // inside DocEditor, before its diff, confirmation and revision.
          transformSaveData: identical(widget.doc, todaySettingsDoc)
              ? (data, stored) => todaySaveWithStagedLiveCleared(data, stored, now: widget.now?.call())
              : null,
          extraSaveDiffRows: identical(widget.doc, todaySettingsDoc)
              ? (ctx, stored, transformed) => todayStagedLiveClearDiffRows(
                    stored,
                    transformed,
                    isAr: ctx.isAr,
                    tr: ctx.tr,
                  )
              : null,
          onSave: (data) => widget.repo.saveDoc(widget.doc.path, data),
          onSaveFresh: (data, expectedUpdatedAt) => widget.repo.saveDocFresh(
            widget.doc.path,
            data,
            expectedUpdatedAt: expectedUpdatedAt,
            allowCreate: doc == null,
          ),
          onSaveFreshBatch: (chunks, expectedUpdatedAt, revision) => widget.repo.saveFreshWithRevision(
            widget.doc.path,
            chunks,
            expectedUpdatedAt: expectedUpdatedAt,
            allowCreate: doc == null,
            revision: revision,
          ),
          onClean: () {
            if (mounted) setState(() {});
          },
          onBusyChanged: () {
            if (mounted) setState(() {});
          },
        );
      },
    );
  }

  Widget _buildStagedLiveBanner(
    BuildContext context,
    SeasonPreset preset,
    SeasonPresetPhase phase, {
    required bool broadcastActive,
  }) {
    if (phase == SeasonPresetPhase.running) {
      return _buildRunningStagedLiveBanner(context, preset, broadcastActive: broadcastActive);
    }
    final pal = context.pal;
    final hasUrl = preset.stagedLiveUrl.isNotEmpty;
    final endInstant = preset.stagedLiveEndsAt;
    return Container(
      key: const Key('today-staged-live-banner'),
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: pal.ornament.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: pal.ornament.withValues(alpha: 0.35)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(Icons.live_tv_outlined, color: pal.primary, size: 20),
          const SizedBox(width: 8),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  context.tr('todayStagedLiveBanner'),
                  style: TextStyle(color: pal.ink, fontSize: 13),
                ),
                if (hasUrl) ...[
                  const SizedBox(height: 6),
                  _buildStagedLiveMetaRow(
                    context,
                    icon: Icons.link,
                    text: ltrIsolate(preset.stagedLiveUrl),
                    ltr: true,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    fontWeight: FontWeight.w500,
                  ),
                ],
                if (endInstant != null) ...[
                  const SizedBox(height: 3),
                  _buildStagedLiveMetaRow(
                    context,
                    icon: Icons.timer_outlined,
                    text: context.tr(
                      'todayStagedLiveRunningEnds',
                      {
                        't': context.isAr
                            ? formatDateTime(endInstant, arabic: true)
                            : ltrIsolate(formatDateTime(endInstant, arabic: false)),
                      },
                    ),
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildStagedLiveMetaRow(
    BuildContext context, {
    required IconData icon,
    required String text,
    bool ltr = false,
    int? maxLines,
    TextOverflow? overflow,
    FontWeight? fontWeight,
  }) =>
      Row(
        children: [
          Icon(icon, size: 16, color: context.pal.muted),
          const SizedBox(width: 6),
          Expanded(
            child: Text(
              text,
              textDirection: ltr ? TextDirection.ltr : null,
              maxLines: maxLines,
              overflow: overflow,
              style: TextStyle(color: context.pal.ink, fontSize: 13.5, fontWeight: fontWeight),
            ),
          ),
        ],
      );

  Widget _buildRunningStagedLiveBanner(BuildContext context, SeasonPreset preset, {required bool broadcastActive}) {
    final pal = context.pal;
    final seasonLabel = preset.seasonKey.isEmpty ? null : context.trOrNull('opt_${preset.seasonKey}');
    final titleKey = broadcastActive ? 'todayStagedLiveRunningTitle' : 'todayStagedLiveConfiguredTitle';
    final warnKey = broadcastActive ? 'todayStagedLiveRunningWarn' : 'todayStagedLiveConfiguredWarn';
    final heading = seasonLabel == null ? context.tr(titleKey) : '${context.tr(titleKey)} · $seasonLabel';
    return Container(
      key: const Key('today-staged-live-banner'),
      width: double.infinity,
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: pal.ornament.withValues(alpha: 0.14),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: pal.ornament.withValues(alpha: 0.4)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Container(
                width: 36,
                height: 36,
                decoration: BoxDecoration(
                  color: pal.surface,
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(color: pal.hairline),
                ),
                alignment: Alignment.center,
                child: Icon(broadcastActive ? Icons.sensors : Icons.live_tv_outlined, color: pal.primary, size: 20),
              ),
              const SizedBox(width: 10),
              Expanded(child: _buildRunningStagedLiveMeta(context, heading, preset, broadcastActive: broadcastActive)),
            ],
          ),
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 10),
            child: Divider(height: 1, color: pal.ornament.withValues(alpha: 0.35)),
          ),
          Text(
            context.tr(warnKey),
            style: TextStyle(color: pal.primary, fontSize: 12.5, height: 1.45),
          ),
        ],
      ),
    );
  }

  Widget _buildRunningStagedLiveMeta(
    BuildContext context,
    String heading,
    SeasonPreset preset, {
    required bool broadcastActive,
  }) {
    final pal = context.pal;
    final hasUrl = preset.stagedLiveUrl.isNotEmpty;
    final endInstant = preset.stagedLiveEndsAt;
    final urlFallbackKey = broadcastActive ? 'todayStagedLiveRunningUrlSet' : 'todayStagedLiveConfiguredUrlSet';
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(heading, style: TextStyle(color: pal.primary, fontSize: 15, fontWeight: FontWeight.w700)),
        const SizedBox(height: 4),
        _buildStagedLiveMetaRow(
          context,
          icon: Icons.link,
          text: hasUrl ? ltrIsolate(preset.stagedLiveUrl) : context.tr(urlFallbackKey),
          ltr: hasUrl,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          fontWeight: FontWeight.w500,
        ),
        if (endInstant != null) ...[
          const SizedBox(height: 3),
          _buildStagedLiveMetaRow(
            context,
            icon: Icons.timer_outlined,
            text: context.tr(
              'todayStagedLiveRunningEnds',
              {
                't': context.isAr
                    ? formatDateTime(endInstant, arabic: true)
                    : ltrIsolate(formatDateTime(endInstant, arabic: false)),
              },
            ),
          ),
        ],
      ],
    );
  }
}

/// Client-side search predicate for [MessagesScreen]: matches name,
/// normalized phone digits, message text, notes, email, dates (`preferredDate`
/// and Cairo `createdAt`), and category/subtype labels.
bool messageMatchesQuery(
  AdminDoc d,
  ContactSettings cfg,
  String query, {
  String anonymousLabel = '',
  String otherLabel = '',
}) {
  final q = normalizeDigits(query).trim().toLowerCase();
  if (q.isEmpty) return true;
  final m = d.data;
  final anonymous = m['anonymous'] == true;
  final phone = (m['phone'] ?? '').toString();
  final normPhone = normalizeDigits(phone).replaceAll(RegExp(r'[\s\-().]'), '');
  final egPhone = normalizeEgyptianPhone(phone) ?? '';
  final catKey = m['category'] is String ? m['category'] as String : null;
  final cat = cfg.bySlot(catKey ?? 'c1');
  final sub = cat?.subtype('${m['bookingType'] ?? ''}');
  final created = m['createdAt'];

  final preferredTime = (m['preferredTime'] ?? '').toString().trim();
  final parts = <String>[
    if (anonymous) ...[anonymousLabel, 'anonymous', 'مجهول'] else '${m['name'] ?? ''}',
    phone,
    normPhone,
    egPhone,
    '${m['email'] ?? ''}',
    '${m['message'] ?? ''}',
    '${m['adminNotes'] ?? ''}',
    '${m['preferredDate'] ?? ''}',
    preferredTime,
    if (parseHm(preferredTime) != null) ...[formatTimeArabic(preferredTime), formatTimeLatin(preferredTime)],
    '${m['deceasedName'] ?? ''}',
    '${m['kind'] ?? ''}',
    if (created is DateTime) ...[fmtDateTime(created), fmtDate(created)],
    if (catKey != null)
      if (cat != null) ...[cat.labelAr, cat.labelEn] else otherLabel,
    if (sub != null) ...[sub.labelAr, sub.labelEn] else '${m['bookingType'] ?? ''}',
  ];
  final haystack = normalizeDigits(parts.join(' ')).toLowerCase();
  if (haystack.contains(q)) return true;
  final qDigits = q.replaceAll(RegExp(r'[\s\-().]'), '');
  if (qDigits.isNotEmpty &&
      RegExp(r'^[+\d]+$').hasMatch(qDigits) &&
      (normPhone.toLowerCase().contains(qDigits) || egPhone.contains(qDigits))) {
    return true;
  }
  return false;
}

/// contact_messages inbox: read, mark handled, delete.
/// Contact inbox (ADR-028): one box per contact category (plus "Other" for
/// messages of a deleted type and the separate anonymous box), open / done
/// filters, booking status (new → contacted → confirmed / declined) and
/// internal notes.
class MessagesScreen extends StatefulWidget {
  final AdminBackend repo;
  const MessagesScreen({super.key, required this.repo});

  @override
  State<MessagesScreen> createState() => _MessagesScreenState();
}

class _MessagesScreenState extends State<MessagesScreen> {
  final _search = TextEditingController();
  final AdminActionGuard _actionGuard = AdminActionGuard();
  String _filter = 'new';
  String _box = 'all';
  late final AdminSelectionController _selection = AdminSelectionController(
    onChanged: () {
      if (mounted) setState(() {});
    },
    isMounted: () => mounted,
    isBlocked: () => _actionGuard.isAnyBusy,
  );

  void _onGuardChanged() {
    if (mounted) setState(() {});
  }

  @override
  void initState() {
    super.initState();
    _actionGuard.addListener(_onGuardChanged);
  }
  late final _undo = SoftDeleteUndo(
    isMounted: () => mounted,
    onChanged: () {
      if (mounted) setState(() {});
    },
    removeMedia: false,
  );
  static const _messagesDef = CollectionDef('contact_messages', '', '', [], []);
  MessagesFeed? _sharedFeed;
  MessagesFeed? _ownedFeed;
  late Stream<AdminDoc?> _config = widget.repo.watchDoc('settings/contact');
  ContactSettings _latestCfg = ContactSettings.defaults;
  Stream<List<AdminDoc>>? _deletedStream;
  int _deletedLimit = MessagesFeed.pageSize;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final shared = MessagesFeedScope.maybeOf(context);
    if (!identical(shared, _sharedFeed)) {
      _sharedFeed = shared;
      if (shared != null) {
        _ownedFeed?.dispose();
        _ownedFeed = null;
      } else {
        _ownedFeed ??= MessagesFeed(widget.repo);
      }
    } else if (shared == null && _ownedFeed == null) {
      _ownedFeed = MessagesFeed(widget.repo);
    }
    (_sharedFeed ?? _ownedFeed)?.ensureLatestSubscribed();
  }

  @override
  void dispose() {
    _actionGuard.removeListener(_onGuardChanged);
    _actionGuard.dispose();
    _search.dispose();
    _selection.dispose();
    _ownedFeed?.dispose();
    _ownedFeed = null;
    _undo.dispose();
    super.dispose();
  }

  @override
  void didUpdateWidget(covariant MessagesScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    // A different backend: re-bind the streams.
    if (widget.repo != oldWidget.repo) {
      _selection.reset();
      _undo.clearTransitionState();
      _config = widget.repo.watchDoc('settings/contact');
      _deletedLimit = MessagesFeed.pageSize;
      _deletedStream = _filter == 'deleted'
          ? widget.repo.watchDeleted('contact_messages', limit: _deletedLimit)
          : null;
      if (_sharedFeed == null) {
        _ownedFeed?.dispose();
        _ownedFeed = MessagesFeed(widget.repo)..ensureLatestSubscribed();
      }
    }
  }

  void _setFilter(String filter) {
    setState(() {
      _filter = filter;
      if (filter == 'deleted') {
        _deletedStream ??= widget.repo.watchDeleted('contact_messages', limit: _deletedLimit);
        if (_selection.active) _selection.leaveSelection();
      } else {
        _deletedStream = null;
        _deletedLimit = MessagesFeed.pageSize;
      }
    });
  }

  void _loadMoreDeleted() {
    setState(() {
      _deletedLimit += MessagesFeed.pageSize;
      _deletedStream = widget.repo.watchDeleted('contact_messages', limit: _deletedLimit);
    });
  }

  void _retryDeleted() {
    setState(() {
      _deletedStream = widget.repo.watchDeleted('contact_messages', limit: _deletedLimit);
    });
  }

  @override
  Widget build(BuildContext context) {
    registerAdminStrings();
    final feed = _sharedFeed ?? _ownedFeed!;
    return Scaffold(
      backgroundColor: context.pal.background,
      body: StreamBuilder<AdminDoc?>(
        key: ObjectKey(_config),
        stream: _config,
        builder: (context, cfgSnap) {
          // Missing doc, still loading or unreadable: the code defaults.
          final cfg = ContactSettings.fromMap(cfgSnap.data?.data);
          _latestCfg = cfg;
          return ListenableBuilder(
            key: ObjectKey(feed),
            listenable: feed,
            builder: (context, _) {
              if (!feed.hasData && feed.hasError) {
                return AdminStreamErrorView(
                  error: feed.error!,
                  stackTrace: feed.errorStackTrace,
                  section: 'admin_messages',
                  source: 'messages_feed',
                  onRetry: feed.retry,
                );
              }
              if (!feed.hasData) return const Center(child: CircularProgressIndicator());
              if (_filter == 'deleted') {
                final deletedStream =
                    _deletedStream ??= widget.repo.watchDeleted('contact_messages', limit: _deletedLimit);
                return StreamBuilder<List<AdminDoc>>(
                  key: ObjectKey(deletedStream),
                  stream: deletedStream,
                  builder: (context, delSnap) {
                    if (!delSnap.hasData && delSnap.hasError) {
                      return AdminStreamErrorView(
                        error: delSnap.error!,
                        stackTrace: delSnap.stackTrace,
                        section: 'admin_messages',
                        source: 'deleted_messages_stream',
                        onRetry: _retryDeleted,
                      );
                    }
                    return _body(
                      context,
                      cfg,
                      feed.docs!,
                      feed,
                      deletedDocs: delSnap.data,
                      deletedLoading: !delSnap.hasData,
                    );
                  },
                );
              }
              return _body(context, cfg, feed.docs!, feed);
            },
          );
        },
      ),
    );
  }

  List<AdminDoc> _sortedVisible(List<AdminDoc> source) {
    final visible = source.where(_undo.isVisible).toList();
    visible.sort((a, b) {
      final ta = a.data['createdAt'], tb = b.data['createdAt'];
      if (ta is DateTime && tb is DateTime) return tb.compareTo(ta);
      return ta is DateTime ? -1 : (tb is DateTime ? 1 : 0);
    });
    return visible;
  }

  Widget _body(
    BuildContext context,
    ContactSettings cfg,
    List<AdminDoc> docs,
    MessagesFeed feed, {
    List<AdminDoc>? deletedDocs,
    bool deletedLoading = false,
  }) {
    final openDocs = feed.openDocs ?? const <AdminDoc>[];
    _undo.checkLazyPurge(widget.repo, _messagesDef, docs);
    if (deletedDocs != null) {
      _undo.checkLazyPurge(widget.repo, _messagesDef, deletedDocs);
    }
    final openVisible = _sortedVisible(openDocs);
    final latestVisible = _sortedVisible(docs);
    final trashCandidates = <String, AdminDoc>{
      for (final d in deletedDocs ?? const <AdminDoc>[]) d.id: d,
      for (final d in docs)
        if (_undo.isTrashed(d)) d.id: d,
      for (final d in openDocs)
        if (_undo.isTrashed(d)) d.id: d,
    };
    final trashed = trashCandidates.values.where(_undo.isTrashed).toList()
      ..sort((a, b) {
        final da = parseDate(a.data['deletedAt']);
        final db = parseDate(b.data['deletedAt']);
        if (da != null && db != null) {
          final c = db.compareTo(da);
          if (c != 0) return c;
        } else if (da != null || db != null) {
          return da != null ? -1 : 1;
        }
        return a.id.compareTo(b.id);
      });
    final trashedCount = trashed.length;
    final inTrash = _filter == 'deleted';
    final inOpen = _filter == 'new';
    final canLoadMore = inTrash
        ? (deletedDocs != null && deletedDocs.length >= _deletedLimit)
        : (inOpen ? feed.canLoadMoreOpen : feed.canLoadMore);
    final slots = {for (final c in cfg.categories) c.slot};
    String boxOf(AdminDoc d) {
      final b = inboxBoxOf(d.data);
      return b == 'anonymous' || slots.contains(b) ? b : 'other';
    }

    int open(String box) => openVisible.where((d) => (box == 'all' || boxOf(d) == box) && messageIsOpen(d.data)).length;
    final hasOther = openVisible.any((d) => boxOf(d) == 'other') ||
        latestVisible.any((d) => boxOf(d) == 'other') ||
        trashed.any((d) => boxOf(d) == 'other');
    final boxes = <(String, String)>[
      ('all', context.tr('msg_all')),
      for (final c in cfg.categories) (c.slot, context.pick(c.labelAr, c.labelEn)),
      ('anonymous', context.tr('inboxAnonymous')),
      if (hasOther) ('other', context.tr('otherCategory')),
    ];
    final box = boxes.any((b) => b.$1 == _box) ? _box : 'all';
    final anonymousLabel = context.tr('anonymousSender');
    final otherLabel = context.tr('otherCategory');
    final query = _search.text;
    final source = inTrash ? trashed : (inOpen ? openVisible : latestVisible);
    final list = source.where((d) {
      if (box != 'all' && boxOf(d) != box) return false;
      if (_filter == 'handled' && messageIsOpen(d.data)) return false;
      if (inOpen && !messageIsOpen(d.data)) return false;
      return messageMatchesQuery(
        d,
        cfg,
        query,
        anonymousLabel: anonymousLabel,
        otherLabel: otherLabel,
      );
    }).toList();
    Widget chip(String id, String label, bool selected, VoidCallback onTap, {Key? key}) => ChoiceChip(
          key: key,
          label: Text(label),
          selected: selected,
          showCheckmark: false,
          labelStyle: TextStyle(color: selected ? context.pal.onBar : context.pal.primary),
          onSelected: (_) => onTap(),
        );
    final activeLoadingMore = inOpen ? feed.loadingMoreOpen : feed.loadingMore;
    final activeError = inOpen ? feed.openError : feed.latestError;
    final onLoadMore = inTrash
        ? _loadMoreDeleted
        : (activeLoadingMore ? null : (inOpen ? feed.loadMoreOpen : feed.loadMore));
    Widget loadMoreSection() => Padding(
          padding: const EdgeInsets.fromLTRB(12, 8, 12, 32),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (!inTrash && activeError != null) ...[
                Text(
                  formatAdminError(activeError, isAr: context.isAr),
                  textAlign: TextAlign.center,
                  style: TextStyle(color: context.pal.alert),
                ),
                const SizedBox(height: 8),
              ],
              Center(
                child: OutlinedButton.icon(
                  key: const Key('messages-load-more'),
                  onPressed: onLoadMore,
                  icon: !inTrash && activeLoadingMore
                      ? const SizedBox(
                          width: 16,
                          height: 16,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.expand_more),
                  label: Text(context.tr('loadMore')),
                ),
              ),
            ],
          ),
        );
    final activeSelectedIds = _selection.activeSelectedIds(list.map((d) => d.id));
    final selectedDocs = [
      for (final d in list)
        if (activeSelectedIds.contains(d.id)) d,
    ];
    final disabledBulk = selectedDocs.isEmpty || _selection.busy || _actionGuard.isAnyBusy;
    final hasOpenSelected = selectedDocs.any((d) => bulkHandledStatusForMessage(d.data, settings: cfg) != null);
    final hasBookingSelected = selectedDocs.any((d) => isBookingMessage(d.data, settings: cfg));
    return BulkSelectionShell(
      active: _selection.active,
      onExit: _selection.exit,
      bar: _selection.active
          ? BulkSelectionBar(
              selectedCount: selectedDocs.length,
              totalCount: list.length,
              busy: _selection.busy || _actionGuard.isAnyBusy,
              selectAllFocusNode: _selection.selectAllFocusNode,
              onToggleSelectAll: () => _selection.toggleAll(list.map((d) => d.id)),
              onCancel: _selection.exit,
              actions: [
                OutlinedButton.icon(
                  key: const Key('bulk-mark-handled'),
                  style: OutlinedButton.styleFrom(
                    minimumSize: const Size(48, 48),
                    tapTargetSize: MaterialTapTargetSize.padded,
                  ),
                  onPressed: disabledBulk || !hasOpenSelected ? null : () => _bulkMarkHandled(context, cfg, selectedDocs),
                  icon: const Icon(Icons.check_circle_outline, size: 18),
                  label: Text(context.tr('markHandled')),
                ),
                if (hasBookingSelected)
                  OutlinedButton.icon(
                    key: const Key('bulk-booking-status'),
                    style: OutlinedButton.styleFrom(
                      minimumSize: const Size(48, 48),
                      tapTargetSize: MaterialTapTargetSize.padded,
                    ),
                    onPressed: disabledBulk
                        ? null
                        : () => _bulkChangeBookingStatus(context, [for (final d in selectedDocs) d.id]),
                    icon: const Icon(Icons.event_available_outlined, size: 18),
                    label: Text(context.tr('bookingStatus')),
                  ),
                OutlinedButton.icon(
                  key: const Key('bulk-delete'),
                  style: OutlinedButton.styleFrom(
                    foregroundColor: context.pal.alert,
                    minimumSize: const Size(48, 48),
                    tapTargetSize: MaterialTapTargetSize.padded,
                  ),
                  onPressed: disabledBulk ? null : () => _bulkDelete(context, selectedDocs),
                  icon: const Icon(Icons.delete_outline, size: 18),
                  label: Text(context.tr('delete')),
                ),
              ],
            )
          : null,
      child: CustomScrollView(
        slivers: [
          SliverToBoxAdapter(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                AdminScreenHeader(
                  title: context.tr('messagesTitle'),
                  help: context.tr('help_messages'),
                  padding: const EdgeInsets.fromLTRB(16, 16, 16, 4),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
                  child: Row(
                    children: [
                      Expanded(
                        child: AdminSearchField(
                          fieldKey: const Key('messages-search'),
                          clearButtonKey: const Key('messages-search-clear'),
                          controller: _search,
                          onChanged: (_) => setState(() {}),
                        ),
                      ),
                      if (!_selection.active) ...[
                        const SizedBox(width: 4),
                        BulkSelectButton(
                          key: const Key('messages-selectMode'),
                          onPressed: (!inTrash && list.isNotEmpty && !_selection.busy && !_actionGuard.isAnyBusy)
                              ? _selection.enter
                              : null,
                        ),
                      ],
                    ],
                  ),
                ),
                        Padding(
                          padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
                          child: Wrap(spacing: 6, runSpacing: 6, children: [
                            for (final b in boxes)
                              chip(b.$1, open(b.$1) > 0 ? '${b.$2} (${open(b.$1)})' : b.$2, box == b.$1,
                                  () => setState(() => _box = b.$1),
                                  key: ValueKey('box-${b.$1}')),
                          ]),
                        ),
                        Padding(
                          padding: const EdgeInsets.all(12),
                          child: Wrap(spacing: 6, runSpacing: 6, crossAxisAlignment: WrapCrossAlignment.center, children: [
                            for (final f in ['new', 'handled', 'all'])
                              chip(f, context.tr('msg_$f'), _filter == f, () => _setFilter(f),
                                  key: ValueKey('filter-$f')),
                            chip(
                              'deleted',
                              trashedCount > 0
                                  ? context.tr('msg_deleted_count', {'n': '$trashedCount'})
                                  : context.tr('msg_deleted'),
                              inTrash,
                              () => _setFilter('deleted'),
                              key: const ValueKey('filter-deleted'),
                            ),
                          ]),
                        ),
                      ],
                    ),
                  ),
                  if (inTrash && deletedLoading && list.isEmpty)
                    const SliverFillRemaining(
                      hasScrollBody: false,
                      child: Center(child: CircularProgressIndicator()),
                    )
                  else if (list.isEmpty)
                    SliverFillRemaining(
                      hasScrollBody: false,
                      child: Center(
                        child: Padding(
                          padding: const EdgeInsets.all(16),
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text(context.tr(inTrash
                                  ? (trashedCount == 0 ? 'noTrashedItems' : 'noMatches')
                                  : 'noMessages')),
                              if (canLoadMore) ...[
                                const SizedBox(height: 12),
                                loadMoreSection(),
                              ],
                            ],
                          ),
                        ),
                      ),
                    )
                  else ...[
                    SliverPadding(
                      padding: EdgeInsets.fromLTRB(12, 0, 12, canLoadMore ? 8 : 40),
                      sliver: SliverList.builder(
                        itemCount: list.length,
                        itemBuilder: (context, i) =>
                            inTrash ? _trashedMessage(context, cfg, list[i]) : _message(context, cfg, list[i]),
                      ),
                    ),
                    if (canLoadMore) SliverToBoxAdapter(child: loadMoreSection()),
                  ],
                ],
      ),
    );
  }

  String _senderName(BuildContext context, AdminDoc d) {
    final m = d.data;
    final anonymous = m['anonymous'] == true || (m['name'] as String?)?.trim().isEmpty != false;
    return anonymous ? context.tr('anonymousSender') : '${m['name'] ?? ''}'.trim();
  }

  static const _bulkBookingStatusOrder = [
    MessageStatus.contacted,
    MessageStatus.confirmed,
    MessageStatus.declined,
    MessageStatus.handled,
    MessageStatus.newMsg,
  ];

  static IconData _bookingStatusIcon(String status) => switch (status) {
        MessageStatus.contacted => Icons.phone_in_talk_outlined,
        MessageStatus.confirmed => Icons.event_available_outlined,
        MessageStatus.declined => Icons.event_busy_outlined,
        MessageStatus.handled => Icons.check_circle_outline,
        _ => Icons.mark_email_unread_outlined,
      };

  Future<void> _bulkMarkHandled(BuildContext context, ContactSettings cfg, List<AdminDoc> targets) =>
      _actionGuard.runExclusive(() async {
        final eligible = [
          for (final d in targets)
            if (bulkHandledStatusForMessage(d.data, settings: cfg) != null) d,
        ];
        if (eligible.isEmpty || _selection.busy) return;
        final skipped = targets.length - eligible.length;
        final repo = widget.repo;
        final messenger = ScaffoldMessenger.of(context);
        final msg = skipped > 0
            ? context.tr('bulkHandledSkipped', {'n': '${eligible.length}', 's': '$skipped'})
            : context.tr('bulkHandled', {'n': '${eligible.length}'});
        final failed = context.tr('saveFailed', {'e': '{e}'});
        final isAr = context.isAr;
        setState(() => _selection.busy = true);
        try {
          await batchWriteChunked(
            repo,
            updates: {
              for (final d in eligible) ('contact_messages', d.id): {'status': MessageStatus.handled},
            },
            existingOnly: true,
          );
          if (!mounted || !identical(widget.repo, repo)) return;
          setState(_selection.reset);
          _undo.showSnack(
            messenger,
            SnackBar(content: Text(msg), duration: const Duration(seconds: 2)),
            deferWhileUndo: true,
          );
        } catch (e) {
          if (!mounted || !identical(widget.repo, repo)) return;
          setState(() => _selection.busy = false);
          _undo.showSnack(
            messenger,
            SnackBar(content: Text(failed.replaceAll('{e}', formatAdminError(e, isAr: isAr)))),
            deferWhileUndo: true,
          );
        }
      });

  Map<String, AdminDoc> _currentMessagesById(MessagesFeed? feed) {
    final byId = <String, AdminDoc>{};
    final primary = _filter == 'new' ? feed?.openDocs : feed?.docs;
    final secondary = _filter == 'new' ? feed?.docs : feed?.openDocs;
    if (secondary != null) {
      for (final d in secondary) {
        byId[d.id] = d;
      }
    }
    if (primary != null) {
      for (final d in primary) {
        byId[d.id] = d;
      }
    }
    return byId;
  }

  List<AdminDoc> _resolveEligibleBookings(List<String> targetIds, String targetStatus) {
    final currentById = _currentMessagesById(_sharedFeed ?? _ownedFeed);
    final cfg = _latestCfg;
    final eligible = <AdminDoc>[];
    for (final id in targetIds) {
      final current = currentById[id];
      if (current != null &&
          _undo.isVisible(current) &&
          bulkBookingStatusForMessage(current.data, targetStatus, settings: cfg) != null) {
        eligible.add(current);
      }
    }
    return eligible;
  }

  Future<void> _bulkChangeBookingStatus(BuildContext context, List<String> targetIds) async {
    if (targetIds.isEmpty || _selection.busy) return;
    final repo = widget.repo;
    final messenger = ScaffoldMessenger.of(context);
    final failed = context.tr('saveFailed', {'e': '{e}'});
    final isAr = context.isAr;
    final picked = await _actionGuard.runDialog(() => showDialog<String>(
          context: context,
          builder: (ctx) => AlertDialog(
            key: const Key('bulk-booking-status-dialog'),
            title: Text(ctx.tr('bulkBookingStatusTitle')),
            content: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  for (final s in _bulkBookingStatusOrder)
                    TextButton.icon(
                      key: ValueKey('bulk-booking-status-option-$s'),
                      style: TextButton.styleFrom(
                        minimumSize: const Size(48, 48),
                        tapTargetSize: MaterialTapTargetSize.padded,
                        alignment: AlignmentDirectional.centerStart,
                      ),
                      onPressed: () => Navigator.pop(ctx, s),
                      icon: Icon(_bookingStatusIcon(s), size: 20),
                      label: Text(ctx.tr('status_$s')),
                    ),
                ],
              ),
            ),
            actions: [
              TextButton(
                key: const Key('bulk-booking-status-cancel'),
                style: TextButton.styleFrom(
                  minimumSize: const Size(48, 48),
                  tapTargetSize: MaterialTapTargetSize.padded,
                ),
                onPressed: () => Navigator.pop(ctx),
                child: Text(ctx.tr('cancel')),
              ),
            ],
          ),
        ));
    if (picked == null || !mounted || !context.mounted || !identical(widget.repo, repo)) return;
    final statusLabel = context.tr('status_$picked');
    await _actionGuard.runExclusive(() async {
      if (!mounted || !context.mounted || !identical(widget.repo, repo) || _selection.busy) return;
      final eligible = _resolveEligibleBookings(targetIds, picked);
      final skipped = targetIds.length - eligible.length;
      if (eligible.isEmpty) {
        final noChangesMsg = context.tr('bulkBookingStatusNoChanges', {'s': '$skipped'});
        _undo.showSnack(
          messenger,
          SnackBar(content: Text(noChangesMsg), duration: const Duration(seconds: 2)),
          deferWhileUndo: true,
        );
        return;
      }
      final updatedMsg = skipped > 0
          ? context.tr('bulkBookingStatusUpdatedSkipped', {
              'n': '${eligible.length}',
              'status': statusLabel,
              's': '$skipped',
            })
          : context.tr('bulkBookingStatusUpdated', {
              'n': '${eligible.length}',
              'status': statusLabel,
            });
      setState(() => _selection.busy = true);
      try {
        await batchWriteChunked(
          repo,
          updates: {
            for (final d in eligible) ('contact_messages', d.id): {'status': picked},
          },
          existingOnly: true,
        );
        if (!mounted || !identical(widget.repo, repo)) return;
        setState(_selection.reset);
        _undo.showSnack(
          messenger,
          SnackBar(content: Text(updatedMsg), duration: const Duration(seconds: 2)),
          deferWhileUndo: true,
        );
      } catch (e) {
        if (!mounted || !identical(widget.repo, repo)) return;
        setState(() => _selection.busy = false);
        _undo.showSnack(
          messenger,
          SnackBar(content: Text(failed.replaceAll('{e}', formatAdminError(e, isAr: isAr)))),
          deferWhileUndo: true,
        );
      }
    });
  }

  Future<void> _bulkDelete(BuildContext context, List<AdminDoc> targets) async {
    if (targets.isEmpty || _selection.busy) return;
    final repo = widget.repo;
    final items = [for (final d in targets) (doc: d, title: _senderName(context, d))];
    final messenger = ScaffoldMessenger.of(context);
    final summary = context.tr('deleteSelectedMessagesConfirm', {'n': '${targets.length}'});
    final actionLabel = context.tr('delete');
    final failedMsg = context.tr('deleteFailed', {'e': '{e}'});
    final undoLabel = context.tr('undo');
    final undoAllLabel = context.tr('undoAll');
    final ok = await _actionGuard.runDialog(() => confirmNamedAction(
      context,
      summary: summary,
      actionLabel: actionLabel,
      destructive: true,
    ));
    if (ok != true || !mounted || !identical(widget.repo, repo)) return;
    setState(_selection.reset);
    await _undo.deleteBatch(
      repo: repo,
      collection: 'contact_messages',
      items: items,
      messenger: messenger,
      failedMsg: failedMsg,
      undoLabel: undoLabel,
      undoAllLabel: undoAllLabel,
    );
  }

  Future<void> _openInboxWhatsApp(
    BuildContext context,
    String waUrl,
    String replyText,
  ) async {
    final messenger = ScaffoldMessenger.of(context);
    final copiedMsg = context.tr('waLaunchBlockedCopied');
    final failedMsg = context.tr('waReplyLaunchCopyFailed');
    final launcher = debugLaunchInboxWhatsAppUrl ?? openUrl;
    bool launched = false;
    try {
      launched = await launcher(waUrl);
    } catch (_) {
      launched = false;
    }
    if (launched || !mounted) return;
    bool copied = false;
    try {
      await Clipboard.setData(ClipboardData(text: replyText));
      copied = true;
    } catch (_) {
      copied = false;
    }
    if (!mounted) return;
    _undo.showSnack(
      messenger,
      SnackBar(
        content: Text(copied ? copiedMsg : failedMsg),
        duration: const Duration(seconds: 4),
      ),
      deferWhileUndo: true,
    );
  }

  List<Widget> _messageBody(
    BuildContext context,
    ContactSettings cfg,
    AdminDoc d, {
    required Widget leading,
    List<Widget> extraChips = const [],
    bool allowInteractive = true,
  }) {
    final m = d.data;
    final anonymous = m['anonymous'] == true;
    final created = m['createdAt'];
    final phone = (m['phone'] ?? '').toString();
    final email = (m['email'] ?? '').toString();
    final notes = (m['adminNotes'] ?? '').toString();
    final cat = cfg.bySlot(m['category'] is String ? m['category'] as String : 'c1');
    final booking = m['kind'] == ContactKinds.booking ||
        (m['kind'] == null && (cat?.isBooking ?? false) && m['preferredDate'] != null);
    final bookingType = '${m['bookingType'] ?? ''}'.trim();
    final sub = bookingType.isEmpty ? null : cat?.subtype(bookingType);
    final subLabel = bookingType.isEmpty
        ? ''
        : (sub == null ? context.tr('deletedBookingSubtype') : context.pick(sub.labelAr, sub.labelEn));
    final date = formatLooseDate('${m['preferredDate'] ?? ''}', arabic: context.isAr);
    final timeRaw = '${m['preferredTime'] ?? ''}'.trim();
    final timeLabel = timeRaw.isEmpty
        ? ''
        : (parseHm(timeRaw) == null
            ? timeRaw
            : (context.isAr ? formatTimeArabic(timeRaw) : formatTimeLatin(timeRaw)));
    final deceased = '${m['deceasedName'] ?? ''}'.trim();
    final langLabel = _messageLangLabel(context, m['lang']);
    final catLabel = m['category'] == null
        ? null
        : (cat == null ? context.tr('otherCategory') : context.pick(cat.labelAr, cat.labelEn));
    final replySubLabel = sub == null
        ? ''
        : (sub.labelAr.trim().isNotEmpty ? sub.labelAr : sub.labelEn);
    final replyCatLabel = m['category'] == null || cat == null
        ? null
        : (cat.labelAr.trim().isNotEmpty ? cat.labelAr : cat.labelEn);
    final replyDate = formatLooseDate('${m['preferredDate'] ?? ''}', arabic: true);
    final replyTime = timeRaw.isEmpty
        ? ''
        : (parseHm(timeRaw) == null ? timeRaw : formatTimeArabic(timeRaw));
    final replyText = buildInboxWhatsAppReplyText(
      senderName: '${m['name'] ?? ''}',
      anonymous: anonymous,
      isBooking: booking,
      bookingType: bookingType,
      subtypeLabel: replySubLabel,
      date: replyDate,
      timeLabel: replyTime,
      deceasedName: deceased,
      categoryLabel: replyCatLabel,
    );
    final waUrl = usableWhatsappLink(phone, text: replyText);
    return [
      Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        leading,
        const SizedBox(width: 8),
        // Name and date wrap onto two lines on phones / large text.
        Expanded(
          child: Wrap(
            spacing: 12,
            runSpacing: 2,
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Text(anonymous ? context.tr('anonymousSender') : '${m['name'] ?? ''}',
                  style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 15)),
              if (created is DateTime)
                Text(formatDateTime(created, arabic: context.isAr),
                    style: TextStyle(color: context.pal.muted, fontSize: 12)),
            ],
          ),
        ),
      ]),
      if (catLabel != null || booking || langLabel != null || extraChips.isNotEmpty) ...[
        const SizedBox(height: 6),
        Wrap(spacing: 6, runSpacing: 4, children: [
          ...extraChips,
          if (catLabel != null) _InfoChip(catLabel),
          if (booking && subLabel.isNotEmpty) _InfoChip(subLabel),
          if (booking && date.isNotEmpty) _InfoChip('📅 $date'),
          if (booking && timeLabel.isNotEmpty) _InfoChip('🕒 $timeLabel'),
          if (booking && deceased.isNotEmpty) _InfoChip('${context.tr('deceasedName')}: $deceased'),
          if (langLabel != null) _InfoChip(langLabel),
        ]),
      ],
      const SizedBox(height: 6),
      if (!allowInteractive)
        Text('${m['message'] ?? ''}', style: const TextStyle(height: 1.6))
      else
        SelectableText('${m['message'] ?? ''}', style: const TextStyle(height: 1.6)),
      const SizedBox(height: 8),
      Wrap(spacing: 8, runSpacing: 6, crossAxisAlignment: WrapCrossAlignment.center, children: [
        if (phone.isNotEmpty)
          ActionChip(
            key: ValueKey('msgCall-${d.id}'),
            avatar: const Icon(Icons.call, size: 16),
            label: Text(phone, textDirection: TextDirection.ltr),
            onPressed: allowInteractive ? () => callPhone(phone) : null,
          ),
        if (waUrl != null)
          ActionChip(
            key: ValueKey('msgWhatsApp-${d.id}'),
            avatar: const Icon(Icons.chat_rounded, size: 16, color: whatsappGreen),
            label: Text(context.tr('replyViaWhatsapp')),
            onPressed: allowInteractive
                ? () => unawaited(_openInboxWhatsApp(context, waUrl, replyText))
                : null,
          ),
        if (email.isNotEmpty)
          ActionChip(
            avatar: const Icon(Icons.email_outlined, size: 16),
            label: Text(email, textDirection: TextDirection.ltr),
            onPressed: allowInteractive ? () => openUrl('mailto:$email') : null,
          ),
      ]),
      if (notes.isNotEmpty) ...[
        const SizedBox(height: 8),
        Container(
          width: double.infinity,
          padding: const EdgeInsets.all(10),
          decoration: BoxDecoration(color: context.pal.surfaceAlt, borderRadius: BorderRadius.circular(8)),
          child: Text('${context.tr('adminNotes')}: $notes', style: const TextStyle(height: 1.5)),
        ),
      ],
    ];
  }

  String? _messageLangLabel(BuildContext context, Object? raw) {
    final code = '${raw ?? ''}'.trim().toLowerCase();
    if (code.isEmpty) return null;
    if (code == 'ar') return context.tr('msgLangAr');
    if (code == 'en') return context.tr('msgLangEn');
    return code;
  }

  Widget _trashedMessage(BuildContext context, ContactSettings cfg, AdminDoc d) {
    final nowUtc = DateTime.now().toUtc();
    final deletedAt = parseDate(d.data['deletedAt']);
    final daysLeft = trashDaysRemaining(d.data, nowUtc);
    final daysLabel = daysLeft > 0
        ? context.tr('trashDaysLeft', {'n': '$daysLeft'})
        : context.tr('trashDueSoon');
    final rowBusy = _actionGuard.isKeyBusy(d.id);
    final dialogBusy = _actionGuard.isDialogOpen;
    return Card(
      key: ValueKey('trash-msg-${d.id}'),
      margin: const EdgeInsets.only(bottom: 8),
      clipBehavior: Clip.antiAlias,
      color: context.pal.surfaceAlt.withValues(alpha: 0.75),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            ..._messageBody(
              context,
              cfg,
              d,
              leading: Icon(Icons.delete_outline, color: context.pal.muted),
              extraChips: [
                _InfoChip(daysLabel),
                if (deletedAt != null)
                  _InfoChip(context.tr('trashDeletedOn', {'d': formatDateTime(deletedAt, arabic: context.isAr)})),
              ],
            ),
            const Divider(height: 18),
            SizedBox(
              width: double.infinity,
              child: Wrap(
                alignment: WrapAlignment.end,
                crossAxisAlignment: WrapCrossAlignment.center,
                spacing: 8,
                runSpacing: 4,
                children: [
                  TextButton.icon(
                    key: ValueKey('restore-msg-${d.id}'),
                    onPressed: rowBusy ? null : () => _restoreMessage(context, d),
                    icon: const Icon(Icons.restore_from_trash_outlined, size: 18),
                    label: Text(context.tr('restore')),
                  ),
                  TextButton.icon(
                    key: ValueKey('permDelete-msg-${d.id}'),
                    onPressed: (rowBusy || dialogBusy) ? null : () => _permanentDeleteMessage(context, d),
                    icon: Icon(Icons.delete_forever_outlined, color: context.pal.alert, size: 18),
                    label: Text(
                      context.tr('permanentDelete'),
                      style: TextStyle(color: context.pal.alert),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _message(BuildContext context, ContactSettings cfg, AdminDoc d) {
    final m = d.data;
    final anonymous = m['anonymous'] == true;
    final status = (m['status'] ?? MessageStatus.newMsg).toString();
    final open = messageIsOpen(m);
    final phone = (m['phone'] ?? '').toString();
    final email = (m['email'] ?? '').toString();
    final notes = (m['adminNotes'] ?? '').toString();
    final cat = cfg.bySlot(m['category'] is String ? m['category'] as String : 'c1');
    final booking = isBookingMessage(m, category: cat);
    final validBookingStatus = MessageStatus.booking.contains(status);
    final selected = _selection.isSelected(d.id);
    final senderLabel = _senderName(context, d);
    final rowBusy = _actionGuard.isKeyBusy(d.id);
    final dialogBusy = _actionGuard.isDialogOpen;
    return Card(
      key: ValueKey(d.id),
      margin: const EdgeInsets.only(bottom: 8),
      clipBehavior: Clip.antiAlias,
      color: open ? context.pal.surface : context.pal.surfaceAlt.withValues(alpha: 0.6),
      child: InkWell(
        onTap: _selection.active ? () => _selection.toggle(d.id) : null,
        onLongPress: _selection.active || _selection.busy ? null : () => _selection.enter(initialId: d.id),
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            ..._messageBody(
              context,
              cfg,
              d,
              allowInteractive: !_selection.active,
              leading: _selection.active
                  ? BulkRowCheckbox(
                      key: ValueKey('select-msg-${d.id}'),
                      value: selected,
                      semanticLabel: context.tr('selectItemLabel', {'n': senderLabel}),
                      onChanged: _selection.busy ? null : (_) => _selection.toggle(d.id),
                    )
                  : Icon(
                      anonymous
                          ? Icons.privacy_tip_outlined
                          : (open ? Icons.mark_email_unread_outlined : Icons.mark_email_read_outlined),
                      color: open ? context.pal.primary : context.pal.muted,
                    ),
            ),
            if (!_selection.active) ...[
              const Divider(height: 18),
              Wrap(alignment: WrapAlignment.spaceBetween, crossAxisAlignment: WrapCrossAlignment.center, children: [
                if (booking)
                  Wrap(crossAxisAlignment: WrapCrossAlignment.center, children: [
                    Text('${context.tr('bookingStatus')}: '),
                    DropdownButton<String>(
                      key: ValueKey('bookingStatus-${d.id}'),
                      value: validBookingStatus ? status : null,
                      hint: validBookingStatus
                          ? null
                          : Text(context.tr(MessageStatus.all.contains(status) ? 'status_$status' : 'status_handled')),
                      items: [
                        for (final s in MessageStatus.booking)
                          DropdownMenuItem(value: s, child: Text(context.tr('status_$s'))),
                      ],
                      onChanged: rowBusy ? null : (v) => v == null ? null : _update(context, d, {'status': v}),
                    ),
                  ])
                else if (open)
                  TextButton.icon(
                    key: ValueKey('msgToggleStatus-${d.id}'),
                    onPressed: rowBusy ? null : () => _update(context, d, {'status': MessageStatus.handled}),
                    icon: const Icon(Icons.check_circle_outline),
                    label: Text(context.tr('markHandled')),
                  )
                else
                  const SizedBox.shrink(),
                Row(mainAxisSize: MainAxisSize.min, children: [
                  IconButton(
                    key: ValueKey('notes-${d.id}'),
                    tooltip: context.tr('editNotes'),
                    icon: const Icon(Icons.sticky_note_2_outlined),
                    onPressed: (rowBusy || dialogBusy) ? null : () => _editNotes(context, d, notes),
                  ),
                  IconButton(
                    tooltip: context.tr('copy'),
                    icon: const Icon(Icons.copy_outlined),
                    onPressed: () => Clipboard.setData(ClipboardData(
                        text: anonymous ? '${m['message']}' : '${m['name']}\n$phone $email\n${m['message']}')),
                  ),
                  IconButton(
                    tooltip: context.tr('delete'),
                    icon: Icon(Icons.delete_outline, color: context.pal.alert),
                    onPressed: (rowBusy || dialogBusy) ? null : () => _delete(context, d),
                  ),
                  if (!booking && !open)
                    IconButton(
                      key: ValueKey('msgMore-${d.id}'),
                      tooltip: context.tr('moreActions'),
                      icon: const Icon(Icons.more_vert),
                      onPressed: (rowBusy || dialogBusy) ? null : () => _openMoreMenu(context, d),
                    ),
                ]),
              ]),
            ],
          ]),
        ),
      ),
    );
  }

  Future<void> _openMoreMenu(BuildContext context, AdminDoc d) => _actionGuard.runForKey(d.id, () async {
        final action = await _actionGuard.runDialog(() => showDialog<String>(
              context: context,
              builder: (ctx) => SimpleDialog(
                title: Text(ctx.tr('moreActions')),
                children: [
                  SimpleDialogOption(
                    key: ValueKey('msgMarkNew-${d.id}'),
                    onPressed: () => Navigator.pop(ctx, 'markNew'),
                    child: Row(
                      children: [
                        const Icon(Icons.refresh, size: 18),
                        const SizedBox(width: 8),
                        Flexible(child: Text(ctx.tr('markNew'))),
                      ],
                    ),
                  ),
                ],
              ),
            ));
        if (action == 'markNew' && context.mounted) {
          await _performUpdate(context, d, {'status': MessageStatus.newMsg});
        }
      });

  Future<void> _restoreMessage(BuildContext context, AdminDoc d) => _actionGuard.runForKey(d.id, () async {
        final repo = widget.repo;
        final messenger = ScaffoldMessenger.maybeOf(context);
        final isAr = context.isAr;
        final restoredMsg = context.tr('restored');
        final failedTpl = context.tr('restoreFailed', {'e': '{e}'});
        final undoFailedMsg = context.tr('deleteFailed', {'e': '{e}'});
        final undoLabel = context.tr('undo');
        final undoAllLabel = context.tr('undoAll');
        try {
          await _undo.restoreFromTrash(
            repo: repo,
            collection: 'contact_messages',
            id: d.id,
            messenger: messenger,
            undoFailedMsg: undoFailedMsg,
            undoLabel: undoLabel,
            undoAllLabel: undoAllLabel,
          );
          if (!mounted || !identical(widget.repo, repo)) return;
          _undo.showSnack(
            messenger,
            SnackBar(content: Text(restoredMsg), duration: const Duration(seconds: 2)),
            deferWhileUndo: true,
          );
        } catch (e) {
          if (!mounted || !identical(widget.repo, repo)) return;
          _undo.showSnack(
            messenger,
            SnackBar(content: Text(failedTpl.replaceAll('{e}', formatAdminError(e, isAr: isAr)))),
            deferWhileUndo: true,
          );
        }
      });

  Future<void> _permanentDeleteMessage(BuildContext context, AdminDoc d) => _actionGuard.runForKey(d.id, () async {
        final repo = widget.repo;
        final messenger = ScaffoldMessenger.maybeOf(context);
        final isAr = context.isAr;
        final sender = _senderName(context, d);
        final deletedMsg = context.tr('permanentlyDeleted');
        final failedTpl = context.tr('deleteFailed', {'e': '{e}'});
        final undoLabel = context.tr('undo');
        final undoAllLabel = context.tr('undoAll');
        final ok = await _actionGuard.runDialog(() => confirmNamedAction(
              context,
              title: sender,
              summary: context.tr('permanentDeleteMessageConfirm'),
              actionLabel: context.tr('permanentDelete'),
              destructive: true,
            ));
        if (ok != true || !mounted || !identical(widget.repo, repo)) return;
        try {
          await _undo.permanentDeleteFromTrash(
            repo: repo,
            collection: 'contact_messages',
            id: d.id,
            docData: d.data,
            messenger: messenger,
            undoFailedMsg: failedTpl,
            undoLabel: undoLabel,
            undoAllLabel: undoAllLabel,
          );
          if (!mounted || !identical(widget.repo, repo)) return;
          _undo.showSnack(
            messenger,
            SnackBar(content: Text(deletedMsg), duration: const Duration(seconds: 2)),
            deferWhileUndo: true,
          );
        } catch (e) {
          if (!mounted || !identical(widget.repo, repo)) return;
          _undo.showSnack(
            messenger,
            SnackBar(content: Text(failedTpl.replaceAll('{e}', formatAdminError(e, isAr: isAr)))),
            deferWhileUndo: true,
          );
        }
      });

  Future<void> _editNotes(BuildContext context, AdminDoc d, String current) => _actionGuard.runForKey(d.id, () async {
        await _actionGuard.runDialog(() => showDialog<void>(
              context: context,
              builder: (_) => _NotesDialog(
                initial: current,
                onSave: (text) => widget.repo.updateFresh(
                  'contact_messages',
                  d.id,
                  {'adminNotes': text},
                  expectedUpdatedAt: d.updatedAt,
                ),
              ),
            ));
      });

  Future<void> _update(BuildContext context, AdminDoc d, Map<String, dynamic> data) =>
      _actionGuard.runForKey(d.id, () => _performUpdate(context, d, data));

  Future<void> _performUpdate(BuildContext context, AdminDoc d, Map<String, dynamic> data) async {
    final messenger = ScaffoldMessenger.of(context);
    final failed = context.tr('saveFailed', {'e': '{e}'});
    final isAr = context.isAr;
    try {
      await widget.repo.updateFresh(
        'contact_messages',
        d.id,
        data,
        expectedUpdatedAt: d.updatedAt,
      );
    } catch (e) {
      _undo.showSnack(
        messenger,
        SnackBar(content: Text(failed.replaceAll('{e}', formatAdminError(e, isAr: isAr)))),
        deferWhileUndo: true,
      );
    }
  }

  Future<void> _delete(BuildContext context, AdminDoc d) => _actionGuard.runForKey(d.id, () async {
        final m = d.data;
        final anonymous = m['anonymous'] == true || (m['name'] as String?)?.trim().isEmpty != false;
        final sender = anonymous ? context.tr('anonymousSender') : '${m['name'] ?? ''}'.trim();
        final ok = await _actionGuard.runDialog(() => confirmNamedAction(
              context,
              summary: '«$sender»\n\n${context.tr('confirmDeleteMessage')}',
              actionLabel: context.tr('delete'),
              destructive: true,
            ));
        if (ok != true || !context.mounted) return;
        await _undo.delete(
          repo: widget.repo,
          collection: 'contact_messages',
          doc: d,
          title: sender,
          messenger: ScaffoldMessenger.of(context),
          failedMsg: context.tr('deleteFailed', {'e': '{e}'}),
          undoLabel: context.tr('undo'),
          undoAllLabel: context.tr('undoAll'),
        );
      });
}

/// Internal notes editor (owns its controller, so it outlives the closing
/// animation). Keeps the dialog open while saving so a freshness-check or
/// network failure never discards the admin's entered notes.
class _NotesDialog extends StatefulWidget {
  final String initial;
  final Future<void> Function(String text) onSave;
  const _NotesDialog({required this.initial, required this.onSave});

  @override
  State<_NotesDialog> createState() => _NotesDialogState();
}

class _NotesDialogState extends State<_NotesDialog> {
  late final _ctl = TextEditingController(text: widget.initial);
  bool _saving = false;
  String? _error;

  @override
  void dispose() {
    _ctl.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (_saving) return;
    final text = _ctl.text.trim();
    if (text == widget.initial) {
      Navigator.pop(context);
      return;
    }
    final isAr = context.isAr;
    final failed = context.tr('saveFailed', {'e': '{e}'});
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      await widget.onSave(text);
      if (mounted) Navigator.pop(context);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _saving = false;
        _error = failed.replaceAll('{e}', formatAdminError(e, isAr: isAr));
      });
    }
  }

  @override
  Widget build(BuildContext context) => PopScope(
        canPop: !_saving,
        child: AlertDialog(
          title: Text(context.tr('adminNotes')),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                TextField(
                  key: const Key('adminNotesField'),
                  controller: _ctl,
                  enabled: !_saving,
                  minLines: 3,
                  maxLines: 8,
                  maxLength: adminNotesMax,
                ),
                if (_error != null) ...[
                  const SizedBox(height: 8),
                  Semantics(
                    liveRegion: true,
                    child: Text(
                      _error!,
                      key: const Key('adminNotesError'),
                      style: TextStyle(color: context.pal.alert, fontSize: 13),
                    ),
                  ),
                ],
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: _saving ? null : () => Navigator.pop(context),
              child: Text(context.tr('cancel')),
            ),
            FilledButton(
              onPressed: _saving ? null : _save,
              child: _saving
                  ? const SizedBox.square(dimension: 16, child: CircularProgressIndicator(strokeWidth: 2))
                  : Text(context.tr('save')),
            ),
          ],
        ),
      );
}

class _InfoChip extends StatelessWidget {
  final String text;
  const _InfoChip(this.text);

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
        decoration: BoxDecoration(
          color: context.pal.surfaceAlt,
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: context.pal.primary.withValues(alpha: 0.35)),
        ),
        child: Text(
          text,
          style: TextStyle(
            fontSize: 12.5,
            color: context.pal.pillForeground(context.pal.primary, alpha: 0),
            fontWeight: FontWeight.w700,
          ),
        ),
      );
}

/// Owner-only: list, add, change role, remove admins.
class AdminsScreen extends StatefulWidget {
  final AdminBackend repo;
  final String selfUid;
  const AdminsScreen({super.key, required this.repo, required this.selfUid});

  @override
  State<AdminsScreen> createState() => _AdminsScreenState();
}

class _AdminsScreenState extends State<AdminsScreen> {
  static const _addAdminKey = '__add_admin__';
  static const _pageSize = 200;
  int _limit = _pageSize;
  late Stream<List<AdminDoc>> _stream = widget.repo.watchBounded('admins', limit: _limit);
  List<AdminDoc> _latestAdmins = const [];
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
  void didUpdateWidget(covariant AdminsScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    // A different backend: re-bind the stream.
    if (widget.repo != oldWidget.repo) {
      _limit = _pageSize;
      _stream = widget.repo.watchBounded('admins', limit: _limit);
      _latestAdmins = const [];
    }
  }

  void _retry() {
    setState(() {
      _stream = widget.repo.watchBounded('admins', limit: _limit);
      _latestAdmins = const [];
    });
  }

  void _loadMore() {
    setState(() {
      _limit += _pageSize;
      _stream = widget.repo.watchBounded('admins', limit: _limit);
    });
  }

  Set<String> _ownerUids([AdminDoc? target]) => {
        if (widget.selfUid.isNotEmpty) widget.selfUid,
        if (target != null && target.data['role'] == AdminRoles.owner) target.id,
        for (final a in _latestAdmins)
          if (a.data['role'] == AdminRoles.owner) a.id,
      };

  @override
  Widget build(BuildContext context) {
    registerAdminStrings();
    return Scaffold(
      backgroundColor: context.pal.background,
      body: StreamBuilder<List<AdminDoc>>(
        // A new stream (another backend) gets a fresh StreamBuilder: a reused
        // one keeps the old backend's list while the new one loads.
        key: ObjectKey(_stream),
        stream: _stream,
        builder: (context, snap) {
          if (snap.hasError) {
            return AdminStreamErrorView(
              error: snap.error!,
              stackTrace: snap.stackTrace,
              section: 'admin_admins',
              source: 'admins_stream',
              onRetry: _retry,
            );
          }
          if (!snap.hasData) return const Center(child: CircularProgressIndicator());
          final admins = [...snap.data!]..sort((a, b) => '${a.data['email']}'.compareTo('${b.data['email']}'));
          _latestAdmins = admins;
          final canLoadMore = snap.data!.length >= _limit;
          return LayoutBuilder(
            builder: (context, constraints) {
              final hPad = 12 + adminHorizontalInset(constraints.maxWidth);
              return ListView(padding: EdgeInsets.fromLTRB(hPad, 12, hPad, 32), children: [
                AdminScreenHeader(
                  title: context.tr('adminsTitle'),
                  help: context.tr('help_admins'),
                  padding: const EdgeInsets.fromLTRB(4, 4, 4, 10),
                  trailing: FilledButton.icon(
                    key: const Key('admin-add-admin'),
                    onPressed: (_actionGuard.isKeyBusy(_addAdminKey) || _actionGuard.isDialogOpen)
                        ? null
                        : () => _addDialog(context),
                    icon: const Icon(Icons.person_add_alt),
                    label: Text(context.tr('addAdmin')),
                  ),
                ),
                Card(
                  color: context.pal.surfaceAlt,
                  child: Padding(
                    padding: const EdgeInsets.all(14),
                    child: Text(context.tr('adminsHelp'), style: const TextStyle(height: 1.6)),
                  ),
                ),
                const SizedBox(height: 8),
                for (final a in admins) _tile(context, a),
                if (canLoadMore)
                  Padding(
                    padding: const EdgeInsets.only(top: 12),
                    child: Center(
                      child: OutlinedButton.icon(
                        key: const Key('admins-load-more'),
                        onPressed: _loadMore,
                        icon: const Icon(Icons.expand_more),
                        label: Text(context.tr('loadMore')),
                      ),
                    ),
                  ),
              ]);
            },
          );
        },
      ),
    );
  }

  Widget _tile(BuildContext context, AdminDoc a) {
    final self = a.id == widget.selfUid;
    final selfFg = self ? context.pal.pillForeground(context.pal.primary, alpha: 0.1) : null;
    final role = a.data['role'] == AdminRoles.owner ? AdminRoles.owner : AdminRoles.editor;
    final active = a.active;
    final expiresAt = a.expiresAt;
    final nowUtc = DateTime.now().toUtc();
    final expired = expiresAt != null && !nowUtc.isBefore(expiresAt.toUtc());
    final inactive = !active || expired;
    final expiryStr = expiresAt == null ? '' : fmtDate(CairoTime.fromInstant(expiresAt));
    final rowBusy = _actionGuard.isKeyBusy(a.id);
    final dialogBusy = _actionGuard.isDialogOpen;
    return Card(
      key: ValueKey('admin-card-${a.id}'),
      margin: const EdgeInsets.only(bottom: 8),
      child: ListTile(
        leading: Icon(
          role == AdminRoles.owner ? Icons.workspace_premium_outlined : Icons.edit_note,
          color: inactive ? context.pal.muted : context.pal.primary,
        ),
        title: Text(
          '${ltrIsolate('${a.data['email'] ?? ''}')}${self ? ' (${context.tr('you')})' : ''}',
          style: inactive ? TextStyle(color: context.pal.muted) : null,
        ),
        // The role menu, status switch, expiry picker and remove button wrap cleanly (phones / large text).
        subtitle: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          SelectableText('${context.tr('adminAccountId')}: ${ltrIsolate(a.id)}', style: const TextStyle(fontSize: 12)),
          const SizedBox(height: 6),
          Wrap(spacing: 8, runSpacing: 6, crossAxisAlignment: WrapCrossAlignment.center, children: [
            // Long role labels ellipsize instead of overflowing at 320 px / 200%.
            ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 260),
              child: DropdownButton<String>(
                isExpanded: true,
                value: role,
                onChanged: (self || rowBusy || dialogBusy)
                    ? null
                    : (v) => v == null ? null : _changeRole(context, a, role, v),
                items: [
                  for (final r in AdminRoles.all)
                    DropdownMenuItem(value: r, child: Text(context.tr('role_$r'), overflow: TextOverflow.ellipsis)),
                ],
              ),
            ),
            if (self)
              Container(
                key: ValueKey('admin-self-active-${a.id}'),
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                decoration: BoxDecoration(
                  color: context.pal.primary.withValues(alpha: 0.1),
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: context.pal.primary.withValues(alpha: 0.3)),
                ),
                child: Wrap(
                  crossAxisAlignment: WrapCrossAlignment.center,
                  spacing: 6,
                  runSpacing: 2,
                  children: [
                    Icon(Icons.verified_user_outlined, size: 16, color: selfFg),
                    Text(
                      context.tr('selfActiveTag'),
                      style: TextStyle(
                        color: selfFg,
                        fontWeight: FontWeight.w700,
                        fontSize: 12,
                      ),
                    ),
                  ],
                ),
              )
            else
              AdminStateSwitch(
                key: ValueKey('admin-active-${a.id}'),
                value: active,
                onLabel: context.tr('activeStatus'),
                offLabel: context.tr('stoppedStatus'),
                onChanged: (rowBusy || dialogBusy) ? null : (next) => _toggleActive(context, a, next),
              ),
            if (role != AdminRoles.owner || expiresAt != null)
              ActionChip(
                key: ValueKey('admin-expiry-${a.id}'),
                avatar: Icon(Icons.event_outlined, size: 18, color: expired ? context.pal.alert : context.pal.primary),
                label: Text(
                  expiresAt == null
                      ? context.tr('adminNoExpiry')
                      : context.tr(expired ? 'adminExpiredOn' : 'adminExpiresOn', {'d': expiryStr}),
                  overflow: TextOverflow.ellipsis,
                  style: expired ? TextStyle(color: context.pal.alert, fontWeight: FontWeight.w700) : null,
                ),
                onPressed: (self || role == AdminRoles.owner || rowBusy || dialogBusy)
                    ? null
                    : () => _pickExpiry(context, a),
              ),
            if (expiresAt != null && !self)
              IconButton(
                key: ValueKey('admin-clear-expiry-${a.id}'),
                tooltip: context.tr('clearEndDate'),
                icon: const Icon(Icons.close, size: 18),
                onPressed: (rowBusy || dialogBusy) ? null : () => _clearExpiry(context, a),
              ),
            IconButton(
              tooltip: context.tr('removeAdmin'),
              icon: Icon(Icons.person_remove_outlined, color: self ? context.pal.muted : context.pal.alert),
              onPressed: (self || rowBusy || dialogBusy) ? null : () => _removeAdmin(context, a),
            ),
          ]),
        ]),
      ),
    );
  }

  Future<void> _removeAdmin(BuildContext context, AdminDoc a) => _actionGuard.runForKey(a.id, () async {
        final email = a.data['email'] ?? a.id;
        final ok = await _actionGuard.runDialog(() => confirmNamedAction(
              context,
              summary: '$email\n\n${context.tr('confirmRemoveAdmin')}',
              actionLabel: context.tr('removeAdmin'),
              destructive: true,
            ));
        if (ok == true && context.mounted) {
          await _performGuard(
            context,
            () => widget.repo.removeAdminGuarded(a.id, knownOwnerUids: _ownerUids(a)),
          );
        }
      });

  Future<void> _changeRole(BuildContext context, AdminDoc a, String currentRole, String nextRole) async {
    if (nextRole == currentRole) return;
    await _actionGuard.runForKey(a.id, () async {
      final rawEmail = '${a.data['email'] ?? ''}'.trim();
      final who = rawEmail.isNotEmpty ? rawEmail : a.id;
      final roleLabel = context.tr('role_$nextRole');
      final ok = await _actionGuard.runDialog(() => confirmNamedAction(
            context,
            summary: '$who\n\n${context.tr('confirmChangeAdminRole', {'role': roleLabel})}',
            actionLabel: context.tr('changeRoleAction'),
            destructive: currentRole == AdminRoles.owner && nextRole != AdminRoles.owner,
          ));
      if (ok == true && context.mounted) {
        await _performGuard(
          context,
          () => widget.repo.setAdminRole(a, nextRole, knownOwnerUids: _ownerUids(a)),
        );
      }
    });
  }

  Future<void> _toggleActive(BuildContext context, AdminDoc a, bool next) => _actionGuard.runForKey(a.id, () async {
        final email = '${a.data['email'] ?? a.id}';
        final ok = await _actionGuard.runDialog(() => confirmNamedAction(
              context,
              summary: '$email\n\n${context.tr(next ? 'confirmResumeAdmin' : 'confirmPauseAdmin')}',
              actionLabel: context.tr(next ? 'resumeAdmin' : 'pauseAdmin'),
              destructive: !next,
            ));
        if (ok == true && context.mounted) {
          await _performGuard(
            context,
            () => widget.repo.setAdminStatus(a.id, active: next, knownOwnerUids: _ownerUids(a)),
          );
        }
      });

  Future<void> _pickExpiry(BuildContext context, AdminDoc a) => _actionGuard.runForKey(a.id, () async {
        final existing = a.expiresAt;
        final initial = existing != null ? CairoTime.fromInstant(existing) : CairoTime.now();
        final picked = await _actionGuard.runDialog(() => showDatePicker(
              context: context,
              initialDate: DateTime(initial.year, initial.month, initial.day),
              firstDate: DateTime(2020),
              lastDate: DateTime(2100),
            ));
        if (picked == null || !context.mounted) return;
        final endOfDayUtc = CairoTime.at(picked.year, picked.month, picked.day, 23 * 60 + 59)
            .toUtc()
            .add(const Duration(seconds: 59));
        await _performGuard(
          context,
          () => widget.repo.setAdminStatus(a.id, expiresAt: endOfDayUtc, knownOwnerUids: _ownerUids(a)),
        );
      });

  Future<void> _clearExpiry(BuildContext context, AdminDoc a) => _actionGuard.runForKey(a.id, () async {
        final rawEmail = '${a.data['email'] ?? ''}'.trim();
        final who = rawEmail.isNotEmpty ? rawEmail : a.id;
        final ok = await _actionGuard.runDialog(() => confirmNamedAction(
              context,
              summary: '$who\n\n${context.tr('confirmClearAdminExpiry')}',
              actionLabel: context.tr('clearEndDate'),
            ));
        if (ok == true && context.mounted) {
          await _performGuard(
            context,
            () => widget.repo.setAdminStatus(a.id, clearExpiresAt: true),
          );
        }
      });

  Future<void> _performGuard(BuildContext context, Future<void> Function() op) async {
    final messenger = ScaffoldMessenger.of(context);
    final ok = context.tr('saved');
    final failed = context.tr('saveFailed', {'e': '{e}'});
    final isAr = context.isAr;
    try {
      await op();
      if (mounted) messenger.showSnackBar(SnackBar(content: Text(ok)));
    } catch (e) {
      if (mounted) {
        messenger.showSnackBar(SnackBar(content: Text(failed.replaceAll('{e}', formatAdminError(e, isAr: isAr)))));
      }
    }
  }

  Future<void> _addDialog(BuildContext context) => _actionGuard.runForKey(_addAdminKey, () async {
        final result = await _actionGuard.runDialog(() => showDialog<({String uid, String email, String role})>(
              context: context,
              builder: (_) => _AddAdminDialog(
                selfUid: widget.selfUid,
                existingUids: {for (final a in _latestAdmins) a.id},
              ),
            ));
        if (result != null && context.mounted) {
          await _performGuard(
            context,
            () => widget.repo.addAdminGuarded(result.uid, email: result.email, role: result.role),
          );
        }
      });
}

class _AddAdminDialog extends StatefulWidget {
  final String selfUid;
  final Set<String> existingUids;
  const _AddAdminDialog({required this.selfUid, required this.existingUids});

  @override
  State<_AddAdminDialog> createState() => _AddAdminDialogState();
}

class _AddAdminDialogState extends State<_AddAdminDialog> {
  final _uid = TextEditingController();
  final _email = TextEditingController();
  final _formKey = GlobalKey<FormState>();
  String _role = AdminRoles.editor;

  @override
  void dispose() {
    _uid.dispose();
    _email.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
        scrollable: true,
        title: Text(context.tr('addAdmin')),
        content: AdminResponsiveDialog(
          maxWidth: 420,
          child: Form(
            key: _formKey,
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              TextFormField(
                controller: _uid,
                textDirection: TextDirection.ltr,
                decoration: InputDecoration(
                  labelText: '${context.tr('adminAccountId')} *',
                  helperText: context.tr('uidHelp'),
                ),
                validator: (v) {
                  final trimmed = (v ?? '').trim();
                  if (!isValidAdminUid(trimmed)) return context.tr('invalid');
                  if (trimmed == widget.selfUid) return context.tr('adminUidSelfError');
                  if (widget.existingUids.contains(trimmed)) return context.tr('adminUidExistsError');
                  return null;
                },
              ),
              const SizedBox(height: 10),
              TextFormField(
                controller: _email,
                textDirection: TextDirection.ltr,
                keyboardType: TextInputType.emailAddress,
                decoration: InputDecoration(labelText: '${context.tr('emailLabel')} *'),
                validator: (v) =>
                    RegExp(r'^[^@\s]+@[^@\s]+\.[^@\s]+$').hasMatch((v ?? '').trim()) ? null : context.tr('errEmail'),
              ),
              const SizedBox(height: 10),
              DropdownButtonFormField<String>(
                initialValue: _role,
                isExpanded: true,
                decoration: InputDecoration(labelText: context.tr('role')),
                items: [
                  for (final r in AdminRoles.all) DropdownMenuItem(value: r, child: Text(context.tr('role_$r'))),
                ],
                onChanged: (v) => setState(() => _role = v ?? AdminRoles.editor),
              ),
            ]),
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: Text(context.tr('cancel'))),
          FilledButton(
            onPressed: () {
              if (_formKey.currentState!.validate()) {
                Navigator.pop(context, (uid: _uid.text.trim(), email: _email.text.trim(), role: _role));
              }
            },
            child: Text(context.tr('add')),
          ),
        ],
      );
}

/// Firebase Auth UIDs are 1–128 chars without '/'.
bool isValidAdminUid(String v) {
  final s = v.trim();
  return s.isNotEmpty && s.length <= 128 && RegExp(r'^[A-Za-z0-9_\-:.]+$').hasMatch(s);
}
