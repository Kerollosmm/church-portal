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

String _cleanReplyField(String? raw, {int maxChars = 80}) {
  if (raw == null) return '';
  final normalized = raw.replaceAll(RegExp(r'\s+'), ' ').trim();
  if (normalized.length <= maxChars) return normalized;
  return normalized.substring(0, maxChars).trimRight();
}

void _appendSchedule(StringBuffer buf, String date, String time) {
  final cleanDate = _cleanReplyField(date, maxChars: 40);
  final cleanTime = _cleanReplyField(time, maxChars: 30);
  if (cleanDate.isNotEmpty) buf.write(' يوم $cleanDate');
  if (cleanTime.isNotEmpty) buf.write(' الساعة $cleanTime');
}

bool _isCondolenceBooking(InboxBookingReplyDetails booking) {
  final cleanType = (booking.type ?? '').trim().toLowerCase();
  final cleanDeceased = _cleanReplyField(booking.deceasedName);
  return cleanType == ContactSettings.condolenceSubtype || cleanDeceased.isNotEmpty;
}

String _formatCondolenceReply(String name, InboxBookingReplyDetails booking) {
  final greeting = name.isNotEmpty
      ? 'خالص العزاء لكم يا $name، الرب يعزّيكم.'
      : 'خالص العزاء لكم، الرب يعزّيكم.';
  final buf = StringBuffer('بخصوص طلب حجز قاعة العزاء');
  final cleanDeceased = _cleanReplyField(booking.deceasedName);
  if (cleanDeceased.isNotEmpty) buf.write(' عن نفس $cleanDeceased');
  _appendSchedule(buf, booking.schedule.date ?? '', booking.schedule.timeLabel ?? '');
  return '$greeting\n$buf.';
}

String _formatBookingReply(String name, InboxBookingReplyDetails booking) {
  final greeting = name.isNotEmpty ? 'سلام ونعمة يا $name،' : 'سلام ونعمة،';
  final buf = StringBuffer('بخصوص طلب حجز القاعة');
  final cleanSubtype = _cleanReplyField(booking.subtypeLabel);
  if (cleanSubtype.isNotEmpty) buf.write(' ($cleanSubtype)');
  _appendSchedule(buf, booking.schedule.date ?? '', booking.schedule.timeLabel ?? '');
  return '$greeting\n$buf.';
}

String _formatGeneralReply(String name, String category) {
  final greeting = name.isNotEmpty ? 'سلام ونعمة يا $name،' : 'سلام ونعمة،';
  final cleanCategory = _cleanReplyField(category);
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
  final name = input.anonymous ? '' : _cleanReplyField(input.senderName);
  final booking = input.booking;
  if (booking == null) {
    return _formatGeneralReply(name, input.categoryLabel ?? '');
  }
  if (_isCondolenceBooking(booking)) {
    return _formatCondolenceReply(name, booking);
  }
  return _formatBookingReply(name, booking);
}

String _pickArabicLabel(String ar, String en) => ar.trim().isNotEmpty ? ar : en;

String _formatReplyTime(String timeRaw) {
  if (timeRaw.isEmpty) return '';
  return formatTimeArabic(timeRaw);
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
  return InboxBookingReplyDetails(
    type: bookingType,
    subtypeLabel: sub == null ? '' : _pickArabicLabel(sub.labelAr, sub.labelEn),
    deceasedName: '${m['deceasedName'] ?? ''}'.trim(),
    schedule: InboxReplySchedule(
      date: formatLooseDate('${m['preferredDate'] ?? ''}', arabic: true),
      timeLabel: _formatReplyTime('${m['preferredTime'] ?? ''}'.trim()),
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
      : _pickArabicLabel(cat.labelAr, cat.labelEn);
  return buildInboxWhatsAppReplyText(
    InboxWhatsAppReplyInput(
      senderName: '${message['name'] ?? ''}',
      anonymous: message['anonymous'] == true,
      categoryLabel: categoryLabel,
      booking: _extractBookingDetails(message, cat),
    ),
  );
}
