import 'package:church_portal/data/admin_repository.dart';
import 'package:church_portal/domain/cairo_time.dart';
import 'package:church_portal/ui/admin/admin_schema.dart';
import 'package:church_portal/ui/admin/collection_list.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  setUpAll(CairoTime.ensureInitialized);

  final facilities = collectionById('facilities')!;
  final priests = collectionById('priests')!;

  test('filterAdminDocs list-filter truth table', () {
    final docs = [
      const AdminDoc('live', {'nameEn': 'Live', 'nameAr': 'متاح'}),
      const AdminDoc('hidden', {'nameEn': 'Hidden', 'nameAr': 'مخفي', 'visible': false}),
      const AdminDoc('sample', {'nameEn': 'Sample', 'nameAr': 'نموذج', 'sample': true}),
      AdminDoc('trashed', {'nameEn': 'Trashed', 'nameAr': 'محذوف', 'deletedAt': DateTime.utc(2026, 1, 1)}),
      AdminDoc('trashedHidden', {
        'nameEn': 'Trashed Hidden',
        'nameAr': 'محذوف مخفي',
        'visible': false,
        'deletedAt': DateTime.utc(2026, 1, 2),
      }),
    ];

    const cases = [
      (ListFilter.all, true, ['live', 'hidden', 'sample']),
      (ListFilter.all, false, ['live', 'hidden', 'sample', 'trashed', 'trashedHidden']),
      (ListFilter.visible, true, ['live', 'sample']),
      (ListFilter.visible, false, ['live', 'sample', 'trashed']),
      (ListFilter.hidden, true, ['hidden']),
      (ListFilter.hidden, false, ['hidden', 'trashedHidden']),
      (ListFilter.unconfirmed, true, ['sample']),
      (ListFilter.unconfirmed, false, ['sample']),
      (ListFilter.deleted, true, ['trashed', 'trashedHidden']),
      (ListFilter.deleted, false, ['live', 'hidden', 'sample', 'trashed', 'trashedHidden']),
    ];

    for (final (filter, filterSoftDeleted, expected) in cases) {
      expect(
        filterAdminDocs(facilities, docs, filter: filter, filterSoftDeleted: filterSoftDeleted).map((d) => d.id),
        expected,
        reason: '${filter.name} / filterSoftDeleted=$filterSoftDeleted',
      );
    }

    final withTrashedSample = [
      ...docs,
      AdminDoc('trashedSample', {'sample': true, 'deletedAt': DateTime.utc(2026, 1, 3)}),
    ];
    expect(
      filterAdminDocs(facilities, withTrashedSample, filter: ListFilter.unconfirmed, filterSoftDeleted: true)
          .map((d) => d.id),
      ['sample'],
    );
    expect(
      filterAdminDocs(facilities, withTrashedSample, filter: ListFilter.unconfirmed, filterSoftDeleted: false)
          .map((d) => d.id),
      ['sample', 'trashedSample'],
    );
  });

  test('filterAdminDocs priest status only applies to priests', () {
    const docs = [
      AdminDoc('p-default', {'nameEn': 'Abouna A'}),
      AdminDoc('p-empty', {'nameEn': 'Abouna B', 'status': ''}),
      AdminDoc('p-serving', {'nameEn': 'Abouna C', 'status': 'serving'}),
      AdminDoc('p-departed', {'nameEn': 'Abouna D', 'status': 'departed'}),
    ];

    final cases = [
      (priests, PriestStatusFilter.all, ['p-default', 'p-empty', 'p-serving', 'p-departed']),
      (priests, PriestStatusFilter.serving, ['p-default', 'p-empty', 'p-serving']),
      (priests, PriestStatusFilter.departed, ['p-departed']),
      (facilities, PriestStatusFilter.all, ['p-default', 'p-empty', 'p-serving', 'p-departed']),
      (facilities, PriestStatusFilter.serving, ['p-default', 'p-empty', 'p-serving', 'p-departed']),
      (facilities, PriestStatusFilter.departed, ['p-default', 'p-empty', 'p-serving', 'p-departed']),
    ];

    for (final (def, status, expected) in cases) {
      expect(
        filterAdminDocs(def, docs, statusFilter: status).map((d) => d.id),
        expected,
        reason: '${def.name} / ${status.name}',
      );
    }
  });

  test('filterAdminDocs query matches data text and doc id', () {
    const docs = [
      AdminDoc('doc-alpha-1', {'nameEn': 'Nursery Hall', 'nameAr': 'قاعة الحضانة'}),
      AdminDoc('priest-moussa', {'nameEn': 'Abouna Moussa', 'nameAr': 'أبونا موسى الأنبا'}),
      AdminDoc('Arabic-ID-٢', {'order': 42, 'visible': true}),
    ];

    const cases = [
      ('', ['doc-alpha-1', 'priest-moussa', 'Arabic-ID-٢']),
      ('   \t ', ['doc-alpha-1', 'priest-moussa', 'Arabic-ID-٢']),
      ('nursery', ['doc-alpha-1']),
      ('الحضانه', ['doc-alpha-1']),
      ('ابونا موسي', ['priest-moussa']),
      ('ALPHA-1', ['doc-alpha-1']),
      ('arabic-id-2', ['Arabic-ID-٢']),
      ('42', <String>[]),
      ('missing', <String>[]),
    ];

    for (final (query, expected) in cases) {
      expect(
        filterAdminDocs(facilities, docs, query: query).map((d) => d.id),
        expected,
        reason: 'query="$query"',
      );
    }
  });

  test('filterAdminDocs respects CollectionDef filter', () {
    const docs = [
      AdminDoc('d1', {'kind': 'a'}),
      AdminDoc('d2', {'kind': 'b'}),
      AdminDoc('d3', {}),
    ];
    const kindField = FieldDef('kind', 'نوع', 'Kind', FieldType.choice, options: ['a', 'b'], defaultOption: 'a');
    const defA = CollectionDef('items', 'عناصر', 'Items', [kindField], ['kind'], filter: MapEntry('kind', 'a'));
    const defB = CollectionDef('items', 'عناصر', 'Items', [kindField], ['kind'], filter: MapEntry('kind', 'b'));

    expect(filterAdminDocs(defA, docs).map((d) => d.id), ['d1', 'd3']);
    expect(filterAdminDocs(defB, docs).map((d) => d.id), ['d2']);
  });
}
