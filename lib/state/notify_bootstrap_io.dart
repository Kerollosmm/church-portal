// Native IO (Android/iOS/desktop/VM) implementation of notification planning
// and Android Workmanager periodic task registration.

import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:workmanager/workmanager.dart';

import '../data/error_reporting.dart';
import 'notify_providers.dart';

const Duration workmanagerBootstrapTimeout = Duration(seconds: 3);

void watchNotifyPlanner(WidgetRef ref) {
  ref.watch(notifyPlannerProvider);
}

void scheduleNotifyReplan(WidgetRef ref, Duration delay) {
  ref.read(notifyPlannerProvider).scheduleReplan(delay);
}

Future<void> registerAndroidBackgroundWork() async {
  try {
    await registerAndroidBackgroundWorkWith(Workmanager());
  } catch (e, st) {
    ErrorReporting.capture(e, st, section: 'startup_notifications', source: 'workmanager_bootstrap');
  }
}

@visibleForTesting
Future<void> registerAndroidBackgroundWorkWith(
  Workmanager workmanager, {
  Duration timeout = workmanagerBootstrapTimeout,
}) async {
  final initialized = await _runWorkmanagerStep(
    'workmanager_init',
    () => workmanager.initialize(notificationReplenishCallbackDispatcher),
    timeout: timeout,
  );
  if (!initialized) return;

  await _runWorkmanagerStep(
    'workmanager_replenish_task',
    () => workmanager.registerPeriodicTask(
      'church_portal_replenish_task',
      'notificationReplenishment',
      frequency: const Duration(hours: 24),
      constraints: Constraints(networkType: NetworkType.notRequired, requiresBatteryNotLow: true),
      existingWorkPolicy: ExistingPeriodicWorkPolicy.keep,
    ),
    timeout: timeout,
  );

  await _runWorkmanagerStep(
    'workmanager_readings_prefetch_task',
    () => workmanager.registerPeriodicTask(
      readingsPrefetchUniqueName,
      readingsPrefetchTaskName,
      frequency: const Duration(hours: 24),
      constraints: Constraints(networkType: NetworkType.connected, requiresBatteryNotLow: true),
      existingWorkPolicy: ExistingPeriodicWorkPolicy.update,
    ),
    timeout: timeout,
  );
}

Future<bool> _runWorkmanagerStep(
  String source,
  Future<void> Function() action, {
  required Duration timeout,
}) async {
  try {
    await action().timeout(timeout);
    return true;
  } catch (e, st) {
    ErrorReporting.capture(e, st, section: 'startup_notifications', source: source);
    return false;
  }
}
