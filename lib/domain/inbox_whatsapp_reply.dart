// Pure-Dart Arabic WhatsApp reply builder for Admin Inbox messages.
// No Flutter / Firebase imports so the formatting logic stays unit-testable.

import 'contact_categories.dart';
import 'time_format.dart';

/// Optional Arabic-formatted date and time for a hall booking reply.
class InboxReplySchedule {
  final String? date;
  final String? timeLabel;

  const InboxReplySchedule({this.date, this.timeLabel});
}

/// Booking metadata used when composing an Inbox WhatsApp reply.
class InboxBookingReplyDetails {
  final String? type;
  final String? subtypeLabel;
  final String? deceasedName;
  final InboxReplySchedule schedule;

  const InboxBookingReplyDetails({
    this.type,
    this.subtypeLabel,
    this.deceasedName,
    this.schedule = const InboxReplySchedule(),
  });
}

/// Input parameters for [buildInboxWhatsAppReplyText].
class InboxWhatsAppReplyInput {
  final String? senderName;
  final bool anonymous;
  final String? categoryLabel;
  final InboxBookingReplyDetails? booking;

  const InboxWhatsAppReplyInput({
    this.senderName,
    this.anonymous = false,
    this.categoryLabel,
    this.booking,
  });
}

enum _ReplyFieldLimit {
  standard(80),
  date(40),
  time(30);

  final int maxChars;
  const _ReplyFieldLimit(this.maxChars);
}

String _cleanReplyField(String? raw, {_ReplyFieldLimit limit = _ReplyFieldLimit.standard}) {
  if (raw == null) return '';
  final normalized = raw.replaceAll(RegExp(r'\s+'), ' ').trim();
  if (normalized.length <= limit.maxChars) return normalized;
  return String.fromCharCodes(normalized.runes.take(limit.maxChars)).trimRight();
}

void _appendSchedule(StringBuffer buf, InboxReplySchedule schedule) {
  final cleanDate = _cleanReplyField(schedule.date, limit: _ReplyFieldLimit.date);
  final cleanTime = _cleanReplyField(schedule.timeLabel, limit: _ReplyFieldLimit.time);
  if (cleanDate.isNotEmpty) buf.write(' يوم $cleanDate');
  if (cleanTime.isNotEmpty) buf.write(' الساعة $cleanTime');
}

bool _isCondolenceBooking(InboxBookingReplyDetails booking) {
  final cleanType = (booking.type ?? '').trim().toLowerCase();
  final cleanDeceased = _cleanReplyField(booking.deceasedName);
  return cleanType == ContactSettings.condolenceSubtype || cleanDeceased.isNotEmpty;
}

String _senderNameForReply(InboxWhatsAppReplyInput input) =>
    input.anonymous ? '' : _cleanReplyField(input.senderName);

String _formatBookingReply(InboxWhatsAppReplyInput input, InboxBookingReplyDetails booking) {
  final name = _senderNameForReply(input);
  final condolence = _isCondolenceBooking(booking);
  final greeting = condolence
      ? (name.isNotEmpty ? 'خالص العزاء لكم يا $name، الرب يعزّيكم.' : 'خالص العزاء لكم، الرب يعزّيكم.')
      : (name.isNotEmpty ? 'سلام ونعمة يا $name،' : 'سلام ونعمة،');
  final buf = StringBuffer(condolence ? 'بخصوص طلب حجز قاعة العزاء' : 'بخصوص طلب حجز القاعة');
  if (condolence) {
    final cleanDeceased = _cleanReplyField(booking.deceasedName);
    if (cleanDeceased.isNotEmpty) buf.write(' عن نفس $cleanDeceased');
  } else {
    final cleanSubtype = _cleanReplyField(booking.subtypeLabel);
    if (cleanSubtype.isNotEmpty) buf.write(' ($cleanSubtype)');
  }
  _appendSchedule(buf, booking.schedule);
  return '$greeting\n$buf.';
}

String _formatGeneralReply(InboxWhatsAppReplyInput input) {
  final name = _senderNameForReply(input);
  final greeting = name.isNotEmpty ? 'سلام ونعمة يا $name،' : 'سلام ونعمة،';
  final cleanCategory = _cleanReplyField(input.categoryLabel);
  final subject = cleanCategory.isNotEmpty
      ? 'بخصوص رسالتكم ($cleanCategory) عبر موقع الكنيسة،'
      : 'بخصوص رسالتكم عبر موقع الكنيسة،';
  return '$greeting\n$subject';
}

/// Builds a warm, context-aware Arabic pre-filled WhatsApp reply for an Inbox
/// message, differentiating condolence hall bookings, wedding/other hall
/// bookings, and general inquiries while cleanly omitting anonymous/empty
/// fields.
String buildInboxWhatsAppReplyText(InboxWhatsAppReplyInput input) {
  final booking = input.booking;
  if (booking == null) return _formatGeneralReply(input);
  return _formatBookingReply(input, booking);
}

bool _isBookingMessage(Map<String, dynamic> m, ContactCategory? cat) {
  if (m['kind'] == ContactKinds.booking) return true;
  return m['kind'] == null && (cat?.isBooking ?? false) && m['preferredDate'] != null;
}

InboxBookingReplyDetails? _extractBookingDetails(
  Map<String, dynamic> m,
  ContactCategory? cat,
) {
  if (!_isBookingMessage(m, cat)) return null;
  final bookingType = '${m['bookingType'] ?? ''}'.trim();
  final sub = bookingType.isEmpty ? null : cat?.subtype(bookingType);
  final rawTime = '${m['preferredTime'] ?? ''}'.trim();
  final subtypeLabel = sub == null
      ? ''
      : (sub.labelAr.trim().isNotEmpty ? sub.labelAr : sub.labelEn);
  return InboxBookingReplyDetails(
    type: bookingType,
    subtypeLabel: subtypeLabel,
    deceasedName: '${m['deceasedName'] ?? ''}'.trim(),
    schedule: InboxReplySchedule(
      date: formatLooseDate('${m['preferredDate'] ?? ''}', arabic: true),
      timeLabel: rawTime.isEmpty ? '' : formatTimeArabic(rawTime),
    ),
  );
}

/// Builds the pre-filled Arabic WhatsApp reply text directly from an Inbox
/// `contact_messages` document map and [ContactSettings].
String buildInboxWhatsAppReplyForMessage(
  Map<String, dynamic> message,
  ContactSettings settings,
) {
  final catId = message['category'] is String ? message['category'] as String : 'c1';
  final cat = settings.bySlot(catId);
  final categoryLabel = message['category'] == null || cat == null
      ? null
      : (cat.labelAr.trim().isNotEmpty ? cat.labelAr : cat.labelEn);
  return buildInboxWhatsAppReplyText(
    InboxWhatsAppReplyInput(
      senderName: '${message['name'] ?? ''}',
      anonymous: message['anonymous'] == true,
      categoryLabel: categoryLabel,
      booking: _extractBookingDetails(message, cat),
    ),
  );
}
