import 'alert_schedule.dart';
import 'booking_policy.dart';
import 'cairo_time.dart';
import 'models.dart';
import 'contact_categories.dart';

export 'contact_categories.dart' show ContactCategory, ContactKinds, ContactSettings, ContactSubtype;

// ---------------------------------------------------------------- Alerts

bool isAlertVisible(Alert a, DateTime now) =>
    evaluateAlertScheduleStatus(
      visibility: a.active && a.visible
          ? AlertVisibilityGate.published
          : AlertVisibilityGate.hidden,
      window: (
        startsAt: a.startsAt,
        endsAt: a.endsAt,
        invalidEndsAt: a.hasInvalidEndsAt,
      ),
      now: now,
    ) ==
    AlertScheduleStatus.live;

/// Alerts to show in the urgent banner: active, within window, highest
/// priority first (ties: the one that started most recently first).
List<Alert> visibleAlerts(Iterable<Alert> alerts, DateTime now) {
  final list = alerts.where((a) => isAlertVisible(a, now)).toList();
  list.sort((a, b) {
    final p = b.priority.compareTo(a.priority);
    if (p != 0) return p;
    return (b.startsAt ?? DateTime(1970)).compareTo(a.startsAt ?? DateTime(1970));
  });
  return list;
}

/// Boundary state key for loaded active alerts with schedule bounds.
///
/// Only changes when [now] crosses an actual `startsAt` (`>=`) or `endsAt`
/// (`>`) of an active alert, allowing `nowProvider.select` to avoid 30s
/// rebuild churn on `AlertBanner`.
String alertsScheduleStateKey(Iterable<Alert> alerts, DateTime now) {
  final current = now.toUtc();
  final buf = StringBuffer();
  for (final a in alerts) {
    if (!a.active || !a.visible) continue;
    if (a.startsAt == null && a.endsAt == null && !a.hasInvalidEndsAt) continue;
    final started = a.startsAt != null && !current.isBefore(a.startsAt!.toUtc()) ? 1 : 0;
    final ended = a.hasInvalidEndsAt || (a.endsAt != null && current.isAfter(a.endsAt!.toUtc())) ? 1 : 0;
    buf.write('a:${a.id}:$started:$ended;');
  }
  return buf.toString();
}

/// ISO weekday (1=Mon..7=Sun) of [now] in Cairo.
int cairoWeekday(DateTime now) => CairoTime.fromInstant(now).weekday;

// ---------------------------------------------------------------- Digits & phone

const _arabicIndic = ['٠', '١', '٢', '٣', '٤', '٥', '٦', '٧', '٨', '٩'];

/// Converts Arabic-Indic / Persian digits to ASCII digits in a single pass.
String normalizeDigits(String input) {
  StringBuffer? buf;
  final len = input.length;
  for (var i = 0; i < len; i++) {
    final c = input.codeUnitAt(i);
    int? mapped;
    if (c >= 0x0660 && c <= 0x0669) {
      mapped = 0x0030 + (c - 0x0660);
    } else if (c >= 0x06F0 && c <= 0x06F9) {
      mapped = 0x0030 + (c - 0x06F0);
    }
    if (mapped != null) {
      buf ??= StringBuffer()..write(input.substring(0, i));
      buf.writeCharCode(mapped);
    } else if (buf != null) {
      buf.writeCharCode(c);
    }
  }
  return buf == null ? input : buf.toString();
}

/// Converts Arabic-Indic (`\u0660–\u0669`) and Extended Arabic-Indic
/// (`\u06F0–\u06F9`) digits to Western ASCII `0–9`.
String toWesternDigits(String input) => normalizeDigits(input);

/// Converts ASCII digits to Arabic-Indic digits.
String toArabicDigits(String input) => input.replaceAllMapped(RegExp(r'\d'), (m) => _arabicIndic[int.parse(m[0]!)]);

final _skipDigitLocalizeRe = RegExp(
  r'https?://\S+|www\.\S+|\S+@\S+\.\S+|[A-Za-z][A-Za-z0-9._/-]*\d[A-Za-z0-9._/-]*',
  caseSensitive: false,
);
final _latinGpsRe = RegExp(r'\bGPS\b');
final _attachedGpsRe = RegExp(r'بالـ\s*GPS\b');
final _plus20Re = RegExp(r'\+(?:20|٢٠)');
final _yearAdAttachRe = RegExp(r'(\d+)\s*م(?=$|[\s،.,؛!؟:)\]])');

/// Standardizes Arabic prose/UI text to Arabic-Indic digits (`٠١٢٣٤٥٦٧٨٩`)
/// without corrupting embedded URLs, emails, or Latin alphanumeric codes.
String localizeArabicDisplayDigits(String input) {
  if (input.isEmpty) return input;
  final matches = _skipDigitLocalizeRe.allMatches(input).toList();
  if (matches.isEmpty) return toArabicDigits(input);
  final buf = StringBuffer();
  var cursor = 0;
  for (final m in matches) {
    if (m.start > cursor) buf.write(toArabicDigits(input.substring(cursor, m.start)));
    buf.write(input.substring(m.start, m.end));
    cursor = m.end;
  }
  if (cursor < input.length) buf.write(toArabicDigits(input.substring(cursor)));
  return buf.toString();
}

/// Normalizes Arabic saint/history prose spacing (e.g. `408م` -> `٤٠٨ م`) and
/// standardizes numerals to Arabic-Indic when [arabic] is true.
String formatArabicProse(String raw, {required bool arabic}) {
  if (!arabic || raw.isEmpty) return raw;
  var s = raw.replaceAllMapped(_yearAdAttachRe, (m) => '${m[1]} م');
  s = localizeArabicDisplayDigits(s);
  return s;
}

String _isolatePlus20Match(Match m) => '\u2066\u200E+\u200E${m[0]!.substring(1)}\u2069';

/// Formats transport/directions prose cleanly: fixes cramped `بالـGPS`
/// attachment, BiDi-isolates `GPS` and `+20`/`+٢٠`, and applies consistent
/// Arabic-Indic digits when [arabic] is true.
String formatTransportDisplay(String raw, {required bool arabic}) {
  if (raw.isEmpty) return raw;
  if (!arabic) return raw;
  var s = raw.replaceAll(_attachedGpsRe, 'بنظام GPS');
  s = localizeArabicDisplayDigits(s);
  s = s.replaceAll(_latinGpsRe, '\u2066GPS\u2069');
  s = s.replaceAllMapped(_plus20Re, _isolatePlus20Match);
  return s;
}

/// BiDi-isolates `+20` / `+٢٠` in Arabic helper strings so RTL punctuation
/// never flips the plus sign to the wrong side.
String isolatePlus20Bidi(String raw, {required bool arabic}) {
  if (!arabic || raw.isEmpty) return raw;
  return localizeArabicDisplayDigits(raw).replaceAllMapped(_plus20Re, _isolatePlus20Match);
}

final _phoneStripRe = RegExp(r'[\s\-().\u2013\u2014\u200E\u200F\u202A-\u202E\u061C]');

String _withLeadingZero(String rest) => rest.startsWith('0') ? rest : '0$rest';

String _stripEgyptPrefix(String s) {
  if (s.startsWith('+20')) return _withLeadingZero(s.substring(3));
  if (s.startsWith('0020')) return _withLeadingZero(s.substring(4));
  // Bare country code without '+': 20 + [optional duplicate 0] + mobile/landline.
  if (s.startsWith('200') && s.length >= 11 && s.length <= 13) return s.substring(2);
  if (s.startsWith('20') && s.length >= 10 && s.length <= 12) return '0${s.substring(2)}';
  return s;
}

/// Normalises an Egyptian phone to the local form (e.g. 01012345678 /
/// 035551234). Returns null when it is not a valid Egyptian number.
String? normalizeEgyptianPhone(String raw) {
  final s = _stripEgyptPrefix(normalizeDigits(raw).replaceAll(_phoneStripRe, ''));
  if (RegExp(r'^01[0125]\d{8}$').hasMatch(s)) return s; // mobile
  if (RegExp(r'^02\d{8}$').hasMatch(s)) return s; // Cairo landline
  if (RegExp(r'^03\d{7}$').hasMatch(s)) return s; // Alexandria landline
  if (RegExp(r'^0[4-9]\d{7,8}$').hasMatch(s)) return s; // other governorates
  if (RegExp(r'^1\d{4}$').hasMatch(s)) return s; // 5-digit hotlines
  return null;
}

bool isValidEgyptianPhone(String raw) => normalizeEgyptianPhone(raw) != null;

/// True for Egyptian mobile numbers (the only ones that can have WhatsApp).
bool isEgyptianMobile(String raw) {
  final n = normalizeEgyptianPhone(raw);
  return n != null && RegExp(r'^01[0125]\d{8}$').hasMatch(n);
}

/// International digits for wa.me / tel links (Egypt default +20).
String toInternationalDigits(String raw) {
  var s = normalizeDigits(raw).replaceAll(RegExp(r'[^\d+]'), '');
  if (s.startsWith('+')) return s.substring(1);
  if (s.startsWith('00')) return s.substring(2);
  if (s.startsWith('0')) return '20${s.substring(1)}';
  return s;
}

String whatsappLink(String raw, {String? text}) {
  final base = 'https://wa.me/${toInternationalDigits(raw)}';
  if (text == null || text.isEmpty) return base;
  return '$base?text=${Uri.encodeComponent(text)}';
}

/// Returns a `https://wa.me/...` link only when [raw] normalizes to an
/// Egyptian mobile (`01[0125]...`), or `null` for missing / landline /
/// malformed strings so UI controls never render a broken WhatsApp link.
String? usableWhatsappLink(String raw, {String? text}) {
  final n = normalizeEgyptianPhone(raw);
  if (n == null || !RegExp(r'^01[0125]\d{8}$').hasMatch(n)) return null;
  return whatsappLink(n, text: text);
}

String telLink(String raw) {
  final s = normalizeDigits(raw).replaceAll(RegExp(r'[^\d+]'), '');
  return 'tel:$s';
}

// ---------------------------------------------------------------- Contact form

final _emailRe = RegExp(r"^[A-Za-z0-9.!#$%&'*+/=?^_`{|}~-]+@[A-Za-z0-9](?:[A-Za-z0-9-]{0,61}[A-Za-z0-9])?(?:\.[A-Za-z0-9](?:[A-Za-z0-9-]{0,61}[A-Za-z0-9])?)+$");

bool isValidEmail(String s) => s.length <= 254 && _emailRe.hasMatch(s.trim());

enum ContactField { name, phone, email, contact, message, consent, subtype, date, time, deceasedName }

/// Error codes (localised by the UI).
enum ContactError {
  nameEmpty,
  nameTooShort,
  nameTooLong,
  phoneInvalid,
  emailInvalid,
  phoneOrEmailRequired,
  messageEmpty,
  messageTooShort,
  messageTooLong,
  consentRequired,

  /// Booking: a phone number is required (the office calls back).
  phoneRequired,

  /// Booking: pick a type (wedding / condolence…).
  subtypeRequired,

  /// Booking: a preferred date, today or later.
  dateInvalid,

  /// Wedding booking: chosen date falls on a Coptic fast or fasting Wed/Fri.
  weddingDateForbidden,

  /// Booking: a preferred 24-hour time (HH:MM).
  timeInvalid,

  /// Booking: chosen time on Cairo today is earlier than the current clock.
  timeInPast,

  /// Condolence booking: deceased person's name (2–80 chars).
  deceasedNameLength,
}

class ContactFormInput {
  final String name, phone, email, message;

  /// The visitor accepted the privacy notice (Egyptian PDPL, FR-CT-06). The
  /// contact form's checkbox starts unchecked and must be ticked; the default
  /// keeps non-UI callers unchanged. Not stored: the Firestore payload keeps
  /// its exact key set.
  final bool consented;

  /// The chosen category (ADR-028); null = a legacy message (no category).
  final ContactCategory? category;

  /// Send without any identity (only when [category] allows it): name,
  /// phone and email are ignored and never stored.
  final bool anonymous;

  /// Booking only: subtype key, preferred date (YYYY-MM-DD), preferred time
  /// (24-hour HH:MM), and condolence deceased name (ADR-178).
  final String bookingType, preferredDate, preferredTime, deceasedName;

  /// Cairo calendar date (YYYY-MM-DD) a preferred date may not precede;
  /// '' = derived from [now] if provided, otherwise not checked.
  final String today;

  /// Cairo wall-clock time (24-hour HH:MM) a preferred time on [today] may not
  /// precede; '' = derived from [now] if provided, otherwise not checked.
  final String nowTime;

  /// Optional instant converted through [CairoTime] to derive [today] and
  /// [nowTime] when either is omitted.
  final DateTime? now;

  /// Optional active admin-configured seasons used alongside the Coptic fasting
  /// calendar when validating wedding booking dates.
  final List<Season> activeSeasons;

  const ContactFormInput({
    required this.name,
    this.phone = '',
    this.email = '',
    required this.message,
    this.consented = true,
    this.category,
    this.anonymous = false,
    this.bookingType = '',
    this.preferredDate = '',
    this.preferredTime = '',
    this.deceasedName = '',
    this.today = '',
    this.nowTime = '',
    this.now,
    this.activeSeasons = const [],
  });
}

class ContactValidation {
  final Map<ContactField, ContactError> errors;
  final Map<String, dynamic>? payload;
  const ContactValidation(this.errors, this.payload);
  bool get isValid => errors.isEmpty;
}

const contactNameMin = 2, contactNameMax = 80, contactMessageMin = 5, contactMessageMax = 1000;
const condolenceBookingType = 'condolence';
final _isoDate = RegExp(r'^(20[0-9]{2})-(0[1-9]|1[0-2])-(0[1-9]|[12][0-9]|3[01])$');
final _time24Re = RegExp(r'^([01][0-9]|2[0-3]):([0-5][0-9])$');

/// A real calendar date in 2000–2099 written as YYYY-MM-DD.
bool isValidIsoDate(String s) {
  final m = _isoDate.firstMatch(s);
  if (m == null) return false;
  final y = int.parse(m.group(1)!), mo = int.parse(m.group(2)!), d = int.parse(m.group(3)!);
  final dt = DateTime.utc(y, mo, d);
  return dt.year == y && dt.month == mo && dt.day == d;
}

/// A valid 24-hour clock string written as HH:MM (00:00–23:59).
bool isValid24HourTime(String s) => _time24Re.hasMatch(s);

String _pad2(int n) => n.toString().padLeft(2, '0');

(String today, String nowTime) _resolveCairoClock(ContactFormInput input) {
  var today = input.today.trim();
  var nowTime = input.nowTime.trim();
  if (input.now != null && (today.isEmpty || nowTime.isEmpty)) {
    final c = CairoTime.fromInstant(input.now!);
    if (today.isEmpty) today = '${c.year}-${_pad2(c.month)}-${_pad2(c.day)}';
    if (nowTime.isEmpty) nowTime = '${_pad2(c.hour)}:${_pad2(c.minute)}';
  }
  return (today, nowTime);
}

void _validateBookingFields(
  ContactFormInput input,
  ContactCategory cat,
  Map<ContactField, ContactError> errors,
  Map<String, dynamic> extra,
) {
  if (cat.subtypes.isNotEmpty) {
    if (cat.subtype(input.bookingType) == null) {
      errors[ContactField.subtype] = ContactError.subtypeRequired;
    } else {
      extra['bookingType'] = input.bookingType;
    }
  }
  final (today, nowTime) = _resolveCairoClock(input);
  final d = input.preferredDate.trim();
  final dateOk = isValidIsoDate(d) && (today.isEmpty || d.compareTo(today) >= 0);
  if (!dateOk) {
    errors[ContactField.date] = ContactError.dateInvalid;
  } else if (extra['bookingType'] == ContactSettings.weddingSubtype &&
      weddingBlockedFastOn(DateTime.parse(d), activeSeasons: input.activeSeasons) != null) {
    errors[ContactField.date] = ContactError.weddingDateForbidden;
  } else {
    extra['preferredDate'] = d;
  }
  final t = normalizeDigits(input.preferredTime).trim();
  if (!isValid24HourTime(t)) {
    errors[ContactField.time] = ContactError.timeInvalid;
  } else if (dateOk && today.isNotEmpty && d == today && isValid24HourTime(nowTime) && t.compareTo(nowTime) < 0) {
    errors[ContactField.time] = ContactError.timeInPast;
  } else {
    extra['preferredTime'] = t;
  }
  if (extra['bookingType'] == condolenceBookingType) {
    final deceased = input.deceasedName.trim().replaceAll(RegExp(r'\s+'), ' ');
    if (deceased.length < contactNameMin || deceased.length > contactNameMax) {
      errors[ContactField.deceasedName] = ContactError.deceasedNameLength;
    } else {
      extra['deceasedName'] = deceased;
    }
  }
}

/// Validates a single contact name value (used on blur and submit).
ContactError? validateContactName(String raw) {
  final name = raw.trim().replaceAll(RegExp(r'\s+'), ' ');
  if (name.isEmpty) return ContactError.nameEmpty;
  if (name.length < contactNameMin) return ContactError.nameTooShort;
  if (name.length > contactNameMax) return ContactError.nameTooLong;
  return null;
}

/// Validates a single contact phone value (used on blur and submit).
ContactError? validateContactPhone(String raw, {bool required = false}) {
  final phoneRaw = raw.trim();
  if (phoneRaw.isEmpty) return required ? ContactError.phoneRequired : null;
  return normalizeEgyptianPhone(phoneRaw) == null ? ContactError.phoneInvalid : null;
}

/// Validates a single contact email value (used on blur and submit).
ContactError? validateContactEmail(String raw) {
  final email = raw.trim();
  if (email.isEmpty) return null;
  return isValidEmail(email) ? null : ContactError.emailInvalid;
}

/// Validates a single contact message value (used on blur and submit).
ContactError? validateContactMessage(String raw) {
  final message = raw.trim();
  if (message.isEmpty) return ContactError.messageEmpty;
  if (message.length < contactMessageMin) return ContactError.messageTooShort;
  if (message.length > contactMessageMax) return ContactError.messageTooLong;
  return null;
}

/// Validates the contact form. On success returns the sanitised payload
/// (without lang/createdAt/status, which the data layer adds) matching the
/// Firestore rule in firestore.rules (validContactMessage). An anonymous
/// payload carries no name, phone or email key at all.
ContactValidation validateContactForm(ContactFormInput input) {
  final errors = <ContactField, ContactError>{};
  final cat = input.category;
  final anonymous = input.anonymous && (cat?.allowsAnonymous ?? false);
  final booking = cat?.isBooking ?? false;
  final message = input.message.trim();
  final messageErr = validateContactMessage(message);
  if (messageErr != null) errors[ContactField.message] = messageErr;
  if (!input.consented) errors[ContactField.consent] = ContactError.consentRequired;
  final tag = <String, dynamic>{if (cat != null) 'category': cat.slot, if (cat != null) 'kind': cat.kind};
  if (anonymous) {
    if (errors.isNotEmpty) return ContactValidation(errors, null);
    return ContactValidation(const {}, {...tag, 'anonymous': true, 'message': message});
  }

  final name = input.name.trim().replaceAll(RegExp(r'\s+'), ' ');
  final phoneRaw = input.phone.trim();
  final email = input.email.trim();
  final nameErr = validateContactName(name);
  if (nameErr != null) errors[ContactField.name] = nameErr;
  String? phone;
  if (phoneRaw.isNotEmpty) {
    phone = normalizeEgyptianPhone(phoneRaw);
    if (phone == null) errors[ContactField.phone] = ContactError.phoneInvalid;
  }
  final emailErr = validateContactEmail(email);
  if (emailErr != null) errors[ContactField.email] = emailErr;
  if (booking && phoneRaw.isEmpty) {
    errors[ContactField.phone] = ContactError.phoneRequired;
  } else if (phoneRaw.isEmpty && email.isEmpty) {
    errors[ContactField.contact] = ContactError.phoneOrEmailRequired;
  }
  final extra = <String, dynamic>{};
  if (booking) _validateBookingFields(input, cat!, errors, extra);
  if (errors.isNotEmpty) return ContactValidation(errors, null);
  return ContactValidation(const {}, {
    ...tag,
    'name': name,
    'phone': phone ?? '',
    'email': email,
    'message': message,
    ...extra,
  });
}

/// Client-side rate limiter: at most [maxPerWindow] submissions per
/// [window] and at least [minInterval] between two submissions.
class ContactRateLimiter {
  final Duration minInterval;
  final Duration window;
  final int maxPerWindow;
  final List<DateTime> _sent = [];
  ContactRateLimiter({
    this.minInterval = const Duration(seconds: 60),
    this.window = const Duration(hours: 1),
    this.maxPerWindow = 3,
  });

  /// Remaining wait before the next submission is allowed (zero = allowed).
  Duration waitTime(DateTime now) {
    _sent.removeWhere((t) => now.difference(t) >= window);
    var wait = Duration.zero;
    if (_sent.isNotEmpty) {
      final sinceLast = now.difference(_sent.last);
      if (sinceLast < minInterval) wait = minInterval - sinceLast;
    }
    if (_sent.length >= maxPerWindow) {
      final w = window - now.difference(_sent.first);
      if (w > wait) wait = w;
    }
    return wait;
  }

  bool canSubmit(DateTime now) => waitTime(now) == Duration.zero;
  void recordSubmission(DateTime now) => _sent.add(now);
}
