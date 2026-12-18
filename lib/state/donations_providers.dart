import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../domain/donations.dart';
import 'providers.dart' show repositoryProvider;

/// Published donation categories (`donations/{id}`), sorted by `order`.
final donationsProvider = StreamProvider<List<DonationCategory>>(
  (ref) => ref
      .watch(repositoryProvider)
      .watchCustomCollection('donations', DonationCategory.fromMap)
      .map(publicDonationCategories),
);
