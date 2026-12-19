import 'package:church_portal/data/firebase_bootstrap.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('firestoreSettings', () {
    test('web uses in-memory cache without IndexedDB multi-tab lease contention', () {
      final settings = firestoreSettings(isWeb: true);

      expect(settings.persistenceEnabled, isFalse);
      expect(settings.webPersistentTabManager, isNull);
    });

    test('native platforms increase Firestore persistence cache to 100 MB without webPersistentTabManager', () {
      final settings = firestoreSettings(isWeb: false);

      expect(settings.persistenceEnabled, isTrue);
      expect(settings.cacheSizeBytes, 100 * 1024 * 1024);
      expect(settings.webPersistentTabManager, isNull);
    });
  });
}
