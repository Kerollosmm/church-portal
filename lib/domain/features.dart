// Feature toggles and home-page layout (Firestore doc `settings/features`).
// Pure Dart: no Flutter / Firebase imports, so the logic is unit-tested.

import 'app_install.dart';
import 'daily_verse.dart';
import 'image_style.dart';
import 'occasion_theme.dart';
import 'program.dart';
import 'push.dart';
import 'season_preset.dart';
import 'season_verses.dart';
import 'today.dart';

export 'app_install.dart';
export 'occasion_theme.dart' show OccasionConfig, ThemePalette, ThemePresets, ThemeRange, ThemeResolution, ThemeSource;
export 'push.dart';

/// Public sections an admin can switch on or off.
class Sections {
  Sections._();
  static const schedule = 'schedule'; // liturgies, vespers, seasons, next-mass card
  static const meetings = 'meetings'; // Sunday school & meetings (/church-education)
  static const services = 'services'; // public services: nursery, employment, halls, library, Anba Abraam...
  static const history = 'history'; // church history text + altars
  static const milestones = 'milestones'; // "Our story" highlight cards
  static const saints = 'saints'; // patron saints
  static const priests = 'priests'; // serving priests
  static const departedPriests = 'departedPriests';
  static const activities = 'activities'; // choirs, youth, servants, media...
  static const alerts = 'alerts'; // urgent notice banner
  static const contactInfo = 'contactInfo'; // phones, address, map
  static const socials = 'socials'; // WhatsApp / Facebook / YouTube / Instagram links
  static const contactForm = 'contactForm';
  static const assistant = 'assistant'; // "Ask the church"
  static const media = 'media'; // optional images on cards (priests, saints, milestones, activities, alerts, seasons)
  static const dailyVerse = 'dailyVerse'; // home "verse of the day" card (ADR-024)
  static const customSections = 'customSections'; // admin-defined categories at /section/<slug> (ADR-027)
  static const customPages = 'customPages'; // admin-built pages at /page/<slug> (ADR-027)
  static const appRelease = 'appRelease'; // home latest app release / APK download card (ADR-243)

  static const all = [
    schedule, meetings, services, history, milestones, saints, priests, departedPriests, //
    activities, alerts, contactInfo, socials, contactForm, assistant, media, dailyVerse, customSections, customPages,
    appRelease,
  ];

  /// [ar, en] labels used in the admin toggles screen.
  static const labels = <String, List<String>>{
    schedule: ['القداسات والصلوات والمواسم', 'Liturgies, vespers & seasons'],
    meetings: ['التربية الكنسية والاجتماعات', 'Sunday school & meetings'],
    services: ['الخدمات العامة (الحضانة، التوظيف، القاعات، المكتبة، الأنبا أبرآم…)', 'Public services (nursery, employment, halls, library, Anba Abraam…)'],
    history: ['تاريخ الكنيسة والمذابح', 'Church history & altars'],
    milestones: ['محطات تاريخية (قصتنا)', 'Milestones ("Our story")'],
    saints: ['شفعاء الكنيسة', 'Patron saints'],
    priests: ['الآباء الكهنة', 'Priests'],
    departedPriests: ['الآباء المتنيحون', 'Departed fathers'],
    activities: ['الأنشطة والكورالات', 'Activities & choirs'],
    alerts: ['التنويهات العاجلة', 'Urgent notices'],
    contactInfo: ['التليفونات والعنوان والخريطة', 'Phones, address & map'],
    socials: ['روابط التواصل الاجتماعي', 'Social links'],
    contactForm: ['نموذج المراسلة', 'Contact form'],
    assistant: ['اسأل الكنيسة (المساعد الذكي)', 'Ask the church (AI assistant)'],
    media: ['الصور (إظهار صور الآباء والشفعاء والأنشطة…)', 'Images (show photos on priests, saints, activities…)'],
    dailyVerse: ['آية اليوم في الصفحة الرئيسية', 'Verse of the day on the home page'],
    customSections: ['الأقسام المخصصة (وصفحاتها وروابطها في القائمة)', 'Custom sections (their pages and menu entries)'],
    customPages: ['الصفحات المخصصة (مثل صفحة التبرعات)', 'Custom pages (e.g. a donations page)'],
    appRelease: ['آخر إصدار التطبيق وتحميله', 'Latest app release & download'],
  };
}

/// Blocks of the home page an admin can reorder / hide. The hero is always first.
class HomeBlocks {
  HomeBlocks._();
  static const banner = 'banner'; // admin announcement banner
  static const alerts = 'alerts';
  static const nextMass = 'nextMass';
  static const quickContacts = 'quickContacts';
  static const milestones = 'milestones';
  static const directory = 'directory';
  static const map = 'map';

  static const defaultOrder = [banner, alerts, nextMass, quickContacts, milestones, directory, map];

  static const labels = <String, List<String>>{
    banner: ['شريط الإعلان', 'Announcement banner'],
    alerts: ['التنويهات العاجلة', 'Urgent notices'],
    nextMass: ['بطاقة القداس القادم', 'Next liturgy card'],
    quickContacts: ['أرقام التليفون السريعة', 'Quick phone numbers'],
    milestones: ['قصتنا (محطات)', 'Our story (milestones)'],
    directory: ['دليل الخدمات', 'Service directory'],
    map: ['خريطة الكنيسة', 'Church map'],
  };

  /// Section a block depends on (the block disappears when it is off).
  static const requires = <String, String>{
    alerts: Sections.alerts,
    nextMass: Sections.schedule,
    quickContacts: Sections.contactInfo,
    milestones: Sections.milestones,
    map: Sections.contactInfo,
  };
}

/// Public pages whose header (title / subtitle) and intro note an admin can
/// customise (`settings/features.pageHeaders.<key>`).
class CustomizablePages {
  CustomizablePages._();
  static const about = 'about';
  static const schedule = 'schedule';
  static const education = 'education';
  static const activities = 'activities';
  static const services = 'services';
  static const contact = 'contact';
  static const ask = 'ask';
  static const notifications = 'notifications';

  static const all = [about, schedule, education, activities, services, contact, ask, notifications];

  /// [ar, en] labels used in the admin features screen.
  static const labels = <String, List<String>>{
    about: ['عن الكنيسة', 'About the church'],
    schedule: ['مواعيد القداسات', 'Mass schedule'],
    education: ['التربية الكنسية والاجتماعات', 'Sunday school & meetings'],
    activities: ['الأنشطة والكورالات', 'Activities & choirs'],
    services: ['الخدمات العامة', 'Public services'],
    contact: ['تواصل معنا', 'Contact us'],
    ask: ['اسأل الكنيسة', 'Ask the church'],
    notifications: ['الإشعارات', 'Notifications'],
  };

  /// Public route controlled by each customizable page header.
  static const routes = <String, String>{
    about: '/about',
    schedule: '/mass-schedule',
    education: '/church-education',
    activities: '/church-activities',
    services: '/public-services',
    contact: '/contact',
    ask: '/ask',
    notifications: '/notifications',
  };
}

/// Visibility conflict states between `bannerEnabled`, banner text, and
/// `homeHidden` (`HomeBlocks.banner`).
enum BannerConflict {
  /// Shown in Home Layout, but `bannerEnabled` is off in Banner Editor.
  disabledInBannerScreen,

  /// Enabled, but both Arabic and English banner texts are empty.
  emptyText,

  /// Enabled, but `HomeBlocks.banner` is hidden in Home Layout.
  hiddenInHomeLayout,
}

/// Returns the banner visibility conflict for the Home Layout card, or `null`.
BannerConflict? homeLayoutBannerConflict(FeatureSettings f) {
  if (f.homeHidden.contains(HomeBlocks.banner)) return null;
  if (!f.bannerEnabled) return BannerConflict.disabledInBannerScreen;
  if (f.bannerAr.trim().isEmpty && f.bannerEn.trim().isEmpty) return BannerConflict.emptyText;
  return null;
}

/// Returns the banner visibility conflict for the Banner Editor screen, or `null`.
BannerConflict? bannerEditorConflict(
  FeatureSettings f, {
  String? bannerAr,
  String? bannerEn,
}) {
  if (!f.bannerEnabled) return null;
  if (f.homeHidden.contains(HomeBlocks.banner)) return BannerConflict.hiddenInHomeLayout;
  final ar = (bannerAr ?? f.bannerAr).trim();
  final en = (bannerEn ?? f.bannerEn).trim();
  if (ar.isEmpty && en.isEmpty) return BannerConflict.emptyText;
  return null;
}

bool? _bool(Object? v) => v is bool ? v : null;
String _str(Object? v) => v is String ? v : '';

/// [today] with only its live-stream target replaced (the banner switch and
/// labels stay as stored: the banner is still switched on by hand).
TodaySettings _todayWithLive(TodaySettings today, String liveUrl, DateTime? liveEndsAt) => TodaySettings(
      copticStrip: today.copticStrip,
      dayStartMode: today.dayStartMode,
      dayStartsAt: today.dayStartsAt,
      topEvent: today.topEvent,
      commemoration: today.commemoration,
      topEventServices: today.topEventServices,
      liveEnabled: today.liveEnabled,
      liveUrl: liveUrl,
      liveLabelAr: today.liveLabelAr,
      liveLabelEn: today.liveLabelEn,
      liveEndsAt: liveEndsAt,
      liveBadgeHideOnHome: today.liveBadgeHideOnHome,
    );

/// A legacy preset's restored live target: the previous link/end again.
/// During passive expiry ([restoreEmptyLive] = false), an admin-cleared empty
/// stored link wins; during an explicit clear/restore ([restoreEmptyLive] = true),
/// `planRestore` always writes the saved previous link/end.
TodaySettings _restoredToday(SeasonPreset p, TodaySettings today, {bool restoreEmptyLive = false}) {
  if (!p.has(PresetOption.live)) return today;
  if (!restoreEmptyLive && today.liveUrl.isEmpty) return today;
  return _todayWithLive(today, p.prevString(PresetPrev.liveUrl), p.prevDate(PresetPrev.liveEndsAt));
}

/// Admin overrides for one public page: header title / subtitle and an
/// optional intro note. Empty strings keep the built-in text.
class PageCustom {
  final String titleAr, titleEn, subtitleAr, subtitleEn, introAr, introEn;

  const PageCustom({
    this.titleAr = '',
    this.titleEn = '',
    this.subtitleAr = '',
    this.subtitleEn = '',
    this.introAr = '',
    this.introEn = '',
  });

  static const empty = PageCustom();

  bool get isEmpty => [titleAr, titleEn, subtitleAr, subtitleEn, introAr, introEn].every((v) => v.trim().isEmpty);

  factory PageCustom.fromMap(Map<dynamic, dynamic> m) => PageCustom(
        titleAr: _str(m['titleAr']),
        titleEn: _str(m['titleEn']),
        subtitleAr: _str(m['subtitleAr']),
        subtitleEn: _str(m['subtitleEn']),
        introAr: _str(m['introAr']),
        introEn: _str(m['introEn']),
      );

  @override
  bool operator ==(Object other) =>
      other is PageCustom &&
      other.titleAr == titleAr &&
      other.titleEn == titleEn &&
      other.subtitleAr == subtitleAr &&
      other.subtitleEn == subtitleEn &&
      other.introAr == introAr &&
      other.introEn == introEn;

  @override
  int get hashCode => Object.hash(titleAr, titleEn, subtitleAr, subtitleEn, introAr, introEn);
}

/// Site footer options (FR-G-04). Defaults keep the footer as it was.
class FooterConfig {
  final bool showPhones, showSocials, showQuickLinks;
  final String noteAr, noteEn;

  const FooterConfig({
    this.showPhones = true,
    this.showSocials = true,
    this.showQuickLinks = true,
    this.noteAr = '',
    this.noteEn = '',
  });

  factory FooterConfig.fromMap(Object? v) {
    if (v is! Map) return const FooterConfig();
    return FooterConfig(
      showPhones: _bool(v['showPhones']) ?? true,
      showSocials: _bool(v['showSocials']) ?? true,
      showQuickLinks: _bool(v['showQuickLinks']) ?? true,
      noteAr: _str(v['noteAr']),
      noteEn: _str(v['noteEn']),
    );
  }
}

/// Known pages only, empty entries dropped, in [CustomizablePages.all] order.
Map<String, PageCustom> _pageHeaders(Object? v) {
  if (v is! Map) return const {};
  return {
    for (final k in CustomizablePages.all)
      if (v[k] is Map && !PageCustom.fromMap(v[k] as Map).isEmpty) k: PageCustom.fromMap(v[k] as Map),
  };
}

class FeatureSettings {
  /// Per-section enabled flags. Missing keys mean enabled.
  final Map<String, bool> sections;

  /// Home blocks in display order (unknown keys dropped, missing ones appended).
  final List<String> homeOrder;

  /// Home blocks the admin hid.
  final Set<String> homeHidden;

  final String heroTitleAr, heroTitleEn, heroSubtitleAr, heroSubtitleEn;
  final bool bannerEnabled;
  final String bannerAr, bannerEn, bannerLink;
  final String theme;

  /// Per-page header / intro overrides (keys: [CustomizablePages.all]).
  final Map<String, PageCustom> pageHeaders;

  /// Footer options (FR-G-04).
  final FooterConfig footer;

  /// Ambient hero motion and the looping hero video (ADR-022). Default on;
  /// visitors' reduced-motion and save-data settings still win.
  final bool heroMotion;

  /// A soft wash of the season theme's colours over the hero painting
  /// (ADR-050, issue 19): the golden painting follows a Marian-blue,
  /// ash-fast or festive-red theme. Default on; the Golden-hour default and
  /// dark themes show no wash. Ken Burns and the haze / rays are untouched.
  final bool heroSeasonTint;

  /// The church address as a ribbon under the hero title (default off: the
  /// address lives on the contact page, the footer and the map). A hero
  /// subtitle the admin typed always shows instead.
  final bool heroShowAddress;

  /// The church milestones («محطات تاريخية», [Sections.milestones]) are also
  /// listed on the About page as «محطات الكنيسة» (ADR-052). Default on; the
  /// Home "Our story" block keeps its own home-blocks switch.
  final bool aboutMilestones;

  /// Per-collection default image display style (ADR-023; keys:
  /// [ImageStyles.collections], values: [ImageStyles.all]). Missing = built-in default.
  final Map<String, String> imageStyles;

  /// Home "verse of the day" mode / fixed verse (on/off is [Sections.dailyVerse]).
  /// Missing = daily rotation.
  final DailyVerseConfig dailyVerse;

  /// Occasion themes: automatic switching, schedule, Easter, colour edits
  /// (ADR-025). Missing = manual ([theme] always applies).
  final OccasionConfig occasions;


  /// Error reports to Sentry (ADR-034). Default on; off = nothing is sent
  /// from the web or Android app (no personal data is sent either way).
  final bool errorReporting;

  /// Whether the English version of the site and English fields in admin
  /// editors are enabled (P2-27b). Default on; missing = on.
  final bool englishEnabled;

  /// Today layer (ADR-039 / ADR-040): Coptic date strip, liturgical day,
  /// top event card, live banner. Top-level keys of this document, edited by
  /// /admin → "Today & live stream" (never written by [toMap]).
  final TodaySettings today;

  /// Admin church events of the day (`dayEvents`, ADR-040; never written by
  /// [toMap]).
  final List<DayEvent> dayEvents;

  /// Admin-defined venues (halls) and audiences for programme details
  /// (`venues` / `audiences`, ADR-041; never written by [toMap]).
  final ProgramOptions programOptions;

  /// Season verse sets for "verse of the day" (`seasonVerses`, ADR-042;
  /// never written by [toMap]).
  final SeasonVerses seasonVerses;

  /// The applied season preset with the values it replaced
  /// (`seasonPreset`, ADR-042; null = none; never written by [toMap]).
  final SeasonPreset? seasonPreset;

  /// The wedding choice of hall-booking requests is hidden on the contact
  /// form (`weddingBookingOff`, ADR-042 season preset; default false).
  final bool weddingBookingOff;

  /// App install banner settings (ADR-057). Never written by [toMap].
  final InstallSettings install;

  /// Push notifications settings (ADR-057). Never written by [toMap].
  final PushSettings pushSettings;

  /// Admin notification types templates & times (ADR-059). Never written by [toMap].
  final List<String> notifyTypes;

  /// Active reminder sources: 'lit', 'mtg', 'day' (ADR-059). Never written by [toMap].
  final String reminderSources;

  /// Runtime overlay flag: true when [effectiveAt] disabled `Sections.meetings`
  /// specifically due to a staged `hideMeetings` preset (not a manual toggle).
  final bool meetingsHiddenByPreset;

  const FeatureSettings({
    this.sections = const {},
    this.homeOrder = HomeBlocks.defaultOrder,
    this.homeHidden = const {},
    this.heroTitleAr = '',
    this.heroTitleEn = '',
    this.heroSubtitleAr = '',
    this.heroSubtitleEn = '',
    this.bannerEnabled = false,
    this.bannerAr = '',
    this.bannerEn = '',
    this.bannerLink = '',
    this.theme = ThemePresets.goldenHour,
    this.pageHeaders = const {},
    this.footer = const FooterConfig(),
    this.heroMotion = true,
    this.heroSeasonTint = true,
    this.heroShowAddress = false,
    this.aboutMilestones = true,
    this.imageStyles = const {},
    this.dailyVerse = DailyVerseConfig.defaults,
    this.occasions = OccasionConfig.defaults,
    this.errorReporting = true,
    this.englishEnabled = true,
    this.today = TodaySettings.defaults,
    this.dayEvents = const [],
    this.programOptions = ProgramOptions.defaults,
    this.seasonVerses = SeasonVerses.none,
    this.seasonPreset,
    this.weddingBookingOff = false,
    this.install = InstallSettings.defaults,
    this.pushSettings = PushSettings.defaults,
    this.notifyTypes = const [],
    this.reminderSources = 'lit,mtg,day',
    this.meetingsHiddenByPreset = false,
  });

  /// Everything on: used before the doc loads and when it does not exist.
  static const defaults = FeatureSettings();

  factory FeatureSettings.fromMap(Map<String, dynamic>? m) {
    if (m == null || m.isEmpty) return defaults;
    final rawSections = m['sections'];
    final sections = <String, bool>{};
    if (rawSections is Map) {
      rawSections.forEach((k, v) {
        final b = _bool(v);
        if (b != null) sections[k.toString()] = b;
      });
    }
    final rawOrder = m['homeOrder'];
    final rawHidden = m['homeHidden'];
    final theme = _str(m['theme']);
    final rawNotifyTypes = m['notifyTypes'];
    final notifyTypes = rawNotifyTypes is List
        ? rawNotifyTypes.map((e) => e.toString()).take(6).toList()
        : const <String>[];
    final rawReminderSources = m['reminderSources'];
    final reminderSources = rawReminderSources is String ? rawReminderSources : 'lit,mtg,day';
    return FeatureSettings(
      sections: sections,
      homeOrder: normalizeHomeOrder(rawOrder is List ? rawOrder.map((e) => e.toString()).toList() : const []),
      homeHidden: rawHidden is List
          ? rawHidden.map((e) => e.toString()).where(HomeBlocks.defaultOrder.contains).toSet()
          : const {},
      heroTitleAr: _str(m['heroTitleAr']),
      heroTitleEn: _str(m['heroTitleEn']),
      heroSubtitleAr: _str(m['heroSubtitleAr']),
      heroSubtitleEn: _str(m['heroSubtitleEn']),
      bannerEnabled: _bool(m['bannerEnabled']) ?? false,
      bannerAr: _str(m['bannerAr']),
      bannerEn: _str(m['bannerEn']),
      bannerLink: _str(m['bannerLink']),
      // `burgundy` (the default before ADR-025) and unknown keys read as Golden hour.
      theme: ThemePresets.normalize(theme),
      pageHeaders: _pageHeaders(m['pageHeaders']),
      footer: FooterConfig.fromMap(m['footer']),
      heroMotion: _bool(m['heroMotion']) ?? true,
      heroSeasonTint: _bool(m['heroSeasonTint']) ?? true,
      heroShowAddress: _bool(m['heroShowAddress']) ?? false,
      aboutMilestones: _bool(m['aboutMilestones']) ?? true,
      imageStyles: parseImageStyles(m['imageStyles']),
      dailyVerse: DailyVerseConfig.fromMap(m['dailyVerse']),
      occasions: OccasionConfig.fromMap(m['occasions'], m['themeColors']),
      errorReporting: _bool(m['errorReporting']) ?? true,
      englishEnabled: _bool(m['englishEnabled']) ?? true,
      today: TodaySettings.fromMap(m),
      dayEvents: DayEvent.listFrom(m['dayEvents']),
      programOptions: ProgramOptions.fromMap(m),
      seasonVerses: SeasonVerses.fromList(m['seasonVerses']),
      seasonPreset: SeasonPreset.fromMap(m['seasonPreset']),
      weddingBookingOff: _bool(m['weddingBookingOff']) ?? false,
      install: InstallSettings.fromMap(m),
      pushSettings: PushSettings.fromMap(m),
      notifyTypes: notifyTypes,
      reminderSources: reminderSources,
    );
  }

  FeatureSettings copyWith({
    Map<String, bool>? sections,
    List<String>? homeOrder,
    Set<String>? homeHidden,
    String? heroTitleAr,
    String? heroTitleEn,
    String? heroSubtitleAr,
    String? heroSubtitleEn,
    bool? bannerEnabled,
    String? bannerAr,
    String? bannerEn,
    String? bannerLink,
    String? theme,
    Map<String, PageCustom>? pageHeaders,
    FooterConfig? footer,
    bool? heroMotion,
    bool? heroSeasonTint,
    bool? heroShowAddress,
    bool? aboutMilestones,
    Map<String, String>? imageStyles,
    DailyVerseConfig? dailyVerse,
    OccasionConfig? occasions,
    bool? errorReporting,
    bool? englishEnabled,
    InstallSettings? install,
    PushSettings? pushSettings,
    List<String>? notifyTypes,
    String? reminderSources,
    TodaySettings? today,
    bool? weddingBookingOff,
    bool? meetingsHiddenByPreset,
  }) =>
      FeatureSettings(
        sections: sections ?? this.sections,
        homeOrder: homeOrder ?? this.homeOrder,
        homeHidden: homeHidden ?? this.homeHidden,
        heroTitleAr: heroTitleAr ?? this.heroTitleAr,
        heroTitleEn: heroTitleEn ?? this.heroTitleEn,
        heroSubtitleAr: heroSubtitleAr ?? this.heroSubtitleAr,
        heroSubtitleEn: heroSubtitleEn ?? this.heroSubtitleEn,
        bannerEnabled: bannerEnabled ?? this.bannerEnabled,
        bannerAr: bannerAr ?? this.bannerAr,
        bannerEn: bannerEn ?? this.bannerEn,
        bannerLink: bannerLink ?? this.bannerLink,
        theme: theme ?? this.theme,
        pageHeaders: pageHeaders ?? this.pageHeaders,
        footer: footer ?? this.footer,
        heroMotion: heroMotion ?? this.heroMotion,
        heroSeasonTint: heroSeasonTint ?? this.heroSeasonTint,
        heroShowAddress: heroShowAddress ?? this.heroShowAddress,
        aboutMilestones: aboutMilestones ?? this.aboutMilestones,
        imageStyles: imageStyles ?? this.imageStyles,
        dailyVerse: dailyVerse ?? this.dailyVerse,
        occasions: occasions ?? this.occasions,
        errorReporting: errorReporting ?? this.errorReporting,
        englishEnabled: englishEnabled ?? this.englishEnabled,
        today: today ?? this.today,
        dayEvents: dayEvents,
        programOptions: programOptions,
        seasonVerses: seasonVerses,
        seasonPreset: seasonPreset,
        weddingBookingOff: weddingBookingOff ?? this.weddingBookingOff,
        install: install ?? this.install,
        pushSettings: pushSettings ?? this.pushSettings,
        notifyTypes: notifyTypes ?? this.notifyTypes,
        reminderSources: reminderSources ?? this.reminderSources,
        meetingsHiddenByPreset: meetingsHiddenByPreset ?? this.meetingsHiddenByPreset,
      );

  /// Returns a copy with [preset] replacing [seasonPreset], preserving all
  /// non-serialized fields such as [today], [dayEvents], and [programOptions].
  FeatureSettings withSeasonPreset(SeasonPreset? preset) => FeatureSettings(
        sections: sections,
        homeOrder: homeOrder,
        homeHidden: homeHidden,
        heroTitleAr: heroTitleAr,
        heroTitleEn: heroTitleEn,
        heroSubtitleAr: heroSubtitleAr,
        heroSubtitleEn: heroSubtitleEn,
        bannerEnabled: bannerEnabled,
        bannerAr: bannerAr,
        bannerEn: bannerEn,
        bannerLink: bannerLink,
        theme: theme,
        pageHeaders: pageHeaders,
        footer: footer,
        heroMotion: heroMotion,
        heroSeasonTint: heroSeasonTint,
        heroShowAddress: heroShowAddress,
        aboutMilestones: aboutMilestones,
        imageStyles: imageStyles,
        dailyVerse: dailyVerse,
        occasions: occasions,
        errorReporting: errorReporting,
        englishEnabled: englishEnabled,
        today: today,
        dayEvents: dayEvents,
        programOptions: programOptions,
        seasonVerses: seasonVerses,
        seasonPreset: preset,
        weddingBookingOff: weddingBookingOff,
        install: install,
        pushSettings: pushSettings,
        notifyTypes: notifyTypes,
        reminderSources: reminderSources,
        meetingsHiddenByPreset: preset == null ? false : meetingsHiddenByPreset,
      );

  /// Returns a copy with [seasonPreset] cleared, also restoring saved baseline
  /// fields for legacy non-staged presets (matching `planRestore`, including
  /// `liveUrl`/`liveEndsAt` even when stored `today.liveUrl` is empty) while
  /// preserving non-serialized fields such as [today], [dayEvents], and
  /// [programOptions].
  FeatureSettings withClearedSeasonPreset() {
    final p = seasonPreset;
    if (p == null) return this;
    return (p.isStaged ? this : _legacyRestored(p, restoreEmptyLive: true)).withSeasonPreset(null);
  }

  /// What visitors see at [instant] (ADR-042 / ADR-133).
  ///
  /// A staged preset overlays its ticked options only inside
  /// `[startsAt, endsAt)` and leaves the stored settings untouched outside
  /// that window, so the site returns to normal at the season end with no
  /// write. A legacy pre-PR-2 preset instead wrote the live switches at
  /// apply time, so at/after its end the switches it changed read their
  /// saved previous values again. The stored values change only when an
  /// admin presses «استرجاع».
  FeatureSettings effectiveAt(DateTime instant) {
    final p = seasonPreset;
    if (p == null) return this;
    if (p.isStaged) return _stagedAt(p, instant);
    if (!p.expiredAt(instant)) return this;
    return _legacyRestored(p);
  }

  /// A staged preset's view at [instant]: the untouched baseline outside
  /// its window, the ticked options overlaid inside it.
  FeatureSettings _stagedAt(SeasonPreset p, DateTime instant) {
    if (!p.seasonRunningAt(instant)) return this;
    final stagedLive = p.has(PresetOption.live) && p.stagedLiveUrl.isNotEmpty;
    final hideMeetings = p.has(PresetOption.hideMeetings);
    final pausedByPreset = hideMeetings && (meetingsHiddenByPreset || enabled(Sections.meetings));
    return copyWith(
      sections: hideMeetings ? {...sections, Sections.meetings: false} : sections,
      theme: _stagedTheme(p),
      heroMotion: p.has(PresetOption.heroMotionOff) ? false : heroMotion,
      weddingBookingOff: p.has(PresetOption.weddingOff) ? true : weddingBookingOff,
      today: stagedLive ? _todayWithLive(today, p.stagedLiveUrl, p.stagedLiveEndsAt ?? today.liveEndsAt) : today,
      meetingsHiddenByPreset: pausedByPreset,
    );
  }

  String _stagedTheme(SeasonPreset p) {
    if (!p.has(PresetOption.theme)) return theme;
    return occasions.themeForSeason(p.seasonKey) ?? theme;
  }

  /// A legacy preset's view once expired or cleared: every ticked switch reads
  /// its saved previous value again (ADR-042).
  FeatureSettings _legacyRestored(SeasonPreset p, {bool restoreEmptyLive = false}) {
    return copyWith(
      sections: _restoredSections(p),
      // An empty previous theme (none stored before) = the default, as
      // planRestore writes it (Sentry review on PR #37).
      theme: p.has(PresetOption.theme) ? ThemePresets.normalize(p.prevString(PresetPrev.theme)) : theme,
      heroMotion: p.has(PresetOption.heroMotionOff) ? (p.prevBool(PresetPrev.heroMotion) ?? true) : heroMotion,
      weddingBookingOff:
          p.has(PresetOption.weddingOff) ? (p.prevBool(PresetPrev.weddingBookingOff) ?? false) : weddingBookingOff,
      today: _restoredToday(p, today, restoreEmptyLive: restoreEmptyLive),
      meetingsHiddenByPreset: false,
    );
  }

  Map<String, bool> _restoredSections(SeasonPreset p) {
    if (!p.has(PresetOption.hideMeetings)) return sections;
    return {...sections, Sections.meetings: p.prevBool(PresetPrev.meetings) ?? true};
  }

  bool enabled(String section) => sections[section] ?? true;

  /// Whether `Sections.meetings` is currently hidden strictly by an active
  /// `hideMeetings` [SeasonPreset] rather than a manual section toggle.
  bool isMeetingsPausedByPresetAt(DateTime instant) {
    if (enabled(Sections.meetings)) return false;
    if (meetingsHiddenByPreset) return true;
    final p = seasonPreset;
    if (p == null || p.isStaged || !p.has(PresetOption.hideMeetings)) return false;
    if (!p.seasonRunningAt(instant)) return false;
    return p.prevBool(PresetPrev.meetings) ?? true;
  }

  /// Admin overrides for [pageKey] (one of [CustomizablePages.all]).
  PageCustom pageHeader(String pageKey) => pageHeaders[pageKey] ?? PageCustom.empty;

  /// Optional item images are shown (admin switch `media`, default on).
  bool get showImages => enabled(Sections.media);

  /// Whether a home block is shown (not hidden, its section on, and for the
  /// banner: switched on with some text).
  bool showHomeBlock(String block) {
    if (homeHidden.contains(block)) return false;
    final req = HomeBlocks.requires[block];
    if (req != null && !enabled(req)) return false;
    if (block == HomeBlocks.banner) return bannerEnabled && (bannerAr.trim().isNotEmpty || bannerEn.trim().isNotEmpty);
    return true;
  }

  /// The About page lists the milestones (section on and [aboutMilestones]).
  bool get showAboutMilestones => enabled(Sections.milestones) && aboutMilestones;

  /// Home blocks to render, in order.
  List<String> get visibleHomeBlocks => homeOrder.where(showHomeBlock).toList();

  /// Whether a public route (or one of its detail sub-routes, such as
  /// `/church-education/<id>`) is available. Unknown routes are always allowed.
  bool routeEnabled(String path) {
    final p = _normalizePath(path);
    if (p == '/notifications' || p.startsWith('/notifications/')) return pushSettings.enabled;
    if (p == '/about') {
      return enabled(Sections.history) ||
          enabled(Sections.saints) ||
          enabled(Sections.priests) ||
          enabled(Sections.departedPriests) ||
          showAboutMilestones;
    }
    final sections = sectionsForPath(p);
    if (sections == null) return true;
    return sections.any(enabled);
  }

  /// Image display style for an item of [collection] (its own [itemStyle]
  /// wins over the section default).
  String imageStyleFor(String collection, String itemStyle) =>
      ImageStyles.resolve(collection, itemStyle: itemStyle, sectionStyle: imageStyles[collection]);

  /// The theme in force on the Cairo calendar day [cairoDay] while the
  /// seasons [activeSeasonKeys] are active (ADR-043 precedence on
  /// [OccasionConfig]).
  ThemeResolution themeOn(DateTime cairoDay, {Iterable<String> activeSeasonKeys = const []}) =>
      occasions.resolve(theme, cairoDay, activeSeasonKeys: activeSeasonKeys);

  int get disabledCount => Sections.all.where((s) => !enabled(s)).length;
}

/// Public routes and the sections that keep them alive (any one enabled).
const routeSections = <String, List<String>>{
  '/mass-schedule': [Sections.schedule],
  '/church-education': [Sections.meetings],
  '/church-activities': [Sections.activities],
  '/public-services': [Sections.services],
  '/donations': [Sections.customPages],
  '/about': [Sections.history, Sections.saints, Sections.priests, Sections.departedPriests, Sections.milestones],
  '/contact': [Sections.contactInfo, Sections.socials, Sections.contactForm],
  '/ask': [Sections.assistant],
  '/news': [Sections.alerts],
  '/search': [
    Sections.schedule,
    Sections.meetings,
    Sections.activities,
    Sections.services,
    Sections.priests,
    Sections.departedPriests,
    Sections.saints,
    Sections.milestones,
    Sections.alerts,
    Sections.contactInfo,
    Sections.history,
    Sections.customSections,
    Sections.customPages,
  ],
  // Admin-defined content (ADR-027): `/section/<slug>` and `/page/<slug>`
  // follow their top-level entry (prefix-aware `sectionsForPath`).
  '/section': [Sections.customSections],
  '/page': [Sections.customPages],
};

/// Detail sub-routes under `/about` and the sections that keep them alive.
const aboutSubRouteSections = <String, List<String>>{
  'priests': [Sections.priests, Sections.departedPriests],
  'saints': [Sections.saints],
  'milestones': [Sections.milestones],
};

/// Sections behind [path] (any one enabled keeps it alive), or null for a
/// route no section controls. Prefix-aware: `/church-education/<id>` is gated like
/// `/church-education`, `/about/priests/<id>` by the (serving or departed) priests
/// sections, `/about/saints/<id>` by saints and `/about/milestones/<id>` by
/// milestones; any other sub-path follows its top-level page.
List<String>? sectionsForPath(String path) {
  final p = _normalizePath(path);
  final exact = routeSections[p];
  if (exact != null) return exact;
  final parts = p.split('/'); // ['', top, sub, ...]
  if (parts.length < 3 || parts.first.isNotEmpty) return null;
  if (parts[1] == 'about') {
    final sub = aboutSubRouteSections[parts[2]];
    if (sub != null) return sub;
  }
  return routeSections['/${parts[1]}'];
}

String _normalizePath(String p) {
  var out = p;
  final hashIdx = out.indexOf('#');
  if (hashIdx >= 0) out = out.substring(0, hashIdx);
  final qIdx = out.indexOf('?');
  if (qIdx >= 0) out = out.substring(0, qIdx);
  while (out.length > 1 && out.endsWith('/')) {
    out = out.substring(0, out.length - 1);
  }
  return out;
}

/// Known blocks only, no duplicates; blocks missing from [order] are appended
/// in default order (so a new block added later still shows up).
List<String> normalizeHomeOrder(List<String> order) {
  final out = <String>[];
  for (final b in order) {
    if (HomeBlocks.defaultOrder.contains(b) && !out.contains(b)) out.add(b);
  }
  for (final b in HomeBlocks.defaultOrder) {
    if (!out.contains(b)) out.add(b);
  }
  return out;
}

/// Content items that can be hidden from the public without deleting them.
abstract class Hideable {
  bool get visible;
  int get order;
}

/// Visible items only, stably sorted by `order` (ties keep their input order).
List<T> publicItems<T extends Hideable>(Iterable<T> items) {
  final indexed = items.where((e) => e.visible).toList().asMap().entries.toList()
    ..sort((a, b) {
      final o = a.value.order.compareTo(b.value.order);
      return o != 0 ? o : a.key.compareTo(b.key);
    });
  return [for (final e in indexed) e.value];
}



