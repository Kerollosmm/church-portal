import 'dart:convert';
import 'dart:io';

import 'package:church_portal/domain/features.dart';
import 'package:church_portal/domain/reminders.dart';
import 'package:church_portal/domain/time_format.dart';
import 'package:flutter_test/flutter_test.dart';

Map<String, dynamic> _loadFixture() {
  final file = File('test/fixtures/notification_config_parity.json');
  return jsonDecode(file.readAsStringSync()) as Map<String, dynamic>;
}

Map<String, String> _buildVars(Map<String, dynamic> c, {required bool isEn}) {
  final startHm = c['startHm'] as String;
  final lead = c['lead'] as int;
  return {
    'event': (isEn ? c['eventEn'] : c['eventAr']) as String,
    'time': isEn ? formatTimeLatin(startHm) : formatTimeArabic(startHm),
    'place': (isEn ? c['placeEn'] : c['placeAr']) as String,
    'lead': leadLabel(lead, isEn ? 'en' : 'ar'),
    'date': c['date'] as String,
  };
}

void _verifyReminderSources(List<dynamic> cases) {
  for (final raw in cases.cast<Map<String, dynamic>>()) {
    final map = <String, dynamic>{'push': true};
    if (raw['absent'] != true) map['reminderSources'] = raw['raw'];
    final actual = PushSettings.fromMap(map).reminderSources.toList()..sort();
    expect(actual, equals(raw['expected']), reason: 'case: ${raw['name']}');
  }
}

void _verifySourceOf(List<dynamic> cases) {
  for (final raw in cases.cast<Map<String, dynamic>>()) {
    final key = raw['eventKey'] as String;
    expect(PushSettings.sourceOf(key), equals(raw['expected']), reason: 'key: $key');
  }
}

void _verifyPushTypes(List<dynamic> cases) {
  for (final raw in cases.cast<Map<String, dynamic>>()) {
    final map = <String, dynamic>{'push': true};
    if (raw['absent'] != true) map['pushTypes'] = raw['raw'];
    final offered = PushSettings.fromMap(map).offered;
    final expected = raw['expected'] as Map<String, dynamic>;
    for (final entry in expected.entries) {
      final type = NotifyType.tryParse(entry.key)!;
      expect(offered.contains(type), equals(entry.value), reason: '${raw['name']}:${entry.key}');
    }
  }
}

void _verifyTimeFormat(List<dynamic> cases) {
  for (final raw in cases.cast<Map<String, dynamic>>()) {
    final hm = raw['hm'] as String;
    expect(formatTimeArabic(hm), equals(raw['ar']), reason: 'ar: $hm');
    expect(formatTimeLatin(hm), equals(raw['en']), reason: 'en: $hm');
  }
}

void _verifyWorkerQuietHours(List<dynamic> cases) {
  for (final raw in cases.cast<Map<String, dynamic>>()) {
    final hm = raw['hm'] as String;
    expect(isWorkerQuietHours(hm), equals(raw['quiet']), reason: 'hm: $hm');
  }
}

void _verifyReminderTemplates(List<dynamic> cases) {
  for (final raw in cases.cast<Map<String, dynamic>>()) {
    final features = FeatureSettings(
      notifyTypes: (raw['notifyTypes'] as List<dynamic>).cast<String>(),
    );
    final spec = NotifyConfig.fromFeatures(features).specFor(NotifyType.reminders);
    final actual = {
      'titleAr': renderReminderTemplate(spec.titleAr, _buildVars(raw, isEn: false)),
      'titleEn': renderReminderTemplate(spec.titleEn, _buildVars(raw, isEn: true)),
      'bodyAr': renderReminderTemplate(spec.bodyAr, _buildVars(raw, isEn: false)),
      'bodyEn': renderReminderTemplate(spec.bodyEn, _buildVars(raw, isEn: true)),
    };
    expect(actual, equals(raw['expected']), reason: 'template case: ${raw['name']}');
  }
}

void main() {
  final fixture = _loadFixture();

  group('notification_config_parity.json (Dart / ADR-162)', () {
    test('reminderSources parsing matches JS', () {
      _verifyReminderSources(fixture['reminderSources'] as List<dynamic>);
    });

    test('sourceOf mapping matches JS', () {
      _verifySourceOf(fixture['sourceOf'] as List<dynamic>);
    });

    test('pushTypes defaults and explicit lists match JS', () {
      _verifyPushTypes(fixture['pushTypes'] as List<dynamic>);
    });

    test('ADR-049 12-hour Arabic and English formatting matches JS', () {
      _verifyTimeFormat(fixture['timeFormat'] as List<dynamic>);
    });

    test('worker quiet hours window (22:00-05:59) matches JS', () {
      _verifyWorkerQuietHours(fixture['workerQuietHours'] as List<dynamic>);
    });

    test('reminders template rendering matches JS', () {
      _verifyReminderTemplates(fixture['reminderTemplates'] as List<dynamic>);
    });
  });
}
