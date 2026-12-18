import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../domain/contact_categories.dart';
import 'providers.dart' show repositoryProvider;

/// Contact-form categories (ADR-028); code defaults until / unless stored.
final contactSettingsProvider = StreamProvider<ContactSettings>(
  (ref) => ref.watch(repositoryProvider).watchGuardedDoc(
        'contact',
        'settings/contact',
        ContactSettings.fromMap,
        fallback: ContactSettings.defaults,
      ),
);
