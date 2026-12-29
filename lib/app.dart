import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import 'core/content_ready.dart';
import 'core/date_localizations.dart';
import 'core/document_lang.dart';
import 'core/document_title.dart';
import 'core/motion_env.dart';
import 'core/theme.dart';
import 'data/error_reporting.dart';
import 'router.dart';
import 'state/notify_bootstrap.dart';
import 'state/providers.dart';

/// Memoized root [ThemeData] keyed on locale and the active occasion's
/// `(key, palette)` so unrelated app-shell rebuilds reuse the exact same
/// instance without re-running [buildTheme].
final appThemeDataProvider = Provider<ThemeData>((ref) {
  final locale = ref.watch(localeProvider);
  // The occasion theme in force (manual pick, schedule or Coptic Easter);
  // `select` keeps the 30 s clock from rebuilding the theme for nothing.
  final active = ref.watch(activeThemeProvider.select((t) => (t.key, t.palette)));
  return buildTheme(locale, palette: active.$2, key: active.$1);
});

class ChurchPortalApp extends ConsumerStatefulWidget {
  const ChurchPortalApp({super.key});

  @override
  ConsumerState<ChurchPortalApp> createState() => _ChurchPortalAppState();
}

class _ChurchPortalAppState extends ConsumerState<ChurchPortalApp> {
  @override
  void initState() {
    super.initState();
    // Admin switch for error reports (settings/features.errorReporting, ADR-034).
    // Listened imperatively (with fireImmediately) so boot transitions apply
    // without rebuilding MaterialApp.router.
    ref.listenManual<bool?>(
      errorReportingSwitchProvider,
      (_, reporting) {
        if (reporting != null) ErrorReporting.gate.update(reporting);
      },
      fireImmediately: true,
    );
    // The HTML loading screen waits for the first real content (ADR-038):
    // tell it once that content has been painted (on the first painted frame).
    ref.listenManual<bool>(
      contentReadyProvider,
      (_, ready) {
        if (ready) signalContentPainted();
      },
      fireImmediately: true,
    );
  }

  @override
  Widget build(BuildContext context) {
    if (!kIsWeb && !MotionEnv.isTest) {
      watchNotifyPlanner(ref);
    }
    if (!MotionEnv.isTest) {
      ref.listen(readingsIdlePrefetchProvider, (_, _) {});
    }
    final locale = ref.watch(localeProvider);
    final router = ref.watch(routerProvider);
    final theme = ref.watch(appThemeDataProvider);
    setDocumentLanguage(locale.languageCode);
    WidgetsBinding.instance.addPostFrameCallback((_) => reapplyActiveDocumentHead());
    return MaterialApp.router(
      onGenerateTitle: (context) {
        final path = router.routerDelegate.currentConfiguration.uri.path;
        return activeDocumentTitleForLanguage(locale.languageCode, path: path) ??
            context.routeDocumentTitle(path);
      },
      debugShowCheckedModeBanner: false,
      locale: locale,
      supportedLocales: const [Locale('ar'), Locale('en')],
      localizationsDelegates: appLocalizationsDelegates,
      theme: theme,
      routerConfig: router,
    );
  }
}

bool _contentSignalPending = false;
int _contentSignalGeneration = -1;

@visibleForTesting
void signalContentPainted({
  bool? isWeb,
  bool? firstFrameRasterized,
  Future<void>? waitUntilFirstFrameRasterized,
  void Function(void Function(Duration))? addPostFrameCallback,
  void Function()? requestVisualUpdate,
}) {
  if (ContentReady.signalled) return;
  final gen = ContentReady.generation;
  if (_contentSignalPending && _contentSignalGeneration == gen) return;
  _contentSignalPending = true;
  _contentSignalGeneration = gen;

  final binding = WidgetsBinding.instance;
  final web = isWeb ?? kIsWeb;
  final rasterized = firstFrameRasterized ?? binding.firstFrameRasterized;
  final postFrame = addPostFrameCallback ?? binding.addPostFrameCallback;
  final triggerUpdate = requestVisualUpdate ?? binding.ensureVisualUpdate;

  void finish() {
    if (gen != ContentReady.generation) return;
    _contentSignalPending = false;
    if (!ContentReady.signalled) ContentReady.signal();
  }

  if (!web || rasterized) {
    postFrame((_) => finish());
  } else {
    (waitUntilFirstFrameRasterized ?? binding.waitUntilFirstFrameRasterized).whenComplete(() {
      if (gen != ContentReady.generation) return;
      if (ContentReady.signalled) {
        _contentSignalPending = false;
        return;
      }
      postFrame((_) => finish());
      triggerUpdate();
    });
  }
}
