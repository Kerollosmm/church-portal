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
import '../../domain/cairo_time.dart';
import '../../domain/features.dart';
import '../../domain/models.dart' show parseHm;
import '../../domain/notify_type_meta.dart';
import '../../domain/reminders.dart';
import '../../domain/time_format.dart';
import '../../state/providers.dart';
import '../widgets/common.dart';
import '../widgets/deferred_action.dart';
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
    if (!pushSettings.enabled) {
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

    final pal = context.pal;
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

    // Platform filtering: on web, verse, katameros and feasts are on Home
    final platformKey = web ? 'web' : 'app';
    final availableTypes = pushSettings.offered.where((t) {
      final ch = channelOf(t, platformKey);
      return ch != PlatformOwnerChannel.none;
    }).toList();

    final canConfigurePush =
        permState == PushPermissionState.granted || permState == PushPermissionState.defaultState;

    return PageBody(
      maxContentWidth: 720,
      header: CustomizablePageHeader(
          pageKey: CustomizablePages.notifications,
          title: context.tr('notifications'),
          icon: Icons.notifications_active_outlined,
        ),
        children: [
          const PageIntro(pageKey: CustomizablePages.notifications),

          // Unified state-driven hero card
          _buildStatusCard(
            context,
            pal,
            permState,
            pushSettings,
            pushEnv,
            prefsNotifier,
            ref,
            // Re-read the permission so a grant or denial shows right away.
            () => ref.invalidate(pushPermissionProvider),
            isWeb: web,
            os: osInfo.os,
          ),

          if (!web && defaultTargetPlatform == TargetPlatform.android)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Align(
                alignment: AlignmentDirectional.centerStart,
                child: TextButton.icon(
                  icon: Icon(Icons.battery_saver_outlined, size: 18, color: pal.primary),
                  label: Text(
                    context.tr('notificationsBatteryGuideLink'),
                    style: TextStyle(fontSize: 13, color: pal.primary),
                  ),
                  onPressed: () => context.go('/notifications/battery'),
                ),
              ),
            ),

          // Per-type toggles section
          SectionTitle(
            context.tr('visitorPushTypesTitle'),
            icon: Icons.tune_rounded,
            compact: true,
          ),
          if (!canConfigurePush) ...[
            Text(
              context.tr('notificationsLockedHint'),
              key: const Key('notificationsLockedHint'),
              style: TextStyle(fontSize: 12.5, color: pal.muted),
            ),
            const SizedBox(height: 8),
          ],

          Material(
            color: pal.surface,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(16),
              side: BorderSide(color: pal.hairline),
            ),
            clipBehavior: Clip.antiAlias,
            child: Column(
              children: [
                for (int i = 0; i < availableTypes.length; i++) ...[
                  if (i > 0) Divider(height: 1, color: pal.hairline),
                  _buildTypeTile(
                    context,
                    pal,
                    availableTypes[i],
                    prefs,
                    prefsNotifier,
                    permState,
                    pushEnv,
                    pushSettings,
                    ref,
                    isWeb: web,
                    enabled: canConfigurePush,
                  ),
                ],
              ],
            ),
          ),

          // Muted note about web home-page readings
          if (web)
            Padding(
              padding: const EdgeInsetsDirectional.only(top: 10, start: 4, end: 4),
              child: Text(
                context.tr('notificationsQuietNoteWeb'),
                style: TextStyle(fontSize: 12.5, color: pal.muted.withValues(alpha: 0.9), height: 1.4),
              ),
            ),

          if (prefs.types.isNotEmpty) ...[
            const SizedBox(height: 14),
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: OutlinedButton(
                style: OutlinedButton.styleFrom(
                  minimumSize: const Size(48, 48),
                  foregroundColor: pal.alert,
                  side: BorderSide(color: pal.alert),
                ),
                onPressed: () async {
                  final confirmed = await _confirmNotificationsAction(
                    context,
                    title: context.tr('notificationsConfirmUnsubscribeTitle'),
                    body: context.tr('notificationsConfirmUnsubscribeBody'),
                  );
                  if (!confirmed || !context.mounted) return;
                  prefsNotifier.clearAll();
                  var ok = true;
                  if (web) {
                    ok = await _syncWebPush(
                      context,
                      ref,
                      pushEnv,
                      pushSettings,
                      overridePrefs: prefs.copyWith(
                        types: const {},
                        lang: context.isAr ? 'ar' : 'en',
                        updatedAt: DateTime.now().toUtc(),
                      ),
                      isWeb: web,
                    );
                  }
                  if (context.mounted) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(
                        content: Text(
                          context.tr(ok ? 'notificationsUnsubscribeConfirm' : 'notificationsUnsubscribeFailed'),
                        ),
                      ),
                    );
                  }
                },
                child: Text(context.tr('notificationsUnsubscribeAll')),
              ),
            ),
          ],

          const SizedBox(height: 14),

          // Quiet hours section
          _buildQuietHoursSection(
            context,
            pal,
            prefs,
            prefsNotifier,
            isWeb: web,
            os: osInfo.os,
            enabled: canConfigurePush,
          ),

          const SizedBox(height: 28),

          // My Reminders section
          const MyRemindersSection(),

          if (web) ...[
            const SizedBox(height: 28),
            _WebPushInboxSection(bridge: ref.watch(webPushBridgeProvider), isWeb: web),
          ],

          const SizedBox(height: 32),
        ],
      );
  }

  Widget _buildStatusCard(
    BuildContext context,
    dynamic pal,
    PushPermissionState state,
    PushSettings pushSettings,
    PushEnv pushEnv,
    PushPrefsNotifier prefsNotifier,
    WidgetRef ref,
    VoidCallback onPermissionChanged, {
    required bool isWeb,
    required InstallOs os,
  }) {
    switch (state) {
      case PushPermissionState.inAppBrowser:
        return Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: pal.alert.withValues(alpha: 0.08),
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: pal.alert.withValues(alpha: 0.4)),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Icon(Icons.open_in_browser, color: pal.alert, size: 22),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      context.tr('notificationsInAppBrowser'),
                      style: TextStyle(fontSize: 13, color: pal.ink, height: 1.45),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              OutlinedButton.icon(
                icon: const Icon(Icons.copy, size: 18),
                label: Text(context.tr('notificationsCopyLink')),
                onPressed: () async {
                  final url = NotificationsPage.shareableNotificationsUrlForUri(Uri.base);
                  try {
                    await Clipboard.setData(ClipboardData(text: url));
                    if (mounted) setState(() => _copyFailed = false);
                    if (context.mounted) {
                      ScaffoldMessenger.of(context).showSnackBar(
                        SnackBar(
                          content: Text(context.tr('notificationsLinkCopied')),
                        ),
                      );
                    }
                  } catch (_) {
                    if (mounted) setState(() => _copyFailed = true);
                  }
                },
              ),
              if (_copyFailed) ...[
                const SizedBox(height: 10),
                Text(
                  context.tr('notificationsCopyFailed'),
                  style: TextStyle(fontSize: 12.5, color: pal.muted),
                ),
                const SizedBox(height: 4),
                SelectableText(
                  NotificationsPage.shareableNotificationsUrlForUri(Uri.base),
                  textDirection: TextDirection.ltr,
                  style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: pal.primaryDeep),
                ),
              ],
            ],
          ),
        );

      case PushPermissionState.iosNeedsInstall:
        return Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: pal.surfaceAlt,
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: pal.hairline),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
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
              ),
              const SizedBox(height: 8),
              Text(
                context.tr('notificationsIosNeedsInstallBody'),
                style: TextStyle(fontSize: 13, color: pal.muted, height: 1.5),
              ),
              const SizedBox(height: 12),
              _buildIosStep(
                context,
                pal,
                icon: Icons.ios_share,
                text: context.tr('notificationsIosStep1'),
              ),
              const SizedBox(height: 8),
              _buildIosStep(
                context,
                pal,
                icon: Icons.add_box_outlined,
                text: context.tr('notificationsIosStep2'),
              ),
              const SizedBox(height: 8),
              _buildIosStep(
                context,
                pal,
                icon: Icons.open_in_new,
                text: context.tr('notificationsIosStep3'),
              ),
            ],
          ),
        );

      case PushPermissionState.iosTooOld:
        return _buildAlertBox(
          pal,
          Icons.system_update_alt,
          context.tr('notificationsIosTooOld'),
          pal.alert,
        );

      case PushPermissionState.unsupported:
        return _buildAlertBox(
          pal,
          Icons.notifications_off_outlined,
          context.tr(isWeb ? 'notificationsUnsupported' : 'notificationsUnsupportedApp'),
          pal.muted,
        );

      case PushPermissionState.denied:
        return Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: pal.alert.withValues(alpha: 0.08),
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: pal.alert.withValues(alpha: 0.4)),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Icon(Icons.block, color: pal.alert, size: 20),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      context.tr(isWeb ? 'notificationsBlockedTitle' : 'notificationsBlockedTitleApp'),
                      style: TextStyle(fontWeight: FontWeight.bold, fontSize: 14.5, color: pal.alert),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Icon(Icons.lock_outline, color: pal.muted, size: 18),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      context.tr(NotificationsPage.blockedInstructionsKey(isWeb: isWeb, os: os)),
                      style: TextStyle(fontSize: 12.5, color: pal.ink, height: 1.5),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  if (!isWeb)
                    OutlinedButton.icon(
                      icon: const Icon(Icons.settings_outlined, size: 18),
                      label: Text(context.tr('notificationsOpenSettingsButton')),
                      onPressed: () async {
                        await pushEnv.openSystemSettings();
                      },
                    ),
                  OutlinedButton.icon(
                    icon: const Icon(Icons.refresh, size: 18),
                    label: Text(context.tr('notificationsRecheckButton')),
                    onPressed: () async {
                      if (!isWeb) {
                        await pushEnv.refreshPermission();
                      }
                      if (!mounted) return;
                      onPermissionChanged();
                    },
                  ),
                ],
              ),
              const SizedBox(height: 10),
              Text(
                context.tr('notificationsPrivacyNote'),
                style: TextStyle(fontSize: 12, color: pal.muted, height: 1.4),
              ),
            ],
          ),
        );

      case PushPermissionState.defaultState:
        final canRequest = isWeb ? pushSettings.canRequestPermission : pushSettings.enabled;
        return Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: pal.surface,
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: pal.hairline),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Icon(Icons.notifications_active_outlined, color: pal.goldText, size: 22),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      context.tr(isWeb ? 'notificationsAllowPromptTitle' : 'notificationsAllowPromptTitleApp'),
                      style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold, color: pal.primaryDeep),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Text(
                context.tr(isWeb ? 'notificationsAllowPromptBody' : 'notificationsAllowPromptBodyApp'),
                style: TextStyle(fontSize: 13.5, color: pal.muted, height: 1.5),
              ),
              const SizedBox(height: 14),
              FilledButton.icon(
                icon: _requestingPermission
                    ? SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(strokeWidth: 2, color: pal.disabledSpinnerFor()),
                      )
                    : const Icon(Icons.notifications_active),
                label: Text(_requestingPermission
                    ? context.tr('notificationsAllowing')
                    : context.tr(isWeb ? 'notificationsAllowBrowserButton' : 'notificationsEnableButton')),
                style: FilledButton.styleFrom(
                  minimumSize: const Size(48, 48),
                ),
                onPressed: canRequest && !_requestingPermission
                    ? () async {
                        // Called straight from the tap: browsers only show the
                        // prompt for a user gesture.
                        setState(() {
                          _requestingPermission = true;
                          _promptDismissed = false;
                        });
                        String res;
                        try {
                          res = await ref.read(webPushBridgeProvider).requestPermission();
                        } catch (_) {
                          res = 'default';
                        }
                        if (!mounted) return;
                        setState(() {
                          _requestingPermission = false;
                          _promptDismissed = res != 'granted' && res != 'denied';
                        });
                        if (res == 'granted') {
                          prefsNotifier.firstOptIn();
                          if (isWeb && context.mounted) {
                            final syncOk = await _syncWebPush(
                              context,
                              ref,
                              pushEnv,
                              pushSettings,
                              isWeb: isWeb,
                            );
                            if (!mounted || !context.mounted) return;
                            _showSyncErrorIfNeeded(context, syncOk);
                          }
                          if (mounted && context.mounted) {
                            ScaffoldMessenger.of(context).showSnackBar(
                              SnackBar(
                                content: Text(context.tr('notificationsAllowedNow')),
                              ),
                            );
                          }
                        } else if (res == 'denied' && context.mounted) {
                          ScaffoldMessenger.of(context).showSnackBar(
                            SnackBar(
                              content: Text(context.tr('notificationsPermissionDisabled')),
                            ),
                          );
                        }
                        if (!mounted) return;
                        onPermissionChanged();
                      }
                    : null,
              ),
              if (_promptDismissed && !_requestingPermission)
                Padding(
                  key: const Key('notificationsPromptDismissed'),
                  padding: const EdgeInsets.only(top: 8),
                  child: Text(
                    context.tr('notificationsPromptDismissed'),
                    style: TextStyle(fontSize: 12.5, color: pal.alert, height: 1.5),
                  ),
                ),
              if (isWeb && !pushSettings.canRequestPermission)
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Text(
                    context.tr('notificationsComingSoon'),
                    style: TextStyle(fontSize: 12, color: pal.muted),
                    textAlign: TextAlign.center,
                  ),
                ),
            ],
          ),
        );

      case PushPermissionState.granted:
        return Container(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
          decoration: BoxDecoration(
            color: pal.success.withValues(alpha: 0.1),
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: pal.success.withValues(alpha: 0.4)),
          ),
          child: LayoutBuilder(
            builder: (context, constraints) {
              final textScale = MediaQuery.textScalerOf(context).scale(16) / 16;
              final isNarrow = constraints.maxWidth < 320 || textScale >= 1.4;
              final textItem = Row(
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
              final testBtn = OutlinedButton.icon(
                style: OutlinedButton.styleFrom(
                  foregroundColor: pal.primary,
                ),
                icon: const Icon(Icons.notifications_none, size: 16),
                label: Text(context.tr('notificationsTestButton'), style: const TextStyle(fontSize: 12)),
                onPressed: () async {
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
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(
                        content: Text(
                          context.tr(
                            ok
                                ? (isWeb ? 'notificationsTestSent' : 'notificationsTestSentApp')
                                : 'notificationsPermissionDisabled',
                          ),
                        ),
                      ),
                    );
                  }
                },
              );

              if (isNarrow) {
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    textItem,
                    const SizedBox(height: 8),
                    Align(
                      alignment: AlignmentDirectional.centerEnd,
                      child: testBtn,
                    ),
                  ],
                );
              }

              return Row(
                children: [
                  Expanded(child: textItem),
                  testBtn,
                ],
              );
            },
          ),
        );
    }
  }

  Widget _buildAlertBox(dynamic pal, IconData icon, String message, Color color) {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: color.withValues(alpha: 0.4)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, color: color, size: 22),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              message,
              style: TextStyle(fontSize: 13, color: pal.ink, height: 1.45),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildIosStep(
    BuildContext context,
    dynamic pal, {
    required IconData icon,
    required String text,
  }) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(icon, size: 18, color: pal.primary),
        const SizedBox(width: 10),
        Expanded(
          child: Text(
            text,
            style: TextStyle(fontSize: 12.5, color: pal.ink, height: 1.4),
          ),
        ),
      ],
    );
  }

  Widget _buildTypeTile(
    BuildContext context,
    dynamic pal,
    NotifyType type,
    PushPrefs prefs,
    PushPrefsNotifier prefsNotifier,
    PushPermissionState permState,
    PushEnv pushEnv,
    PushSettings pushSettings,
    WidgetRef ref, {
    required bool isWeb,
    required bool enabled,
  }) {
    final isSelected = prefs.types.contains(type);
    final title = context.isAr ? type.labelAr : type.labelEn;
    final desc = context.isAr ? type.descriptionAr : type.descriptionEn;

    return SwitchListTile(
      value: isSelected,
      onChanged: !enabled
          ? null
          : (turnOn) async {
        if (turnOn && permState != PushPermissionState.granted) {
          if (isWeb) {
            if (!pushSettings.canRequestPermission) return;
            final res = await ref.read(webPushBridgeProvider).requestPermission();
            if (!mounted) return;
            if (res == 'granted') {
              prefsNotifier.toggleType(type);
              var syncOk = true;
              if (context.mounted) {
                syncOk = await _syncWebPush(context, ref, pushEnv, pushSettings, isWeb: isWeb);
              }
              if (!mounted || !context.mounted) return;
              ref.invalidate(pushPermissionProvider);
              _showSyncErrorIfNeeded(context, syncOk);
            } else {
              ref.invalidate(pushPermissionProvider);
              if (context.mounted) {
                ScaffoldMessenger.of(context).showSnackBar(
                  SnackBar(
                    content: Text(context.tr('notificationsPermissionDisabled')),
                  ),
                );
              }
            }
          } else {
            final res = await ref.read(webPushBridgeProvider).requestPermission();
            if (!mounted) return;
            if (res == 'granted') {
              prefsNotifier.toggleType(type);
              ref.invalidate(pushPermissionProvider);
            } else {
              ref.invalidate(pushPermissionProvider);
              if (context.mounted) {
                ScaffoldMessenger.of(context).showSnackBar(
                  SnackBar(
                    content: Text(context.tr('notificationsPermissionDisabled')),
                  ),
                );
              }
            }
          }
        } else {
          prefsNotifier.toggleType(type);
          if (isWeb &&
              (permState == PushPermissionState.granted || readWebPushStorageState(pushEnv)?.syncedToken != null) &&
              context.mounted) {
            final syncOk = await _syncWebPush(context, ref, pushEnv, pushSettings, isWeb: isWeb);
            if (!mounted || !context.mounted) return;
            _showSyncErrorIfNeeded(context, syncOk);
          }
        }
      },
      title: Text(
        title,
        style: TextStyle(fontWeight: FontWeight.bold, fontSize: 14.5, color: enabled ? pal.ink : pal.muted),
      ),
      subtitle: Text(
        desc,
        style: TextStyle(fontSize: 12.5, color: pal.muted, height: 1.4),
      ),
      activeThumbColor: pal.switchOnThumb,
      activeTrackColor: pal.switchOnTrack,
    );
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

  Widget _buildQuietHoursSection(
    BuildContext context,
    dynamic pal,
    PushPrefs prefs,
    PushPrefsNotifier prefsNotifier, {
    required bool isWeb,
    required InstallOs os,
    required bool enabled,
  }) {
    final fmtTime = context.isAr ? formatTimeArabic : formatTimeLatin;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          context.tr('quietHoursTitle'),
          style: AppFonts.heading(size: 18, color: pal.primaryDeep),
        ),
        const SizedBox(height: 10),
        if (isWeb && os == InstallOs.ios)
          Container(
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              color: pal.surface,
              borderRadius: BorderRadius.circular(16),
              border: Border.all(color: pal.hairline),
            ),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(Icons.nights_stay_outlined, color: pal.goldText, size: 22),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    context.tr('notificationsIosFocusNote'),
                    style: TextStyle(fontSize: 13.5, color: pal.ink, height: 1.5),
                  ),
                ),
              ],
            ),
          )
        else
          Material(
            color: pal.surface,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(16),
              side: BorderSide(color: pal.hairline),
            ),
            clipBehavior: Clip.antiAlias,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                SwitchListTile(
                  key: const Key('quietHoursEnabledSwitch'),
                  value: prefs.quietHoursEnabled,
                  onChanged: enabled ? prefsNotifier.setQuietHoursEnabled : null,
                  title: Text(
                    context.tr('quietHoursEnableTitle'),
                    style: TextStyle(
                      fontWeight: FontWeight.bold,
                      fontSize: 14.5,
                      color: enabled ? pal.ink : pal.muted,
                    ),
                  ),
                  subtitle: Text(
                    isWeb ? context.tr('quietHoursSubtitleWeb') : context.tr('quietHoursSubtitleApp'),
                    style: TextStyle(fontSize: 12.5, color: pal.muted, height: 1.4),
                  ),
                  activeThumbColor: pal.switchOnThumb,
                  activeTrackColor: pal.switchOnTrack,
                ),
                if (prefs.quietHoursEnabled) ...[
                  Divider(height: 1, color: pal.hairline),
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                    child: Wrap(
                      spacing: 12,
                      runSpacing: 8,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        OutlinedButton.icon(
                          key: const Key('quietHoursFromBtn'),
                          style: OutlinedButton.styleFrom(
                            minimumSize: const Size(48, 48),
                            foregroundColor: pal.primaryDeep,
                          ),
                          icon: const Icon(Icons.bedtime_outlined, size: 18),
                          label: Text('${context.tr('quietHoursFrom')} ${fmtTime(prefs.quiet.from)}'),
                          onPressed: enabled
                              ? () => _pickQuietTime(
                                    context,
                                    isFrom: true,
                                    prefs: prefs,
                                    prefsNotifier: prefsNotifier,
                                  )
                              : null,
                        ),
                        OutlinedButton.icon(
                          key: const Key('quietHoursToBtn'),
                          style: OutlinedButton.styleFrom(
                            minimumSize: const Size(48, 48),
                            foregroundColor: pal.primaryDeep,
                          ),
                          icon: const Icon(Icons.wb_sunny_outlined, size: 18),
                          label: Text('${context.tr('quietHoursTo')} ${fmtTime(prefs.quiet.to)}'),
                          onPressed: enabled
                              ? () => _pickQuietTime(
                                    context,
                                    isFrom: false,
                                    prefs: prefs,
                                    prefsNotifier: prefsNotifier,
                                  )
                              : null,
                        ),
                      ],
                    ),
                  ),
                  Divider(height: 1, color: pal.hairline),
                  SwitchListTile(
                    key: const Key('quietHoursRemindersSwitch'),
                    value: prefs.remindersRespectQuietHours,
                    onChanged: enabled ? prefsNotifier.setRemindersRespectQuietHours : null,
                    title: Text(
                      context.tr('quietHoursRemindersTitle'),
                      style: TextStyle(
                        fontWeight: FontWeight.bold,
                        fontSize: 14.5,
                        color: enabled ? pal.ink : pal.muted,
                      ),
                    ),
                    activeThumbColor: pal.switchOnThumb,
                    activeTrackColor: pal.switchOnTrack,
                  ),
                ],
              ],
            ),
          ),
        if (!isWeb && defaultTargetPlatform == TargetPlatform.iOS)
          Padding(
            key: const Key('quietHoursIosNativeNote'),
            padding: const EdgeInsetsDirectional.only(top: 10, start: 4, end: 4),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(Icons.info_outline, size: 16, color: pal.muted),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    context.tr('quietHoursIosNativeNote'),
                    style: TextStyle(fontSize: 12.5, color: pal.muted, height: 1.45),
                  ),
                ),
              ],
            ),
          ),
      ],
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
        Wrap(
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
                onPressed: _clear,
                child: Text(context.tr('notificationsInboxClear')),
              ),
          ],
        ),
        const SizedBox(height: 8),
        if (_items.isEmpty)
          Container(
            key: const Key('notificationsInboxEmptyCard'),
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              color: pal.surface,
              borderRadius: BorderRadius.circular(16),
              border: Border.all(color: pal.hairline),
            ),
            child: Text(
              context.tr('notificationsInboxEmpty'),
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 13.5, color: pal.muted, height: 1.5),
            ),
          )
        else
          for (final item in _items) _WebPushInboxCard(item: item),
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
    final cairoAt = CairoTime.fromInstant(item.receivedAt);
    final dateStr = formatDate(cairoAt, arabic: context.isAr);
    final hm = '${cairoAt.hour.toString().padLeft(2, '0')}:${cairoAt.minute.toString().padLeft(2, '0')}';
    final timeStr = context.isAr ? formatTimeArabic(hm) : formatTimeLatin(hm);
    final cardKey = item.nid.isNotEmpty ? Key('webPushInboxItem-${item.nid}') : null;

    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Material(
        key: cardKey,
        color: pal.surface,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(12),
          side: BorderSide(color: pal.hairline),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: () => GoRouter.maybeOf(context)?.go(target),
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 48),
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          item.title,
                          style: TextStyle(fontWeight: FontWeight.bold, fontSize: 14, color: pal.ink),
                        ),
                        if (item.body.isNotEmpty) ...[
                          const SizedBox(height: 4),
                          Text(
                            item.body,
                            style: TextStyle(fontSize: 13, color: pal.muted),
                          ),
                        ],
                        const SizedBox(height: 6),
                        Text(
                          '$dateStr • $timeStr',
                          style: TextStyle(fontSize: 12, color: pal.muted),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 8),
                  Icon(Icons.chevron_right, size: 20, color: pal.muted),
                ],
              ),
            ),
          ),
        ),
      ),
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

