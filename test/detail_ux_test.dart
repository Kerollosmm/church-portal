// PR #14: detail pages are on by default (opt-out), plus the pure helpers
// behind the richer detail page (share URL, related items).

import 'package:church_portal/domain/features.dart';
import 'package:church_portal/domain/item_detail.dart';
import 'package:church_portal/domain/models.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('opt-out detail pages', () {
    test('a missing detailsEnabled means ON; only an explicit false turns it off', () {
      expect(ItemDetails.fromMap(const {}).detailsEnabled, isTrue);
      expect(const ItemDetails().detailsEnabled, isTrue);
      expect(ItemDetails.none.detailsEnabled, isTrue);
      expect(ItemDetails.fromMap(const {'detailsEnabled': false}).detailsEnabled, isFalse);
      expect(ItemDetails.fromMap(const {'detailsEnabled': true}).detailsEnabled, isTrue);
      // Untouched legacy items (no field at all) get a page.
      expect(const Meeting(id: 'x', stage: 'family', nameAr: 'ا', nameEn: '').details.detailsEnabled, isTrue);
    });

    test('detailStateFor: untouched items are available, explicit off is not', () {
      const f = FeatureSettings();
      expect(detailStateFor(ItemDetails.fromMap(const {}), features: f), DetailState.available);
      expect(detailStateFor(const ItemDetails(detailsEnabled: false), features: f), DetailState.unavailable);
    });
  });

  test('absoluteDetailUrl: canonical origin, encoded id, ?lang=en for English', () {
    expect(absoluteDetailUrl('https://x.app', DetailKind.meeting, 'family'), 'https://x.app/church-education/family');
    expect(absoluteDetailUrl('https://x.app', DetailKind.priest, 'a b', english: true),
        'https://x.app/about/priests/a%20b?lang=en');
  });

  test('pickRelated: excludes the item, same group first, keeps order, max 3', () {
    final all = ['a1', 'b1', 'a2', 'b2', 'a3', 'a4'];
    expect(pickRelated(all, 'a1', sameGroup: (s) => s.startsWith('a')), ['a2', 'a3', 'a4']);
    expect(pickRelated(all, 'b1', sameGroup: (s) => s.startsWith('b')), ['b2', 'a1', 'a2']);
    expect(pickRelated(all, 'a1'), ['b1', 'a2', 'b2']);
    expect(pickRelated(['only'], 'only'), isEmpty);
    expect(pickRelated(all, 'a1', max: 1, sameGroup: (s) => s.startsWith('b')), ['b1']);
  });
}
