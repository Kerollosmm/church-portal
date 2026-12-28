// Deferred-only bilingual UI metadata for NotifyType.
// Imported only by deferred notification pages/admin so these strings stay out
// of the initial main.dart.js bundle.

import 'push.dart';

/// Bilingual labels and descriptions for [NotifyType] UI surfaces.
extension NotifyTypeUiMeta on NotifyType {
  /// Arabic display label.
  String get labelAr => switch (this) {
        NotifyType.announcements => 'تنويهات وأخبار',
        NotifyType.verse_daily => 'آية اليوم',
        NotifyType.katameros_daily => 'قراءات القطمارس',
        NotifyType.seasons => 'مواسم وأعياد خاصة',
        NotifyType.feasts => 'أعياد وتذكارات',
        NotifyType.reminders => 'تذكيراتي',
      };

  /// English display label.
  String get labelEn => switch (this) {
        NotifyType.announcements => 'Announcements & news',
        NotifyType.verse_daily => 'Daily verse',
        NotifyType.katameros_daily => 'Katameros readings',
        NotifyType.seasons => 'Seasons & special occasions',
        NotifyType.feasts => 'Feasts & commemorations',
        NotifyType.reminders => 'My reminders',
      };

  /// Arabic one-line description.
  String get descriptionAr => switch (this) {
        NotifyType.announcements => 'إعلانات وتنبيهات هامة من الكنيسة',
        NotifyType.verse_daily => 'آية يومية مشجعة مع قراءات اليوم',
        NotifyType.katameros_daily => 'قراءات القداس اليومية بحسب طقس الكنيسة القبطية',
        NotifyType.seasons => 'تنبيهات مواسم الصوم وأسبوع الآلام والنهضات والمناسبات الكنسية',
        NotifyType.feasts => 'أعياد وتذكارات القديسين وشفعاء الكنيسة',
        NotifyType.reminders => 'تذكيرات للقداسات والخدمات والاجتماعات التي تختارها بنفسك',
      };

  /// English one-line description.
  String get descriptionEn => switch (this) {
        NotifyType.announcements => 'Important church announcements & updates',
        NotifyType.verse_daily => 'Encouraging daily verse with scripture reference',
        NotifyType.katameros_daily => 'Daily Coptic liturgical readings',
        NotifyType.seasons => 'Fasting seasons, Holy Week, revivals and special church seasons',
        NotifyType.feasts => 'Feasts and commemorations of patron saints',
        NotifyType.reminders => 'Custom reminders for liturgies and meetings chosen by you',
      };
}
