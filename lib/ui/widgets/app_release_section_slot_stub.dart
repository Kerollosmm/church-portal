import 'package:material_ui/material_ui.dart';

import 'app_latest_release_section.dart';

/// Non-web / VM implementation: builds [AppLatestReleaseSection] synchronously
/// so widget tests inside `FakeAsync` never stall on deferred `loadLibrary()`.
Widget buildAppReleaseSectionSlot({bool? isWebOverride}) =>
    AppLatestReleaseSection(isWebOverride: isWebOverride);
