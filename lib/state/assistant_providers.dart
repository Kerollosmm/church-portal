import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../domain/assistant_settings.dart';
import 'providers.dart' show repositoryProvider;

/// Assistant settings (ADR-029); code defaults until / unless stored.
final assistantSettingsProvider = StreamProvider<AssistantSettings>(
  (ref) => ref.watch(repositoryProvider).watchGuardedDoc(
        'assistant',
        'settings/assistant',
        AssistantSettings.fromMap,
        fallback: AssistantSettings.defaults,
      ),
);
