import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../state/contact_providers.dart' deferred as contact_providers;

Future<void> loadContactQueueLibrary() => contact_providers.loadLibrary();

ProviderSubscription<Object?> listenContactQueue(
  WidgetRef ref,
  void Function({required bool isSent, required bool isFailed, required bool anonymous}) onTransition,
) =>
    contact_providers.listenContactQueue(ref, onTransition);
