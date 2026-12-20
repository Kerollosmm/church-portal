// Validation for notification templates, scheduled notifications, links, and keys.
import '../../../domain/bidi.dart' show stripBidiMarks;
import '../../../domain/push.dart';
import '../../../domain/rules.dart' show normalizeDigits;

final _notifyIdRe = RegExp(r'^[a-z0-9_-]{1,24}$');
final _notifyLinkRe = RegExp(r'^/[^/\\\s\x00-\x1f\x7f][^\\\s\x00-\x1f\x7f]{0,199}$');
final _pushEventKeyRe = RegExp(r'^(lit|meeting|day|season)-[a-z0-9-]{1,40}$');
final _hmRe = RegExp(r'^([01]\d|2[0-3]):[0-5]\d$');
final _vapidKeyRe = RegExp(r'^[A-Za-z0-9_-]{80,100}$');

/// Validates a notification template string against placeholder rules and character limits.
String? validateNotifyTemplate(String typeId, String? text, {int maxLength = 300}) {
  if (text == null || text.trim().isEmpty) return null;
  if (text.length > maxLength) return 'err_max_length';
  final unknown = unknownPlaceholders(typeId, text);
  if (unknown.isNotEmpty) return 'err_unknown_placeholder';
  return null;
}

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

/// Validates a scheduled notification draft before saving: the same limits
/// as `validNotifyRow` in firestore.rules and `parseScheduleRow` in
/// tool/push_sender.js (Arabic title AND body are required by both).
/// Returns an l10n key, or null.
String? validateScheduledNotification(ScheduledNotification n) {
  final errors = validateScheduledNotificationFields(n);
  if (errors.isEmpty) return null;
  // Preserve legacy single-key precedence across callers.
  for (final key in const [
    'err_title_required',
    'err_body_required',
    'err_title_length',
    'err_body_length',
    'err_bad_char',
  ]) {
    if (errors.values.contains(key)) return key;
  }
  return errors['link'] ?? errors['targets'] ?? errors['id'];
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
