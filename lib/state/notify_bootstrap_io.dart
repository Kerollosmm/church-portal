// Native IO (Android/iOS/desktop/VM) implementation of notification planning
// and Android Workmanager periodic task registration.

import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:workmanager/workmanager.dart';

import 'notify_providers.dart';

void watchNotifyPlanner(WidgetRef ref) {
  ref.watch(notifyPlannerProvider);
}

void scheduleNotifyReplan(WidgetRef ref, Duration delay) {
  ref.read(notifyPlannerProvider).scheduleReplan(delay);
}

void registerAndroidBackgroundWork() {
  registerAndroidBackgroundWorkWith(Workmanager());
}

@visibleForTesting
void registerAndroidBackgroundWorkWith(Workmanager workmanager) {
  workmanager.initialize(
    notificationReplenishCallbackDispatcher,
  );
  workmanager.registerPeriodicTask(
    'church_portal_replenish_task',
    'notificationReplenishment',
    frequency: const Duration(hours: 24),
    constraints: Constraints(
      networkType: NetworkType.notRequired,
      requiresBatteryNotLow: true,
    ),
    existingWorkPolicy: ExistingPeriodicWorkPolicy.keep,
  );
  workmanager.registerPeriodicTask(
    readingsPrefetchUniqueName,
    readingsPrefetchTaskName,
    frequency: const Duration(hours: 24),
    constraints: Constraints(
      networkType: NetworkType.connected,
      requiresBatteryNotLow: true,
    ),
    existingWorkPolicy: ExistingPeriodicWorkPolicy.update,
  );
}
