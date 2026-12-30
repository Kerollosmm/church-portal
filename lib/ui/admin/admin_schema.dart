/// Field schemas for the admin editors (collections + the church-info doc).
library;

import '../../domain/assistant_settings.dart';
import '../../domain/custom_content.dart';
import '../../domain/donations.dart';
import '../../domain/image_style.dart';
import '../../domain/media.dart' show mediaContentCollections;
import '../../domain/program.dart';
import '../../domain/season_keys.dart';
import '../../domain/season_verses.dart';

enum FieldType {
  text,
  multiline,
  integer,
  decimal,
  boolean,
  time,
  weekday,
  weekdays,
  dateTime,
  date,

  /// YYYY, YYYY-MM or YYYY-MM-DD (priests' ordination dates).
  looseDate,
  choice,
  url,
  phone,

  /// List of small maps edited as rows (phones, altars).
  objectList,

  /// Optional picture: `image` map {source, url | mediaId, alt, w, h}
  /// (upload from the device, paste an https link, or remove).
  image,

  /// Ordered list of `image` maps (an item's detail-page `gallery`), at most
  /// [FieldDef.maxRows] photos.
  imageList,

  /// Several of [FieldDef.options], stored as a list of strings in the
  /// options' order (ADR-051: the assistant's exceptional seasons). A
  /// document without the field shows [FieldDef.defaultValues] ticked.
  choices,

  /// Up to [FieldDef.maxRows] calendar dates stored as sorted 'YYYY-MM-DD'
  /// strings, edited as chips (ADR-051: a season's `replaceDates`).
  dateList,
}

/// Where a field sits in the editor: [basic] is always open at the top; the
/// other groups are collapsible cards below it. [program]: speaker,
/// topic, choir, venue, audience and PDF link (ADR-041).
enum FieldGroup {
  basic,
  program,
  details,
  media,
  location,
  contacts,
  hero,
  history,
  assistantWelcome,
  assistantFaqs,
  assistantStyle,
  assistantTechnical,
}

class FieldDef {
  final String key;
  final String labelAr;
  final String labelEn;
  final FieldType type;
  final bool required;
  final List<String> options; // for choice
  final bool nullableChoice;

  /// Choice value used when the stored document has none (match the
  /// reader's default in models.dart; null = first option).
  final String? defaultOption;

  /// Boolean value assumed when an EXISTING document lacks the field (match
  /// the reader's default in models.dart).
  final bool missingBool;

  /// Boolean value a NEW document starts with.
  final bool newBool;

  /// Max characters for text fields (0 = type default).
  final int maxLength;

  /// Inclusive numeric bounds for integer / decimal fields.
  final num? min, max;

  /// URL fields: also accept in-app paths such as /mass-schedule.
  final bool allowPath;

  /// URL fields: when [allowPath] is true, restrict in-app paths to public
  /// routes matched by `canonicalRoute` (matching `optPublicUrlOrPath` in
  /// `firestore.rules`).
  final bool publicRouteOnly;

  /// URL fields: also accept safe site-relative `/media/...` paths (and
  /// normalize first-party `/media/...` URLs and `media/...` paths on save)
  /// without opening arbitrary in-app routes like `/about`.
  final bool allowMediaPath;

  /// URL fields: require an `https://` scheme (rejects explicit `http://`
  /// links with `invalidUrl` while allowing bare hostnames to normalize to
  /// `https://`).
  final bool httpsOnly;

  /// Row fields for [FieldType.objectList].
  final List<FieldDef> subFields;

  /// [FieldType.objectList]: each row needs at least one of these sub-field
  /// keys non-empty (e.g. a title in Arabic OR English; firestore.rules
  /// validExtraField). The error shows on the first key's field.
  final List<String> rowRequireAnyOf;

  /// Optional helper text under the field.
  final String hintAr, hintEn;

  /// Max rows for [FieldType.objectList] / photos for [FieldType.imageList]
  /// (matches firestore.rules).
  final int maxRows;

  /// Editor group (collapsible card) this field belongs to.
  final FieldGroup group;

  /// Text field holding a URL slug (lower-case latin, digits, hyphens; unique
  /// within its collection — ADR-027).
  final bool slug;

  /// Sub-fields / conditional fields: shown only while [showWhen.key]'s
  /// value is contained in [showWhen.value] (page block types, boolean flags).
  final MapEntry<String, List<Object>>? showWhen;

  /// When true, [DocEditor.collect] preserves the field's stored value even
  /// while [showWhen] hides it from the form (e.g. `replaceWeekdays` and
  /// `replaceDates` when `replacesRegular` is temporarily toggled on).
  final bool preserveWhenHidden;

  /// [FieldType.choice]: options loaded at run time (e.g. 'categories': the
  /// admin-defined categories), passed to the editor by the list screen.
  final String dynamicOptions;

  /// URL fields: offer a "Pick a page…" list (custom pages, categories,
  /// built-in routes) next to the field.
  final bool linkPicker;

  /// [FieldType.objectList]: each row is stored as one string, its
  /// sub-field values in order joined by U+001F (page blocks, ADR-027).
  final bool encodedRows;

  /// [encodedRows]: this many trailing sub-fields are an optional tail that
  /// is left out of the stored string when all of them are empty (season
  /// verses' English text + reference, ADR-047), so rows without it keep the
  /// shape older rules and builds accept.
  final int encodedOptionalTail;

  /// Text fields: the whole (trimmed) value must match this regular
  /// expression when not blank (e.g. the assistant's model name).
  final String pattern;

  /// [FieldType.objectList] of dates: row sub-field [rowNotBefore.key] (an
  /// optional end date) may not be earlier than [rowNotBefore.value] (the
  /// start date); both are YYYY-MM-DD. The error shows on the end field.
  final MapEntry<String, String>? rowNotBefore;

  /// [FieldType.objectList]: row sub-field whose (trimmed) value may not
  /// repeat across rows, e.g. a venue / audience key (the reader keeps only
  /// the first row of a key). The error shows on the repeated row.
  final String rowUniqueKey;

  /// [FieldType.choices]: the values a document without the field starts
  /// with (match the reader's default).
  final List<String> defaultValues;

  /// Hidden field: not rendered in forms but retained in rows/data.
  final bool hidden;

  /// Placed inside the collapsed «متقدم» section of [DocEditor] (P1-14).
  final bool advanced;

  /// Visible and writable only when `DocEditor.isOwner` is true (ADR-198/199).
  final bool ownerOnly;

  /// Language tag for optional translation fields (e.g. 'en' when controlled
  /// by settings/features.englishEnabled; P2-27b).
  final String lang;

  /// When true, an English (`lang: 'en'`) field stays visible, editable, and
  /// collected even while `settings/features.englishEnabled` is false (ADR-217:
  /// `/ask` English fallback replies `refusalEn` and `faithReplyEn`).
  final bool showWhenEnglishOff;

  /// Maximum non-empty lines for multiline fields (0 = unlimited; ADR-217).
  final int maxLines;

  /// [FieldType.objectList]: whether only one row is expanded at a time
  /// while other rows show a compact summary (ADR-027 custom page blocks).
  final bool collapsibleRows;

  /// Optional wire/storage key when multiple mutually-exclusive [showWhen]
  /// sub-fields share one slot in [encodedRows] (e.g. `imageUrl` -> `url`).
  final String? storageKey;

  /// Whether this text/multiline field holds LTR technical or Latin input
  /// (e.g. bank account, InstaPay, wallet, version, key, model, domains).
  final bool ltr;

  String get effectiveStorageKey => storageKey ?? key;

  const FieldDef(this.key, this.labelAr, this.labelEn, this.type,
      {this.required = false,
      this.options = const [],
      this.nullableChoice = false,
      this.defaultOption,
      this.missingBool = false,
      this.newBool = true,
      this.maxLength = 0,
      this.min,
      this.max,
      this.allowPath = false,
      this.publicRouteOnly = false,
      this.allowMediaPath = false,
      this.httpsOnly = false,
      this.subFields = const [],
      this.rowRequireAnyOf = const [],
      this.hintAr = '',
      this.hintEn = '',
      this.maxRows = 20,
      this.group = FieldGroup.basic,
      this.slug = false,
      this.showWhen,
      this.preserveWhenHidden = false,
      this.dynamicOptions = '',
      this.linkPicker = false,
      this.encodedRows = false,
      this.encodedOptionalTail = 0,
      this.pattern = '',
      this.rowNotBefore,
      this.rowUniqueKey = '',
      this.defaultValues = const [],
      this.hidden = false,
      this.advanced = false,
      this.ownerOnly = false,
      this.lang = '',
      this.showWhenEnglishOff = false,
      this.maxLines = 0,
      this.collapsibleRows = false,
      this.storageKey,
      this.ltr = false});

  int get effectiveMaxLength => maxLength > 0
      ? maxLength
      : switch (type) {
          FieldType.multiline => 5000,
          FieldType.url => 500,
          FieldType.phone => 20,
          _ => 300,
        };
}

class CollectionDef {
  /// Admin screen id (unique). Usually the collection name.
  final String id;

  /// Firestore collection.
  final String name;
  final String labelAr;
  final String labelEn;
  final List<FieldDef> fields;
  final List<String> titleKeys;

  /// At least one of these fields must be set (e.g. weekday or one-off date).
  final List<String> requireAnyOf;

  /// Admin can drag to reorder (writes `order`).
  final bool orderable;

  /// Only documents where data[key] == value (e.g. departed priests).
  final MapEntry<String, String>? filter;

  /// Values a new document starts with (applied over field defaults).
  final Map<String, Object?> newDefaults;

  /// Icon name for the dashboard (see admin_page.dart `adminIcon`).
  final String icon;

  /// Public route showing this content (for "open on site" links).
  final String publicPath;

  /// Optional 1-line screen help shown under the title (P2-19).
  final String helpAr, helpEn;

  /// Optional note shown above the list (e.g. where built-in sections are managed).
  final String noteAr, noteEn;

  const CollectionDef(this.name, this.labelAr, this.labelEn, this.fields, this.titleKeys,
      {String? id,
      this.requireAnyOf = const [],
      this.orderable = false,
      this.filter,
      this.newDefaults = const {},
      this.icon = 'list',
      this.publicPath = '/',
      this.helpAr = '',
      this.helpEn = '',
      this.noteAr = '',
      this.noteEn = ''})
      : id = id ?? name;

  bool matches(Map<String, dynamic> data) {
    final f = filter;
    if (f == null) return true;
    var v = data[f.key]?.toString();
    if (v == null || v.isEmpty) {
      // Absent = the reader's default (e.g. Priest.status defaults to serving).
      for (final fd in fields) {
        if (fd.key == f.key) v = fd.defaultOption;
      }
    }
    return v == f.value;
  }

  bool get hasVisible => fields.any((f) => f.key == 'visible');
  bool get hasSample => fields.any((f) => f.key == 'sample');
}

/// A single document edited as a form (church info).
class DocDef {
  final String path;
  final String labelAr, labelEn;
  final String helpAr, helpEn;
  final List<FieldDef> fields;
  const DocDef(this.path, this.labelAr, this.labelEn, this.fields, {this.helpAr = '', this.helpEn = ''});
}

/// Every season key (ADR-051: [SeasonKeys.all], mirrored by firestore.rules
/// `seasonKeyList()`).
const seasonKeys = SeasonKeys.all;

/// "Unconfirmed" flag: untick once the church has confirmed the entry, so
/// the public pages stop showing the pending-confirmation notice.
const _sampleField = FieldDef('sample', 'غير مؤكد (في انتظار تأكيد الكنيسة)', 'Unconfirmed (pending church confirmation)',
    FieldType.boolean,
    newBool: false);

/// Public visibility: hidden items stay in the database but disappear from the site.
const _visibleField = FieldDef('visible', 'ظاهر في الموقع', 'Visible on the site', FieldType.boolean,
    missingBool: true, newBool: true);

const _orderField = FieldDef('order', 'الترتيب', 'Order', FieldType.integer, min: -100000, max: 100000, advanced: true);

/// Optional picture shown as the card image / avatar (never required).
const _imageField = FieldDef('image', 'الصورة (اختياري)', 'Image (optional)', FieldType.image);

/// Per-item image display override (ADR-023): avatar / card / banner;
/// empty (—) = the section default chosen in Settings → Image display.
const _imageStyleField = FieldDef('imageStyle', 'طريقة عرض الصورة (— = الافتراضي للقسم)',
    'Image display (— = section default)', FieldType.choice,
    options: ImageStyles.all, nullableChoice: true, group: FieldGroup.media);
const _imageStyleFieldFlat = FieldDef('imageStyle', 'طريقة عرض الصورة (— = الافتراضي للقسم)',
    'Image display (— = section default)', FieldType.choice,
    options: ImageStyles.all, nullableChoice: true, advanced: true);

/// Collections whose documents may carry an `image` (see lib/domain/media.dart).
const imageCollections = mediaContentCollections;

// ---- optional item detail page (meetings, activities, facilities,
// priests, milestones, saints; see ItemDetails in lib/domain/models.dart and
// validDetailCommon in firestore.rules). Every field is optional and starts
// at the reader's default. The page itself is on by default (PR #14).

const _detailsEnabledField = FieldDef('detailsEnabled', 'إظهار صفحة التفاصيل', 'Show the detail page', FieldType.boolean,
    missingBool: true,
    newBool: true,
    group: FieldGroup.details,
    hintAr: 'مفعّلة تلقائيًا: الضغط على البطاقة يفتح صفحة كاملة بكل بيانات العنصر وما تضيفه هنا. أوقفها لإخفاء الصفحة ورابط «التفاصيل».',
    hintEn: 'On by default: tapping the card opens a full page with all of the item\'s info plus what you add here. '
        'Turn it off to hide the page and the "Details" link.');

const _facilityDetailsEnabledField = FieldDef(
    'detailsEnabled', 'إظهار صفحة التفاصيل', 'Show the detail page', FieldType.boolean,
    missingBool: true,
    newBool: true,
    group: FieldGroup.details,
    hintAr: 'مفعّلة تلقائيًا عند إضافة وصف أو مواعيد أو تليفون أو تفاصيل (وإلا تبقى مخفية عن الزوار حتى يُضاف محتوى حقيقي). أوقفها لإخفائها يدويًا.',
    hintEn: 'On by default once description, hours, phone, or details are added (automatically hidden from visitors while empty). '
        'Turn it off to hide the page and the "Details" link manually.');

const _detailsTail = [
  FieldDef('detailsAr', 'التفاصيل (عربي)', 'Details (Arabic)', FieldType.multiline,
      maxLength: 10000, group: FieldGroup.details),
  FieldDef('detailsEn', 'التفاصيل (إنجليزي)', 'Details (English)', FieldType.multiline,
      maxLength: 10000, group: FieldGroup.details, lang: 'en'),
  FieldDef('extraFields', 'حقول إضافية (عنوان: قيمة)', 'Extra fields (title: value)', FieldType.objectList,
      maxRows: 15,
      group: FieldGroup.details,
      // A row needs a title in either language (validExtraField in firestore.rules).
      rowRequireAnyOf: ['titleAr', 'titleEn'],
      subFields: [
        FieldDef('titleAr', 'العنوان (عربي)', 'Title (Arabic)', FieldType.text, maxLength: 150),
        FieldDef('titleEn', 'العنوان (إنجليزي)', 'Title (English)', FieldType.text, maxLength: 150, lang: 'en'),
        FieldDef('valueAr', 'القيمة (عربي)', 'Value (Arabic)', FieldType.multiline, maxLength: 2000),
        FieldDef('valueEn', 'القيمة (إنجليزي)', 'Value (English)', FieldType.multiline, maxLength: 2000, lang: 'en'),
      ]),
];

const _detailsGroup = [_detailsEnabledField, ..._detailsTail];
const _facilityDetailsGroup = [_facilityDetailsEnabledField, ..._detailsTail];

const _showDetailImagesField = FieldDef(
    'showDetailImages', 'عرض الصور في صفحة التفاصيل', 'Show photos on the detail page', FieldType.boolean,
    missingBool: true, newBool: true, group: FieldGroup.media);

const _galleryField = FieldDef('gallery', 'معرض الصور (حتى 8)', 'Photo gallery (up to 8)', FieldType.imageList,
    maxRows: 8, group: FieldGroup.media);

/// Extra photo settings kept in the collapsible media card (primary `image` sits at the top of basic).
const _mediaExtraGroup = [
  _imageStyleField,
  _showDetailImagesField,
  _galleryField,
];

/// BR-11 / FR-E-04: Sunday-school meetings never show identifiable children.
const _br11Ar = 'خصوصية الأطفال: يُحظر رفع صور واضحة للأطفال أو القُصَّر في مدارس الأحد';
const _br11En = "Children's privacy: never upload identifiable photos of minors in Sunday School";

const _meetingMediaExtraGroup = [
  _imageStyleField,
  _showDetailImagesField,
  FieldDef('gallery', 'معرض الصور (حتى 8)', 'Photo gallery (up to 8)', FieldType.imageList,
      maxRows: 8, group: FieldGroup.media, hintAr: _br11Ar, hintEn: _br11En),
];

const _contactSwitches = [
  FieldDef('showContacts', 'عرض أرقام التواصل', 'Show contact numbers', FieldType.boolean,
      missingBool: true, newBool: true, group: FieldGroup.contacts),
  FieldDef('showSocials', 'عرض روابط التواصل الاجتماعي', 'Show social links', FieldType.boolean,
      missingBool: true, newBool: true, group: FieldGroup.contacts),
];
const _contactPhoneField =
    FieldDef('contactPhone', 'تليفون التواصل', 'Contact phone', FieldType.phone, group: FieldGroup.contacts);
const _whatsappField = FieldDef('whatsapp', 'واتساب', 'WhatsApp', FieldType.phone, group: FieldGroup.contacts);
const _whatsappUrlField = FieldDef('whatsappUrl', 'رابط واتساب (مجموعة/قناة)', 'WhatsApp group / channel link',
    FieldType.url, group: FieldGroup.contacts);
const _facebookUrlField =
    FieldDef('facebookUrl', 'رابط فيسبوك', 'Facebook URL', FieldType.url, group: FieldGroup.contacts);
const _youtubeUrlField = FieldDef('youtubeUrl', 'رابط يوتيوب', 'YouTube URL', FieldType.url, group: FieldGroup.contacts);
const _instagramUrlField =
    FieldDef('instagramUrl', 'رابط إنستغرام', 'Instagram URL', FieldType.url, group: FieldGroup.contacts);
const _externalUrlField = FieldDef('externalUrl', 'رابط خارجي / تسجيل', 'External / registration link', FieldType.url,
    group: FieldGroup.contacts);
const _contactTail = [
  FieldDef('externalLabelAr', 'نص زر الرابط (عربي)', 'Link button text (Arabic)', FieldType.text,
      maxLength: 80, group: FieldGroup.contacts),
  FieldDef('externalLabelEn', 'نص زر الرابط (إنجليزي)', 'Link button text (English)', FieldType.text,
      maxLength: 80, group: FieldGroup.contacts, lang: 'en'),
  FieldDef('contactNoteAr', 'طريقة التواصل / التسجيل (عربي)', 'How to contact / register (Arabic)', FieldType.multiline,
      maxLength: 500, group: FieldGroup.contacts),
  FieldDef('contactNoteEn', 'طريقة التواصل / التسجيل (إنجليزي)', 'How to contact / register (English)',
      FieldType.multiline,
      maxLength: 500, group: FieldGroup.contacts, lang: 'en'),
];

/// Contacts for milestones and saints (no top-level phone field).
const _plainContactsGroup = [
  ..._contactSwitches,
  _contactPhoneField,
  _whatsappField,
  _whatsappUrlField,
  _facebookUrlField,
  _youtubeUrlField,
  _instagramUrlField,
  _externalUrlField,
  ..._contactTail,
];

/// Contacts for priests (`contactPhone` sits at the top in basic).
const _plainContactsWithoutPhoneGroup = [
  ..._contactSwitches,
  _whatsappField,
  _whatsappUrlField,
  _facebookUrlField,
  _youtubeUrlField,
  _instagramUrlField,
  _externalUrlField,
  ..._contactTail,
];

const _priestFields = [
  _imageField,
  FieldDef('name', 'الاسم (عربي)', 'Name (Arabic)', FieldType.text, required: true),
  FieldDef('rank', 'الرتبة', 'Rank', FieldType.choice, options: ['hegumen', 'priest'], defaultOption: 'priest'),
  FieldDef('contactPhone', 'تليفون التواصل', 'Contact phone', FieldType.phone),
  FieldDef('ordinationDate', 'تاريخ الرسامة', 'Ordination date', FieldType.looseDate),
  FieldDef('hegumenDate', 'تاريخ القمصية', 'Hegumen date', FieldType.looseDate),
  FieldDef('status', 'الحالة', 'Status', FieldType.choice, options: ['serving', 'departed'], defaultOption: 'serving'),
  FieldDef('departedDate', 'تاريخ النياحة', 'Departure date', FieldType.looseDate),
  FieldDef('bioAr', 'نبذة (عربي)', 'Bio (Arabic)', FieldType.multiline),
  _visibleField,
  _sampleField,
  FieldDef('nameEn', 'الاسم (إنجليزي)', 'Name (English)', FieldType.text, advanced: true, lang: 'en'),
  FieldDef('bioEn', 'نبذة (إنجليزي)', 'Bio (English)', FieldType.multiline, advanced: true, lang: 'en'),
  _orderField,
  ..._detailsGroup,
  ..._mediaExtraGroup, // image replaces the legacy photoUrl text field (still read as a fallback)
  ..._plainContactsWithoutPhoneGroup,
];

// ---- programme details (ADR-041): liturgies, meetings, seasons. Venue /
// audience choices are the admin lists of /admin → «إعدادات المواسم»
// (settings/features.venues / .audiences); the PDF is a Google Drive (or any
// https) link — nothing is uploaded (owner, 4 Nov 2026).
const _programGroup = [
  FieldDef('speakerAr', 'المتكلم / الواعظ (عربي)', 'Speaker / preacher (Arabic)', FieldType.text,
      maxLength: 200, group: FieldGroup.program,
      hintAr: 'مثل: نيافة الأنبا … أو القمص … (يظهر في البطاقة وصفحة التفاصيل)',
      hintEn: 'E.g. His Grace Bishop … or Fr … (shown on the card and the detail page)'),
  FieldDef('speakerEn', 'المتكلم / الواعظ (إنجليزي)', 'Speaker / preacher (English)', FieldType.text,
      maxLength: 200, group: FieldGroup.program, lang: 'en'),
  FieldDef('topicAr', 'الموضوع / عنوان العظة (عربي)', 'Topic / sermon title (Arabic)', FieldType.text,
      maxLength: 300, group: FieldGroup.program),
  FieldDef('topicEn', 'الموضوع / عنوان العظة (إنجليزي)', 'Topic / sermon title (English)', FieldType.text,
      maxLength: 300, group: FieldGroup.program, lang: 'en'),
  FieldDef('choirAr', 'فريق الكورال (عربي)', 'Choir (Arabic)', FieldType.text, maxLength: 200, group: FieldGroup.program),
  FieldDef('choirEn', 'فريق الكورال (إنجليزي)', 'Choir (English)', FieldType.text,
      maxLength: 200, group: FieldGroup.program, lang: 'en'),
  FieldDef('venue', 'المكان / القاعة', 'Venue / hall', FieldType.choice,
      dynamicOptions: 'venues', nullableChoice: true, group: FieldGroup.program,
      hintAr: 'القائمة من «إعدادات المواسم». صلوات في نفس الوقت بأماكن مختلفة تظهر معًا («وفي نفس الوقت: …»).',
      hintEn: 'The list comes from "Season settings". Services at the same time in different venues are shown together ("At the same time: …").'),
  FieldDef('audience', 'الفئة', 'Audience', FieldType.choice,
      dynamicOptions: 'audiences', nullableChoice: true, group: FieldGroup.program,
      hintAr: 'القائمة من «إعدادات المواسم». فارغ = للجميع.', hintEn: 'The list comes from "Season settings". Blank = everyone.'),
  FieldDef('attachmentUrl', 'رابط ملف PDF (Google Drive)', 'PDF link (Google Drive)', FieldType.url,
      group: FieldGroup.program,
      httpsOnly: true,
      hintAr: 'كتيب البصخة أو جدول متكلمي النهضة: ارفع الملف على Google Drive واجعل المشاركة «أي شخص لديه الرابط»، ثم الصق الرابط هنا (https فقط). لا يُرفع أي ملف على الموقع.',
      hintEn: 'Pascha booklet or revival speakers list: upload it to Google Drive, share it as "Anyone with the link", then paste the link here (https only). Nothing is uploaded to the site.'),
  FieldDef('attachmentLabelAr', 'نص زر الملف (عربي، فارغ = البرنامج / الكتيب)', 'File button text (Arabic, blank = default)',
      FieldType.text,
      maxLength: 80, group: FieldGroup.program),
  FieldDef('attachmentLabelEn', 'نص زر الملف (إنجليزي)', 'File button text (English, blank = "Programme / booklet")',
      FieldType.text,
      maxLength: 80, group: FieldGroup.program, lang: 'en'),
];

const adminCollections = <CollectionDef>[
  CollectionDef('alerts', 'التنويهات', 'Alerts', [
    FieldDef('titleAr', 'العنوان (عربي)', 'Title (Arabic)', FieldType.text, required: true),
    FieldDef('bodyAr', 'النص (عربي)', 'Body (Arabic)', FieldType.multiline, maxLength: 1000),
    _imageField,
    FieldDef('active', 'مُفعّل', 'Active', FieldType.boolean,
        newBool: true,
        hintAr: 'مُفعّل تلقائيًا للتنويه الجديد ليُنشر فور الحفظ (يجب أن يكون «مُفعّل» و«ظاهر في الموقع» معًا مفتوحين ليظهر للزوار).',
        hintEn: 'On by default for new alerts so they publish on save (both Active and Visible on the site must be on for visitors to see it).'),
    FieldDef('startsAt', 'يبدأ', 'Starts', FieldType.dateTime),
    FieldDef('endsAt', 'ينتهي', 'Ends', FieldType.dateTime),
    _visibleField,
    FieldDef('titleEn', 'العنوان (إنجليزي)', 'Title (English)', FieldType.text, advanced: true, lang: 'en'),
    FieldDef('bodyEn', 'النص (إنجليزي)', 'Body (English)', FieldType.multiline,
        maxLength: 1000, advanced: true, lang: 'en'),
    FieldDef('priority', 'الأولوية (الأعلى يظهر أولًا)', 'Priority (higher shows first)', FieldType.integer,
        min: 0,
        max: 1000,
        hintAr: 'الرقم الأكبر يظهر أولًا في أعلى الصفحة (مثلًا 10 يظهر قبل 1). الافتراضي 0، ومن 0 إلى 1000.',
        hintEn: 'Larger numbers show first at the top of the page (e.g. 10 shows before 1). Default is 0, from 0 to 1000.'),
    FieldDef('link', 'رابط «اعرف المزيد» (صفحة، قسم أو رابط خارجي)', '"Learn more" link (a page, a section or an external URL)',
        FieldType.url,
        allowPath: true,
        publicRouteOnly: true,
        linkPicker: true,
        advanced: true,
        hintAr: 'اختر صفحة مخصصة (مثل صفحة التبرعات) أو قسمًا من «اختيار صفحة…»، أو اكتب رابطًا خارجيًا يبدأ بـ https://',
        hintEn: 'Pick a custom page (e.g. a donations page) or a section from "Pick a page…", or type an external https:// link'),
    _imageStyleFieldFlat,
  ], [
    'titleAr',
    'titleEn'
  ],
      icon: 'alerts',
      publicPath: '/',
      helpAr: 'التنويهات العاجلة اللي بتظهر في أعلى الصفحة الرئيسية.',
      helpEn: 'Urgent notices shown at the top of the home page.'),
  CollectionDef('seasons', 'المواسم', 'Seasons', [
    // Services match their season by exact key: re-keying a season alone
    // loses its services (CodeRabbit on PR #44).
    FieldDef('key', 'نوع الموسم', 'Season key', FieldType.choice,
        required: true,
        nullableChoice: true,
        options: seasonKeys,
        hintAr: 'إذا غيّرت نوع موسم له خدمات، غيّر «الموسم» في خدماته أيضًا من «القداسات والصلوات»، وإلا تختفي من جدوله.',
        hintEn: 'If you change the key of a season that has services, change their «Season» in Masses & prayers too, '
            'or they drop out of its schedule.'),
    FieldDef('nameAr', 'الاسم (عربي)', 'Name (Arabic)', FieldType.text, required: true),
    FieldDef('startsAt', 'يبدأ', 'Starts', FieldType.dateTime),
    FieldDef('endsAt', 'ينتهي', 'Ends', FieldType.dateTime),
    FieldDef('active', 'مُفعّل', 'Active', FieldType.boolean,
        newBool: false,
        hintAr: 'فعّله لما البرنامج يكمل.',
        hintEn: 'Turn on once the programme is ready.'),
    FieldDef('announceUpcoming', 'إظهار في المواسم القادمة', 'Show in upcoming seasons', FieldType.boolean,
        missingBool: true,
        newBool: false,
        hintAr: 'اتركه مغلقًا أثناء تجهيز برنامج الموسم. يظهر الموسم تلقائيًا عند تاريخ بدايته إذا كان مفعّلًا.',
        hintEn: 'Leave off while preparing the season programme. An active season still appears automatically on its start date.'),
    FieldDef('announceFrom', 'تاريخ الإعلان المبكر (اختياري)', 'Announce starting from (optional)', FieldType.dateTime,
        showWhen: MapEntry('announceUpcoming', [true]),
        hintAr: 'اتركه فارغًا ليظهر فورًا كموسم قادم، أو حدّد تاريخًا لبدء ظهوره قبل الموسم.',
        hintEn: 'Leave empty to show right away as upcoming, or pick a date to start showing it earlier.'),
    FieldDef(
      'replacesRegular',
      'يستبدل الجدول العادي (أوقفها للنهضات المسائية)',
      'Replaces regular schedule (off for evening revivals)',
      FieldType.boolean,
      missingBool: true,
    ),
    // ADR-140: a weekday-shifted fast (Great Lent Mon–Fri, Jonah's Fast
    // Mon–Wed) replaces the regular services on those ISO weekdays only;
    // Saturday/Sunday keep the regular masses.
    FieldDef('replaceWeekdays', 'أيام يحل فيها الموسم محل الجدول العادي (الصوم المنقول)',
        'Weekdays the season replaces the regular schedule (shifted fast)', FieldType.weekdays,
        showWhen: MapEntry('replacesRegular', [false]),
        preserveWhenHidden: true,
        hintAr: 'للصوم المنقول فقط (المفتاح أعلاه مغلق): علّم الاثنين–الجمعة في الصوم الكبير مثلًا، أو الاثنين–الأربعاء في صوم يونان. السبت والأحد يظلان على الجدول العادي.',
        hintEn: "Shifted fasts only (the switch above off): tick Monday–Friday for Great Lent, or Monday–Wednesday for Jonah's Fast. Saturday and Sunday keep the regular schedule."),
    // ADR-051: an additive season still replaces the regular services on
    // these dates only (the feast night).
    FieldDef('replaceDates', 'أيام يحل فيها الموسم محل الجدول العادي (ليلة العيد)',
        'Days the season replaces the regular schedule (feast night)', FieldType.dateList,
        maxRows: 10,
        showWhen: MapEntry('replacesRegular', [false]),
        preserveWhenHidden: true,
        hintAr: 'للموسم الإضافي فقط (المفتاح أعلاه مغلق): في هذه الأيام تُخفى القداسات والصلوات العادية التي تبدأ داخل الموسم، مثل ليلة العيد. باقي الأيام يبقى الجدول العادي.',
        hintEn: 'Additive seasons only (the switch above off): on these days the regular services starting inside the season are hidden, e.g. the feast night. Every other day keeps the regular schedule.'),
    _imageField,
    FieldDef('nameEn', 'الاسم (إنجليزي)', 'Name (English)', FieldType.text, advanced: true, lang: 'en'),
    _imageStyleFieldFlat,
    ..._programGroup,
  ], [
    'nameAr',
    'key'
  ],
      icon: 'seasons',
      publicPath: '/mass-schedule',
      helpAr: 'مواسم الكنيسة وبرامجها ومواعيدها الخاصة، وتجهيز الموسم.',
      helpEn: 'Church seasons, special programmes, dates, and season preparation.'),
  CollectionDef('liturgies', 'القداسات والصلوات', 'Liturgies', [
    FieldDef('type', 'النوع', 'Type', FieldType.choice, required: true, options: ['mass', 'vespers', 'praise', 'other']),
    FieldDef('nameAr', 'الاسم (عربي)', 'Name (Arabic)', FieldType.text, required: true),
    FieldDef('weekday', 'يوم الأسبوع (للجدول الأسبوعي)', 'Weekday (weekly schedule)', FieldType.weekday),
    FieldDef('date', 'تاريخ محدد (لمرة واحدة)', 'One-off date', FieldType.date),
    FieldDef('start', 'من', 'From', FieldType.time, required: true),
    FieldDef('end', 'إلى', 'To', FieldType.time),
    FieldDef('placeAr', 'المكان (عربي)', 'Place (Arabic)', FieldType.text),
    FieldDef('audienceAr', 'الفئة/ملاحظات (عربي)', 'Audience/notes (Arabic)', FieldType.text),
    FieldDef('seasonKey', 'الموسم (فارغ = الجدول العادي)', 'Season (empty = regular)', FieldType.choice,
        options: seasonKeys, nullableChoice: true),
    FieldDef(
      'validFrom',
      'ساري من تاريخ',
      'Valid from date',
      FieldType.date,
      hintAr: 'للقداسات الأسبوعية المنتظمة فقط — اتركه فارغًا إذا كان طوال العام',
      hintEn: 'For regular weekly liturgies only — leave blank if year-round',
    ),
    FieldDef(
      'validUntil',
      'ساري حتى تاريخ',
      'Valid until date',
      FieldType.date,
      hintAr: 'للقداسات الأسبوعية المنتظمة فقط — اتركه فارغًا إذا كان طوال العام',
      hintEn: 'For regular weekly liturgies only — leave blank if year-round',
    ),
    // ADR-050: in an additive season a seasonal mass hides only the regular
    // masses at the same time; a feast liturgy can hide all of that day's.
    FieldDef('replacesDay', 'يحل محل قداسات اليوم المعتادة (قداس العيد)', "Replaces the day's regular masses (feast liturgy)",
        FieldType.boolean,
        newBool: false,
        hintAr: 'للخدمات الموسمية فقط. اتركها غير مفعّلة ليبقى القداس المعتاد في وقته (مثل قداس الصباح مع قداس صوم الظهر)؛ '
            'فعّلها لقداس عيد يُلغي كل قداسات ذلك اليوم المعتادة في موسم لا يستبدل الجدول العادي.',
        hintEn: 'Seasonal services only. Leave it off to keep the regular mass at its own time (e.g. the morning mass beside a '
            'midday fast liturgy); tick it for a feast liturgy that cancels every regular mass that day in a season that does '
            'not replace the regular schedule.'),
    _visibleField,
    _sampleField,
    FieldDef('nameEn', 'الاسم (إنجليزي)', 'Name (English)', FieldType.text, advanced: true, lang: 'en'),
    FieldDef('placeEn', 'المكان (إنجليزي)', 'Place (English)', FieldType.text, advanced: true, lang: 'en'),
    FieldDef('audienceEn', 'الفئة/ملاحظات (إنجليزي)', 'Audience/notes (English)', FieldType.text,
        advanced: true, lang: 'en'),
    _orderField,
    ..._programGroup,
  ], [
    'nameAr',
    'start'
  ],
      requireAnyOf: [
        'weekday',
        'date'
      ],
      icon: 'liturgies',
      publicPath: '/mass-schedule',
      helpAr: 'هنا مواعيد القداسات والصلوات الأسبوعية والموسمية. التعديل بيظهر على الموقع على طول.',
      helpEn: 'Weekly and seasonal masses and prayers. Edits appear on the site right away.'),
  CollectionDef('meetings', 'الاجتماعات', 'Meetings', [
    FieldDef('stage', 'المرحلة', 'Stage', FieldType.choice, required: true, options: [
      'angels', 'primary', 'preparatory', 'secondary', 'youth', 'university', 'graduates', //
      'family', 'men', 'women', 'elderly',
    ]),
    FieldDef('nameAr', 'الاسم (عربي)', 'Name (Arabic)', FieldType.text, required: true),
    FieldDef('image', 'الصورة (اختياري)', 'Image (optional)', FieldType.image, hintAr: _br11Ar, hintEn: _br11En),
    FieldDef('contactPhone', 'تليفون التواصل', 'Contact phone', FieldType.phone),
    FieldDef('weekday', 'اليوم', 'Weekday', FieldType.weekday),
    FieldDef('start', 'من', 'From', FieldType.time),
    FieldDef('end', 'إلى', 'To', FieldType.time),
    FieldDef(
      'validFrom',
      'ساري من تاريخ',
      'Valid from date',
      FieldType.date,
      hintAr: 'للإجازات أو الاجتماعات الموسمية — اتركه فارغًا إذا كان طوال العام',
      hintEn: 'For seasonal breaks or term meetings — leave blank if year-round',
    ),
    FieldDef(
      'validUntil',
      'ساري حتى تاريخ',
      'Valid until date',
      FieldType.date,
      hintAr: 'للإجازات أو الاجتماعات الموسمية — اتركه فارغًا إذا كان طوال العام',
      hintEn: 'For seasonal breaks or term meetings — leave blank if year-round',
    ),
    FieldDef('hallAr', 'القاعة (عربي)', 'Hall (Arabic)', FieldType.text),
    FieldDef('notes', 'ملاحظات', 'Notes', FieldType.text),
    _visibleField,
    _sampleField,
    FieldDef('nameEn', 'الاسم (إنجليزي)', 'Name (English)', FieldType.text, advanced: true, lang: 'en'),
    FieldDef('hallEn', 'القاعة (إنجليزي)', 'Hall (English)', FieldType.text, advanced: true, lang: 'en'),
    _orderField,
    ..._programGroup,
    ..._detailsGroup,
    ..._meetingMediaExtraGroup,
    ..._contactSwitches,
    _whatsappField,
    FieldDef('whatsappUrl', 'رابط واتساب', 'WhatsApp URL', FieldType.url, group: FieldGroup.contacts),
    FieldDef('facebookUrl', 'رابط فيسبوك', 'Facebook URL', FieldType.url, group: FieldGroup.contacts),
    _youtubeUrlField,
    _instagramUrlField,
    _externalUrlField,
    ..._contactTail,
  ], [
    'nameAr',
    'stage'
  ],
      icon: 'meetings',
      publicPath: '/church-education',
      helpAr: 'اجتماعات مدارس الأحد والشباب والأسرة حسب المرحلة.',
      helpEn: 'Sunday school, youth, and family meetings grouped by stage.'),
  CollectionDef('facilities', 'الخدمات العامة', 'Public services', [
    FieldDef('type', 'النوع', 'Type', FieldType.choice,
        options: ['service', 'nursery', 'employment', 'halls', 'other'], defaultOption: 'other'),
    FieldDef('nameAr', 'الاسم (عربي)', 'Name (Arabic)', FieldType.text, required: true),
    FieldDef('phone', 'تليفون', 'Phone', FieldType.phone),
    _imageField,
    FieldDef('hoursAr', 'المواعيد (عربي)', 'Hours (Arabic)', FieldType.text),
    FieldDef('descAr', 'الوصف (عربي)', 'Description (Arabic)', FieldType.multiline, maxLength: 2000),
    _visibleField,
    _sampleField,
    FieldDef('nameEn', 'الاسم (إنجليزي)', 'Name (English)', FieldType.text, advanced: true, lang: 'en'),
    FieldDef('hoursEn', 'المواعيد (إنجليزي)', 'Hours (English)', FieldType.text, advanced: true, lang: 'en'),
    FieldDef('descEn', 'الوصف (إنجليزي)', 'Description (English)', FieldType.multiline,
        maxLength: 2000, advanced: true, lang: 'en'),
    _orderField,
    ..._facilityDetailsGroup,
    ..._mediaExtraGroup,
    ..._contactSwitches,
    _whatsappField,
    _whatsappUrlField,
    _facebookUrlField,
    _youtubeUrlField,
    _instagramUrlField,
    _externalUrlField,
    ..._contactTail,
  ], [
    'nameAr',
    'nameEn'
  ],
      orderable: true,
      icon: 'services',
      publicPath: '/public-services',
      helpAr: 'الخدمات العامة والحضانة والقاعات ومواعيدها وتليفوناتها.',
      helpEn: 'Public services, nursery, halls, hours, and contact numbers.'),
  CollectionDef('activities', 'الأنشطة والكورالات', 'Activities', [
    FieldDef('category', 'التصنيف', 'Category', FieldType.choice,
        options: ['service', 'choir', 'hymns', 'youth', 'servants', 'media', 'drama', 'scouts', 'deacons', 'bible', //
          'summer', 'sports', 'exhibitions'],
        defaultOption: 'service'),
    FieldDef('titleAr', 'العنوان (عربي)', 'Title (Arabic)', FieldType.text, required: true),
    FieldDef('contactPhone', 'تليفون التواصل', 'Contact phone', FieldType.phone),
    _imageField,
    FieldDef('scheduleAr', 'المواعيد (عربي)', 'Schedule (Arabic)', FieldType.text),
    FieldDef('ageRange', 'الأعمار', 'Ages', FieldType.text, maxLength: 60),
    FieldDef('descAr', 'الوصف (عربي)', 'Description (Arabic)', FieldType.multiline, maxLength: 2000),
    _visibleField,
    _sampleField,
    FieldDef('titleEn', 'العنوان (إنجليزي)', 'Title (English)', FieldType.text, advanced: true, lang: 'en'),
    FieldDef('scheduleEn', 'المواعيد (إنجليزي)', 'Schedule (English)', FieldType.text, advanced: true, lang: 'en'),
    FieldDef('descEn', 'الوصف (إنجليزي)', 'Description (English)', FieldType.multiline,
        maxLength: 2000, advanced: true, lang: 'en'),
    _orderField,
    ..._detailsGroup,
    ..._mediaExtraGroup,
    ..._contactSwitches,
    _whatsappField,
    _whatsappUrlField,
    _facebookUrlField,
    _youtubeUrlField,
    _instagramUrlField,
    FieldDef('link', 'رابط الصفحة (فيسبوك/يوتيوب…)', 'Page link (Facebook/YouTube…)', FieldType.url,
        group: FieldGroup.contacts),
    ..._contactTail,
  ], [
    'titleAr',
    'titleEn'
  ],
      orderable: true,
      icon: 'activities',
      publicPath: '/church-activities',
      helpAr: 'الأنشطة والكورالات والكشافة والخدمات المختلفة.',
      helpEn: 'Activities, choirs, scouts, and parish ministries.'),
  CollectionDef('priests', 'الآباء الكهنة', 'Priests', _priestFields, ['name', 'nameEn'],
      orderable: true,
      icon: 'priests',
      publicPath: '/about',
      helpAr: 'الآباء الكهنة الخدام والمتنيحون في الكنيسة وسيرتهم وتواصلهم.',
      helpEn: 'Serving and departed priests in the church, bios, and contact info.'),
  CollectionDef('saints', 'شفعاء الكنيسة', 'Patron saints', [
    _imageField,
    FieldDef('nameAr', 'الاسم (عربي)', 'Name (Arabic)', FieldType.text, required: true),
    FieldDef('bioAr', 'السيرة (عربي)', 'Life (Arabic)', FieldType.multiline),
    FieldDef('feastCopticAr', 'العيد بالتقويم القبطي (عربي)', 'Coptic feast (Arabic)', FieldType.text),
    FieldDef('feastGregorianAr', 'العيد بالتقويم الميلادي (عربي)', 'Gregorian feast (Arabic)', FieldType.text),
    _visibleField,
    FieldDef('nameEn', 'الاسم (إنجليزي)', 'Name (English)', FieldType.text, advanced: true, lang: 'en'),
    FieldDef('bioEn', 'السيرة (إنجليزي)', 'Life (English)', FieldType.multiline, advanced: true, lang: 'en'),
    FieldDef('feastCopticEn', 'العيد بالتقويم القبطي (إنجليزي)', 'Coptic feast (English)', FieldType.text,
        advanced: true, lang: 'en'),
    FieldDef('feastGregorian', 'العيد بالتقويم الميلادي (إنجليزي)', 'Gregorian feast (English)', FieldType.text,
        advanced: true, lang: 'en'),
    _orderField,
    ..._detailsGroup,
    ..._mediaExtraGroup,
    ..._plainContactsGroup,
  ], [
    'nameAr',
    'nameEn'
  ],
      orderable: true,
      icon: 'saints',
      publicPath: '/about',
      helpAr: 'شفعاء الكنيسة وسيرهم وأعيادهم.',
      helpEn: 'Patron saints of the church, lives, and feast days.'),
  CollectionDef('milestones', 'محطات تاريخية', 'Milestones', [
    _imageField,
    FieldDef('titleAr', 'العنوان (عربي)', 'Title (Arabic)', FieldType.text, required: true),
    FieldDef('year', 'السنة', 'Year', FieldType.integer, min: 1, max: 2200),
    FieldDef('descAr', 'الوصف (عربي)', 'Description (Arabic)', FieldType.multiline, maxLength: 2000),
    FieldDef('icon', 'الأيقونة', 'Icon', FieldType.choice,
        options: ['church', 'people', 'altar', 'pope', 'star'], defaultOption: 'star'),
    _visibleField,
    FieldDef('titleEn', 'العنوان (إنجليزي)', 'Title (English)', FieldType.text, advanced: true, lang: 'en'),
    FieldDef('descEn', 'الوصف (إنجليزي)', 'Description (English)', FieldType.multiline,
        maxLength: 2000, advanced: true, lang: 'en'),
    _orderField,
    ..._detailsGroup,
    ..._mediaExtraGroup,
    ..._plainContactsGroup,
  ], [
    'titleAr',
    'titleEn'
  ],
      orderable: true,
      icon: 'milestones',
      publicPath: '/',
      helpAr: 'المحطات التاريخية في مسيرة الكنيسة.',
      helpEn: 'Historical milestones in the life of the church.'),
  CollectionDef('categories', 'الأقسام وعناصرها', 'Sections & items', [
    FieldDef('nameAr', 'اسم القسم (عربي)', 'Section name (Arabic)', FieldType.text, required: true, maxLength: 120),
    FieldDef('introAr', 'مقدمة (عربي)', 'Intro (Arabic)', FieldType.multiline, maxLength: 1500),
    FieldDef('icon', 'الأيقونة', 'Icon', FieldType.choice, options: CategoryIcons.all, defaultOption: 'star'),
    FieldDef('showInNav', 'يظهر في القائمة (خدمات الكنيسة)', 'Shown in the menu (Church services)', FieldType.boolean,
        missingBool: true, newBool: true),
    _visibleField,
    FieldDef('slug', 'رابط الصفحة (حروف إنجليزية صغيرة وأرقام و-)', 'Page address (lower-case latin, digits, -)',
        FieldType.text,
        required: true,
        maxLength: slugMaxLength,
        slug: true,
        advanced: true,
        hintAr: 'تظهر الصفحة على /section/<الرابط> مثل /section/youth-trips',
        hintEn: 'The page lives at /section/<address>, e.g. /section/youth-trips'),
    FieldDef('nameEn', 'اسم القسم (إنجليزي)', 'Section name (English)', FieldType.text,
        maxLength: 120, advanced: true, lang: 'en'),
    FieldDef('introEn', 'مقدمة (إنجليزي)', 'Intro (English)', FieldType.multiline,
        maxLength: 1500, advanced: true, lang: 'en'),
    FieldDef('imageStyle', 'طريقة عرض صور العناصر', 'Image display of its items', FieldType.choice,
        options: ImageStyles.all, nullableChoice: true, advanced: true),
    _orderField,
  ], [
    'nameAr',
    'nameEn'
  ],
      orderable: true,
      icon: 'categories',
      publicPath: '/',
      helpAr: 'أنشئ أقسامًا جديدة للموقع وأضف عناصرها تحت كل قسم.',
      helpEn: 'Create custom site sections and add their items underneath.',
      noteAr: 'هنا بتعمل أقسام جديدة للموقع وتضيف جواها العناصر. لو حذفت قسم، عناصره بتتخفي ومش بتتمسح.',
      noteEn: 'Create custom sections for the site and add their items right underneath. Deleting a section hides its items without deleting them.'),
  CollectionDef('entries', 'عناصر الأقسام', 'Section items', [
    FieldDef('categoryId', 'القسم', 'Section', FieldType.choice, required: true, dynamicOptions: 'categories'),
    FieldDef('titleAr', 'العنوان (عربي)', 'Title (Arabic)', FieldType.text, required: true),
    FieldDef('contactPhone', 'تليفون التواصل', 'Contact phone', FieldType.phone),
    _imageField,
    FieldDef('descAr', 'الوصف (عربي)', 'Description (Arabic)', FieldType.multiline, maxLength: 2000),
    _visibleField,
    FieldDef(
      'startsAt',
      'يظهر من',
      'Visible from',
      FieldType.dateTime,
      hintAr: 'للنشر المجدول تلقائيًا. لإخفاء مسودة غير جاهزة تمامًا، اترك خيار "ظاهر للزوار" مغلقًا.',
      hintEn: 'For automatic scheduled publishing. To hide an unfinished draft completely, leave "Visible to visitors" turned off.',
    ),
    FieldDef('endsAt', 'يختفي بعد', 'Hidden after', FieldType.dateTime),
    _sampleField,
    FieldDef('titleEn', 'العنوان (إنجليزي)', 'Title (English)', FieldType.text, advanced: true, lang: 'en'),
    FieldDef('descEn', 'الوصف (إنجليزي)', 'Description (English)', FieldType.multiline,
        maxLength: 2000, advanced: true, lang: 'en'),
    FieldDef('externalUrl', 'رابط (صفحة أو رابط خارجي)', 'Link (a page or an external URL)', FieldType.url,
        allowPath: true, linkPicker: true, advanced: true),
    FieldDef('externalLabelAr', 'نص زر الرابط (عربي)', 'Link button text (Arabic)', FieldType.text,
        maxLength: 80, advanced: true),
    FieldDef('externalLabelEn', 'نص زر الرابط (إنجليزي)', 'Link button text (English)', FieldType.text,
        maxLength: 80, advanced: true, lang: 'en'),
    _imageStyleFieldFlat,
    _orderField,
  ], [
    'titleAr',
    'titleEn'
  ],
      orderable: true,
      icon: 'entries',
      publicPath: '/',
      helpAr: 'عناصر الأقسام المخصصة التي أنشأتها للموقع.',
      helpEn: 'Items inside the custom sections you created.'),
  CollectionDef('pages', 'الصفحات المخصصة', 'Custom pages', [
    FieldDef('titleAr', 'العنوان (عربي)', 'Title (Arabic)', FieldType.text, required: true, maxLength: 200),
    FieldDef('subtitleAr', 'العنوان الفرعي (عربي)', 'Subtitle (Arabic)', FieldType.text),
    FieldDef('image', 'صورة الواجهة (اختياري)', 'Hero image (optional)', FieldType.image),
    FieldDef('blocks', 'محتوى الصفحة (حتى 20 فقرة)', 'Page content (up to 20 blocks)', FieldType.objectList,
        maxRows: pageMaxBlocks,
        encodedRows: true,
        collapsibleRows: true,
        subFields: [
          FieldDef('type', 'نوع الفقرة', 'Block type', FieldType.choice,
              options: BlockTypes.all, defaultOption: BlockTypes.paragraph),
          FieldDef('textAr', 'النص (عربي)', 'Text (Arabic)', FieldType.multiline,
              maxLength: blockTextMax,
              showWhen: MapEntry('type', [BlockTypes.heading, BlockTypes.paragraph, BlockTypes.image, BlockTypes.button,
                BlockTypes.link, BlockTypes.donation]),
              hintAr: 'للصورة: وصف/تعليق. للزر والرابط: النص الظاهر. للتبرع: ملاحظات.',
              hintEn: 'Image: caption. Button / link: its text. Donation: notes.'),
          FieldDef('textEn', 'النص (إنجليزي)', 'Text (English)', FieldType.multiline,
              maxLength: blockTextMax,
              lang: 'en',
              showWhen: MapEntry('type', [BlockTypes.heading, BlockTypes.paragraph, BlockTypes.image, BlockTypes.button,
                BlockTypes.link, BlockTypes.donation])),
          FieldDef('url', 'الرابط', 'Link', FieldType.url,
              required: true,
              allowPath: true,
              publicRouteOnly: true,
              linkPicker: true,
              showWhen: MapEntry('type', [BlockTypes.button, BlockTypes.link]),
              hintAr: 'صفحة داخلية في الموقع أو رابط خارجي.',
              hintEn: 'An in-app page or an external URL.'),
          FieldDef('imageUrl', 'رابط الصورة (\u2066/media/…\u2069 أو https)', 'Image link (/media/… or https)', FieldType.url,
              required: true,
              allowMediaPath: true,
              storageKey: 'url',
              showWhen: MapEntry('type', [BlockTypes.image]),
              hintAr: 'مسار صورة داخل الموقع (\u2066/media/…\u2069) أو رابط مباشر يبدأ بـ \u2066https://\u2069.',
              hintEn: 'Site media path (/media/…) or a direct https:// image URL.'),
          FieldDef('bank', 'اسم البنك', 'Bank name', FieldType.text,
              maxLength: blockBankMax, storageKey: 'account', showWhen: MapEntry('type', [BlockTypes.donation])),
          FieldDef('account', 'رقم الحساب البنكي', 'Bank account number', FieldType.text,
              maxLength: blockAccountMax, showWhen: MapEntry('type', [BlockTypes.donation]), ltr: true),
          FieldDef('iban', 'رقم الآيبان (IBAN)', 'IBAN', FieldType.text,
              maxLength: blockIbanMax, storageKey: 'account', showWhen: MapEntry('type', [BlockTypes.donation]), ltr: true),
          FieldDef('instapay', 'عنوان/رقم إنستاباي', 'InstaPay address / number', FieldType.text,
              maxLength: blockInstapayMax, showWhen: MapEntry('type', [BlockTypes.donation]), ltr: true),
          FieldDef('wallet', 'فودافون كاش / محفظة الموبايل', 'Vodafone Cash / Mobile wallet', FieldType.text,
              maxLength: blockWalletMax, showWhen: MapEntry('type', [BlockTypes.donation]), ltr: true),
          FieldDef('warningAr', 'تنبيه مهم (عربي)', 'Important notice (Arabic)', FieldType.multiline,
              maxLength: blockWarningMax,
              storageKey: 'textAr',
              showWhen: MapEntry('type', [BlockTypes.donation]),
              hintAr: 'مثال: لا توجد أي حسابات رسمية أخرى للكنيسة.',
              hintEn: 'e.g. No other official church accounts exist.'),
          FieldDef('warningEn', 'تنبيه مهم (إنجليزي)', 'Important notice (English)', FieldType.multiline,
              maxLength: blockWarningMax,
              storageKey: 'textEn',
              lang: 'en',
              showWhen: MapEntry('type', [BlockTypes.donation])),
        ]),
    FieldDef('placement', 'مكانها فين', 'Placement', FieldType.choice,
        options: PagePlacements.all,
        defaultOption: PagePlacements.link,
        hintAr: 'اختر أين تظهر الصفحة للزائرين.',
        hintEn: 'Choose where visitors can reach this page.'),
    FieldDef('categoryId', 'القسم', 'Section', FieldType.choice,
        required: true,
        dynamicOptions: 'categories',
        nullableChoice: true,
        showWhen: MapEntry('placement', [PagePlacements.section])),
    FieldDef('featured', 'مميزة (تظهر في الرئيسية)', 'Featured (shown on Home)', FieldType.boolean,
        missingBool: false,
        newBool: false,
        hintAr: 'هتظهر في «صفحات مميزة» في الرئيسية مهما كان مكانها',
        hintEn: 'Appears in "Featured pages" on Home regardless of its placement'),
    _visibleField,
    FieldDef(
      'startsAt',
      'يظهر من',
      'Visible from',
      FieldType.dateTime,
      hintAr: 'للنشر المجدول تلقائيًا. لإخفاء مسودة غير جاهزة تمامًا، اترك خيار "ظاهر للزوار" مغلقًا.',
      hintEn: 'For automatic scheduled publishing. To hide an unfinished draft completely, leave "Visible to visitors" turned off.',
    ),
    FieldDef('endsAt', 'يختفي بعد', 'Hidden after', FieldType.dateTime),
    FieldDef('slug', 'رابط الصفحة (حروف إنجليزية صغيرة وأرقام و-)', 'Page address (lower-case latin, digits, -)',
        FieldType.text,
        required: true,
        maxLength: slugMaxLength,
        slug: true,
        advanced: true,
        hintAr: 'تظهر الصفحة على /page/<الرابط> مثل /page/new-building-donations',
        hintEn: 'The page lives at /page/<address>, e.g. /page/new-building-donations'),
    FieldDef('titleEn', 'العنوان (إنجليزي)', 'Title (English)', FieldType.text,
        maxLength: 200, advanced: true, lang: 'en'),
    FieldDef('subtitleEn', 'العنوان الفرعي (إنجليزي)', 'Subtitle (English)', FieldType.text,
        advanced: true, lang: 'en'),
    _orderField,
  ], [
    'titleAr',
    'titleEn'
  ],
      orderable: true,
      icon: 'pages',
      publicPath: '/',
      helpAr: 'صفحات مستقلة مثل التبرعات أو التعليمات؛ اكتبها أو اختر قالبًا.',
      helpEn: 'Standalone pages like donations or guides; write from scratch or use a template.'),
];

/// Pairs `(arKey, enKey)` of top-level translated fields in [fields] (P2-27b).
List<(String arKey, String enKey)> englishFieldPairs(List<FieldDef> fields) {
  final keys = {for (final f in fields) f.key};
  final pairs = <(String, String)>[];
  for (final f in fields) {
    if (f.lang != 'en') continue;
    final ar = _arabicPartnerKey(f.key, keys);
    if (ar != null) pairs.add((ar, f.key));
  }
  return pairs;
}

/// Matching Arabic partner key in [keys] for [enKey] (`xAr` before `x` for
/// `xEn`; otherwise `<enKey>Ar`), or `null` if none exists.
String? _arabicPartnerKey(String enKey, Set<String> keys) {
  if (enKey.endsWith('En')) {
    final stem = enKey.substring(0, enKey.length - 2);
    final arKey = '${stem}Ar';
    if (keys.contains(arKey)) return arKey;
    return keys.contains(stem) ? stem : null;
  }
  final arKey = '${enKey}Ar';
  return keys.contains(arKey) ? arKey : null;
}

/// Pre-filled defaults for the «صفحة تبرعات» template (P1-15).
/// Account, InstaPay, and wallet fields start empty for the church office to fill.
Map<String, Object?> donationPageTemplate() => {
      'titleAr': 'التبرعات والمساهمات',
      'titleEn': 'Donations & contributions',
      'subtitleAr': '',
      'subtitleEn': '',
      'placement': PagePlacements.link,
      'featured': false,
      'visible': true,
      'order': 0,
      'blocks': [
        const PageBlock(
          type: BlockTypes.paragraph,
          textAr: 'بيانات المساهمة والتبرع (للعرض فقط — لا يتم أي دفع عبر الموقع).',
          textEn: 'Donation and contribution details (display only — no payment is processed on this site).',
        ).encode(),
        const PageBlock(type: BlockTypes.donation).encode(),
      ],
    };

/// settings/church: identity, location, contacts, hero, history.
const churchInfoDoc = DocDef(
  'settings/church',
  'بيانات الكنيسة',
  'Church info',
  [
    FieldDef('nameAr', 'اسم الكنيسة (عربي)', 'Church name (Arabic)', FieldType.text, required: true),
    FieldDef('nameEn', 'اسم الكنيسة (إنجليزي)', 'Church name (English)', FieldType.text, required: true, lang: 'en'),
    FieldDef('bishopAr', 'الأسقف (عربي)', 'Bishop (Arabic)', FieldType.text),
    FieldDef('bishopEn', 'الأسقف (إنجليزي)', 'Bishop (English)', FieldType.text, lang: 'en'),
    FieldDef('addressAr', 'العنوان (عربي)', 'Address (Arabic)', FieldType.text, required: true),
    FieldDef('addressEn', 'العنوان (إنجليزي)', 'Address (English)', FieldType.text, lang: 'en'),
    FieldDef('sample', 'بيانات غير مؤكدة', 'Unconfirmed data', FieldType.boolean, newBool: false),
    // Location & map group
    FieldDef('transportAr', 'المواصلات (عربي)', 'Getting here (Arabic)', FieldType.multiline,
        maxLength: 2000, group: FieldGroup.location),
    FieldDef('transportEn', 'المواصلات (إنجليزي)', 'Getting here (English)', FieldType.multiline,
        maxLength: 2000, lang: 'en', group: FieldGroup.location),
    FieldDef('lat', 'خط العرض', 'Latitude', FieldType.decimal,
        min: -90,
        max: 90,
        group: FieldGroup.location,
        hintAr: 'رقم عشري مثل 31.265 — انسخه من خرائط جوجل عند الضغط مطوّلًا على موقع الكنيسة (الرقم الأول).',
        hintEn: 'Decimal number like 31.265 — copy the first number when long-pressing the church on Google Maps.'),
    FieldDef('lng', 'خط الطول', 'Longitude', FieldType.decimal,
        min: -180,
        max: 180,
        group: FieldGroup.location,
        hintAr: 'رقم عشري مثل 30.012 — انسخه من خرائط جوجل (الرقم الثاني بعد الفاصلة).',
        hintEn: 'Decimal number like 30.012 — copy the second number after the comma on Google Maps.'),
    FieldDef('mapsQuery', 'بحث الخريطة (مثل 31.26,30.01)', 'Map query (e.g. 31.26,30.01)', FieldType.text,
        maxLength: 200,
        group: FieldGroup.location,
        ltr: true,
        hintAr: 'اختياري: اكتب الإحداثيات أو اسم الشارع لو لم تعثر الخريطة على العنوان تلقائيًا، مثل: 31.26,30.01',
        hintEn: 'Optional: search text or coordinates if the map cannot locate the address automatically, e.g. 31.26,30.01'),
    FieldDef('mapsUrl', 'رابط خرائط جوجل', 'Google Maps link', FieldType.url, group: FieldGroup.location),
    // Contacts & social links group
    FieldDef('phones', 'أرقام التليفون', 'Phone numbers', FieldType.objectList,
        maxRows: 10, group: FieldGroup.contacts, subFields: [
      FieldDef('labelAr', 'الوصف (عربي)', 'Label (Arabic)', FieldType.text, required: true, maxLength: 80),
      FieldDef('labelEn', 'الوصف (إنجليزي)', 'Label (English)', FieldType.text, maxLength: 80, lang: 'en'),
      FieldDef('number', 'الرقم', 'Number', FieldType.phone, required: true),
      FieldDef('isMobile', 'موبايل (واتساب)', 'Mobile (WhatsApp)', FieldType.boolean, newBool: false),
    ]),
    FieldDef('whatsapp', 'رقم واتساب', 'WhatsApp number', FieldType.phone, group: FieldGroup.contacts),
    FieldDef('whatsappChannel', 'قناة واتساب', 'WhatsApp channel', FieldType.url, group: FieldGroup.contacts),
    FieldDef('facebook', 'فيسبوك', 'Facebook', FieldType.url, group: FieldGroup.contacts),
    FieldDef('youtube', 'يوتيوب', 'YouTube', FieldType.url, group: FieldGroup.contacts),
    FieldDef('instagram', 'إنستغرام', 'Instagram', FieldType.url, group: FieldGroup.contacts),
    // Hero group
    FieldDef('heroImageUrl', 'صورة الواجهة (رابط)', 'Hero image URL', FieldType.url,
        allowMediaPath: true, group: FieldGroup.hero),
    // History & altars group
    FieldDef('historyAr', 'التاريخ (عربي)', 'History (Arabic)', FieldType.multiline,
        maxLength: 8000, group: FieldGroup.history),
    FieldDef('historyEn', 'التاريخ (إنجليزي)', 'History (English)', FieldType.multiline,
        maxLength: 8000, lang: 'en', group: FieldGroup.history),
    FieldDef('altars', 'المذابح', 'Altars', FieldType.objectList,
        maxRows: 10, group: FieldGroup.history, subFields: [
      FieldDef('nameAr', 'الاسم (عربي)', 'Name (Arabic)', FieldType.text, required: true, maxLength: 120),
      FieldDef('nameEn', 'الاسم (إنجليزي)', 'Name (English)', FieldType.text, maxLength: 120, lang: 'en'),
      FieldDef('kind', 'النوع', 'Kind', FieldType.choice, options: ['main', 'second', 'annex'], defaultOption: 'annex'),
    ]),
  ],
  helpAr: 'اسم الكنيسة والعنوان وأرقام التليفون والسوشيال ميديا والتاريخ.',
  helpEn: 'Church name, address, phone numbers, social links, and history.',
);

/// settings/assistant (ADR-029, ADR-198, ADR-199): grouped into plain-Arabic
/// progressive disclosure cards for parish editors, with inline FAQs packed
/// into `instructions` and technical fields isolated in an owner-only card.
const assistantSettingsDoc = DocDef(
  'settings/assistant',
  'المساعد الذكي',
  'AI assistant',
  [
    // Card 1 (expanded): الترحيب والأسئلة المقترحة
    FieldDef('welcomeAr', 'رسالة الترحيب (عربي)', 'Welcome message (Arabic)', FieldType.multiline,
        maxLength: AssistantLimits.textMax, group: FieldGroup.assistantWelcome),
    FieldDef('welcomeEn', 'رسالة الترحيب (إنجليزي)', 'Welcome message (English)', FieldType.multiline,
        maxLength: AssistantLimits.textMax, lang: 'en', group: FieldGroup.assistantWelcome),
    FieldDef('showSuggestions', 'إظهار الأسئلة المقترحة', 'Show suggested questions', FieldType.boolean,
        newBool: false,
        group: FieldGroup.assistantWelcome,
        hintAr: 'مغلق افتراضيًا (لا تظهر أسئلة مقترحة). عند التفعيل تظهر الأسئلة المكتوبة أدناه، أو الأسئلة الافتراضية الجاهزة (بصيغ موسمية عند ملاءمتها) إذا تُركت فارغة.',
        hintEn: 'Off by default (hides starter questions). When on, shows the questions written below, or built-in defaults (with seasonal variants when applicable) if left blank.'),
    FieldDef('suggestionsAr', 'الأسئلة المقترحة (عربي، سطر لكل سؤال، حتى 3)',
        'Suggested questions (Arabic, one per line, up to 3)', FieldType.multiline,
        maxLength: AssistantLimits.suggestionsMax,
        maxLines: AssistantLimits.maxSuggestions,
        group: FieldGroup.assistantWelcome),
    FieldDef('suggestionsEn', 'الأسئلة المقترحة (إنجليزي، سطر لكل سؤال، حتى 3)',
        'Suggested questions (English, one per line, up to 3)', FieldType.multiline,
        maxLength: AssistantLimits.suggestionsMax,
        maxLines: AssistantLimits.maxSuggestions,
        lang: 'en',
        group: FieldGroup.assistantWelcome),
    // Card 2 (expanded): الأسئلة الشائعة (stored inline inside `instructions`)
    FieldDef('faqs', 'الأسئلة الشائعة', 'Frequently asked questions', FieldType.objectList,
        maxRows: AssistantLimits.maxFaqs,
        group: FieldGroup.assistantFaqs,
        rowRequireAnyOf: ['q', 'a'],
        hintAr: 'أضف حتى 15 سؤالًا شائعًا وإجابته ليعتمد عليها المساعد مباشرة في الرد على الزوار.',
        hintEn: 'Add up to 15 common questions and answers for the assistant to answer visitors directly.',
        subFields: [
          FieldDef('q', 'السؤال', 'Question', FieldType.text, required: true, maxLength: AssistantLimits.faqQuestionMax),
          FieldDef('a', 'الإجابة', 'Answer', FieldType.multiline, required: true, maxLength: AssistantLimits.faqAnswerMax),
        ]),
    // Card 3 (collapsed): أسلوب الرد والموضوعات
    FieldDef('instructions', 'تعليمات أسلوب الرد', 'Response style instructions', FieldType.multiline,
        maxLength: AssistantLimits.instructionsMax,
        group: FieldGroup.assistantStyle,
        hintAr: 'اتركه فارغًا للأسلوب الافتراضي. قواعد الدقة وعدم اختلاق المواعيد والأرقام مفعّلة دائمًا.',
        hintEn: 'Blank = default style. Accuracy rules and never inventing times or numbers always apply.'),
    FieldDef('topics', 'الموضوعات المسموح بها (سطر لكل موضوع)', 'Allowed topics (one per line)', FieldType.multiline,
        maxLength: AssistantLimits.topicsMax,
        group: FieldGroup.assistantStyle,
        hintAr: 'اتركه فارغًا للقائمة الافتراضية (المواعيد، الاجتماعات، الأنشطة، الآباء، القديسون، التواصل، الحجز، التبرعات، الأقسام والصفحات المخصصة).',
        hintEn: 'Blank = default list (times, meetings, activities, priests, saints, contact, bookings, donations, custom sections and pages).'),
    FieldDef('refusalAr', 'رسالة الاعتذار عن الأسئلة الأخرى (عربي)', 'Refusal message (Arabic)', FieldType.multiline,
        maxLength: AssistantLimits.textMax, group: FieldGroup.assistantStyle),
    FieldDef('refusalEn', 'رسالة الاعتذار عن الأسئلة الأخرى (إنجليزي)', 'Refusal message (English)', FieldType.multiline,
        maxLength: AssistantLimits.textMax,
        lang: 'en',
        showWhenEnglishOff: true,
        group: FieldGroup.assistantStyle,
        hintAr: 'تظهر تلقائيًا عند طرح سؤال بالإنجليزية حتى مع إيقاف النسخة الإنجليزية للموقع. اتركه فارغًا للنص الافتراضي.',
        hintEn: 'Shown automatically when a visitor asks in English, even while the site-wide English toggle is off. Blank = default.'),
    FieldDef('faithReplyAr', 'رد الأسئلة الدينية غير الموجودة في البيانات (عربي)',
        'Reply for faith questions not in the data (Arabic)', FieldType.multiline,
        maxLength: AssistantLimits.faithReplyMax,
        group: FieldGroup.assistantStyle,
        hintAr: 'يظهر قبل رابط البحث ورابط صفحة التواصل. اتركه فارغًا للنص الافتراضي: ${AssistantSettings.defaultFaithReplyAr}',
        hintEn: 'Shown before the search and contact links. Blank = default (Arabic).'),
    FieldDef('faithReplyEn', 'رد الأسئلة الدينية غير الموجودة في البيانات (إنجليزي)',
        'Reply for faith questions not in the data (English)', FieldType.multiline,
        maxLength: AssistantLimits.faithReplyMax,
        lang: 'en',
        showWhenEnglishOff: true,
        group: FieldGroup.assistantStyle,
        hintAr: 'يظهر تلقائيًا عند طرح سؤال ديني بالإنجليزية حتى مع إيقاف النسخة الإنجليزية للموقع. اتركه فارغًا للنص الافتراضي.',
        hintEn: 'Shown automatically for English faith questions, even while the site-wide English toggle is off. Blank = default: ${AssistantSettings.defaultFaithReplyEn}'),
    FieldDef('mentionUnconfirmed', 'ذكر علامة «غير مؤكد»', 'Mention "unconfirmed" note', FieldType.boolean,
        newBool: false,
        group: FieldGroup.assistantStyle,
        hintAr: 'مغلق افتراضيًا: يجيب المساعد من البيانات مباشرة دون تنبيه. عند التفعيل يذكر مرة واحدة باختصار أن البند غير مؤكد فقط إذا سُئل عنه.',
        hintEn: 'Off by default: answers straight from the data with no disclaimer. On: mentions once, briefly, that an item is unconfirmed only when asked about it.'),
    // Card 4 (collapsed, owner-only): إعدادات تقنية للمالك فقط
    FieldDef('model', 'النموذج (اتركه فارغًا للافتراضي)', 'Model (blank = default)', FieldType.text,
        maxLength: AssistantLimits.modelMax,
        pattern: r'gemini-[a-z0-9][a-z0-9.\-]{0,52}',
        group: FieldGroup.assistantTechnical,
        ownerOnly: true,
        ltr: true,
        hintAr: 'اسم نموذج Gemini مدعوم في Firebase AI Logic، مثل gemini-3.1-flash-lite (الافتراضي، مجاني). إذا رُفض الاسم يُستخدم الافتراضي تلقائيًا.',
        hintEn: 'A Gemini model id supported by Firebase AI Logic, e.g. gemini-3.1-flash-lite (the default, free tier). If it is rejected, the default is used automatically.'),
    FieldDef('sourceDomains', 'مصادر الأسئلة الدينية (نطاقات)', 'Sources for faith questions (domains)', FieldType.text,
        maxLength: AssistantLimits.sourceDomainsMax,
        group: FieldGroup.assistantTechnical,
        ownerOnly: true,
        ltr: true,
        hintAr: 'الأسئلة الدينية غير الموجودة في بيانات الموقع لا يُجاب عنها من معرفة عامة؛ يظهر رابط بحث في هذه المواقع فقط وصفحة التواصل. افصل بفاصلة. الافتراضي: st-takla.org',
        hintEn: 'Faith questions not in the site data are never answered from general knowledge; visitors get a search of these sites only plus the contact page. Comma separated. Default: st-takla.org'),
    FieldDef('maxChars', 'أقصى طول للسؤال (حروف)', 'Max question length (characters)', FieldType.integer,
        min: AssistantLimits.maxCharsMin, max: AssistantLimits.maxCharsMax,
        group: FieldGroup.assistantTechnical,
        ownerOnly: true,
        hintAr: 'الافتراضي ${AssistantLimits.maxCharsDefault}', hintEn: 'Default ${AssistantLimits.maxCharsDefault}'),
    FieldDef('perMinute', 'أقصى عدد أسئلة في الدقيقة', 'Max questions per minute', FieldType.integer,
        min: AssistantLimits.perMinuteMin, max: AssistantLimits.perMinuteMax,
        group: FieldGroup.assistantTechnical,
        ownerOnly: true,
        hintAr: 'الافتراضي ${AssistantLimits.perMinuteDefault}. يمنع إرسال أسئلة متتالية بسرعة فقط، ويُطبَّق مع الحد اليومي.',
        hintEn: 'Default ${AssistantLimits.perMinuteDefault}. Only stops rapid bursts and applies together with the daily limit.'),
    FieldDef('perDay', 'أقصى عدد أسئلة لكل جهاز في اليوم', 'Max questions per device per day', FieldType.integer,
        min: AssistantLimits.perDayMin, max: AssistantLimits.perDayMax,
        group: FieldGroup.assistantTechnical,
        ownerOnly: true,
        hintAr: 'الافتراضي ${AssistantLimits.perDayDefault}، يتجدد عند منتصف الليل.',
        hintEn: 'Default ${AssistantLimits.perDayDefault}, resets at midnight.'),
    FieldDef('perDaySeason', 'أقصى عدد أسئلة في اليوم أثناء المواسم الاستثنائية',
        'Max questions per day during exceptional seasons', FieldType.integer,
        min: AssistantLimits.perDayMin, max: AssistantLimits.perDayMax,
        group: FieldGroup.assistantTechnical,
        ownerOnly: true,
        hintAr: 'الافتراضي ${AssistantLimits.perDaySeasonDefault}. يُطبَّق تلقائيًا طوال موسم مفعّل من المواسم المختارة أدناه.',
        hintEn: 'Default ${AssistantLimits.perDaySeasonDefault}. Applies automatically while an active season of the kinds ticked below runs.'),
    // ADR-051: which season keys are exceptional (missing = the defaults).
    FieldDef('exceptionalSeasons', 'المواسم الاستثنائية (يُطبَّق فيها الحد الأعلى)',
        'Exceptional seasons (the higher limit applies)', FieldType.choices,
        options: SeasonKeys.all,
        defaultValues: exceptionalSeasonKeys,
        group: FieldGroup.assistantTechnical,
        ownerOnly: true,
        hintAr: 'الافتراضي: أسبوع الآلام، القيامة، الميلاد، النهضتان، الصوم الكبير، كيهك، مواسم السيدة العذراء. ألغِ الكل ليبقى الحد اليومي العادي في كل المواسم.',
        hintEn: 'Default: Holy Week, Pascha, the Nativity, both revivals, Great Lent, Kiahk and the Marian seasons. Untick all to keep the ordinary daily limit in every season.'),
  ],
  helpAr: 'إدارة إعدادات قسم «اسأل الكنيسة» وتخصيص رسائل الترحيب والأسئلة الشائعة للزوار.',
  helpEn: 'Manage "Ask the church" settings, welcome messages, and common Q&As for visitors.',
);

/// Owner-only categorized donations schema (outside [adminCollections] so
/// regular editors never see or watch it).
const CollectionDef donationsCollectionDef = CollectionDef(
  'donations',
  'التبرعات',
  'Donations',
  [
    FieldDef('titleAr', 'اسم جهة التبرع (عربي)', 'Category title (Arabic)', FieldType.text,
        required: true, maxLength: donationTitleMax),
    FieldDef('descAr', 'الوصف (عربي، اختياري)', 'Description (Arabic, optional)', FieldType.multiline,
        maxLength: donationDescMax),
    _imageField,
    FieldDef(
      'methods',
      'وسائل التحويل',
      'Transfer methods',
      FieldType.objectList,
      maxRows: donationMaxMethods,
      encodedRows: true,
      collapsibleRows: true,
      subFields: [
        FieldDef('type', 'نوع الوسيلة', 'Method type', FieldType.choice,
            options: DonationMethodTypes.all, defaultOption: DonationMethodTypes.bank),
        FieldDef('labelAr', 'الاسم (عربي، اختياري)', 'Label (Arabic, optional)', FieldType.text,
            maxLength: donationMethodLabelMax),
        FieldDef('labelEn', 'الاسم (إنجليزي، اختياري)', 'Label (English, optional)', FieldType.text,
            maxLength: donationMethodLabelMax, lang: 'en'),
        FieldDef('value', 'رقم الحساب / المحفظة / إنستاباي', 'Account / wallet / InstaPay handle', FieldType.text,
            required: true, maxLength: donationMethodValueMax, ltr: true),
        FieldDef('iban', 'IBAN (اختياري)', 'IBAN (optional)', FieldType.text,
            maxLength: donationMethodIbanMax, ltr: true),
        FieldDef('notesAr', 'ملاحظات (عربي، اختياري)', 'Notes (Arabic, optional)', FieldType.text,
            maxLength: donationMethodNotesMax),
        FieldDef('notesEn', 'ملاحظات (إنجليزي، اختياري)', 'Notes (English, optional)', FieldType.text,
            maxLength: donationMethodNotesMax, lang: 'en'),
      ],
    ),
    FieldDef('warningAr', 'تنبيه للتحقق (عربي، اختياري)', 'Verification notice (Arabic, optional)',
        FieldType.multiline,
        maxLength: donationWarningMax),
    _visibleField,
    FieldDef('titleEn', 'اسم جهة التبرع (إنجليزي)', 'Category title (English)', FieldType.text,
        maxLength: donationTitleMax, lang: 'en'),
    FieldDef('descEn', 'الوصف (إنجليزي، اختياري)', 'Description (English, optional)', FieldType.multiline,
        maxLength: donationDescMax, lang: 'en'),
    FieldDef('warningEn', 'تنبيه للتحقق (إنجليزي، اختياري)', 'Verification notice (English, optional)',
        FieldType.multiline,
        maxLength: donationWarningMax, lang: 'en'),
    _orderField,
  ],
  ['titleAr', 'titleEn'],
  orderable: true,
  icon: 'donations',
  publicPath: '/donations',
  helpAr: 'إدارة أبواب التبرع الرسمية ووسائل التحويل (للمالك فقط).',
  helpEn: 'Manage official donation categories and transfer methods (owner only).',
  noteAr: 'للمالك فقط — مخفي عن المحررين',
  noteEn: 'Owner only — hidden from editors',
);

CollectionDef? collectionById(String id) {
  if (id == donationsCollectionDef.id) return donationsCollectionDef;
  for (final c in adminCollections) {
    if (c.id == id) return c;
  }
  return null;
}

/// /admin → "Today & live stream" (ADR-039 / ADR-040): top-level keys of
/// settings/features (no extra document or listener for visitors). The
/// generic form writes only the keys it changed, so the Sections & home page
/// editor and this screen never overwrite each other.
const todaySettingsDoc = DocDef(
  'settings/features',
  'اليوم والبث المباشر',
  'Today & live stream',
  [
  FieldDef('copticStrip', 'شريط التاريخ القبطي', 'Coptic date strip', FieldType.choice,
      options: ['all', 'home', 'off'],
      defaultOption: 'all',
      hintAr: 'يظهر أعلى الصفحات: اليوم والشهر القبطي وسنة الشهداء (مثل «الأربعاء 25 بابه 1743 ش»). كل الصفحات، الرئيسية فقط، أو إيقاف.',
      hintEn: 'Shown at the top of the pages: the day, Coptic month and Year of the Martyrs (e.g. "Wednesday 25 Baba 1743 AM"). Every page, Home only, or off.'),
  FieldDef('dayStartMode', 'بداية اليوم الكنسي', 'Start of the liturgical day', FieldType.choice,
      options: ['fixed', 'sunset'],
      defaultOption: 'fixed',
      hintAr: 'اليوم الكنسي يبدأ مساء اليوم السابق: بعد هذا الوقت يتحول التاريخ القبطي وآية اليوم إلى اليوم التالي («ليلة الخميس»). «ساعة ثابتة» (الافتراضي 18:00) أو «غروب الشمس» محسوبًا لموقع الكنيسة.',
      hintEn: 'The liturgical day starts the evening before: after this time the Coptic date and the verse of the day move to the next day ("Eve of Thursday"). A fixed time (default 18:00) or sunset computed for the church\'s location.'),
  FieldDef('dayStartsAt', 'الساعة الثابتة (فارغ = 6:00 م)', 'Fixed time (blank = 6:00 PM)', FieldType.time,
      hintAr: 'تُستخدم مع «ساعة ثابتة». 12:00 ص = منتصف الليل (اليوم المدني).',
      hintEn: 'Used with "fixed time". 12:00 AM = midnight (the civil day).'),
  FieldDef('topEvent', 'بطاقة «حدث اليوم» في الرئيسية', 'Home "Today\'s event" card', FieldType.boolean,
      missingBool: true,
      newBool: true,
      hintAr: 'تعرض حدث الكنيسة المضاف أدناه لهذا اليوم، وإلا عيد أو تذكار اليوم.',
      hintEn: 'Shows the church event added below for the day, otherwise the day\'s feast or commemoration.'),
  FieldDef('commemoration', 'عرض عيد / تذكار اليوم تلقائيًا (القطمارس)', 'Show the day\'s feast / commemoration automatically (Katameros)',
      FieldType.boolean,
      missingBool: true,
      newBool: true,
      hintAr: 'عند عدم وجود حدث للكنيسة: سنكسار اليوم من القطمارس (يُحدَّث مرتين يوميًا)، وبدون إنترنت قائمة الأعياد المحسوبة. أوقفه لإظهار أحداث الكنيسة (وخدمات برنامج الموسم إن كان خيارها مفعّلًا) فقط.',
      hintEn: 'When there is no church event: the day\'s Synaxarium from Katameros (refreshed twice a day), or the computed feast list offline. Turn off to show church events (and season programme services, when that option is on) only.'),
  FieldDef('topEventServices', 'عند عدم وجود حدث: اعرض خدمة اليوم / الليلة من برنامج الموسم',
      'No church event: show today\'s / tonight\'s service from the season programme', FieldType.boolean,
      missingBool: true,
      newBool: true,
      hintAr: 'أثناء موسم مفعّل (نهضة، أسبوع الآلام…) تتصدر البطاقة خدمة اليوم أو الليلة التي لها متكلم أو موضوع: الوقت والمتكلم والموضوع والكورال وزر ملف البرنامج. حدث الكنيسة المضاف أدناه له الأولوية دائمًا. يعمل فقط عندما تكون بطاقة «القداس القادم» ظاهرة في الرئيسية (تقرأ نفس البيانات، بلا تكلفة إضافية).',
      hintEn: 'During an active season (revival, Holy Week…) the card shows today\'s or tonight\'s service that has a speaker or topic: time, speaker, topic, choir and the programme file button. A church event added below always takes precedence. Works only while the next-service card is shown on Home (it reads the same data, at no extra cost).'),
  FieldDef('dayEvents', 'أحداث الكنيسة حسب التاريخ (حتى 20)', 'Church events by date (up to 20)', FieldType.objectList,
      maxRows: 20,
      encodedRows: true,
      rowNotBefore: MapEntry('endDate', 'date'),
      hintAr: 'مثل «الليلة الرابعة من نهضة الشفعاء» أو «بصخة ليلة الأربعاء». يتصدر الحدث الصفحة الرئيسية في يومه (وفي المساء يظهر حدث الليلة التالية بعد انتهاء حدث اليوم). احذف الأحداث القديمة لتوفير مكان.',
      hintEn: 'E.g. "Fourth night of the patrons\' revival" or "Pascha of Wednesday eve". It leads the home page on its day (in the evening, the next night\'s event after today\'s has ended). Delete old events to make room.',
      subFields: [
        FieldDef('date', 'التاريخ', 'Date', FieldType.date, required: true),
        FieldDef('endDate', 'حتى تاريخ (اختياري)', 'Until (optional)', FieldType.date),
        FieldDef('start', 'من', 'From', FieldType.time),
        FieldDef('end', 'إلى', 'To', FieldType.time),
        FieldDef('titleAr', 'العنوان (عربي)', 'Title (Arabic)', FieldType.text, required: true),
        FieldDef('titleEn', 'العنوان (إنجليزي)', 'Title (English)', FieldType.text, lang: 'en'),
        FieldDef('speakerAr', 'المتكلم (عربي)', 'Speaker (Arabic)', FieldType.text),
        FieldDef('speakerEn', 'المتكلم (إنجليزي)', 'Speaker (English)', FieldType.text, lang: 'en'),
        FieldDef('topicAr', 'الموضوع (عربي)', 'Topic (Arabic)', FieldType.text),
        FieldDef('topicEn', 'الموضوع (إنجليزي)', 'Topic (English)', FieldType.text, lang: 'en'),
        FieldDef('noteAr', 'ملاحظة (عربي)', 'Note (Arabic)', FieldType.multiline, maxLength: 500),
        FieldDef('noteEn', 'ملاحظة (إنجليزي)', 'Note (English)', FieldType.multiline, maxLength: 500, lang: 'en'),
        FieldDef('link', 'رابط «اعرف المزيد» (اختياري)', '"Learn more" link (optional)', FieldType.url, allowPath: true),
        // ADR-045: the event's programme / PDF gets its own labelled button.
        FieldDef('attachmentUrl', 'رابط ملف PDF (Google Drive، اختياري)', 'PDF link (Google Drive, optional)', FieldType.url,
            httpsOnly: true,
            hintAr: 'مثل برنامج النهضة: يظهر زر مستقل بنصه تحت الحدث (https فقط).',
            hintEn: 'E.g. the revival programme: its own button with its text under the event (https only).'),
        FieldDef('attachmentLabelAr', 'نص زر الملف (عربي، فارغ = البرنامج / الكتيب)', 'File button text (Arabic, blank = default)',
            FieldType.text,
            maxLength: 80),
        FieldDef('attachmentLabelEn', 'نص زر الملف (إنجليزي)', 'File button text (English, blank = "Programme / booklet")',
            FieldType.text,
            maxLength: 80,
            lang: 'en'),
        FieldDef('id', 'المعرف (داخلي)', 'ID (internal)', FieldType.text,
            hidden: true,
            maxLength: 10,
            pattern: r'^[a-z0-9]{8,10}$',
            ltr: true),
      ]),
  FieldDef('liveEnabled', 'شريط البث المباشر', 'Live-stream banner', FieldType.boolean,
      newBool: false,
      hintAr: 'عند التشغيل يظهر أعلى كل الصفحات «بث مباشر الآن من الكنيسة» مع نبض أحمر، والضغط يفتح الرابط.',
      hintEn: 'When on, "Live now from the church" with a pulsing red dot shows at the top of every page; a tap opens the link.'),
  FieldDef('liveUrl', 'رابط البث (يوتيوب / فيسبوك)', 'Stream link (YouTube / Facebook)', FieldType.url),
  FieldDef('liveLabelAr', 'نص الشريط (عربي، فارغ = بث مباشر الآن من الكنيسة)', 'Banner text (Arabic, blank = default)',
      FieldType.text,
      maxLength: 120),
  FieldDef('liveLabelEn', 'نص الشريط (إنجليزي)', 'Banner text (English, blank = "Live now from the church")', FieldType.text,
      maxLength: 120,
      lang: 'en',
      hintAr: 'يظهر في الصفحات الإنجليزية فقط. فارغ = "Live now from the church" (لا يظهر النص العربي في الصفحات الإنجليزية).',
      hintEn: 'Shown on the English pages only. Blank = "Live now from the church" (the Arabic text never shows on English pages).'),
  FieldDef('liveEndsAt', 'إيقاف تلقائي (اختياري)', 'Switch off automatically at (optional)', FieldType.dateTime,
      hintAr: 'بعد هذا الوقت يختفي الشريط وحده حتى لو بقي المفتاح مفعّلًا.',
      hintEn: 'After this time the banner disappears on its own, even if the switch stays on.'),
  FieldDef('liveBadgeHideOnHome', 'إخفاء شارة البث عند ظهور الشريط',
      'Hide the live badge while the banner shows', FieldType.boolean,
      missingBool: true,
      newBool: true,
      hintAr: 'مفعّل افتراضيًا: أثناء البث يظهر الشريط الأحمر وحده (فيه زر «شاهد البث») دون تكرار شارة «مباشر» أعلى الصفحة. أوقفه لإظهار الاثنين معًا.',
      hintEn: 'On by default: while live, only the red banner (with its "Watch live" button) shows without duplicating the top-bar "Live" badge. Turn off to show both.'),
  ],
  helpAr: 'إعدادات التاريخ القبطي وأحداث الكنيسة وشريط البث المباشر في الرئيسية.',
  helpEn: 'Coptic date strip, church events by date, and the home live-stream banner.',
);

const _optionRowFields = [
  FieldDef('key', 'المفتاح (حروف إنجليزية صغيرة وأرقام، مثل lower)', 'Key (lower-case latin & digits, e.g. lower)',
      FieldType.text,
      required: true,
      maxLength: 30,
      pattern: r'[a-z0-9_-]{1,30}',
      ltr: true,
      hintAr: 'لا تغيّره بعد استخدامه: القداسات والاجتماعات تحفظ المفتاح.',
      hintEn: 'Do not change it once used: services and meetings store the key.'),
  FieldDef('labelAr', 'الاسم (عربي)', 'Name (Arabic)', FieldType.text, required: true, maxLength: 80),
  FieldDef('labelEn', 'الاسم (إنجليزي)', 'Name (English)', FieldType.text, maxLength: 80, lang: 'en'),
];

/// /admin → "Season settings" (ADR-041): top-level keys of
/// settings/features (no extra document or listener). Venues and audiences
/// offered by the programme fields of liturgies, meetings and seasons.
const seasonSettingsDoc = DocDef(
  'settings/features',
  'إعدادات المواسم',
  'Season settings',
  [
  FieldDef('venues', 'الأماكن / القاعات (حتى 12)', 'Venues / halls (up to 12)', FieldType.objectList,
      maxRows: ProgramOptions.max,
      encodedRows: true,
      hintAr: 'فارغة = الافتراضي: الكنيسة الكبرى، القاعة السفلية، مبنى الخدمات.',
      hintEn: 'Empty = the defaults: Main church, Lower hall, Services building.',
      rowUniqueKey: 'key',
      subFields: _optionRowFields),
  FieldDef('audiences', 'الفئات (حتى 12)', 'Audiences (up to 12)', FieldType.objectList,
      maxRows: ProgramOptions.max,
      encodedRows: true,
      hintAr: 'فارغة = الافتراضي: عام، شباب، أطفال. تظهر كأزرار تصفية في جدول المواسم عند وجود فئتين أو أكثر.',
      hintEn: 'Empty = the defaults: Everyone, Youth, Children. Shown as filter chips on the seasons schedule when two or more are used.',
      rowUniqueKey: 'key',
      subFields: _optionRowFields),
  // ADR-042: while a season is active, "verse of the day" rotates through
  // its verses (stored 'seasonKey␟textAr␟refAr', plus '␟textEn␟refEn' when
  // the English is set — ADR-047; firestore.rules validSeasonVerses).
  FieldDef('seasonVerses', 'آيات المواسم (حتى 40)', 'Season verses (up to 40)', FieldType.objectList,
      maxRows: SeasonVerses.max,
      encodedRows: true,
      encodedOptionalTail: 2,
      hintAr: 'أثناء موسم مفعّل تتبدل «آية اليوم» يوميًا بين آيات هذا الموسم بدل القائمة العامة (الآية الثابتة من «الأقسام» تبقى لها الأولوية). فارغة = القائمة العامة دائمًا.',
      hintEn: 'While a season is active, "verse of the day" rotates daily through that season\'s verses instead of the general list (a fixed verse set under "Sections" still wins). Empty = always the general list.',
      subFields: [
        FieldDef('season', 'الموسم', 'Season', FieldType.choice,
            options: SeasonVerses.seasonKeys, defaultOption: 'holy_week'),
        FieldDef('textAr', 'نص الآية', 'Verse text', FieldType.multiline,
            required: true, maxLength: SeasonVerses.maxText),
        FieldDef('refAr', 'الشاهد (مثل يو 3: 16)', 'Reference (e.g. John 3:16)', FieldType.text,
            maxLength: SeasonVerses.maxRef),
        // ADR-047: optional English for the English site (else it shows the Arabic).
        FieldDef('textEn', 'نص الآية بالإنجليزية (اختياري)', 'Verse text in English (optional)', FieldType.multiline,
            maxLength: SeasonVerses.maxText, lang: 'en'),
        FieldDef('refEn', 'الشاهد بالإنجليزية (اختياري، مثل John 3:16)', 'English reference (optional, e.g. John 3:16)',
            FieldType.text,
            maxLength: SeasonVerses.maxRef,
            lang: 'en'),
      ]),
  ],
  helpAr: 'تعديل القاعات والفئات وآيات المواسم المخصصة (للمالك فقط).',
  helpEn: 'Manage venues, audiences, and custom season verses (owner only).',
);

/// [FieldDef.encodedRows]: the row's sub-field values in order, joined by
/// [sep] (U+001F); an all-empty optional tail ([FieldDef.encodedOptionalTail])
/// is left out (ADR-047).
String encodeRowFields(FieldDef f, Map<String, dynamic> row, [String sep = '\u001f']) {
  final seen = <String>{};
  final parts = <String>[];
  for (final sf in f.subFields) {
    final k = sf.effectiveStorageKey;
    if (!seen.add(k)) continue;
    parts.add('${row[k] ?? ''}'.replaceAll(sep, ''));
  }
  final tail = f.encodedOptionalTail.clamp(0, parts.length);
  if (tail > 0 && parts.sublist(parts.length - tail).every((p) => p.trim().isEmpty)) {
    parts.removeRange(parts.length - tail, parts.length);
  }
  return parts.join(sep);
}

const _installFields = <FieldDef>[
  FieldDef('installPrompt', 'تفعيل شريط التثبيت', 'Enable install banner', FieldType.boolean,
      missingBool: true,
      newBool: true,
      hintAr: 'يظهر للزوار على الهواتف المحمولة لتثبيت التطبيق أو تحميله.',
      hintEn: 'Shows to mobile visitors to install or download the app.'),
  FieldDef('installTitleAr', 'عنوان شريط التثبيت (عربي)', 'Banner title (Arabic)', FieldType.text,
      maxLength: 120,
      hintAr: 'فارغ = تطبيق الكنيسة على هاتفك',
      hintEn: 'Blank = default title'),
  FieldDef('installTitleEn', 'عنوان شريط التثبيت (إنجليزي)', 'Banner title (English)', FieldType.text,
      maxLength: 120,
      lang: 'en',
      hintAr: 'فارغ = Church app on your phone',
      hintEn: 'Blank = default English title'),
  FieldDef('installBodyAr', 'نص شريط التثبيت (عربي)', 'Banner text (Arabic)', FieldType.multiline,
      maxLength: 300,
      hintAr: 'فارغ = ثبّت التطبيق للوصول السريع ومتابعة المواعيد والصلوات',
      hintEn: 'Blank = default description'),
  FieldDef('installBodyEn', 'نص شريط التثبيت (إنجليزي)', 'Banner text (English)', FieldType.multiline,
      maxLength: 300,
      lang: 'en',
      hintAr: 'فارغ = Install for quick access to mass times and church services',
      hintEn: 'Blank = default English description'),
  FieldDef('installAndroidUrl', 'رابط تحميل ملف APK (64-bit)', 'Android APK download URL (64-bit)', FieldType.url,
      allowPath: true,
      maxLength: 500,
      hintAr: 'رابط ملف الـ APK الأساسي. فارغ = يعرض الشريط زر التثبيت عبر المتصفح (PWA).',
      hintEn: 'Main APK download URL. Blank = banner shows browser PWA install prompt.'),
  FieldDef('installAndroidUrl32', 'رابط APK للهواتف القديمة (32-bit، اختياري)', 'Older phones APK URL (32-bit, optional)', FieldType.url,
      allowPath: true,
      maxLength: 500,
      hintAr: 'رابط ملف APK للأجهزة القديمة (armeabi-v7a). يظهر كرابط فرعي «هاتف قديم؟».',
      hintEn: 'APK URL for older devices (armeabi-v7a). Appears as sub-link "Older phone?".'),
  FieldDef('installApkVersion', 'رقم إصدار APK المعروض', 'Displayed APK version', FieldType.text,
      maxLength: 20,
      pattern: r'[0-9]+([.][0-9]+){0,3}',
      ltr: true,
      hintAr: 'مثل 1.1.0 (يظهر على زر التحميل).',
      hintEn: 'E.g. 1.1.0 (shown on the download button).'),
  FieldDef('installApkBuild', 'رقم بناء APK الداخلي', 'Internal APK build number', FieldType.integer,
      min: 0,
      max: 999999,
      hintAr: 'رقم البناء الرقمي للتطبيق (مثل 12).',
      hintEn: 'Internal numeric build number (e.g. 12).'),
  FieldDef('installApkSizeMb', 'حجم ملف APK الأساسي (ميجابايت)', 'Main APK file size (MB)', FieldType.decimal,
      min: 0,
      max: 200,
      hintAr: 'حجم ملف التحميل بالميجابايت (مثل 18.4).',
      hintEn: 'Download file size in MB (e.g. 18.4).'),
  FieldDef('installApkSize32Mb', 'حجم ملف APK القديم (ميجابايت)', 'Older phone APK file size (MB)', FieldType.decimal,
      min: 0,
      max: 200,
      hintAr: 'حجم ملف الأجهزة القديمة بالميجابايت (مثل 16.2).',
      hintEn: 'Older device file size in MB (e.g. 16.2).'),
  FieldDef('installReshowDays', 'أيام إعادة العرض بعد الإغلاق ✕', 'Reshow after close ✕ (days)', FieldType.integer,
      min: 0,
      max: 365,
      hintAr: 'عدد الأيام قبل إعادة ظهور الشريط بعد إغلاقه بزر ✕ (0 = لا يظهر ثانيةً). الافتراضي 30.',
      hintEn: 'Days before banner reappears after closed with ✕ (0 = never again). Default 30.'),
  FieldDef('installRemindDays', 'أيام الإخفاء عند الضغط على «لاحقًا»', 'Hide duration after "Later" (days)', FieldType.integer,
      min: 1,
      max: 60,
      hintAr: 'عدد الأيام قبل إعادة ظهور الشريط بعد الضغط على «لاحقًا». الافتراضي 3.',
      hintEn: 'Days before banner reappears after tapping "Later". Default 3.'),
];

/// /admin → "Advanced" → "App install & APK" (owner-only tab, P2-21).
const appInstallDoc = DocDef(
  'settings/features',
  'تثبيت التطبيق وAPK',
  'App install & APK',
  _installFields,
  helpAr: 'إعدادات شريط تثبيت التطبيق وروابط ملف الأندرويد (APK).',
  helpEn: 'App install banner and Android APK download links.',
);
