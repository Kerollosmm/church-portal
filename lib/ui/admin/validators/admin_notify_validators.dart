// Validation for notification templates, scheduled notifications, links, and keys.
import '../../../domain/bidi.dart' show stripBidiMarks;
import '../../../domain/push.dart';
import '../../../domain/rules.dart' show normalizeDigits;

final _notifyIdRe = RegExp(r'^[a-z0-9_-]{1,24}$');
final _notifyLinkRe = RegExp(r'^/[^/\\\s\x00-\x1f\x7f][^\\\s\x00-\x1f\x7f]{0,199}$');
final _pushEventKeyRe = RegExp(r'^(lit|meeting|day|season)-[a-z0-9-]{1,40}$');
final _hmRe = RegExp(r'^([01]\d|2[0-3]):[0-5]\d$');
final _vapidKeyRe = RegExp(r'^[A-Za-z0-9_-]{80,100}$');

typedef _NotifyTextCheck = ({
  String key,
  String value,
  int maxLength,
  String lengthKey,
  String? requiredKey,
});

String? _validateNotificationTextField(_NotifyTextCheck check) {
  if (check.requiredKey != null && check.value.trim().isEmpty) return check.requiredKey;
  if (check.value.length > check.maxLength) return check.lengthKey;
  if (check.value.contains('\u001f')) return 'err_bad_char';
  return null;
}

/// Validates a scheduled notification draft per field, mapping field IDs
/// (`titleAr`, `bodyAr`, `titleEn`, `bodyEn`, `link`, `targets`, `id`) to l10n
/// error keys. Mirrors `validNotifyRow` in `firestore.rules` and
/// `parseScheduleRow` in `tool/push_sender.js`.
Map<String, String> validateScheduledNotificationFields(ScheduledNotification n) {
  final errors = <String, String>{};
  final textFields = <_NotifyTextCheck>[
    (key: 'titleAr', value: n.titleAr, maxLength: 120, lengthKey: 'err_title_length', requiredKey: 'err_title_required'),
    (key: 'bodyAr', value: n.bodyAr, maxLength: 300, lengthKey: 'err_body_length', requiredKey: 'err_body_required'),
    (key: 'titleEn', value: n.titleEn, maxLength: 120, lengthKey: 'err_title_length', requiredKey: null),
    (key: 'bodyEn', value: n.bodyEn, maxLength: 300, lengthKey: 'err_body_length', requiredKey: null),
  ];
  for (final f in textFields) {
    final err = _validateNotificationTextField(f);
    if (err != null) errors[f.key] = err;
  }

  if (!validNotificationLink(n.link)) {
    errors['link'] = 'err_bad_link';
  } else if (n.eventKey.isNotEmpty && !isValidPushEventKey(n.eventKey)) {
    errors['link'] = 'err_invalid_event_key';
  }

  if (!const ['all', 'web', 'app'].contains(n.targets)) {
    errors['targets'] = 'err_invalid_targets';
  }
  if (!_notifyIdRe.hasMatch(n.id)) {
    errors['id'] = 'err_invalid_id';
  }
  return errors;
}

/// An in-app path the rules accept for a scheduled push: `/` or `/…` with no
/// spaces, at most 201 characters.
bool validNotificationLink(String link) =>
    link == '/' || _notifyLinkRe.hasMatch(link);

/// `lit-` / `meeting-` / `day-` / `season-` + lowercase id (firestore.rules).
bool isValidPushEventKey(String key) => _pushEventKeyRe.hasMatch(key);

/// `HH:mm` (24 h) or empty (supports Arabic-Indic digits and strips bidi marks).
bool isValidHm(String s) {
  final norm = normalizeDigits(stripBidiMarks(s)).trim();
  return norm.isEmpty || _hmRe.hasMatch(norm);
}

/// The Web Push public key: empty or 80–100 URL-safe base64 characters.
bool isValidVapidKey(String s) => s.isEmpty || _vapidKeyRe.hasMatch(s);
