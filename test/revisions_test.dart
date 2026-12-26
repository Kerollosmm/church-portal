import 'package:church_portal/domain/custom_content.dart' show PageBlock;
import 'package:church_portal/domain/revisions.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('revisionDocId and parseRevisionTargetPath', () {
    test('builds deterministic collection__docId ids', () {
      expect(revisionDocId('liturgies', 'sun-1'), 'liturgies__sun-1');
      expect(revisionDocId('pages', 'about-us'), 'pages__about-us');
      expect(revisionDocId('settings', 'church'), 'settings__church');
      expect(revisionDocId('settings', 'features'), 'settings__features');
    });

    test('parses valid 2-segment doc paths and rejects malformed ones', () {
      expect(parseRevisionTargetPath('liturgies/sun-1'), (collection: 'liturgies', docId: 'sun-1'));
      expect(parseRevisionTargetPath('settings/features'), (collection: 'settings', docId: 'features'));
      expect(parseRevisionTargetPath(''), isNull);
      expect(parseRevisionTargetPath('liturgies'), isNull);
      expect(parseRevisionTargetPath('a/b/c'), isNull);
      expect(parseRevisionTargetPath('/sun-1'), isNull);
      expect(parseRevisionTargetPath('liturgies/'), isNull);
    });
  });

  group('buildRevisionPayload', () {
    test('returns null when nothing changed or only metadata changed', () {
      final before = {
        'nameAr': 'القداس الأول',
        'start': '07:00',
        'updatedAt': DateTime.utc(2026, 11, 1, 10, 0),
        'updatedBy': 'a@x.test',
      };
      final after = {
        'nameAr': 'القداس الأول',
        'start': '07:00',
        'updatedAt': DateTime.utc(2026, 11, 2, 10, 0),
        'updatedBy': 'b@x.test',
      };
      expect(buildRevisionPayload('liturgies', 'sun-1', before, after), isNull);
    });

    test('captures changed scalar, DateTime, nested map, list, and removed keys', () {
      final t1 = DateTime.utc(2026, 12, 1, 8, 0);
      final t2 = DateTime.utc(2026, 12, 2, 8, 0);
      final before = <String, dynamic>{
        'nameAr': 'القداس الأول',
        'start': '07:00',
        'startsAt': t1,
        'image': {'source': 'inline', 'mediaId': 'm1', 'alt': 'old'},
        'gallery': [
          {'source': 'inline', 'mediaId': 'g1'},
        ],
        'legacyOnly': 'kept-before',
      };
      final after = <String, dynamic>{
        'nameAr': 'القداس الأول',
        'start': '08:00',
        'startsAt': t2,
        'image': {'source': 'inline', 'mediaId': 'm2', 'alt': 'new'},
        'gallery': [
          {'source': 'inline', 'mediaId': 'g1'},
          {'source': 'inline', 'mediaId': 'g2'},
        ],
        'notes': 'new note',
      };

      final rev = buildRevisionPayload(
        'meetings',
        'youth-1',
        before,
        after,
        savedBy: 'editor@x.test',
      );
      expect(rev, isNotNull);
      expect(rev!.id, 'meetings__youth-1');
      expect(rev.collection, 'meetings');
      expect(rev.docId, 'youth-1');
      expect(rev.docPath, 'meetings/youth-1');
      expect(rev.ownerOnly, isFalse);
      expect(rev.savedBy, 'editor@x.test');
      expect(rev.previous, {
        'start': '07:00',
        'startsAt': t1,
        'image': {'source': 'inline', 'mediaId': 'm1', 'alt': 'old'},
        'gallery': [
          {'source': 'inline', 'mediaId': 'g1'},
        ],
        'legacyOnly': 'kept-before',
      });
      expect(rev.removedKeys, ['notes']);
      expect(extractRevisionMediaIds(rev), {'m1', 'g1'});
    });

    test('treats equivalent UTC and local DateTime instants as unchanged', () {
      final utc = DateTime.utc(2026, 11, 20, 12, 0);
      final local = utc.toLocal();
      final rev = buildRevisionPayload(
        'alerts',
        'a1',
        {'startsAt': utc, 'titleAr': 'تنبيه'},
        {'startsAt': local, 'titleAr': 'تنبيه'},
      );
      expect(rev, isNull);
    });

    test('detects ownerOnly for settings/contact, settings/assistant, and owner-only settings/features keys', () {
      final contactRev = buildRevisionPayload(
        'settings',
        'contact',
        {'titleAr': 'قديم'},
        {'titleAr': 'جديد'},
      );
      expect(contactRev!.ownerOnly, isTrue);

      final assistantRev = buildRevisionPayload(
        'settings',
        'assistant',
        {'perDay': 3},
        {'perDay': 5},
      );
      expect(assistantRev!.ownerOnly, isTrue);

      final assistantEditorRev = buildRevisionPayload(
        'settings',
        'assistant',
        {'welcomeAr': 'أهلًا'},
        {'welcomeAr': 'سلام ونعمة'},
      );
      expect(assistantEditorRev!.ownerOnly, isFalse);

      for (final key in ownerOnlyAssistantRevisionKeys) {
        final rev = buildRevisionPayload(
          'settings',
          'assistant',
          {key: 'old'},
          {key: 'new'},
        );
        expect(rev!.ownerOnly, isTrue, reason: 'settings/assistant.$key must be ownerOnly');
      }

      final featuresNonOwner = buildRevisionPayload(
        'settings',
        'features',
        {'theme': 'goldenHour'},
        {'theme': 'navy'},
      );
      expect(featuresNonOwner!.ownerOnly, isFalse);

      for (final key in [
        'englishEnabled',
        'errorReporting',
        'push',
        'pushVapidKey',
        'venues',
        'audiences',
        'seasonVerses',
        'installAndroidUrl',
        'installAndroidUrl32',
      ]) {
        final r = buildRevisionPayload(
          'settings',
          'features',
          {key: 'old'},
          {key: 'new'},
        );
        expect(r!.ownerOnly, isTrue, reason: '$key must mark revision ownerOnly');
      }

      final donRev = buildRevisionPayload(
        'donations',
        'd1',
        {'titleAr': 'قديم'},
        {'titleAr': 'جديد'},
      );
      expect(donRev!.ownerOnly, isTrue);
    });

    test('skips gracefully (returns null) when serialized payload exceeds 800 KB or 80 keys', () {
      final huge = 'x' * (810 * 1024);
      expect(
        buildRevisionPayload('pages', 'p1', {'big': huge}, {'big': 'small'}),
        isNull,
      );

      final manyBefore = {for (var i = 0; i < 81; i++) 'k$i': 'a'};
      final manyAfter = {for (var i = 0; i < 81; i++) 'k$i': 'b'};
      expect(buildRevisionPayload('pages', 'p1', manyBefore, manyAfter), isNull);
    });
  });

  group('applyRevisionPatch, buildRevertWriteFields, and revert-swap idempotency', () {
    test('reverts changed fields, deletes added keys, and swaps cleanly back and forth', () {
      final original = <String, dynamic>{
        'nameAr': 'القداس الأول',
        'start': '07:00',
        'visible': true,
      };
      final edited = <String, dynamic>{
        'nameAr': 'القداس الأول المعدل',
        'start': '08:30',
        'visible': false,
        'notes': 'ملاحظة جديدة',
      };

      final rev1 = buildRevisionPayload('liturgies', 'sun-1', original, edited, savedBy: 'a@x.test')!;
      expect(rev1.previous, {
        'nameAr': 'القداس الأول',
        'start': '07:00',
        'visible': true,
      });
      expect(rev1.removedKeys, ['notes']);

      final writeFields1 = buildRevertWriteFields(rev1);
      expect(writeFields1['start'], '07:00');
      expect(writeFields1['notes'], revisionDeleteField);

      // Revert: edited -> original
      final reverted = applyRevisionPatch(edited, rev1);
      expect(reverted, original);
      expect(reverted.containsKey('notes'), isFalse);

      // Swapped revision captures pre-revert state so user can undo the revert
      final rev2 = buildRevisionPayload('liturgies', 'sun-1', edited, reverted, savedBy: 'b@x.test')!;
      expect(rev2.previous, {
        'nameAr': 'القداس الأول المعدل',
        'start': '08:30',
        'visible': false,
        'notes': 'ملاحظة جديدة',
      });
      expect(rev2.removedKeys, isEmpty);

      // Undo the revert: reverted -> edited
      final restoredAgain = applyRevisionPatch(reverted, rev2);
      expect(restoredAgain, edited);
    });

    test('AdminRevision round-trips via fromMap / toMap', () {
      final savedAt = DateTime.utc(2026, 11, 28, 18, 30);
      final rev = AdminRevision(
        collection: 'pages',
        docId: 'about-us',
        docPath: 'pages/about-us',
        previous: const {'titleAr': 'عن الكنيسة'},
        removedKeys: const ['subtitleAr'],
        ownerOnly: false,
        savedAt: savedAt,
        savedBy: 'admin@x.test',
      );
      final parsed = AdminRevision.tryFromMap(rev.toMap());
      expect(parsed, isNotNull);
      expect(parsed!.collection, 'pages');
      expect(parsed.docId, 'about-us');
      expect(parsed.docPath, 'pages/about-us');
      expect(parsed.previous, {'titleAr': 'عن الكنيسة'});
      expect(parsed.removedKeys, ['subtitleAr']);
      expect(parsed.ownerOnly, isFalse);
      expect(parsed.savedAt, savedAt);
      expect(parsed.savedBy, 'admin@x.test');
    });

    test('isRevisionApplicableToKeys isolates settings/features screens cleanly', () {
      final todayRev = buildRevisionPayload(
        'settings',
        'features',
        {'copticStrip': 'all'},
        {'copticStrip': 'home'},
      )!;
      expect(isRevisionApplicableToKeys(todayRev, const {'copticStrip', 'liveEnabled'}), isTrue);
      expect(isRevisionApplicableToKeys(todayRev, const {'sections', 'theme'}), isFalse);
    });

    test('applyRevisionWriteChunk merges fields and removes RevisionDeleteField keys', () {
      final current = <String, dynamic>{
        'nameAr': 'جديد',
        'notes': 'ملاحظة',
        'extra': 'keep',
      };
      final next = applyRevisionWriteChunk(current, {
        'nameAr': 'قديم',
        'notes': revisionDeleteField,
      });
      expect(next, {'nameAr': 'قديم', 'extra': 'keep'});
      expect(current['notes'], 'ملاحظة'); // original not mutated
    });

    test('AdminRevision preserves pendingPreRevert and reconstructPreRevertDoc overlays affected keys', () {
      final rev = AdminRevision(
        collection: 'settings',
        docId: 'features',
        docPath: 'settings/features',
        previous: const {'theme': 'goldenHour', 'bannerAr': 'قديم'},
        removedKeys: const ['heroTitleEn'],
        pendingPreRevert: const {'theme': 'navy', 'heroTitleEn': 'New'},
        savedAt: DateTime.utc(2026, 11, 28, 18, 30),
        savedBy: 'admin@x.test',
      );
      final parsed = AdminRevision.tryFromMap(rev.toMap());
      expect(parsed?.pendingPreRevert, {'theme': 'navy', 'heroTitleEn': 'New'});

      // Simulate chunk 0 already reverted 'theme' to 'goldenHour' and deleted 'heroTitleEn',
      // while 'bannerAr' was absent before attempt 1 and 'unrelated' stays intact.
      final curDoc = <String, dynamic>{
        'theme': 'goldenHour',
        'bannerAr': 'جديد',
        'unrelated': 'keep-me',
      };
      final reconstructed = reconstructPreRevertDoc(curDoc, parsed!);
      expect(reconstructed, {
        'theme': 'navy',
        'heroTitleEn': 'New',
        'unrelated': 'keep-me',
      });
    });

    test('reconstructPreRevertDoc handles empty pendingPreRevert map when no affected keys existed', () {
      final rev = AdminRevision(
        collection: 'pages',
        docId: 'p1',
        docPath: 'pages/p1',
        previous: const {'subtitleAr': 'فرعي'},
        pendingPreRevert: const {},
        savedAt: DateTime.utc(2026, 11, 28, 18, 30),
        savedBy: 'admin@x.test',
      );
      final reconstructed = reconstructPreRevertDoc({'subtitleAr': 'فرعي', 'titleAr': 'عنوان'}, rev);
      expect(reconstructed, {'titleAr': 'عنوان'});
    });
  });

  group('PR-23.3 owner-only revision parity', () {
    test('ownerOnlyFeaturesRevisionKeys drops assistantEnabled, keeps push, and covers all 13 install keys', () {
      expect(ownerOnlyFeaturesRevisionKeys, isNot(contains('assistantEnabled')));
      expect(ownerOnlyFeaturesRevisionKeys, contains('push'));
      for (final key in const [
        'installPrompt',
        'installTitleAr',
        'installTitleEn',
        'installBodyAr',
        'installBodyEn',
        'installAndroidUrl',
        'installAndroidUrl32',
        'installApkVersion',
        'installApkBuild',
        'installApkSizeMb',
        'installApkSize32Mb',
        'installReshowDays',
        'installRemindDays',
      ]) {
        expect(ownerOnlyFeaturesRevisionKeys, contains(key), reason: key);
      }
    });

    test('buildRevisionPayload marks donation pages ownerOnly by slug or donation block', () {
      final slugRev = buildRevisionPayload(
        'pages',
        'auto-page-1',
        {'slug': 'donations', 'titleAr': 'قبل'},
        {'slug': 'donations', 'titleAr': 'بعد'},
      );
      expect(slugRev?.ownerOnly, isTrue);

      final blockRev = buildRevisionPayload(
        'pages',
        'auto-page-2',
        {
          'slug': 'support',
          'blocks': [
            {'type': 'donation', 'bank': 'NBE'},
          ],
        },
        {
          'slug': 'support',
          'blocks': const [],
        },
      );
      expect(blockRev?.ownerOnly, isTrue);

      final normalRev = buildRevisionPayload(
        'pages',
        'auto-page-3',
        {'slug': 'about-more', 'titleAr': 'قبل'},
        {'slug': 'about-more', 'titleAr': 'بعد'},
      );
      expect(normalRev?.ownerOnly, isFalse);
    });

    test('buildRevisionPayload marks U+001F-encoded donation blocks ownerOnly', () {
      final encodedDonation = PageBlock.donation((
        bank: 'NBE',
        account: '123456',
        iban: 'EG1234567890',
        instapay: 'church@instapay',
        wallet: '01000000000',
        notesAr: '',
        notesEn: '',
        warningAr: '',
        warningEn: '',
      )).encode();
      final encodedBeforeRev = buildRevisionPayload(
        'pages',
        'auto-page-4',
        {
          'slug': 'support',
          'blocks': [encodedDonation],
        },
        {'slug': 'support', 'blocks': const []},
      );
      expect(encodedBeforeRev?.ownerOnly, isTrue);

      final encodedAfterRev = buildRevisionPayload(
        'pages',
        'auto-page-5',
        {'slug': 'support', 'blocks': const []},
        {
          'slug': 'support',
          'blocks': [encodedDonation],
        },
      );
      expect(encodedAfterRev?.ownerOnly, isTrue);

      final encodedParagraph = const PageBlock(type: 'paragraph', textAr: 'نص').encode();
      final encodedNormalRev = buildRevisionPayload(
        'pages',
        'auto-page-6',
        {
          'slug': 'info',
          'blocks': [encodedParagraph],
        },
        {'slug': 'info', 'blocks': const []},
      );
      expect(encodedNormalRev?.ownerOnly, isFalse);
    });
  });
}
