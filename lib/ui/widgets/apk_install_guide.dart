import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../../core/l10n.dart';
import '../../core/theme.dart';
import '../../domain/app_install.dart' show InstallOs;
import '../../domain/rules.dart' show toArabicDigits;

/// Strings only this deferred chunk uses (registered before it builds).
const Map<String, List<String>> installGuideStrings = {
  'iosInstallTitle': ['إضافة الموقع للشاشة الرئيسية', 'Add site to Home Screen'],
  'iosInstallStep1': ['اضغط زر المشاركة في أسفل المتصفح', 'Tap the Share button at the bottom of Safari'],
  'iosInstallStep2': ['اختر «إضافة إلى الشاشة الرئيسية»', 'Select "Add to Home Screen"'],
  'iosInstallStep3': ['اضغط «إضافة» في أعلى الشاشة', 'Tap "Add" in the top right'],
  'iosInstallOpenIcon': ['افتح الكنيسة من الأيقونة الجديدة على شاشتك', 'Open the church app from the new icon on your home screen'],
  'iosInstallSafariNote': ['إذا لم يظهر الخيار، تأكد من فتح الموقع في متصفح Safari.', 'If the option does not appear, make sure to open the site in Safari.'],
  'androidInstallTitle': ['تثبيت التطبيق من المتصفح', 'Install from the browser'],
  'androidInstallStep1': ['اضغط زر القائمة ⋮ أعلى المتصفح', 'Tap the ⋮ menu at the top of the browser'],
  'androidInstallStep2': ['اختر «تثبيت التطبيق» أو «إضافة إلى الشاشة الرئيسية»', 'Choose "Install app" or "Add to Home screen"'],
  'androidInstallNote': ['قد يختلف اسم الخيار قليلًا حسب المتصفح.', 'The option name may differ slightly between browsers.'],
  'desktopInstallTitle': ['تثبيت التطبيق على الكمبيوتر', 'Install app on desktop'],
  'desktopInstallStep1': ['ابحث عن أيقونة التثبيت في شريط العنوان أعلى المتصفح (Chrome أو Edge)', 'Look for the Install icon in the browser address bar (Chrome or Edge)'],
  'desktopInstallStep2': ['أو افتح قائمة المتصفح واختر «تثبيت التطبيق» أو «إضافة إلى Dock» (في Safari على Mac)', 'Or open the browser menu and choose "Install app" or "Add to Dock" (Safari on Mac)'],
  'desktopInstallStep3': ['اضغط «تثبيت» ليظهر تطبيق الكنيسة في نافذة مستقلة على جهازك', 'Click "Install" to launch the church portal in its own desktop window'],
  'desktopInstallOpenIcon': ['افتح الكنيسة من الاختصار الجديد على جهازك', 'Open the church app from the new shortcut on your device'],
  'desktopInstallNote': ['إذا لم يظهر خيار التثبيت، افتح الموقع في Chrome أو Edge أو Safari.', 'If the install option does not appear, open the site in Chrome, Edge, or Safari.'],
  'inAppIosInstallTitle': ['افتح الموقع في Safari أولًا', 'Open in Safari first'],
  'inAppIosInstallStep1': ['اضغط زر القائمة (⋯ أو ⋮) أو زر المشاركة في المتصفح الداخلي', 'Tap the menu button (⋯ or ⋮) or Share button in this in-app browser'],
  'inAppIosInstallStep2': ['اختر «الفتح في Safari» أو «الفتح في المتصفح»', 'Choose "Open in Safari" or "Open in Browser"'],
  'inAppIosInstallStep3': ['في Safari اضغط زر المشاركة ← «إضافة إلى الشاشة الرئيسية» ← «إضافة»', 'In Safari, tap Share → "Add to Home Screen" → "Add"'],
  'inAppIosInstallNote': ['المتصفحات الداخلية (مثل فيسبوك وواتساب وإنستجرام) لا تدعم الإضافة للشاشة الرئيسية مباشرة.', 'In-app browsers (such as Facebook, WhatsApp, and Instagram) do not support direct Add to Home Screen.'],
  'inAppAndroidInstallTitle': ['افتح الموقع في المتصفح أولًا', 'Open in your browser first'],
  'inAppAndroidInstallStep1': ['اضغط زر القائمة (⋮ أو ⋯) أعلى المتصفح الداخلي', 'Tap the menu button (⋮ or ⋯) at the top of this in-app browser'],
  'inAppAndroidInstallStep2': ['اختر «الفتح في Chrome» أو «الفتح في المتصفح الخارجي»', 'Choose "Open in Chrome" or "Open in external browser"'],
  'inAppAndroidInstallStep3': ['بعد الفتح في المتصفح، يمكنك تحميل تطبيق الكنيسة أو تثبيته على الشاشة الرئيسية', 'Once opened in your browser, you can download the church app or install it to your home screen'],
  'inAppAndroidInstallNote': ['المتصفحات الداخلية (مثل فيسبوك وواتساب وإنستجرام) قد تمنع التنزيل أو التثبيت المباشر.', 'In-app browsers (such as Facebook, WhatsApp, and Instagram) may block direct downloads or installation.'],
  'iosInstallDone': ['تم', 'Done'],
  'apkGuideTitle': ['دليل تثبيت تطبيق الكنيسة (APK)', 'Church app install guide (APK)'],
  'apkGuideStep': ['الخطوة {current} من {total}', 'Step {current} of {total}'],
  'apkGuideNext': ['التالي', 'Next'],
  'apkGuidePrev': ['السابق', 'Back'],
  'apkGuideDone': ['تم، فهمت الخطوات', 'Done, I understand'],
  'apkGuideDiffersNote': ['قد يختلف الشكل قليلًا حسب نوع هاتفك ونظام Android', 'Appearance may vary slightly depending on your phone and Android version'],
  'apkGuideStep1Title': ['رسالة «قد يكون الملف ضارًا»', '"File might be harmful" warning'],
  'apkGuideStep1Body': ['يعرضها المتصفح لأي تطبيق من خارج متجر Play. تأكد أن العنوان في الأعلى هو maximos-domadios-church.web.app ثم اضغط «تنزيل على أي حال»', 'The browser shows this for any app from outside the Play Store. Check that the address bar shows maximos-domadios-church.web.app, then tap "Download anyway"'],
  'apkGuideStep2Title': ['افتح الملف بعد التنزيل', 'Open the downloaded file'],
  'apkGuideStep2Body': ['من إشعار «اكتمل التنزيل» أو من مجلد «التنزيلات» اضغط على ملف تطبيق الكنيسة. حجم الملف تقريبًا {size} م.ب', 'From the "Download complete" notification or Downloads folder, tap the church app file. File size is approx {size} MB'],
  'apkGuideStep2BodyNoSize': ['من إشعار «اكتمل التنزيل» أو من مجلد «التنزيلات» اضغط على ملف تطبيق الكنيسة', 'From the "Download complete" notification or Downloads folder, tap the church app file'],
  'apkGuideStep3Title': ['اسمح بالتثبيت لهذا التطبيق مرة واحدة', 'Allow install from this source once'],
  'apkGuideStep3Body': ['اضغط «الإعدادات» ← فعّل «السماح من هذا المصدر» للتطبيق الظاهر في الصفحة — المتصفح (مثل Chrome) إذا فتحت الملف من إشعار التنزيل، أو «الملفات» / «ملفاتي» إذا فتحته من مدير الملفات ← ارجع', 'Tap "Settings" → turn on "Allow from this source" for the app shown on that page — the browser (e.g. Chrome) if you opened the file from the download notification, or Files / My Files if you opened it from a file manager → go back'],
  'apkGuideStep4Title': ['تحذير Google Play Protect', 'Google Play Protect'],
  'apkGuideStep4Body': ['قد يقترح فحص التطبيق — اسمح بالفحص. إذا قال إنه لا يعرف المطوّر: «مزيد من التفاصيل» ← «التثبيت على أي حال». هذا طبيعي لتطبيق من خارج المتجر', 'Google Play Protect may offer to scan the app — allow the scan. If it says the developer is unknown: "More details" → "Install anyway". Normal for an app from outside the store'],
  'apkGuideStep5Title': ['افتح التطبيق وأعد الأمان', 'Open the app & restore security'],
  'apkGuideStep5Body': ['افتح التطبيق، ثم (اختياري وأكثر أمانًا) ارجع إلى الإعدادات ← التطبيقات ← نفس التطبيق الذي سمحت له في الخطوة ٣ (المتصفح أو مدير الملفات) ← «تثبيت التطبيقات غير المعروفة» وأوقف «السماح من هذا المصدر»', 'Open the app, then (optional, safer) go to Settings → Apps → the same app you allowed in step 3 (browser or file manager) → "Install unknown apps" and switch "Allow from this source" off again'],
  'apkGuidePlaceholderCaption': ['صورة توضيحية للخطوة {n}', 'Illustration for step {n}'],
  'apkGuideSafetyBoxTitle': ['للأمان والسلامة', 'For your safety'],
  'apkGuideSafetyBox1': ['حمّل التطبيق من موقع الكنيسة فقط، لا من ملفات مرسلة على واتساب أو فيسبوك', 'Only download the app from the church website, never from forwarded files on WhatsApp or Facebook'],
  'apkGuideSafetyBox2': ['الكنيسة لا تطلب أبدًا إيقاف Play Protect بالكامل أو منح أذونات غير معتادة', 'The church will never ask you to disable Play Protect entirely or grant unusual permissions'],
  'apkGuideSafetyBox3': ['تأكد أن رقم الإصدار والحجم يطابقان ما هو معلن على الموقع', 'Ensure version number and file size match what is stated on the site'],
};

/// Shows the step-by-step visual sideload guide modal (ADR-057).
Future<void> showApkInstallGuide(
  BuildContext context, {
  double? apkSizeMb,
  double? olderApkSizeMb,
  VoidCallback? onDownloadOlder,
}) {
  registerStrings(installGuideStrings);
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    builder: (ctx) => _ApkInstallGuideSheet(
      apkSizeMb: apkSizeMb,
      olderApkSizeMb: olderApkSizeMb,
      onDownloadOlder: onDownloadOlder,
    ),
  );
}

class _ApkInstallGuideSheet extends StatefulWidget {
  final double? apkSizeMb;
  final double? olderApkSizeMb;
  final VoidCallback? onDownloadOlder;

  const _ApkInstallGuideSheet({
    this.apkSizeMb,
    this.olderApkSizeMb,
    this.onDownloadOlder,
  });

  @override
  State<_ApkInstallGuideSheet> createState() => _ApkInstallGuideSheetState();
}

class _ApkInstallGuideSheetState extends State<_ApkInstallGuideSheet> {
  final PageController _pageController = PageController();
  int _currentStep = 0;
  static const int _totalSteps = 5;

  @override
  void dispose() {
    _pageController.dispose();
    super.dispose();
  }

  void _goTo(int step) {
    if (step >= 0 && step < _totalSteps) {
      _pageController.animateToPage(
        step,
        duration: const Duration(milliseconds: 280),
        curve: Curves.easeInOut,
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final pal = context.pal;
    final hasPositiveSize = widget.apkSizeMb != null && widget.apkSizeMb! > 0;
    final sizeStr = hasPositiveSize ? widget.apkSizeMb!.toStringAsFixed(1) : '';
    final bottomInset = MediaQuery.viewInsetsOf(context).bottom;
    final maxSheetHeight = MediaQuery.sizeOf(context).height * 0.90;
    final availableHeight = math.max(0.0, MediaQuery.sizeOf(context).height - bottomInset);
    final pageViewHeight = (availableHeight * 0.50).clamp(180.0, 380.0);
    final isCompactHeight = availableHeight < 560;

    return SafeArea(
      child: Center(
        heightFactor: 1,
        child: ConstrainedBox(
          constraints: BoxConstraints(maxWidth: 560, maxHeight: maxSheetHeight),
          child: Padding(
            padding: EdgeInsets.fromLTRB(20, 16, 20, 16 + bottomInset),
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  // Top grabber
                  Center(
                    child: Container(
                      width: 40,
                      height: 4,
                      margin: const EdgeInsets.only(bottom: 12),
                      decoration: BoxDecoration(
                        color: pal.hairline,
                        borderRadius: BorderRadius.circular(2),
                      ),
                    ),
                  ),

                  // Header with close button
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          context.tr('apkGuideTitle'),
                          style: AppFonts.heading(size: 20, color: pal.primaryDeep),
                        ),
                      ),
                      IconButton(
                        icon: const Icon(Icons.close),
                        tooltip: context.tr('installDismiss'),
                        onPressed: () => Navigator.of(context).pop(),
                        constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
                      ),
                    ],
                  ),

                  const SizedBox(height: 8),

                  // Step indicator text
                  Text(
                    context.tr('apkGuideStep', {
                      'current': context.isAr ? toArabicDigits('${_currentStep + 1}') : '${_currentStep + 1}',
                      'total': context.isAr ? toArabicDigits('$_totalSteps') : '$_totalSteps',
                    }),
                    style: TextStyle(
                      fontWeight: FontWeight.w700,
                      color: pal.goldText,
                      fontSize: 14,
                    ),
                  ),

                  const SizedBox(height: 6),

                  // Progress dot indicators
                  Row(
                    children: List.generate(_totalSteps, (i) {
                      final active = i == _currentStep;
                      return Expanded(
                        child: Container(
                          height: 5,
                          margin: const EdgeInsets.symmetric(horizontal: 2),
                          decoration: BoxDecoration(
                            color: active ? pal.primary : pal.hairline.withValues(alpha: 0.5),
                            borderRadius: BorderRadius.circular(3),
                          ),
                        ),
                      );
                    }),
                  ),

                  const SizedBox(height: 16),

                  // PageView for the 5 steps
                  SizedBox(
                    height: pageViewHeight,
                    child: PageView.builder(
                      controller: _pageController,
                      itemCount: _totalSteps,
                      onPageChanged: (i) => setState(() => _currentStep = i),
                      itemBuilder: (ctx, index) {
                        final stepNum = index + 1;
                        final bodyKey = (stepNum == 2 && !hasPositiveSize)
                            ? 'apkGuideStep2BodyNoSize'
                            : 'apkGuideStep${stepNum}Body';
                        return SingleChildScrollView(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              // Screenshot frame / placeholder
                              _buildStepImage(ctx, pal, stepNum, compact: isCompactHeight),

                              const SizedBox(height: 14),

                              // Step Title
                              Text(
                                context.tr('apkGuideStep${stepNum}Title'),
                                style: TextStyle(
                                  fontFamily: AppFonts.body,
                                  fontSize: 16,
                                  fontWeight: FontWeight.w800,
                                  color: pal.ink,
                                ),
                              ),

                              const SizedBox(height: 6),

                              // Step Body
                              Text(
                                context.tr(bodyKey, {'size': sizeStr}),
                                style: TextStyle(
                                  fontSize: 14,
                                  height: 1.6,
                                  color: pal.muted,
                                ),
                              ),
                            ],
                          ),
                        );
                      },
                    ),
                  ),

                  // Note about appearance variations
                  Text(
                    context.tr('apkGuideDiffersNote'),
                    style: TextStyle(
                      fontSize: 12,
                      fontStyle: FontStyle.italic,
                      color: pal.muted.withValues(alpha: 0.8),
                    ),
                    textAlign: TextAlign.center,
                  ),

                  const SizedBox(height: 14),

                  // Safety Box
                  Container(
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: pal.surfaceAlt,
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: pal.hairline),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Icon(Icons.shield_outlined, size: 18, color: pal.goldText),
                            const SizedBox(width: 6),
                            Text(
                              context.tr('apkGuideSafetyBoxTitle'),
                              style: TextStyle(
                                fontWeight: FontWeight.w800,
                                fontSize: 13,
                                color: pal.goldText,
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 6),
                        _buildSafetyBullet(pal, context.tr('apkGuideSafetyBox1')),
                        const SizedBox(height: 4),
                        _buildSafetyBullet(pal, context.tr('apkGuideSafetyBox2')),
                        const SizedBox(height: 4),
                        _buildSafetyBullet(pal, context.tr('apkGuideSafetyBox3')),
                      ],
                    ),
                  ),

                  const SizedBox(height: 16),

                  // Navigation buttons
                  LayoutBuilder(
                    builder: (context, constraints) {
                      final textScale = MediaQuery.textScalerOf(context).scale(16) / 16;
                      final isNarrow = constraints.maxWidth < 310 || textScale >= 1.5;
                      final prevBtn = _currentStep > 0
                          ? OutlinedButton(
                              onPressed: () => _goTo(_currentStep - 1),
                              style: OutlinedButton.styleFrom(
                                minimumSize: const Size(48, 48),
                              ),
                              child: Text(context.tr('apkGuidePrev')),
                            )
                          : null;
                      final nextBtn = FilledButton(
                        onPressed: () {
                          if (_currentStep < _totalSteps - 1) {
                            _goTo(_currentStep + 1);
                          } else {
                            Navigator.of(context).pop();
                          }
                        },
                        style: FilledButton.styleFrom(
                          minimumSize: const Size(48, 48),
                        ),
                        child: Text(
                          _currentStep < _totalSteps - 1
                              ? context.tr('apkGuideNext')
                              : context.tr('apkGuideDone'),
                        ),
                      );

                      if (isNarrow) {
                        return Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            nextBtn,
                            if (prevBtn != null) ...[
                              const SizedBox(height: 8),
                              prevBtn,
                            ],
                          ],
                        );
                      }

                      return Row(
                        children: [
                          if (prevBtn != null) ...[
                            Expanded(child: prevBtn),
                            const SizedBox(width: 12),
                          ],
                          Expanded(
                            flex: prevBtn != null ? 2 : 1,
                            child: nextBtn,
                          ),
                        ],
                      );
                    },
                  ),
                  if (widget.onDownloadOlder != null) ...[
                    const SizedBox(height: 8),
                    Center(
                      child: TextButton(
                        key: const Key('guideOlderPhoneButton'),
                        style: TextButton.styleFrom(minimumSize: const Size(48, 48)),
                        onPressed: widget.onDownloadOlder,
                        child: Text(
                          widget.olderApkSizeMb != null && widget.olderApkSizeMb! > 0
                              ? '${context.tr('installOlderPhone')} (${context.tr('sizeMb', {'mb': widget.olderApkSizeMb!.toStringAsFixed(1)})})'
                              : context.tr('installOlderPhone'),
                          style: TextStyle(fontSize: 13, color: pal.goldText),
                        ),
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildStepImage(BuildContext context, dynamic pal, int stepNum, {bool compact = false}) {
    final lang = context.isAr ? 'ar' : 'en';
    // Served from Hosting's root (`web/` is only the source folder).
    final imageUrl = '/install-guide/android-$stepNum-$lang.webp';

    final height = compact ? 120.0 : 180.0;
    final dpr = MediaQuery.devicePixelRatioOf(context).clamp(1.0, 2.0);
    return Container(
      height: height,
      decoration: BoxDecoration(
        color: pal.surfaceAlt,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: pal.hairline),
      ),
      clipBehavior: Clip.antiAlias,
      child: Image.network(
        imageUrl,
        fit: BoxFit.contain,
        cacheHeight: (height * dpr).round(),
        errorBuilder: (ctx, err, stack) => _buildPlaceholder(context, pal, stepNum),
      ),
    );
  }

  Widget _buildPlaceholder(BuildContext context, dynamic pal, int stepNum) {
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(Icons.touch_app_outlined, size: 40, color: pal.goldText.withValues(alpha: 0.7)),
          const SizedBox(height: 8),
          Text(
            context.tr('apkGuidePlaceholderCaption', {'n': context.isAr ? toArabicDigits('$stepNum') : '$stepNum'}),
            style: TextStyle(
              fontSize: 13,
              color: pal.muted,
              fontWeight: FontWeight.w600,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildSafetyBullet(dynamic pal, String text) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('• ', style: TextStyle(color: pal.goldText, fontWeight: FontWeight.bold)),
        Expanded(
          child: Text(
            text,
            style: TextStyle(fontSize: 12, height: 1.4, color: pal.ink),
          ),
        ),
      ],
    );
  }
}

/// Shows the 3-step iOS Add-to-Home-Screen instructions sheet.
///
/// NEVER touches Notification / PushManager APIs.
Future<void> showIosInstallSteps(BuildContext context) => _showInstallSteps(
      context,
      titleKey: 'iosInstallTitle',
      steps: const [
        (Icons.ios_share, 'iosInstallStep1'),
        (Icons.add_box_outlined, 'iosInstallStep2'),
        (Icons.add, 'iosInstallStep3'),
      ],
      noteKey: 'iosInstallSafariNote',
    );

/// Android without an APK link or a browser install prompt: install from the
/// browser menu (⋮ → «تثبيت التطبيق» / «إضافة إلى الشاشة الرئيسية»).
Future<void> showAndroidInstallSteps(BuildContext context) => _showInstallSteps(
      context,
      titleKey: 'androidInstallTitle',
      steps: const [
        (Icons.more_vert, 'androidInstallStep1'),
        (Icons.add_to_home_screen, 'androidInstallStep2'),
      ],
      noteKey: 'androidInstallNote',
    );

/// Desktop browsers without a native install prompt (Chrome, Edge, Safari on Mac).
Future<void> showDesktopInstallSteps(BuildContext context) => _showInstallSteps(
      context,
      titleKey: 'desktopInstallTitle',
      steps: const [
        (Icons.install_desktop_rounded, 'desktopInstallStep1'),
        (Icons.more_vert, 'desktopInstallStep2'),
        (Icons.open_in_new_rounded, 'desktopInstallStep3'),
      ],
      noteKey: 'desktopInstallNote',
      openIconKey: 'desktopInstallOpenIcon',
    );

/// In-app browsers (Facebook, Instagram, WhatsApp, Telegram, WebViews) where
/// direct PWA install / APK downloads are restricted: guide the visitor to open
/// the site in Safari (iOS) or Chrome / external browser (Android) first.
Future<void> showInAppBrowserInstallSteps(
  BuildContext context, {
  required InstallOs os,
}) {
  if (os == InstallOs.ios) {
    return _showInstallSteps(
      context,
      titleKey: 'inAppIosInstallTitle',
      steps: const [
        (Icons.more_horiz, 'inAppIosInstallStep1'),
        (Icons.open_in_browser_rounded, 'inAppIosInstallStep2'),
        (Icons.ios_share, 'inAppIosInstallStep3'),
      ],
      noteKey: 'inAppIosInstallNote',
    );
  }
  return _showInstallSteps(
    context,
    titleKey: 'inAppAndroidInstallTitle',
    steps: const [
      (Icons.more_vert, 'inAppAndroidInstallStep1'),
      (Icons.open_in_browser_rounded, 'inAppAndroidInstallStep2'),
      (Icons.download_rounded, 'inAppAndroidInstallStep3'),
    ],
    noteKey: 'inAppAndroidInstallNote',
  );
}

Future<void> _showInstallSteps(
  BuildContext context, {
  required String titleKey,
  required List<(IconData, String)> steps,
  required String noteKey,
  String openIconKey = 'iosInstallOpenIcon',
}) {
  registerStrings(installGuideStrings);
  final pal = context.pal;
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    builder: (ctx) {
      final bottomInset = MediaQuery.viewInsetsOf(ctx).bottom;
      final maxSheetHeight = MediaQuery.sizeOf(ctx).height * 0.88;
      return SafeArea(
        child: Center(
          heightFactor: 1,
          child: ConstrainedBox(
            constraints: BoxConstraints(maxWidth: 560, maxHeight: maxSheetHeight),
            child: Padding(
              padding: EdgeInsets.fromLTRB(20, 16, 20, 16 + bottomInset),
              child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Center(
                    child: Container(
                      width: 40,
                      height: 4,
                      margin: const EdgeInsets.only(bottom: 12),
                      decoration: BoxDecoration(
                        color: pal.hairline,
                        borderRadius: BorderRadius.circular(2),
                      ),
                    ),
                  ),
                  Text(
                    ctx.tr(titleKey),
                    style: AppFonts.heading(size: 19, color: pal.primaryDeep),
                    textAlign: TextAlign.center,
                  ),
                  for (var i = 0; i < steps.length; i++) ...[
                    SizedBox(height: i == 0 ? 16 : 12),
                    _buildIosStep(
                      context: ctx,
                      pal: pal,
                      number: i + 1,
                      icon: steps[i].$1,
                      text: ctx.tr(steps[i].$2),
                    ),
                  ],
                  const SizedBox(height: 16),
                  Container(
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: pal.surfaceAlt,
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: pal.hairline),
                    ),
                    child: Row(
                      children: [
                        Icon(Icons.touch_app_outlined, size: 20, color: pal.goldText),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Text(
                            ctx.tr(openIconKey),
                            style: TextStyle(fontSize: 13, fontWeight: FontWeight.bold, color: pal.ink),
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    ctx.tr(noteKey),
                    style: TextStyle(fontSize: 12, color: pal.muted),
                    textAlign: TextAlign.center,
                  ),
                  const SizedBox(height: 16),
                  FilledButton(
                    style: FilledButton.styleFrom(minimumSize: const Size(48, 48)),
                    onPressed: () => Navigator.of(ctx).pop(),
                    child: Text(ctx.tr('iosInstallDone')),
                  ),
                ],
              ),
            ),
          ),
        ),
      ));
    },
  );
}

Widget _buildIosStep({
  required BuildContext context,
  required dynamic pal,
  required int number,
  required IconData icon,
  required String text,
}) {
  return Row(
    children: [
      Container(
        width: 32,
        height: 32,
        decoration: BoxDecoration(
          color: pal.bar,
          shape: BoxShape.circle,
        ),
        alignment: Alignment.center,
        child: Text(
          context.isAr ? toArabicDigits('$number') : '$number',
          style: TextStyle(
            color: pal.onBar,
            fontWeight: FontWeight.bold,
            fontSize: 14,
          ),
        ),
      ),
      const SizedBox(width: 12),
      Icon(icon, size: 22, color: pal.primary),
      const SizedBox(width: 10),
      Expanded(
        child: Text(
          text,
          style: TextStyle(
            fontSize: 14,
            fontWeight: FontWeight.w600,
            color: pal.ink,
          ),
        ),
      ),
    ],
  );
}
