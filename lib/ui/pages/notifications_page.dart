import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart' show Clipboard, ClipboardData;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/document_lang.dart';
import '../../core/document_title.dart';
import '../../core/l10n.dart';
import '../../core/push_env.dart';
import '../../core/theme.dart';
import '../../core/web_push_bridge.dart';
import '../../data/error_reporting.dart';
import '../../data/web_push_repository.dart' deferred as web_push;
import '../../domain/bidi.dart' show firstStrongIsolate, formatWesternBidi;
import '../../domain/cairo_time.dart';
import '../../domain/features.dart';
import '../../domain/models.dart' show parseHm;
import '../../domain/notify_type_meta.dart';
import '../../domain/reminders.dart';
import '../../domain/time_format.dart';
import '../../state/providers.dart';
import '../widgets/common.dart';
import '../widgets/deferred_action.dart';
import '../widgets/poster_system.dart';
import '../widgets/reminder_sheet.dart';

/// Strings only this deferred chunk uses (registered before it builds).
const Map<String, List<String>> notificationsPageStrings = {
  'visitorPushTypesTitle': ['اختر التنبيهات التي تريدها', 'Choose the alerts you want'],
  'notificationsLockedHint': [
    'فعّل إذن الإشعارات أولًا لتغيير هذه الاختيارات',
    'Enable notification permission first to change these choices',
  ],
  'notificationsPrivacyNote': [
    'لا نجمع أي بيانات شخصية ويمكنك إيقاف الإشعارات في أي وقت.',
    'No personal data is collected and you can disable notifications at any time.',
  ],
  'notificationsConfirmUnsubscribeTitle': ['إيقاف كل الإشعارات؟', 'Turn off all notifications?'],
  'notificationsConfirmUnsubscribeBody': [
    'سيتم إلغاء تفعيل جميع أنواع التنبيهات على هذا الجهاز. يمكنك إعادة تفعيلها في أي وقت.',
    'All alert channels on this device will be turned off. You can re-enable them anytime.',
  ],
  'notificationsConfirmInboxClearTitle': ['مسح سجل الإشعارات؟', 'Clear notification history?'],
  'notificationsConfirmInboxClearBody': [
    'سيتم حذف جميع الإشعارات السابقة المحفوظة في هذا المتصفح.',
    'All previous notifications saved in this browser will be removed.',
  ],
  'notificationsDialogCancel': ['إلغاء', 'Cancel'],
  'notificationsDialogConfirm': ['تأكيد', 'Confirm'],
  'notificationsAllowBrowserButton': ['السماح بإشعارات المتصفح', 'Allow browser notifications'],
  'notificationsAllowPromptBody': ['اضغط على الزر أدناه للسماح للمتصفح بإرسال إشعارات وتنبيهات الكنيسة عند نشر التنبيهات ومواعيد القداسات.', 'Tap below to allow your browser to deliver church updates, schedules, and reminders.'],
  'notificationsAllowPromptBodyApp': ['اضغط على الزر أدناه للسماح للتطبيق بإرسال إشعارات الكنيسة وآية اليوم والقراءات وتذكيراتك.', 'Tap below to allow the app to deliver church updates, daily verse, readings, and your reminders.'],
  'notificationsAllowPromptTitle': ['تفعيل إشعارات المتصفح', 'Enable browser notifications'],
  'notificationsAllowPromptTitleApp': ['تفعيل إشعارات التطبيق', 'Enable app notifications'],
  'notificationsBatteryGuideLink': ['إذا لم تصلك الإشعارات في وقتها — فحص البطارية والإعدادات', 'Not getting notifications on time? Battery & settings check'],
  'notificationsBlockedAndroid': [
    '1. افتح إعدادات الهاتف ثم التطبيقات.\n2. اختر كنيسة مكسيموس ودوماديوس ثم الإشعارات واختر «سماح».',
    '1. Open Device Settings, then Apps.\n2. Select Church App, open Notifications, and choose Allow.',
  ],
  'notificationsBlockedChrome': [
    '1. اضغط أيقونة القفل أو إعدادات الموقع بجانب شريط العنوان في \u2066Chrome\u2069.\n2. افتح الأذونات ثم الإشعارات واختر «سماح»، ثم أعد التحقق أدناه.',
    '1. Tap the lock or site settings icon next to the Chrome address bar.\n2. Open Permissions, then Notifications, choose Allow, and recheck below.',
  ],
  'notificationsBlockedDesktop': [
    '1. اضغط أيقونة القفل أو إعدادات الموقع بجانب شريط العنوان في المتصفح.\n2. افتح الأذونات ثم الإشعارات واختر «سماح»، ثم أعد التحقق أدناه.',
    '1. Click the lock or site settings icon next to your browser address bar.\n2. Open Permissions, then Notifications, choose Allow, and recheck below.',
  ],
  'notificationsBlockedIos': [
    '1. افتح إعدادات \u2066iPhone\u2069 أو \u2066iPad\u2069 ثم الإشعارات.\n2. اختر كنيسة مكسيموس ودوماديوس ثم فعّل السماح بالإشعارات.',
    '1. Open iPhone or iPad Settings, then Notifications.\n2. Select Church App and turn on Allow Notifications.',
  ],
  'notificationsBlockedTitle': ['الإشعارات محظورة في متصفحك', 'Notifications are blocked in your browser'],
  'notificationsBlockedTitleApp': ['الإشعارات غير مفعلة لهذا التطبيق', 'Notifications are blocked for this app'],
  'notificationsComingSoon': ['خدمة الإشعارات عبر المتصفح قادمة قريبًا', 'Web push notifications are coming soon'],
  'notificationsCopyFailed': ['تعذّر النسخ التلقائي — انسخ الرابط يدويًا:', 'Auto-copy blocked — copy link manually:'],
  'notificationsCopyLink': ['نسخ الرابط للمتصفح', 'Copy link for browser'],
  'notificationsOpenSettingsButton': ['فتح إعدادات التطبيق', 'Open app settings'],
  'notificationsAllowing': ['جارٍ طلب الإذن…', 'Requesting permission…'],
  'notificationsAllowedNow': ['تم السماح بالإشعارات.', 'Notifications allowed.'],
  'notificationsPromptDismissed': [
    'لم يتم اختيار إذن بعد (ربما أُغلقت نافذة المتصفح أو منعها المتصفح). اضغط الزر مرة أخرى، أو افتح إعدادات الموقع (أيقونة القفل بجانب العنوان) واسمح بالإشعارات ثم أعد تحميل الصفحة.',
    'No permission was chosen yet (the browser prompt may have been closed or blocked). Tap the button again, or open the site settings (lock icon next to the address bar), allow notifications, then reload the page.'
  ],
  'notificationsPermissionDisabled': [
    'الإشعارات غير مفعلة. يُرجى السماح بالإشعارات من إعدادات المتصفح أو النظام.',
    'Notifications disabled. Please allow notifications in device or browser settings.',
  ],
  'notificationsEnableButton': ['تفعيل الإشعارات', 'Enable notifications'],
  'notificationsEnabledChip': ['الإشعارات مفعلة', 'Notifications enabled'],
  'notificationsInAppBrowser': ['أنت تفتح الموقع من داخل تطبيق (مثل \u2066Facebook\u2069 أو \u2066WhatsApp\u2069). للحصول على أفضل تجربة وتفعيل التنبيهات، افتح الموقع في متصفح \u2066Safari\u2069 أو \u2066Chrome\u2069.', 'You are viewing this site inside an app (such as Facebook or WhatsApp). To enable notifications, open the link in Safari or Chrome.'],
  'notificationsInboxClear': ['مسح السجل', 'Clear history'],
  'notificationsInboxEmpty': ['لا توجد إشعارات سابقة في هذا المتصفح.', 'No previous notifications in this browser.'],
  'notificationsInboxTitle': ['سجل الإشعارات المستلمة', 'Received notifications'],
  'notificationsIosFocusNote': ['على \u2066iPhone\u2069، يُرجى استخدام نمط التركيز (\u2066Focus Mode\u2069) في إعدادات الهاتف لتحديد ساعات الهدوء.', 'On iPhone, please use Focus Mode in Settings to set quiet hours.'],
  'notificationsIosNeedsInstallBody': ['على \u2066iPhone\u2069 تعمل الإشعارات من \u2066iOS 16.4\u2069 فأحدث، بعد إضافة الموقع إلى الشاشة الرئيسية. اضغط زر المشاركة ثم «إضافة إلى الشاشة الرئيسية»، ثم افتح التطبيق من الشاشة الرئيسية لتفعيل الإشعارات.', 'On iPhone, notifications need iOS 16.4 or later and the site added to your Home Screen. Tap the Share button, select "Add to Home Screen", then open the app from your home screen to enable notifications.'],
  'notificationsIosNeedsInstallTitle': ['لتفعيل الإشعارات على \u2066iPhone\u2069', 'To enable notifications on iPhone'],
  'notificationsIosStep1': ['اضغط زر المشاركة (\u2066Share\u2069) في أسفل شاشة \u2066Safari\u2069', 'Tap the Share button at the bottom of Safari'],
  'notificationsIosStep2': ['اختر «إضافة إلى الشاشة الرئيسية» (\u2066Add to Home Screen\u2069)', 'Select "Add to Home Screen"'],
  'notificationsIosStep3': ['افتح التطبيق من الشاشة الرئيسية لتفعيل التنبيهات', 'Open the app from your Home Screen to enable notifications'],
  'notificationsIosTooOld': ['يتطلب تلقي الإشعارات على \u2066iPhone\u2069 تحديث نظام \u2066iOS\u2069 إلى الإصدار \u206616.4\u2069 أو أحدث.', 'Web push notifications on iPhone require iOS 16.4 or later.'],
  'notificationsLinkCopied': ['تم نسخ الرابط', 'Link copied'],
  'notificationsQuietNoteWeb': ['آية اليوم وقراءات القطمارس والأعياد متوفرة مباشرة في الصفحة الرئيسية.', 'Daily verse, Katameros readings, and feast commemorations are available directly on the home page.'],
  'notificationsRecheckButton': ['التحقق من الإذن مجددًا', 'Check permission again'],
  'notificationsRegisterFailed': ['تعذّر تسجيل إشعارات المتصفح حاليًا، يُرجى المحاولة لاحقًا.', 'Could not register browser notifications at this time. Please try again later.'],
  'notificationsTestButton': ['جرّب إشعارًا', 'Test notification'],
  'notificationsTestSent': ['تم إرسال إشعار تجريبي للمتصفح', 'Test notification sent to browser'],
  'notificationsTestSentApp': ['تم إرسال إشعار تجريبي على هذا الجهاز', 'Test notification sent to this device'],
  'notificationsUnsubscribeAll': ['إيقاف كل الإشعارات', 'Turn off all notifications'],
  'notificationsUnsubscribeConfirm': ['تم إيقاف جميع الإشعارات', 'All notifications turned off'],
  'notificationsUnsubscribeFailed': [
    'لم نتمكن من حفظ إيقاف الإشعارات الآن؛ سنعيد المحاولة تلقائيًا.',
    'Could not save opt-out on server; it will retry automatically.',
  ],
  'notificationsSyncFailed': [
    'لم نتمكن من حفظ اختيارات الإشعارات الآن؛ سنعيد المحاولة تلقائيًا.',
    'Could not sync notifications with server; it will retry automatically.',
  ],
  'notificationsUnsupported': ['هذا المتصفح لا يدعم تلقي الإشعارات.', 'This browser does not support push notifications.'],
  'notificationsUnsupportedApp': [
    'الإشعارات المجدولة غير مدعومة على هذا الجهاز حاليًا.',
    'Scheduled notifications are not supported on this device yet.',
  ],
  'quietHoursEnableTitle': ['تفعيل ساعات الهدوء', 'Enable quiet hours'],
  'quietHoursFrom': ['من', 'From'],
  'quietHoursIosNativeNote': [
    'على \u2066iPhone\u2069، قد تصل إشعارات الكنيسة بصوت عندما يكون التطبيق مغلقًا. لكتم الصوت تمامًا خلال ساعات الهدوء استخدم نمط التركيز (\u2066Focus\u2069) في إعدادات الهاتف.',
    'On iPhone, church alerts may still play a sound while the app is closed. To fully silence them during quiet hours, use Focus in iPhone Settings.',
  ],
  'quietHoursRemindersTitle': [
    'تطبيق ساعات الهدوء على تذكيراتي',
    'Silence my personal reminders during quiet hours',
  ],
  'quietHoursSameTimeError': [
    'لا يمكن أن يتطابق وقت البداية مع وقت النهاية',
    'Start and end times cannot be the same',
  ],
  'quietHoursSubtitleApp': [
    'تأجيل إشعارات الآية والقراءات والأعياد حتى انتهاء ساعات الهدوء، وإسكات التنبيهات الواردة خلالها.',
    'Shifts daily verse, readings, and feasts until quiet hours end and silences alerts.',
  ],
  'quietHoursSubtitleWeb': [
    'تصل إشعارات المتصفح بصمت دون صوت خلال ساعات الهدوء.',
    'Browser alerts are delivered silently during quiet hours.',
  ],
  'quietHoursTitle': ['ساعات الهدوء', 'Quiet hours'],
  'quietHoursTo': ['إلى', 'To'],
};

/// The visitor's notification preferences and reminders page (`/notifications`, ADR-057).
class NotificationsPage extends ConsumerStatefulWidget {
  final bool? isWeb;
  const NotificationsPage({super.key, this.isWeb});

  /// Preloads the deferred web-push library outside `FakeAsync` test zones
  /// so Dart VM deferred loading does not stall across `testWidgets` cases.
  @visibleForTesting
  static Future<void> preloadWebPushForTest() => web_push.loadLibrary();

  /// Returns a shareable notifications URL matching the active web deployment
  /// (preview channel or prod) without query parameters or URL fragments.
  @visibleForTesting
  static String shareableNotificationsUrlForUri(Uri base) {
    if ((base.scheme == 'http' || base.scheme == 'https') && base.host.isNotEmpty) {
      final path = base.path.isEmpty ? '/notifications' : base.path;
      return Uri(
        scheme: base.scheme,
        userInfo: base.userInfo,
        host: base.host,
        port: base.hasPort ? base.port : null,
        path: path,
      ).toString();
    }
    return 'https://maximos-domadios-church.web.app/notifications';
  }

  /// Returns the localization key for denied-permission steps on the active platform.
  @visibleForTesting
  static String blockedInstructionsKey({
    required bool isWeb,
    required InstallOs os,
    TargetPlatform? targetPlatform,
  }) {
    if (!isWeb) {
      return (targetPlatform ?? defaultTargetPlatform) == TargetPlatform.iOS
          ? 'notificationsBlockedIos'
          : 'notificationsBlockedAndroid';
    }
    return switch (os) {
      InstallOs.ios => 'notificationsBlockedIos',
      InstallOs.android => 'notificationsBlockedChrome',
      InstallOs.desktop || InstallOs.other => 'notificationsBlockedDesktop',
    };
  }

  @override
  ConsumerState<NotificationsPage> createState() => _NotificationsPageState();
}

class _PushView {
  const _PushView({
    required this.permState,
    required this.pushSettings,
    required this.pushEnv,
    required this.prefs,
    required this.prefsNotifier,
    required this.isWeb,
    required this.os,
  });

  final PushPermissionState permState;
  final PushSettings pushSettings;
  final PushEnv pushEnv;
  final PushPrefs prefs;
  final PushPrefsNotifier prefsNotifier;
  final bool isWeb;
  final InstallOs os;

  bool get canConfigurePush =>
      permState == PushPermissionState.granted || permState == PushPermissionState.defaultState;
}

TextStyle _noteStyle(Color color, {double height = 1.45, FontWeight? weight}) =>
    TextStyle(fontSize: 14, color: color, height: height, fontWeight: weight);

class _NotificationsPageState extends ConsumerState<NotificationsPage> with WidgetsBindingObserver {
  dynamic _webPushRepo;
  PushEnv? _webPushEnv;
  WebPushBridge? _webPushBridge;
  Future<bool>? _syncInFlight;
  bool _copyFailed = false;

  /// The browser permission prompt is open (the button shows progress).
  bool _requestingPermission = false;

  /// The last prompt ended with no choice (still `default`).
  bool _promptDismissed = false;
  final DeferredActionHandle _deferredHandle = DeferredActionHandle();

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    final isWeb = widget.isWeb ?? kIsWeb;
    if (isWeb) {
      WidgetsBinding.instance.addPostFrameCallback((_) async {
        if (!mounted || !context.mounted) return;
        final pushEnv = ref.read(pushEnvProvider);
        final state = readWebPushStorageState(pushEnv);
        if (state == null || !state.pendingSync || state.syncedToken == null) return;
        final prefs = ref.read(pushPrefsProvider);
        if (pushEnv.permission != 'granted' && prefs.types.isNotEmpty) return;
        final pushSettings = ref.read(pushSettingsProvider);
        if (!pushSettings.webReady) return;
        final loaded = await loadDeferredLibraryWithStaleReload(
          loadLibrary: web_push.loadLibrary,
          section: 'notifications',
          source: 'web_push_resume',
          handle: _deferredHandle,
        );
        if (!loaded || !mounted) return;
        try {
          final bridge = ref.read(webPushBridgeProvider);
          final repo = _repoFor(pushEnv, bridge);
          if (!repo.canWriteInEnvironment) return;
          final reminders = mounted ? ref.read(userRemindersProvider) : <Reminder>[];
          await repo.resumePendingSync(prefs: prefs, reminders: reminders);
        } catch (e, st) {
          ErrorReporting.capture(e, st, section: 'notifications', source: 'web_push_resume');
        }
      });
    } else {
      WidgetsBinding.instance.addPostFrameCallback((_) => _refreshNativePermission());
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && !(widget.isWeb ?? kIsWeb)) {
      _refreshNativePermission();
    }
  }

  Future<void> _refreshNativePermission() async {
    if (!mounted) return;
    final pushEnv = ref.read(pushEnvProvider);
    final prev = ref.read(pushPermissionProvider);
    final next = await pushEnv.refreshPermission();
    if (!mounted) return;
    if (next != prev) {
      ref.invalidate(pushPermissionProvider);
    }
  }

  @override
  void dispose() {
    _deferredHandle.dispose();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  dynamic _repoFor(PushEnv pushEnv, WebPushBridge bridge) {
    if (_webPushRepo == null || !identical(_webPushEnv, pushEnv) || !identical(_webPushBridge, bridge)) {
      _webPushEnv = pushEnv;
      _webPushBridge = bridge;
      _webPushRepo = web_push.WebPushRepository.sharedFor(pushEnv, bridge: bridge);
    }
    return _webPushRepo;
  }

  PushPermissionState _resolveState({
    required InstallOsInfo osInfo,
    required String userAgent,
    required bool isStandalone,
    required PushEnv pushEnv,
    required String permission,
    required bool isWeb,
  }) {
    if (!isWeb) {
      if (!pushEnv.isSupported) return PushPermissionState.unsupported;
      if (permission == 'granted') return PushPermissionState.granted;
      if (permission == 'denied') return PushPermissionState.denied;
      return PushPermissionState.defaultState;
    }

    if (osInfo.os == InstallOs.ios && iosTooOldForPush(userAgent)) {
      // iOS < 16.4 has no web push at all, installed or not.
      return PushPermissionState.iosTooOld;
    }

    if (osInfo.inAppBrowser) {
      return PushPermissionState.inAppBrowser;
    }

    if (osInfo.os == InstallOs.ios) {
      if (!isStandalone) {
        return PushPermissionState.iosNeedsInstall;
      }
      if (!pushEnv.isSupported) {
        return PushPermissionState.iosTooOld;
      }
    }

    if (!pushEnv.isSupported) {
      return PushPermissionState.unsupported;
    }

    final p = permission;
    if (p == 'granted') return PushPermissionState.granted;
    if (p == 'denied') return PushPermissionState.denied;
    return PushPermissionState.defaultState;
  }

  void _showSyncErrorIfNeeded(BuildContext context, bool syncOk) {
    if (!syncOk && _webPushRepo?.syncedToken != null && context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(context.tr('notificationsSyncFailed')),
        ),
      );
    }
  }

  String _currentLang(BuildContext context) => context.isAr ? 'ar' : 'en';

  Future<bool> _syncWebPush(
    BuildContext context,
    WidgetRef ref,
    PushEnv pushEnv,
    PushSettings pushSettings, {
    PushPrefs? overridePrefs,
    required bool isWeb,
    bool immediate = false,
  }) {
    if (!isWeb) return Future.value(true);
    // Capture fallback snapshots synchronously before any await so unmounting
    // mid-flight never aborts the server sync or touches a disposed WidgetRef.
    final fallbackLang = _currentLang(context);
    final bridge = ref.read(webPushBridgeProvider);
    final PushPrefs fallbackPrefs = overridePrefs ?? ref.read(pushPrefsProvider);
    final List<Reminder> fallbackReminders = ref.read(userRemindersProvider);
    final prev = _syncInFlight;
    final next = () async {
      if (prev != null) {
        try {
          await prev;
        } catch (_) {}
      }
      return _syncWebPushSerialized(
        ref,
        pushEnv,
        bridge,
        pushSettings,
        fallbackLang: fallbackLang,
        fallbackPrefs: fallbackPrefs,
        fallbackReminders: fallbackReminders,
        overridePrefs: overridePrefs,
        immediate: immediate,
      );
    }();
    _syncInFlight = next;
    return next.whenComplete(() {
      if (identical(_syncInFlight, next)) _syncInFlight = null;
    });
  }

  void _showSyncFailedSnackBar() {
    if (!mounted || !context.mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(context.tr('notificationsSyncFailed'))),
    );
  }

  Future<bool> _syncWebPushSerialized(
    WidgetRef ref,
    PushEnv pushEnv,
    WebPushBridge bridge,
    PushSettings pushSettings, {
    required String fallbackLang,
    required PushPrefs fallbackPrefs,
    required List<Reminder> fallbackReminders,
    PushPrefs? overridePrefs,
    bool immediate = false,
  }) async {
    final loaded = await loadDeferredLibraryWithStaleReload(
      loadLibrary: web_push.loadLibrary,
      section: 'notifications',
      source: 'web_push_sync',
      handle: _deferredHandle,
    );
    if (!loaded) {
      _showSyncFailedSnackBar();
      return false;
    }
    try {
      final repo = _repoFor(pushEnv, bridge);
      if (!repo.canWriteInEnvironment) return true;
      final hadTokenBefore = repo.syncedToken != null;
      final liveLang = mounted && context.mounted ? _currentLang(context) : fallbackLang;
      PushPrefs prefs = overridePrefs ?? (mounted ? ref.read(pushPrefsProvider) : fallbackPrefs);
      if (prefs.lang != liveLang) {
        if (mounted) {
          ref.read(pushPrefsProvider.notifier).setLang(liveLang);
        }
        prefs = prefs.copyWith(lang: liveLang);
      }

      if (repo.syncedToken == null) {
        if (prefs.types.isEmpty) {
          return true;
        }
        if (pushSettings.vapidKey.trim().isEmpty) {
          return false;
        }
        final token = await repo.enable(vapidKey: pushSettings.vapidKey);
        if (token == null) {
          if (mounted && context.mounted) {
            ScaffoldMessenger.of(context).showSnackBar(
              SnackBar(
                content: Text(context.tr('notificationsRegisterFailed')),
              ),
            );
          }
          return false;
        }
        // Reconcile against any opt-out / toggle changes made while enable() ran.
        if (overridePrefs == null) {
          final postEnableLang = mounted && context.mounted ? _currentLang(context) : liveLang;
          prefs = mounted ? ref.read(pushPrefsProvider) : fallbackPrefs;
          if (prefs.lang != postEnableLang) {
            if (mounted) {
              ref.read(pushPrefsProvider.notifier).setLang(postEnableLang);
            }
            prefs = prefs.copyWith(lang: postEnableLang);
          }
        }
      }

      if (repo.syncedToken != null) {
        if (!hadTokenBefore) {
          unawaited(bridge.syncQuietHours(prefs));
        }
        final reminders = mounted ? ref.read(userRemindersProvider) : fallbackReminders;
        final shouldImmediate = immediate || !hadTokenBefore || prefs.types.isEmpty;
        return (await repo.syncPreferences(
              prefs: prefs,
              reminders: reminders,
              immediate: shouldImmediate,
            )) ==
            true;
      }
      return false;
    } catch (e, st) {
      ErrorReporting.capture(e, st, section: 'notifications', source: 'web_push_sync');
      return false;
    }
  }

  @override
  Widget build(BuildContext context) {
    registerStrings(notificationsPageStrings);
    setDocumentRouteMeta(
      path: '/notifications',
      indexable: false,
      title: context.documentTitle(context.tr('notifications')),
    );

    final web = widget.isWeb ?? kIsWeb;
    final pushSettings = ref.watch(pushSettingsProvider);
    final pushEnv = ref.watch(pushEnvProvider);
    if (!pushSettings.enabled) return _buildDisabledPage(context, web);

    final installEnv = ref.watch(installEnvProvider);
    final prefs = ref.watch(pushPrefsProvider);
    final prefsNotifier = ref.read(pushPrefsProvider.notifier);

    final osInfo = detectInstallOs(
      userAgent: installEnv.userAgent,
      platform: installEnv.platform,
      maxTouchPoints: installEnv.maxTouchPoints,
    );

    final permState = _resolveState(
      osInfo: osInfo,
      userAgent: installEnv.userAgent,
      isStandalone: installEnv.isStandalone,
      pushEnv: pushEnv,
      permission: ref.watch(pushPermissionProvider),
      isWeb: web,
    );

    final view = _PushView(
      permState: permState,
      pushSettings: pushSettings,
      pushEnv: pushEnv,
      prefs: prefs,
      prefsNotifier: prefsNotifier,
      isWeb: web,
      os: osInfo.os,
    );
    return _buildPage(context, view);
  }

  Widget _buildPage(BuildContext context, _PushView view) {
    final web = view.isWeb;
    return PageBody(
      maxContentWidth: 720,
      header: CustomizablePageHeader(
        pageKey: CustomizablePages.notifications,
        title: context.tr('notifications'),
        icon: Icons.notifications_active_outlined,
      ),
      children: [
        const PageIntro(pageKey: CustomizablePages.notifications),
        _buildStatusCard(context, view),
        if (!web && defaultTargetPlatform == TargetPlatform.android) _buildBatteryGuideButton(context),
        SectionTitle(
          context.tr('visitorPushTypesTitle'),
          icon: Icons.tune_rounded,
          compact: true,
        ),
        if (!view.canConfigurePush) ..._buildLockedHint(context),
        _buildTypesCard(context, view),
        if (web) _buildWebQuietNote(context),
        if (view.prefs.types.isNotEmpty) ..._buildUnsubscribeAll(context, view),
        const SizedBox(height: 14),
        _buildQuietHoursSection(context, view),
        const SizedBox(height: 28),
        const MyRemindersSection(),
        if (web) ...[
          const SizedBox(height: 28),
          _WebPushInboxSection(bridge: ref.watch(webPushBridgeProvider), isWeb: web),
        ],
        const SizedBox(height: 32),
      ],
    );
  }

  Widget _buildDisabledPage(BuildContext context, bool web) {
    return PageBody(
      maxContentWidth: 720,
      children: [
        EmptyState(
          icon: Icons.notifications_off_outlined,
          message: context.tr(web ? 'notificationsUnsupported' : 'notificationsUnsupportedApp'),
        ),
      ],
    );
  }

  Widget _buildBatteryGuideButton(BuildContext context) {
    final pal = context.pal;
    return Padding(
      padding: const EdgeInsets.only(top: 6),
      child: Align(
        alignment: AlignmentDirectional.centerStart,
        child: TextButton.icon(
          style: TextButton.styleFrom(minimumSize: const Size(48, 48), foregroundColor: pal.primary),
          icon: Icon(Icons.battery_saver_outlined, size: 18, color: pal.primary),
          label: Text(context.tr('notificationsBatteryGuideLink'), style: _noteStyle(pal.primary, height: 1.4)),
          onPressed: () => context.go('/notifications/battery'),
        ),
      ),
    );
  }

  List<Widget> _buildLockedHint(BuildContext context) {
    return [
      Text(
        context.tr('notificationsLockedHint'),
        key: const Key('notificationsLockedHint'),
        style: _noteStyle(context.pal.muted),
      ),
      const SizedBox(height: 8),
    ];
  }

  Widget _buildTypesCard(BuildContext context, _PushView view) {
    final pal = context.pal;
    final platformKey = view.isWeb ? 'web' : 'app';
    final availableTypes = view.pushSettings.offered
        .where((type) => channelOf(type, platformKey) != PlatformOwnerChannel.none)
        .toList();
    return PosterSurfaceCard(
      padding: EdgeInsets.zero,
      child: Material(
        type: MaterialType.transparency,
        child: Column(
          children: [
            for (int i = 0; i < availableTypes.length; i++) ...[
              if (i > 0) Divider(height: 1, color: pal.hairline),
              _buildTypeTile(context, view, availableTypes[i]),
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildWebQuietNote(BuildContext context) {
    return Padding(
      padding: const EdgeInsetsDirectional.only(top: 10, start: 4, end: 4),
      child: Text(context.tr('notificationsQuietNoteWeb'), style: _noteStyle(context.pal.muted)),
    );
  }

  List<Widget> _buildUnsubscribeAll(BuildContext context, _PushView view) {
    final pal = context.pal;
    return [
      const SizedBox(height: 14),
      Align(
        alignment: AlignmentDirectional.centerStart,
        child: OutlinedButton(
          style: OutlinedButton.styleFrom(
            minimumSize: const Size(48, 48),
            foregroundColor: pal.alert,
            side: BorderSide(color: pal.alert),
          ),
          onPressed: () => _onUnsubscribeAll(context, view),
          child: Text(context.tr('notificationsUnsubscribeAll')),
        ),
      ),
    ];
  }

  Future<void> _onUnsubscribeAll(BuildContext context, _PushView view) async {
    final confirmed = await _confirmNotificationsAction(
      context,
      title: context.tr('notificationsConfirmUnsubscribeTitle'),
      body: context.tr('notificationsConfirmUnsubscribeBody'),
    );
    if (!confirmed || !context.mounted) return;
    view.prefsNotifier.clearAll();
    var ok = true;
    if (view.isWeb) {
      ok = await _syncWebPush(
        context,
        ref,
        view.pushEnv,
        view.pushSettings,
        overridePrefs: view.prefs.copyWith(
          types: const {},
          lang: context.isAr ? 'ar' : 'en',
          updatedAt: DateTime.now().toUtc(),
        ),
        isWeb: view.isWeb,
      );
    }
    if (context.mounted) {
      _showSnack(context, ok ? 'notificationsUnsubscribeConfirm' : 'notificationsUnsubscribeFailed');
    }
  }

  void _showSnack(BuildContext context, String key) {
    if (!context.mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(context.tr(key))));
  }

  Widget _buildStatusCard(BuildContext context, _PushView view) {
    final pal = context.pal;
    return switch (view.permState) {
      PushPermissionState.inAppBrowser => _buildInAppBrowserCard(context),
      PushPermissionState.iosNeedsInstall => _buildIosNeedsInstallCard(context),
      PushPermissionState.iosTooOld =>
        _buildAlertBox(pal, Icons.system_update_alt, context.tr('notificationsIosTooOld'), pal.alert),
      PushPermissionState.unsupported => _buildAlertBox(
          pal,
          Icons.notifications_off_outlined,
          context.tr(view.isWeb ? 'notificationsUnsupported' : 'notificationsUnsupportedApp'),
          pal.muted,
        ),
      PushPermissionState.denied => _buildDeniedCard(context, view),
      PushPermissionState.defaultState => _buildPermissionPromptCard(context, view),
      PushPermissionState.granted => _buildGrantedCard(context, view),
    };
  }

  Widget _buildInAppBrowserCard(BuildContext context) {
    final pal = context.pal;
    return PosterSurfaceCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _buildIconMessageRow(pal, Icons.open_in_browser, pal.alert, context.tr('notificationsInAppBrowser')),
          const SizedBox(height: 12),
          OutlinedButton.icon(
            style: OutlinedButton.styleFrom(minimumSize: const Size(48, 48)),
            icon: const Icon(Icons.copy, size: 18),
            label: Text(context.tr('notificationsCopyLink')),
            onPressed: () => _copyShareableLink(context),
          ),
          if (_copyFailed) ..._buildCopyFailedNote(context),
        ],
      ),
    );
  }

  Future<void> _copyShareableLink(BuildContext context) async {
    final url = NotificationsPage.shareableNotificationsUrlForUri(Uri.base);
    try {
      await Clipboard.setData(ClipboardData(text: url));
      if (mounted) setState(() => _copyFailed = false);
      if (context.mounted) _showSnack(context, 'notificationsLinkCopied');
    } catch (_) {
      if (mounted) setState(() => _copyFailed = true);
    }
  }

  List<Widget> _buildCopyFailedNote(BuildContext context) {
    final pal = context.pal;
    return [
      const SizedBox(height: 10),
      Text(context.tr('notificationsCopyFailed'), style: _noteStyle(pal.muted)),
      const SizedBox(height: 4),
      SelectableText(
        NotificationsPage.shareableNotificationsUrlForUri(Uri.base),
        textDirection: TextDirection.ltr,
        style: _noteStyle(pal.primaryDeep, weight: FontWeight.w600),
      ),
    ];
  }

  Widget _buildIosNeedsInstallCard(BuildContext context) {
    final pal = context.pal;
    return PosterSurfaceCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _buildIosInstallTitle(context),
          const SizedBox(height: 8),
          Text(context.tr('notificationsIosNeedsInstallBody'), style: _noteStyle(pal.muted, height: 1.5)),
          const SizedBox(height: 12),
          _buildIosStep(context, icon: Icons.ios_share, text: context.tr('notificationsIosStep1')),
          const SizedBox(height: 8),
          _buildIosStep(context, icon: Icons.add_box_outlined, text: context.tr('notificationsIosStep2')),
          const SizedBox(height: 8),
          _buildIosStep(context, icon: Icons.open_in_new, text: context.tr('notificationsIosStep3')),
        ],
      ),
    );
  }

  Widget _buildIosInstallTitle(BuildContext context) {
    final pal = context.pal;
    return Row(
      children: [
        Icon(Icons.apple, color: pal.goldText, size: 22),
        const SizedBox(width: 8),
        Expanded(
          child: Text(
            context.tr('notificationsIosNeedsInstallTitle'),
            style: TextStyle(fontWeight: FontWeight.bold, fontSize: 15, color: pal.ink),
          ),
        ),
      ],
    );
  }

  Widget _buildDeniedCard(BuildContext context, _PushView view) {
    return PosterSurfaceCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _buildDeniedTitleRow(context, view),
          const SizedBox(height: 10),
          _buildDeniedInstructions(context, view),
          const SizedBox(height: 12),
          _buildDeniedActions(context, view),
          const SizedBox(height: 10),
          Text(context.tr('notificationsPrivacyNote'), style: _noteStyle(context.pal.muted)),
        ],
      ),
    );
  }

  Widget _buildDeniedTitleRow(BuildContext context, _PushView view) {
    final pal = context.pal;
    return Row(
      children: [
        Icon(Icons.block, color: pal.alert, size: 20),
        const SizedBox(width: 8),
        Expanded(
          child: Text(
            context.tr(view.isWeb ? 'notificationsBlockedTitle' : 'notificationsBlockedTitleApp'),
            style: TextStyle(fontWeight: FontWeight.bold, fontSize: 14.5, color: pal.alert),
          ),
        ),
      ],
    );
  }

  Widget _buildDeniedInstructions(BuildContext context, _PushView view) {
    final pal = context.pal;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(Icons.lock_outline, color: pal.muted, size: 18),
        const SizedBox(width: 8),
        Expanded(
          child: Text(
            context.tr(NotificationsPage.blockedInstructionsKey(isWeb: view.isWeb, os: view.os)),
            style: _noteStyle(pal.ink, height: 1.5),
          ),
        ),
      ],
    );
  }

  Widget _buildDeniedActions(BuildContext context, _PushView view) {
    return Wrap(
      spacing: 8,
      runSpacing: 8,
      children: [
        if (!view.isWeb)
          OutlinedButton.icon(
            style: OutlinedButton.styleFrom(minimumSize: const Size(48, 48)),
            icon: const Icon(Icons.settings_outlined, size: 18),
            label: Text(context.tr('notificationsOpenSettingsButton')),
            onPressed: () async {
              await view.pushEnv.openSystemSettings();
            },
          ),
        OutlinedButton.icon(
          style: OutlinedButton.styleFrom(minimumSize: const Size(48, 48)),
          icon: const Icon(Icons.refresh, size: 18),
          label: Text(context.tr('notificationsRecheckButton')),
          onPressed: () => _recheckPermission(view),
        ),
      ],
    );
  }

  Future<void> _recheckPermission(_PushView view) async {
    if (!view.isWeb) await view.pushEnv.refreshPermission();
    if (!mounted) return;
    _onPermissionChanged();
  }

  void _onPermissionChanged() => ref.invalidate(pushPermissionProvider);

  Widget _buildPermissionPromptCard(BuildContext context, _PushView view) {
    return PosterSurfaceCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _buildPromptTitleRow(context, view),
          const SizedBox(height: 8),
          Text(
            context.tr(view.isWeb ? 'notificationsAllowPromptBody' : 'notificationsAllowPromptBodyApp'),
            style: _noteStyle(context.pal.muted, height: 1.5),
          ),
          const SizedBox(height: 14),
          _buildAllowButton(context, view),
          if (_promptDismissed && !_requestingPermission) _buildPromptDismissedNote(context),
          if (view.isWeb && !view.pushSettings.canRequestPermission) _buildComingSoonNote(context),
        ],
      ),
    );
  }

  Widget _buildPromptTitleRow(BuildContext context, _PushView view) {
    final pal = context.pal;
    return Row(
      children: [
        Icon(Icons.notifications_active_outlined, color: pal.goldText, size: 22),
        const SizedBox(width: 10),
        Expanded(
          child: Text(
            context.tr(view.isWeb ? 'notificationsAllowPromptTitle' : 'notificationsAllowPromptTitleApp'),
            style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold, color: pal.primaryDeep),
          ),
        ),
      ],
    );
  }

  Widget _buildAllowButton(BuildContext context, _PushView view) {
    final pal = context.pal;
    final canRequest = view.isWeb ? view.pushSettings.canRequestPermission : view.pushSettings.enabled;
    return FilledButton.icon(
      icon: _requestingPermission
          ? SizedBox(
              width: 18,
              height: 18,
              child: CircularProgressIndicator(strokeWidth: 2, color: pal.disabledSpinnerFor()),
            )
          : const Icon(Icons.notifications_active),
      label: Text(_requestingPermission
          ? context.tr('notificationsAllowing')
          : context.tr(view.isWeb ? 'notificationsAllowBrowserButton' : 'notificationsEnableButton')),
      style: FilledButton.styleFrom(minimumSize: const Size(48, 48)),
      onPressed: canRequest && !_requestingPermission ? () => _onAllowPressed(context, view) : null,
    );
  }

  Widget _buildPromptDismissedNote(BuildContext context) {
    return Padding(
      key: const Key('notificationsPromptDismissed'),
      padding: const EdgeInsets.only(top: 8),
      child: Text(context.tr('notificationsPromptDismissed'), style: _noteStyle(context.pal.alert, height: 1.5)),
    );
  }

  Widget _buildComingSoonNote(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: Text(
        context.tr('notificationsComingSoon'),
        style: _noteStyle(context.pal.muted),
        textAlign: TextAlign.center,
      ),
    );
  }

  Future<void> _onAllowPressed(BuildContext context, _PushView view) async {
    setState(() {
      _requestingPermission = true;
      _promptDismissed = false;
    });
    final res = await _requestPermissionOrDefault();
    if (!mounted) return;
    setState(() {
      _requestingPermission = false;
      _promptDismissed = res != 'granted' && res != 'denied';
    });
    if (!context.mounted) return;
    await _handlePromptResult(context, view, res);
    if (!mounted) return;
    _onPermissionChanged();
  }

  Future<String> _requestPermissionOrDefault() async {
    try {
      return await ref.read(webPushBridgeProvider).requestPermission();
    } catch (_) {
      return 'default';
    }
  }

  Future<void> _handlePromptResult(BuildContext context, _PushView view, String res) async {
    if (res == 'granted') {
      view.prefsNotifier.firstOptIn();
      if (view.isWeb && context.mounted) {
        final syncOk = await _syncWebPush(context, ref, view.pushEnv, view.pushSettings, isWeb: view.isWeb);
        if (!mounted || !context.mounted) return;
        _showSyncErrorIfNeeded(context, syncOk);
      }
      if (mounted && context.mounted) _showSnack(context, 'notificationsAllowedNow');
    } else if (res == 'denied' && context.mounted) {
      _showSnack(context, 'notificationsPermissionDisabled');
    }
  }

  Widget _buildGrantedCard(BuildContext context, _PushView view) {
    final pal = context.pal;
    return PosterSurfaceCard(
      padding: const EdgeInsets.symmetric(horizontal: Space.posterCard, vertical: Space.m),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final textScale = MediaQuery.textScalerOf(context).scale(16) / 16;
          final isNarrow = constraints.maxWidth < 320 || textScale >= 1.4;
          final textItem = _buildEnabledChip(context, pal);
          final testBtn = _buildTestButton(context, pal, view);
          if (isNarrow) {
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                textItem,
                const SizedBox(height: 8),
                Align(alignment: AlignmentDirectional.centerEnd, child: testBtn),
              ],
            );
          }
          return Row(children: [Expanded(child: textItem), testBtn]);
        },
      ),
    );
  }

  Widget _buildEnabledChip(BuildContext context, OccasionColors pal) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(Icons.check_circle_outline, color: pal.success, size: 20),
        const SizedBox(width: 10),
        Flexible(
          child: Text(
            context.tr('notificationsEnabledChip'),
            style: TextStyle(fontWeight: FontWeight.bold, color: pal.success, fontSize: 14),
          ),
        ),
      ],
    );
  }

  Widget _buildTestButton(BuildContext context, OccasionColors pal, _PushView view) {
    return OutlinedButton.icon(
      style: OutlinedButton.styleFrom(minimumSize: const Size(48, 48), foregroundColor: pal.primary),
      icon: const Icon(Icons.notifications_none, size: 18),
      label: Text(context.tr('notificationsTestButton'), style: const TextStyle(fontSize: 14, height: 1.4)),
      onPressed: () => _sendTestNotification(context, view.isWeb),
    );
  }

  Future<void> _sendTestNotification(BuildContext context, bool isWeb) async {
    final bridge = ref.read(webPushBridgeProvider);
    final title = context.isAr ? 'اختبار الإشعارات' : 'Notification Test';
    final ok = isWeb
        ? await bridge.showSwTestNotification((
            title: title,
            body: context.isAr
                ? 'إشعار تجريبي يعمل بنجاح على هذا المتصفح'
                : 'Test notification received successfully on this browser',
            link: '/notifications',
          ))
        : await bridge.showLocalNotification((
            title: title,
            body: context.isAr
                ? 'تم إرسال إشعار تجريبي بنجاح على هذا الجهاز'
                : 'Test notification sent successfully on this device',
            icon: null,
            link: '/notifications',
          ));
    if (context.mounted) {
      _showSnack(
        context,
        ok ? (isWeb ? 'notificationsTestSent' : 'notificationsTestSentApp') : 'notificationsPermissionDisabled',
      );
    }
  }

  Widget _buildAlertBox(OccasionColors pal, IconData icon, String message, Color color) {
    return PosterSurfaceCard(child: _buildIconMessageRow(pal, icon, color, message));
  }

  Widget _buildIconMessageRow(OccasionColors pal, IconData icon, Color color, String message) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(icon, color: color, size: 22),
        const SizedBox(width: 10),
        Expanded(child: Text(message, style: _noteStyle(pal.ink, height: 1.5))),
      ],
    );
  }

  Widget _buildIosStep(
    BuildContext context, {
    required IconData icon,
    required String text,
  }) {
    final pal = context.pal;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(icon, size: 18, color: pal.primary),
        const SizedBox(width: 10),
        Expanded(
          child: Text(
            text,
            style: _noteStyle(pal.ink),
          ),
        ),
      ],
    );
  }

  Widget _buildTypeTile(BuildContext context, _PushView view, NotifyType type) {
    final pal = context.pal;
    final enabled = view.canConfigurePush;
    final isSelected = view.prefs.types.contains(type);
    final title = context.isAr ? type.labelAr : type.labelEn;
    final desc = context.isAr ? type.descriptionAr : type.descriptionEn;

    return SwitchListTile(
      value: isSelected,
      onChanged: !enabled ? null : (turnOn) => _onTypeToggled(context, view, type, turnOn),
      title: _switchTitle(context, title, enabled: enabled),
      subtitle: Text(desc, style: _noteStyle(pal.muted)),
      activeThumbColor: pal.switchOnThumb,
      activeTrackColor: pal.switchOnTrack,
    );
  }

  Widget _switchTitle(BuildContext context, String text, {required bool enabled}) {
    final pal = context.pal;
    return Text(
      text,
      style: TextStyle(fontWeight: FontWeight.bold, fontSize: 14.5, color: enabled ? pal.ink : pal.muted),
    );
  }

  Future<void> _onTypeToggled(BuildContext context, _PushView view, NotifyType type, bool turnOn) async {
    if (turnOn && view.permState != PushPermissionState.granted) {
      await _requestPermissionThenToggle(context, view, type);
      return;
    }
    view.prefsNotifier.toggleType(type);
    if (_hasWebPushSession(view) && context.mounted) {
      final syncOk = await _syncWebPush(context, ref, view.pushEnv, view.pushSettings, isWeb: view.isWeb);
      if (!mounted || !context.mounted) return;
      _showSyncErrorIfNeeded(context, syncOk);
    }
  }

  bool _hasWebPushSession(_PushView view) =>
      view.isWeb &&
      (view.permState == PushPermissionState.granted || readWebPushStorageState(view.pushEnv)?.syncedToken != null);

  Future<void> _requestPermissionThenToggle(BuildContext context, _PushView view, NotifyType type) async {
    if (view.isWeb && !view.pushSettings.canRequestPermission) return;
    final res = await ref.read(webPushBridgeProvider).requestPermission();
    if (!mounted) return;
    if (res != 'granted') {
      ref.invalidate(pushPermissionProvider);
      if (context.mounted) _showSnack(context, 'notificationsPermissionDisabled');
      return;
    }
    view.prefsNotifier.toggleType(type);
    if (view.isWeb) {
      var syncOk = true;
      if (context.mounted) {
        syncOk = await _syncWebPush(context, ref, view.pushEnv, view.pushSettings, isWeb: view.isWeb);
      }
      if (!mounted || !context.mounted) return;
      ref.invalidate(pushPermissionProvider);
      _showSyncErrorIfNeeded(context, syncOk);
    } else {
      ref.invalidate(pushPermissionProvider);
    }
  }

  static TimeOfDay _parseTimeOfDay(String hm, TimeOfDay fallback) {
    final m = parseHm(hm);
    if (m == null) return fallback;
    return TimeOfDay(hour: m ~/ 60, minute: m % 60);
  }

  static String _formatHm(TimeOfDay t) =>
      '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}';

  Future<void> _pickQuietTime(
    BuildContext context, {
    required bool isFrom,
    required PushPrefs prefs,
    required PushPrefsNotifier prefsNotifier,
  }) async {
    final initial = _parseTimeOfDay(
      isFrom ? prefs.quiet.from : prefs.quiet.to,
      isFrom ? const TimeOfDay(hour: 22, minute: 0) : const TimeOfDay(hour: 7, minute: 0),
    );
    final picked = await showTimePicker(
      context: context,
      initialTime: initial,
      builder: (ctx, child) => MediaQuery(
        data: MediaQuery.of(ctx).copyWith(alwaysUse24HourFormat: false),
        child: child!,
      ),
    );
    if (picked == null || !mounted || !context.mounted) return;
    final hm = _formatHm(picked);
    final other = isFrom ? prefs.quiet.to : prefs.quiet.from;
    if (hm == other) {
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(
            content: Text(context.tr('quietHoursSameTimeError')),
          ),
        );
      return;
    }
    final nextQuiet = isFrom
        ? QuietHours(from: hm, to: prefs.quiet.to)
        : QuietHours(from: prefs.quiet.from, to: hm);
    prefsNotifier.setQuietHours(nextQuiet);
  }

  Widget _buildQuietHoursSection(BuildContext context, _PushView view) {
    final pal = context.pal;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          context.tr('quietHoursTitle'),
          style: AppFonts.heading(size: 18, color: pal.primaryDeep),
        ),
        const SizedBox(height: 10),
        if (view.isWeb && view.os == InstallOs.ios)
          _buildIosFocusNoteCard(context)
        else
          _buildQuietHoursPanel(context, view),
        if (!view.isWeb && defaultTargetPlatform == TargetPlatform.iOS) _buildIosNativeQuietNote(context),
      ],
    );
  }

  Widget _buildIosFocusNoteCard(BuildContext context) {
    final pal = context.pal;
    return PosterSurfaceCard(
      child: _buildIconMessageRow(pal, Icons.nights_stay_outlined, pal.goldText, context.tr('notificationsIosFocusNote')),
    );
  }

  Widget _buildQuietHoursPanel(BuildContext context, _PushView view) {
    return PosterSurfaceCard(
      padding: EdgeInsets.zero,
      child: Material(
        type: MaterialType.transparency,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _buildQuietEnabledSwitch(context, view),
            if (view.prefs.quietHoursEnabled) ..._buildQuietDetails(context, view),
          ],
        ),
      ),
    );
  }

  Widget _buildQuietEnabledSwitch(BuildContext context, _PushView view) {
    final pal = context.pal;
    final enabled = view.canConfigurePush;
    return SwitchListTile(
      key: const Key('quietHoursEnabledSwitch'),
      value: view.prefs.quietHoursEnabled,
      onChanged: enabled ? view.prefsNotifier.setQuietHoursEnabled : null,
      title: _switchTitle(context, context.tr('quietHoursEnableTitle'), enabled: enabled),
      subtitle: Text(
        view.isWeb ? context.tr('quietHoursSubtitleWeb') : context.tr('quietHoursSubtitleApp'),
        style: _noteStyle(pal.muted),
      ),
      activeThumbColor: pal.switchOnThumb,
      activeTrackColor: pal.switchOnTrack,
    );
  }

  List<Widget> _buildQuietDetails(BuildContext context, _PushView view) {
    final pal = context.pal;
    final enabled = view.canConfigurePush;
    return [
      Divider(height: 1, color: pal.hairline),
      Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
        child: Wrap(
          spacing: 12,
          runSpacing: 8,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            _buildQuietTimeButton(context, view, isFrom: true),
            _buildQuietTimeButton(context, view, isFrom: false),
          ],
        ),
      ),
      Divider(height: 1, color: pal.hairline),
      SwitchListTile(
        key: const Key('quietHoursRemindersSwitch'),
        value: view.prefs.remindersRespectQuietHours,
        onChanged: enabled ? view.prefsNotifier.setRemindersRespectQuietHours : null,
        title: _switchTitle(context, context.tr('quietHoursRemindersTitle'), enabled: enabled),
        activeThumbColor: pal.switchOnThumb,
        activeTrackColor: pal.switchOnTrack,
      ),
    ];
  }

  Widget _buildQuietTimeButton(BuildContext context, _PushView view, {required bool isFrom}) {
    final pal = context.pal;
    final fmtTime = context.isAr ? formatTimeArabic : formatTimeLatin;
    final time = isFrom ? view.prefs.quiet.from : view.prefs.quiet.to;
    return OutlinedButton.icon(
      key: Key(isFrom ? 'quietHoursFromBtn' : 'quietHoursToBtn'),
      style: OutlinedButton.styleFrom(minimumSize: const Size(48, 48), foregroundColor: pal.primaryDeep),
      icon: Icon(isFrom ? Icons.bedtime_outlined : Icons.wb_sunny_outlined, size: 18),
      label: Text('${context.tr(isFrom ? 'quietHoursFrom' : 'quietHoursTo')} ${formatWesternBidi(fmtTime(time))}'),
      onPressed: view.canConfigurePush
          ? () => _pickQuietTime(context, isFrom: isFrom, prefs: view.prefs, prefsNotifier: view.prefsNotifier)
          : null,
    );
  }

  Widget _buildIosNativeQuietNote(BuildContext context) {
    final pal = context.pal;
    return Padding(
      key: const Key('quietHoursIosNativeNote'),
      padding: const EdgeInsetsDirectional.only(top: 10, start: 4, end: 4),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(Icons.info_outline, size: 16, color: pal.muted),
          const SizedBox(width: 6),
          Expanded(child: Text(context.tr('quietHoursIosNativeNote'), style: _noteStyle(pal.muted))),
        ],
      ),
    );
  }
}

class _WebPushInboxSection extends StatefulWidget {
  final WebPushBridge bridge;
  final bool isWeb;
  const _WebPushInboxSection({required this.bridge, required this.isWeb});

  @override
  State<_WebPushInboxSection> createState() => _WebPushInboxSectionState();
}

class _WebPushInboxSectionState extends State<_WebPushInboxSection> {
  List<WebInboxItem> _items = const [];
  bool _loading = true;
  StreamSubscription<WebInboxItem>? _sub;

  @override
  void initState() {
    super.initState();
    _bindAndLoad();
  }

  @override
  void didUpdateWidget(covariant _WebPushInboxSection oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.bridge, widget.bridge)) {
      _sub?.cancel();
      _sub = null;
      _loading = true;
      _items = const [];
      _bindAndLoad();
    }
  }

  void _bindAndLoad() {
    _load();
    _sub = widget.bridge.inboxEvents.listen((item) {
      if (!mounted) return;
      setState(() {
        _items = _prependDeduplicated(_items, item);
      });
    });
  }

  static List<WebInboxItem> _deduplicateItems(Iterable<WebInboxItem> items) {
    final seen = <String>{};
    final result = <WebInboxItem>[];
    for (final item in items) {
      if (item.nid.isNotEmpty) {
        if (!seen.add(item.nid)) continue;
      }
      result.add(item);
    }
    return result;
  }

  static List<WebInboxItem> _prependDeduplicated(
    List<WebInboxItem> current,
    WebInboxItem incoming,
  ) {
    if (incoming.nid.isNotEmpty && current.any((e) => e.nid == incoming.nid)) {
      return current;
    }
    return [incoming, ...current];
  }

  @override
  void dispose() {
    _sub?.cancel();
    super.dispose();
  }

  Future<void> _load() async {
    final bridge = widget.bridge;
    try {
      final res = await bridge.readInbox();
      if (mounted && identical(widget.bridge, bridge)) {
        setState(() {
          _items = _deduplicateItems([..._items, ...res]);
          _loading = false;
        });
      }
    } catch (_) {
      if (mounted && identical(widget.bridge, bridge)) {
        setState(() => _loading = false);
      }
    }
  }

  Future<void> _clear() async {
    final confirmed = await _confirmNotificationsAction(
      context,
      title: context.tr('notificationsConfirmInboxClearTitle'),
      body: context.tr('notificationsConfirmInboxClearBody'),
    );
    if (!confirmed || !mounted) return;
    await widget.bridge.clearInbox();
    if (mounted) {
      setState(() {
        _items = const [];
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    if (!widget.isWeb) return const SizedBox.shrink();
    if (_loading) return const SizedBox.shrink();

    final pal = context.pal;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _buildHeader(context, pal),
        const SizedBox(height: 8),
        if (_items.isEmpty)
          PosterStateCard.empty(
            key: const Key('notificationsInboxEmptyCard'),
            icon: Icons.notifications_none_outlined,
            message: context.tr('notificationsInboxEmpty'),
          )
        else
          for (final item in _items) _WebPushInboxCard(item: item),
      ],
    );
  }

  Widget _buildHeader(BuildContext context, OccasionColors pal) {
    return Wrap(
      alignment: WrapAlignment.spaceBetween,
      crossAxisAlignment: WrapCrossAlignment.center,
      spacing: 8,
      runSpacing: 4,
      children: [
        Text(
          context.tr('notificationsInboxTitle'),
          style: AppFonts.heading(size: 18, color: pal.primaryDeep),
        ),
        if (_items.isNotEmpty)
          TextButton(
            key: const Key('notificationsInboxClearBtn'),
            style: TextButton.styleFrom(minimumSize: const Size(48, 48)),
            onPressed: _clear,
            child: Text(context.tr('notificationsInboxClear')),
          ),
      ],
    );
  }
}

class _WebPushInboxCard extends StatelessWidget {
  final WebInboxItem item;

  const _WebPushInboxCard({required this.item});

  @override
  Widget build(BuildContext context) {
    final pal = context.pal;
    final target = safeNotificationLink(item.link);
    final cardKey = item.nid.isNotEmpty ? Key('webPushInboxItem-${item.nid}') : null;

    return Padding(
      padding: const EdgeInsets.only(bottom: Space.s),
      child: PosterSurfaceCard(
        key: cardKey,
        padding: const EdgeInsets.all(Space.posterCard),
        onTap: () => GoRouter.maybeOf(context)?.go(target),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            Expanded(child: _buildTexts(context, pal)),
            const SizedBox(width: 8),
            Icon(Icons.chevron_right, size: 20, color: pal.muted),
          ],
        ),
      ),
    );
  }

  String _receivedLabel(BuildContext context) {
    final cairoAt = CairoTime.fromInstant(item.receivedAt);
    final dateStr = firstStrongIsolate(formatDate(cairoAt, arabic: context.isAr));
    final hm = '${cairoAt.hour.toString().padLeft(2, '0')}:${cairoAt.minute.toString().padLeft(2, '0')}';
    final timeStr = formatWesternBidi(context.isAr ? formatTimeArabic(hm) : formatTimeLatin(hm));
    return '$dateStr • $timeStr';
  }

  Widget _buildTexts(BuildContext context, OccasionColors pal) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          item.title,
          style: TextStyle(fontWeight: FontWeight.bold, fontSize: 15, color: pal.ink, height: 1.4),
        ),
        if (item.body.isNotEmpty) ...[
          const SizedBox(height: 4),
          Text(item.body, style: _noteStyle(pal.muted)),
        ],
        const SizedBox(height: 6),
        Text(_receivedLabel(context), style: _noteStyle(pal.muted, height: 1.4)),
      ],
    );
  }
}

Future<bool> _confirmNotificationsAction(
  BuildContext context, {
  required String title,
  required String body,
}) async {
  final pal = context.pal;
  final result = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: Text(title),
      content: Text(body),
      actions: [
        TextButton(
          key: const Key('confirmDialogCancelBtn'),
          onPressed: () => Navigator.of(ctx).pop(false),
          child: Text(context.tr('notificationsDialogCancel')),
        ),
        FilledButton(
          key: const Key('confirmDialogConfirmBtn'),
          style: FilledButton.styleFrom(backgroundColor: pal.alert, foregroundColor: pal.onAlert),
          onPressed: () => Navigator.of(ctx).pop(true),
          child: Text(context.tr('notificationsDialogConfirm')),
        ),
      ],
    ),
  );
  return result == true;
}
