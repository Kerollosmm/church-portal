// Web no-op stubs for Android-only notification planner and Workmanager tasks.

import 'package:flutter_riverpod/flutter_riverpod.dart';

void watchNotifyPlanner(WidgetRef ref) {}

void scheduleNotifyReplan(WidgetRef ref, Duration delay) {}

Future<void> registerAndroidBackgroundWork() async {}
