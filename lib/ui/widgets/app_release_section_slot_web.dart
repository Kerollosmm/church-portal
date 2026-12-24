import 'package:material_ui/material_ui.dart';

import 'app_latest_release_section.dart' deferred as app_release_section;
import 'deferred_loader.dart';

/// Web implementation: keeps [app_release_section] isolated in its own deferred
/// JS chunk (Golden Rule 12).
Widget buildAppReleaseSectionSlot({bool? isWebOverride}) => DeferredLoader(
      loadLibrary: app_release_section.loadLibrary,
      source: 'app_latest_release',
      builder: (_) => app_release_section.AppLatestReleaseSection(isWebOverride: isWebOverride),
    );
