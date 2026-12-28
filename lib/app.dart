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

class ChurchPortalApp extends ConsumerWidget {
  const ChurchPortalApp({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (!kIsWeb && !MotionEnv.isTest) {
      watchNotifyPlanner(ref);
    }
    if (!MotionEnv.isTest) {
      ref.listen(readingsIdlePrefetchProvider, (_, _) {});
    }
    final locale = ref.watch(localeProvider);
    final router = ref.watch(routerProvider);
    // Admin switch for error reports (settings/features.errorReporting, ADR-034).
    // update() is idempotent; the switch changes rarely, so rebuilding the
    // app for it costs nothing in practice.
    final reporting = ref.watch(errorReportingSwitchProvider);
    if (reporting != null) ErrorReporting.gate.update(reporting);
    // The occasion theme in force (manual pick, schedule or Coptic Easter);
    // `select` keeps the 30 s clock from rebuilding the theme for nothing.
    final active = ref.watch(activeThemeProvider.select((t) => (t.key, t.palette)));
    setDocumentLanguage(locale.languageCode);
    WidgetsBinding.instance.addPostFrameCallback((_) => reapplyActiveDocumentHead());
    // The HTML loading screen waits for the first real content (ADR-038):
    // tell it once that content has been painted (on the first painted frame).
    if (ref.watch(contentReadyProvider)) signalContentPainted();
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
      theme: buildTheme(locale, palette: active.$2, key: active.$1),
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
}) {
  if (ContentReady.signalled) return;
  final gen = ContentReady.generation;
  if (_contentSignalPending && _contentSignalGeneration == gen) return;
  _contentSignalPending = true;
  _contentSignalGeneration = gen;

  final binding = WidgetsBinding.instance;
  final web = isWeb ?? kIsWeb;
  final rasterized = firstFrameRasterized ?? binding.firstFrameRasterized;

  void finish() {
    if (gen != ContentReady.generation) return;
    _contentSignalPending = false;
    if (!ContentReady.signalled) ContentReady.signal();
  }

  if (!web || rasterized) {
    (addPostFrameCallback ?? binding.addPostFrameCallback)((_) => finish());
  } else {
    (waitUntilFirstFrameRasterized ?? binding.waitUntilFirstFrameRasterized).then((_) => finish());
  }
}
