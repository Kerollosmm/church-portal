import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart' show Clipboard, ClipboardData;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/document_lang.dart';
import '../../core/l10n.dart';
import '../../core/push_env.dart';
import '../../core/theme.dart';
import '../../data/error_reporting.dart';
import '../../data/push_messaging.dart';
import '../../data/web_push_repository.dart' deferred as web_push;
import '../../domain/features.dart';
import '../../domain/models.dart' show parseHm;
import '../../domain/reminders.dart';
import '../../domain/time_format.dart';
import '../../state/providers.dart';
import '../widgets/common.dart';
import '../widgets/reminder_sheet.dart';

/// Strings only this deferred chunk uses (registered before it builds).
const Map<String, List<String>> notificationsPageStrings = {
  'adminPushTypesLabel': ['أنواع الإشعارات المتاحة للمستخدمين', 'Notification types offered to visitors'],
  'notificationsAllowBrowserButton': ['السماح بإشعارات المتصفح', 'Allow browser notifications'],
  'notificationsAllowPromptBody': ['اضغط على الزر أدناه للسماح للمتصفح بإرسال إشعارات وتنبيهات الكنيسة عند نشر التنبيهات ومواعيد القداسات.', 'Tap below to allow your browser to deliver church updates, schedules, and reminders.'],
  'notificationsAllowPromptBodyApp': ['اضغط على الزر أدناه للسماح للتطبيق بإرسال إشعارات الكنيسة وآية اليوم والقراءات وتذكيراتك.', 'Tap below to allow the app to deliver church updates, daily verse, readings, and your reminders.'],
  'notificationsAllowPromptTitle': ['تفعيل إشعارات المتصفح', 'Enable browser notifications'],
  'notificationsAllowPromptTitleApp': ['تفعيل إشعارات التطبيق', 'Enable app notifications'],
  'notificationsBatteryGuideLink': ['إذا لم تصلك الإشعارات في وقتها — فحص البطارية والإعدادات', 'Not getting notifications on time? Battery & settings check'],
  'notificationsBlockedAndroid': ['من إعدادات الهاتف ← التطبيقات ← كنيسة مكسيموس ودوماديوس ← الإشعارات ← سماح', 'Open Device Settings → Apps → Church App → Notifications → Allow'],
  'notificationsBlockedChrome': ['اضغط أيقونة إعدادات الموقع (أو 🔒) بجوار عنوان الموقع في Chrome ← الأذونات ← الإشعارات ← سماح', 'Tap the site settings / 🔒 icon next to the address bar in Chrome → Permissions → Notifications → Allow'],
  'notificationsBlockedDesktop': ['اضغط أيقونة 🔒 أو إعدادات الموقع بجوار شريط العنوان في المتصفح ← الأذونات ← الإشعارات ← سماح', 'Click the 🔒 or site settings icon next to your browser address bar → Permissions → Notifications → Allow'],
  'notificationsBlockedIos': ['من إعدادات iPhone أو iPad ← الإشعارات ← كنيسة مكسيموس ودوماديوس ← السماح بالإشعارات', 'Go to iPhone or iPad Settings → Notifications → Church App → Allow Notifications'],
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
  'notificationsExplainerBody': ['اختر التنبيهات التي تهمك لتصلك مواعيد القداسات، تنبيهات مواسم الصوم وأسبوع الآلام، والتذكيرات التي تحددها بنفسك. لا نجمع أي بيانات شخصية ويمكنك إيقاف الإشعارات في أي وقت.', 'Choose the updates you care about: mass schedules, fasting seasons & Holy Week alerts, and reminders you set yourself. No personal data is collected and you can disable notifications at any time.'],
  'notificationsExplainerTitle': ['إشعارات وتنبيهات الكنيسة', 'Church notifications & alerts'],
  'notificationsInAppBrowser': ['أنت تفتح الموقع من داخل تطبيق (مثل Facebook أو WhatsApp). للحصول على أفضل تجربة وتفعيل التنبيهات، افتح الموقع في متصفح Safari أو Chrome.', 'You are viewing this site inside an app (such as Facebook or WhatsApp). To enable notifications, open the link in Safari or Chrome.'],
  'notificationsInAppOpenBrowser': ['أنت تفتح الموقع من داخل تطبيق. انسخ الرابط وافتحه في متصفحك الأساسي لتفعيل الإشعارات.', 'You are in an in-app browser. Copy the link and open in Chrome or Safari to enable notifications.'],
  'notificationsInboxClear': ['مسح السجل', 'Clear history'],
  'notificationsInboxEmpty': ['لا توجد إشعارات سابقة في هذا المتصفح.', 'No previous notifications in this browser.'],
  'notificationsInboxTitle': ['سجل الإشعارات المستلمة', 'Received notifications'],
  'notificationsIosAddFirst': ['لتفعيل الإشعارات على iPhone، أضف الموقع أولاً إلى الشاشة الرئيسية.', 'To enable notifications on iPhone, add the site to your Home Screen first.'],
  'notificationsIosFocusNote': ['على iPhone، يُرجى استخدام نمط التركيز (Focus Mode) في إعدادات الهاتف لتحديد ساعات الهدوء.', 'On iPhone, please use Focus Mode in Settings to set quiet hours.'],
  'notificationsIosNeedsInstallBody': ['على iPhone تعمل الإشعارات من iOS 16.4 فأحدث، بعد إضافة الموقع إلى الشاشة الرئيسية. اضغط زر المشاركة ثم «إضافة إلى الشاشة الرئيسية»، ثم افتح التطبيق من الشاشة الرئيسية لتفعيل الإشعارات.', 'On iPhone, notifications need iOS 16.4 or later and the site added to your Home Screen. Tap the Share button, select "Add to Home Screen", then open the app from your home screen to enable notifications.'],
  'notificationsIosNeedsInstallTitle': ['لتفعيل الإشعارات على iPhone', 'To enable notifications on iPhone'],
  'notificationsIosStep1': ['اضغط زر المشاركة (Share) في أسفل شاشة Safari', 'Tap the Share button at the bottom of Safari'],
  'notificationsIosStep2': ['اختر «إضافة إلى الشاشة الرئيسية» (Add to Home Screen)', 'Select "Add to Home Screen"'],
  'notificationsIosStep3': ['افتح التطبيق من الشاشة الرئيسية لتفعيل التنبيهات', 'Open the app from your Home Screen to enable notifications'],
  'notificationsIosTooOld': ['يتطلب تلقي الإشعارات على iPhone تحديث نظام iOS إلى الإصدار 16.4 أو أحدث.', 'Web push notifications on iPhone require iOS 16.4 or later.'],
  'notificationsLinkCopied': ['تم نسخ الرابط', 'Link copied'],
  'notificationsQuietNoteWeb': ['آية اليوم وقراءات القطمارس والأعياد متوفرة مباشرة في الصفحة الرئيسية.', 'Daily verse, Katameros readings, and feast commemorations are available directly on the home page.'],
  'notificationsRecheckButton': ['التحقق من الإذن مجددًا', 'Check permission again'],
  'notificationsRegisterFailed': ['تعذّر تسجيل إشعارات المتصفح حاليًا، يُرجى المحاولة لاحقًا.', 'Could not register browser notifications at this time. Please try again later.'],
  'notificationsTestButton': ['جرّب إشعارًا', 'Test notification'],
  'notificationsTestSent': ['تم إرسال إشعار تجريبي للمتصفح', 'Test notification sent to browser'],
  'notificationsTestSentApp': ['تم إرسال إشعار تجريبي على هذا الجهاز', 'Test notification sent to this device'],
  'notificationsTestTopicAdminOnly': [
    'موضوع التجربة متاح للمشرفين المسجّلين فقط',
    'Test topics require an active admin sign-in',
  ],
  'notificationsTestTopicCancel': ['إلغاء', 'Cancel'],
  'notificationsTestTopicFailed': ['تعذّر تحديث الاشتراك في موضوع التجربة', 'Could not update test topic subscription'],
  'notificationsTestTopicHint': [
    'أدخل اسم الموضوع (يبدأ بـ test_ ويتبعه 3–20 حرفًا إنجليزيًا صغيرًا أو رقمًا أو _، مثل test_kerollos1 أو kerollos1)',
    'Enter a topic name matching test_[a-z0-9_]{3,20} (e.g. test_kerollos1 or kerollos1)',
  ],
  'notificationsTestTopicInvalid': [
    'اسم الموضوع غير صالح. استخدم حروفًا إنجليزية صغيرة أو أرقامًا أو _ فقط (3–20 حرفًا بعد test_).',
    'Invalid topic name. Use lowercase letters, digits, or _ only (3–20 chars after test_).',
  ],
  'notificationsTestTopicSubscribe': ['اشتراك', 'Subscribe'],
  'notificationsTestTopicSubscribed': ['تم الاشتراك في موضوع التجربة:', 'Subscribed to test topic:'],
  'notificationsTestTopicTitle': ['موضوع تجربة الإشعارات', 'Test notification topic'],
  'notificationsTestTopicUnsubscribe': ['إلغاء الاشتراك', 'Unsubscribe'],
  'notificationsTestTopicUnsubscribed': ['تم إلغاء الاشتراك من موضوع التجربة:', 'Unsubscribed from test topic:'],
  'notificationsUnsubscribeAll': ['إيقاف كل الإشعارات', 'Turn off all notifications'],
  'notificationsUnsubscribeConfirm': ['تم إيقاف جميع الإشعارات', 'All notifications turned off'],
  'notificationsUnsubscribeFailed': [
    'تعذّر حفظ إيقاف الإشعارات على الخادم؛ ستتم إعادة المحاولة تلقائيًا.',
    'Could not save opt-out on server; it will retry automatically.',
  ],
  'notificationsSyncFailed': [
    'تعذّر مزامنة الإشعارات مع الخادم؛ ستتم إعادة المحاولة تلقائيًا.',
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
    'على iPhone، قد تصل إشعارات الكنيسة بصوت عندما يكون التطبيق مغلقًا. لكتم الصوت تمامًا خلال ساعات الهدوء استخدم نمط التركيز (Focus) في إعدادات الهاتف.',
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

  /// Optional test hook for hidden Phase 6H test-topic enrollment dialog.
  @visibleForTesting
  static Future<bool> Function(String topic, {required bool subscribe})? debugTestTopicHook;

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
  Future<bool>? _syncInFlight;
  bool _copyFailed = false;

  /// The browser permission prompt is open (the button shows progress).
  bool _requestingPermission = false;

  /// The last prompt ended with no choice (still `default`).
  bool _promptDismissed = false;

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
        try {
          await web_push.loadLibrary();
          final repo = _repoFor(pushEnv);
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
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  dynamic _repoFor(PushEnv pushEnv) {
    if (_webPushRepo == null || !identical(_webPushEnv, pushEnv)) {
      _webPushEnv = pushEnv;
      _webPushRepo = web_push.WebPushRepository.sharedFor(pushEnv);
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
          behavior: SnackBarBehavior.floating,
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

  Future<bool> _syncWebPushSerialized(
    WidgetRef ref,
    PushEnv pushEnv,
    PushSettings pushSettings, {
    required String fallbackLang,
    required PushPrefs fallbackPrefs,
    required List<Reminder> fallbackReminders,
    PushPrefs? overridePrefs,
    bool immediate = false,
  }) async {
    try {
      await web_push.loadLibrary();
      final repo = _repoFor(pushEnv);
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

      final rawTestTopic = pushEnv.readStorage(testPushTopicStorageKey)?.trim() ?? '';
      final hasValidTestTopic = isValidTestPushTopic(rawTestTopic) && (await repo.canUseTestTopic()) == true;

      if (repo.syncedToken == null) {
        if (prefs.types.isEmpty && !hasValidTestTopic) {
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
                behavior: SnackBarBehavior.floating,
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
          unawaited(pushEnv.syncQuietHours(
            enabled: prefs.quietHoursEnabled,
            start: prefs.quiet.from,
            end: prefs.quiet.to,
            remindersRespectQuietHours: prefs.remindersRespectQuietHours,
          ));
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

  Future<bool> _applyTestTopic(
    BuildContext context,
    WidgetRef ref,
    PushEnv pushEnv,
    PushSettings pushSettings,
    String topic, {
    required bool subscribe,
    required bool isWeb,
  }) async {
    final hook = NotificationsPage.debugTestTopicHook;
    if (hook != null) {
      return await hook(topic, subscribe: subscribe);
    }

    if (isWeb) {
      if (subscribe) {
        await web_push.loadLibrary();
        final repo = _repoFor(pushEnv);
        if ((await repo.canUseTestTopic()) != true) {
          pushEnv.writeStorage(testPushTopicStorageKey, '');
          return false;
        }
        if (pushSettings.vapidKey.trim().isEmpty) return false;
        if (pushEnv.permission != 'granted') {
          final perm = await pushEnv.requestPermission();
          if (mounted) ref.invalidate(pushPermissionProvider);
          if (perm != 'granted') return false;
        }
        pushEnv.writeStorage(testPushTopicStorageKey, topic);
        if (!context.mounted) return false;
        return await _syncWebPush(
          context,
          ref,
          pushEnv,
          pushSettings,
          isWeb: true,
          immediate: true,
        );
      } else {
        pushEnv.writeStorage(testPushTopicStorageKey, '');
        final hasToken =
            _webPushRepo?.syncedToken != null || readWebPushStorageState(pushEnv)?.syncedToken != null;
        if (!hasToken || !context.mounted) return true;
        return await _syncWebPush(
          context,
          ref,
          pushEnv,
          pushSettings,
          isWeb: true,
          immediate: true,
        );
      }
    }

    if (subscribe) {
      if (pushEnv.permission != 'granted') {
        final perm = await pushEnv.requestPermission();
        if (mounted) ref.invalidate(pushPermissionProvider);
        if (perm != 'granted') return false;
      }
      return await PushMessaging.subscribeTestTopic(topic);
    }
    return await PushMessaging.unsubscribeTestTopic(topic);
  }

  Future<void> _openTestTopicDialog(
    BuildContext context,
    WidgetRef ref,
    PushEnv pushEnv,
    PushSettings pushSettings, {
    required bool isWeb,
  }) async {
    String? existing;
    if (NotificationsPage.debugTestTopicHook == null) {
      if (isWeb) {
        await web_push.loadLibrary();
        final repo = _repoFor(pushEnv);
        final isAdmin = (await repo.canUseTestTopic()) == true;
        if (!isAdmin) {
          final stale = pushEnv.readStorage(testPushTopicStorageKey)?.trim() ?? '';
          if (stale.isNotEmpty) {
            pushEnv.writeStorage(testPushTopicStorageKey, '');
          }
          if (context.mounted) {
            ScaffoldMessenger.of(context)
              ..hideCurrentSnackBar()
              ..showSnackBar(
                SnackBar(
                  content: Text(context.tr('notificationsTestTopicAdminOnly')),
                  behavior: SnackBarBehavior.floating,
                ),
              );
          }
          return;
        }
        final raw = pushEnv.readStorage(testPushTopicStorageKey)?.trim();
        if (raw != null && isValidTestPushTopic(raw)) existing = raw;
      } else {
        existing = await PushMessaging.getStoredTestTopic();
      }
    }
    if (!context.mounted) return;

    await showDialog<void>(
      context: context,
      builder: (dialogContext) => _TestTopicDialog(
        initialTopic: existing,
        onSubmit: (topic, {required subscribe}) => _applyTestTopic(
          context,
          ref,
          pushEnv,
          pushSettings,
          topic,
          subscribe: subscribe,
          isWeb: isWeb,
        ),
        onResult: (topic, {required subscribe, required ok}) {
          if (!context.mounted) return;
          final msg = ok
              ? '${context.tr(subscribe ? 'notificationsTestTopicSubscribed' : 'notificationsTestTopicUnsubscribed')} $topic'
              : context.tr('notificationsTestTopicFailed');
          ScaffoldMessenger.of(context)
            ..hideCurrentSnackBar()
            ..showSnackBar(
              SnackBar(
                content: Text(msg),
                behavior: SnackBarBehavior.floating,
              ),
            );
        },
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    registerStrings(notificationsPageStrings);
    setDocumentRouteMeta(
      path: '/notifications',
      indexable: false,
    );

    final web = widget.isWeb ?? kIsWeb;
    final pushSettings = ref.watch(pushSettingsProvider);
    final pushEnv = ref.watch(pushEnvProvider);
    if (!pushSettings.enabled) {
      return PageBody(
        children: [
          GestureDetector(
            key: const ValueKey('notifications-test-topic-enroll'),
            behavior: HitTestBehavior.opaque,
            onLongPress: () => _openTestTopicDialog(context, ref, pushEnv, pushSettings, isWeb: web),
            child: EmptyState(
              icon: Icons.notifications_off_outlined,
              message: context.tr(web ? 'notificationsUnsupported' : 'notificationsUnsupportedApp'),
            ),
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

    return PageBody(
      header: CustomizablePageHeader(
          pageKey: CustomizablePages.notifications,
          title: context.tr('notifications'),
          icon: Icons.notifications_active_outlined,
        ),
        children: [
          const PageIntro(pageKey: CustomizablePages.notifications),

          // Explainer card
          Container(
            padding: const EdgeInsets.all(18),
            decoration: BoxDecoration(
              color: pal.surface,
              borderRadius: BorderRadius.circular(16),
              border: Border.all(color: pal.hairline),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Icon(Icons.info_outline, color: pal.goldText, size: 22),
                    const SizedBox(width: 10),
                    Expanded(
                      child: GestureDetector(
                        key: const ValueKey('notifications-test-topic-enroll'),
                        behavior: HitTestBehavior.opaque,
                        onLongPress: () => _openTestTopicDialog(context, ref, pushEnv, pushSettings, isWeb: web),
                        child: Text(
                          context.tr('notificationsExplainerTitle'),
                          style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold, color: pal.primaryDeep),
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                Text(
                  context.tr('notificationsExplainerBody'),
                  style: TextStyle(fontSize: 13.5, color: pal.muted, height: 1.6),
                ),
              ],
            ),
          ),

          const SizedBox(height: 16),

          // Status & Permission card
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

          const SizedBox(height: 20),

          // Per-type toggles section
          Text(
            context.tr('adminPushTypesLabel'),
            style: AppFonts.heading(size: 18, color: pal.primaryDeep),
          ),
          const SizedBox(height: 10),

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
                  prefsNotifier.clearAll();
                  var ok = true;
                  if (web) {
                    pushEnv.writeStorage(testPushTopicStorageKey, '');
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
                  } else {
                    final stored = await PushMessaging.getStoredTestTopic();
                    if (stored != null) {
                      ok = await PushMessaging.unsubscribeTestTopic(stored);
                    }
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

          const SizedBox(height: 28),

          // Quiet hours section
          _buildQuietHoursSection(
            context,
            pal,
            prefs,
            prefsNotifier,
            isWeb: web,
            os: osInfo.os,
          ),

          const SizedBox(height: 28),

          // My Reminders section
          const MyRemindersSection(),

          if (web) ...[
            const SizedBox(height: 28),
            _WebPushInboxSection(pushEnv: pushEnv, isWeb: web),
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
                          behavior: SnackBarBehavior.floating,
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
                  Text(
                    context.tr('notificationsIosNeedsInstallTitle'),
                    style: TextStyle(fontWeight: FontWeight.bold, fontSize: 15, color: pal.ink),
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
              const SizedBox(height: 8),
              Text(
                context.tr(NotificationsPage.blockedInstructionsKey(isWeb: isWeb, os: os)),
                style: TextStyle(fontSize: 12.5, color: pal.ink, height: 1.4),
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
                    ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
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
                          res = await pushEnv.requestPermission();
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
                                behavior: SnackBarBehavior.floating,
                              ),
                            );
                          }
                        } else if (res == 'denied' && context.mounted) {
                          ScaffoldMessenger.of(context).showSnackBar(
                            SnackBar(
                              content: Text(context.tr('notificationsPermissionDisabled')),
                              behavior: SnackBarBehavior.floating,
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
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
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
                  visualDensity: VisualDensity.compact,
                  foregroundColor: pal.primary,
                ),
                icon: const Icon(Icons.notifications_none, size: 16),
                label: Text(context.tr('notificationsTestButton'), style: const TextStyle(fontSize: 12)),
                onPressed: () async {
                  final title = context.isAr ? 'اختبار الإشعارات' : 'Notification Test';
                  final ok = isWeb
                      ? await pushEnv.showSwTestNotification(
                          title: title,
                          body: context.isAr
                              ? 'إشعار تجريبي يعمل بنجاح على هذا المتصفح'
                              : 'Test notification received successfully on this browser',
                          link: '/notifications',
                        )
                      : await pushEnv.showLocalNotification(
                          title,
                          context.isAr
                              ? 'تم إرسال إشعار تجريبي بنجاح على هذا الجهاز'
                              : 'Test notification sent successfully on this device',
                          link: '/notifications',
                        );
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
  }) {
    final isSelected = prefs.types.contains(type);
    final title = context.isAr ? type.labelAr : type.labelEn;
    final desc = context.isAr ? type.descriptionAr : type.descriptionEn;

    return SwitchListTile(
      value: isSelected,
      onChanged: (turnOn) async {
        if (turnOn && permState != PushPermissionState.granted) {
          if (isWeb) {
            if (!pushSettings.canRequestPermission) return;
            if (permState == PushPermissionState.iosNeedsInstall) {
              if (context.mounted) {
                ScaffoldMessenger.of(context).showSnackBar(
                  SnackBar(
                    content: Text(context.tr('notificationsIosAddFirst')),
                    behavior: SnackBarBehavior.floating,
                  ),
                );
              }
              return;
            }
            if (permState == PushPermissionState.inAppBrowser) {
              if (context.mounted) {
                ScaffoldMessenger.of(context).showSnackBar(
                  SnackBar(
                    content: Text(context.tr('notificationsInAppOpenBrowser')),
                    behavior: SnackBarBehavior.floating,
                  ),
                );
              }
              return;
            }
            final res = await pushEnv.requestPermission();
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
                    behavior: SnackBarBehavior.floating,
                  ),
                );
              }
            }
          } else {
            if (permState == PushPermissionState.denied) {
              if (context.mounted) {
                ScaffoldMessenger.of(context).showSnackBar(
                  SnackBar(
                    content: Text(context.tr('notificationsPermissionDisabled')),
                    behavior: SnackBarBehavior.floating,
                  ),
                );
              }
              return;
            }
            final res = await pushEnv.requestPermission();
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
                    behavior: SnackBarBehavior.floating,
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
        style: TextStyle(fontWeight: FontWeight.bold, fontSize: 14.5, color: pal.ink),
      ),
      subtitle: Text(
        desc,
        style: TextStyle(fontSize: 12.5, color: pal.muted, height: 1.4),
      ),
      activeThumbColor: pal.primary,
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
            behavior: SnackBarBehavior.floating,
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
                  onChanged: prefsNotifier.setQuietHoursEnabled,
                  title: Text(
                    context.tr('quietHoursEnableTitle'),
                    style: TextStyle(fontWeight: FontWeight.bold, fontSize: 14.5, color: pal.ink),
                  ),
                  subtitle: Text(
                    isWeb ? context.tr('quietHoursSubtitleWeb') : context.tr('quietHoursSubtitleApp'),
                    style: TextStyle(fontSize: 12.5, color: pal.muted, height: 1.4),
                  ),
                  activeThumbColor: pal.primary,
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
                          onPressed: () => _pickQuietTime(
                            context,
                            isFrom: true,
                            prefs: prefs,
                            prefsNotifier: prefsNotifier,
                          ),
                        ),
                        OutlinedButton.icon(
                          key: const Key('quietHoursToBtn'),
                          style: OutlinedButton.styleFrom(
                            minimumSize: const Size(48, 48),
                            foregroundColor: pal.primaryDeep,
                          ),
                          icon: const Icon(Icons.wb_sunny_outlined, size: 18),
                          label: Text('${context.tr('quietHoursTo')} ${fmtTime(prefs.quiet.to)}'),
                          onPressed: () => _pickQuietTime(
                            context,
                            isFrom: false,
                            prefs: prefs,
                            prefsNotifier: prefsNotifier,
                          ),
                        ),
                      ],
                    ),
                  ),
                  Divider(height: 1, color: pal.hairline),
                  SwitchListTile(
                    key: const Key('quietHoursRemindersSwitch'),
                    value: prefs.remindersRespectQuietHours,
                    onChanged: prefsNotifier.setRemindersRespectQuietHours,
                    title: Text(
                      context.tr('quietHoursRemindersTitle'),
                      style: TextStyle(fontWeight: FontWeight.bold, fontSize: 14.5, color: pal.ink),
                    ),
                    activeThumbColor: pal.primary,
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
  final PushEnv pushEnv;
  final bool isWeb;
  const _WebPushInboxSection({required this.pushEnv, required this.isWeb});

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
    if (!identical(oldWidget.pushEnv, widget.pushEnv)) {
      _sub?.cancel();
      _sub = null;
      _loading = true;
      _items = const [];
      _bindAndLoad();
    }
  }

  void _bindAndLoad() {
    _load();
    _sub = widget.pushEnv.inboxEvents.listen((item) {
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
    final env = widget.pushEnv;
    try {
      final res = await env.readInbox();
      if (mounted && identical(widget.pushEnv, env)) {
        setState(() {
          _items = _deduplicateItems([..._items, ...res]);
          _loading = false;
        });
      }
    } catch (_) {
      if (mounted && identical(widget.pushEnv, env)) {
        setState(() => _loading = false);
      }
    }
  }

  Future<void> _clear() async {
    await widget.pushEnv.clearInbox();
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
          for (final item in _items)
            Container(
              margin: const EdgeInsets.only(bottom: 8),
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: pal.surface,
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: pal.hairline),
              ),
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
                ],
              ),
            ),
      ],
    );
  }
}

class _TestTopicDialog extends StatefulWidget {
  final String? initialTopic;
  final Future<bool> Function(String topic, {required bool subscribe}) onSubmit;
  final void Function(String topic, {required bool subscribe, required bool ok}) onResult;

  const _TestTopicDialog({
    required this.initialTopic,
    required this.onSubmit,
    required this.onResult,
  });

  @override
  State<_TestTopicDialog> createState() => _TestTopicDialogState();
}

class _TestTopicDialogState extends State<_TestTopicDialog> {
  late final TextEditingController _controller;
  String? _errorText;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _controller = TextEditingController(text: widget.initialTopic ?? '');
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Future<void> _submit({required bool subscribe}) async {
    final raw = _controller.text.trim();
    final normalized = raw.isEmpty && !subscribe ? widget.initialTopic : normalizeTestPushTopic(raw);
    if (normalized == null) {
      setState(() {
        _errorText = context.tr('notificationsTestTopicInvalid');
      });
      return;
    }
    setState(() {
      _errorText = null;
      _busy = true;
    });
    final ok = await widget.onSubmit(normalized, subscribe: subscribe);
    if (mounted) {
      Navigator.of(context).pop();
    }
    widget.onResult(normalized, subscribe: subscribe, ok: ok);
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(context.tr('notificationsTestTopicTitle')),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            context.tr('notificationsTestTopicHint'),
            style: const TextStyle(fontSize: 13),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _controller,
            enabled: !_busy,
            autocorrect: false,
            enableSuggestions: false,
            textDirection: TextDirection.ltr,
            decoration: InputDecoration(
              hintText: 'test_kerollos1',
              errorText: _errorText,
              errorMaxLines: 3,
              border: const OutlineInputBorder(),
            ),
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: _busy ? null : () => Navigator.of(context).pop(),
          child: Text(context.tr('notificationsTestTopicCancel')),
        ),
        TextButton(
          onPressed: _busy ? null : () => _submit(subscribe: false),
          child: Text(context.tr('notificationsTestTopicUnsubscribe')),
        ),
        FilledButton(
          onPressed: _busy ? null : () => _submit(subscribe: true),
          child: Text(context.tr('notificationsTestTopicSubscribe')),
        ),
      ],
    );
  }
}

