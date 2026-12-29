// Deferred-only admin serialization and copy extensions for eager domain
// models. Keeping these methods outside eager class prototypes lets dart2js
// omit them from the initial `main.dart.js` bundle.

import 'daily_verse.dart';
import 'features.dart';
import 'image_style.dart';
import 'media.dart';
import 'occasion_theme.dart';
import 'season_preset.dart';
import 'today.dart';

extension PageCustomAdminSerialization on PageCustom {
  Map<String, dynamic> toMap() => {
        'titleAr': titleAr,
        'titleEn': titleEn,
        'subtitleAr': subtitleAr,
        'subtitleEn': subtitleEn,
        'introAr': introAr,
        'introEn': introEn,
      };
}

extension FooterConfigAdminSerialization on FooterConfig {
  Map<String, dynamic> toMap() => {
        'showPhones': showPhones,
        'showSocials': showSocials,
        'showQuickLinks': showQuickLinks,
        'noteAr': noteAr,
        'noteEn': noteEn,
      };
}

extension FeatureSettingsAdminSerialization on FeatureSettings {
  Map<String, dynamic> toMap() => {
        'sections': {for (final s in Sections.all) s: enabled(s)},
        'homeOrder': homeOrder,
        'homeHidden': homeHidden.toList()..sort(),
        'heroTitleAr': heroTitleAr,
        'heroTitleEn': heroTitleEn,
        'heroSubtitleAr': heroSubtitleAr,
        'heroSubtitleEn': heroSubtitleEn,
        'bannerEnabled': bannerEnabled,
        'bannerAr': bannerAr,
        'bannerEn': bannerEn,
        'bannerLink': bannerLink,
        'theme': ThemePresets.isFirestoreKey(theme) ? theme : ThemePresets.goldenHour,
        'pageHeaders': {
          for (final k in CustomizablePages.all)
            if (pageHeaders[k] != null && !pageHeaders[k]!.isEmpty) k: pageHeaders[k]!.toMap(),
        },
        'footer': footer.toMap(),
        'heroMotion': heroMotion,
        'heroSeasonTint': heroSeasonTint,
        'heroShowAddress': heroShowAddress,
        'aboutMilestones': aboutMilestones,
        'imageStyles': {for (final c in ImageStyles.collections) if (imageStyles[c] != null) c: imageStyles[c]},
        'dailyVerse': dailyVerse.toMap(),
        'occasions': occasions.toMap(),
        'themeColors': occasions.colorsToMap(),
        'errorReporting': errorReporting,
        'englishEnabled': englishEnabled,
      };
}

extension ThemePaletteAdminSerialization on ThemePalette {
  /// `#RRGGBB` of the keys that differ from [base].
  Map<String, String> diff(ThemePalette base) => {
        for (final k in ThemePalette.keys)
          if (this[k] != base[k]) k: colorToHex(this[k]),
      };
}

extension ThemeRangeAdminSerialization on ThemeRange {
  String encode() => '$theme|$start|$end';
}

extension OccasionConfigAdminSerialization on OccasionConfig {
  Map<String, dynamic> toMap() {
    final persistableSchedule = [for (final r in schedule) if (ThemePresets.isFirestoreKey(r.theme)) r];
    return {
      'auto': auto,
      'easter': easter,
      'resurrectionDays': resurrectionDays,
      'schedule': {
        for (var i = 0; i < persistableSchedule.length && i < OccasionConfig.maxRanges; i++)
          'r${i + 1}': persistableSchedule[i].encode(),
      },
      'followSeason': followSeason,
      'seasonThemes': {
        for (final e in seasonThemes.entries)
          if (e.value != SeasonThemes.defaults[e.key] &&
              (e.value == SeasonThemes.none || ThemePresets.isFirestoreKey(e.value)))
            e.key: e.value,
      },
    };
  }

  /// `settings/features.themeColors` (its own field: its own write and
  /// rules budget).
  Map<String, dynamic> colorsToMap() => {
        for (final e in custom.entries)
          if (e.value.isNotEmpty && ThemePresets.isFirestoreKey(e.key))
            e.key: [for (final k in ThemePalette.keys) e.value[k] ?? ''].join('|'),
      };

  OccasionConfig copyWith({
    bool? auto,
    bool? easter,
    int? resurrectionDays,
    List<ThemeRange>? schedule,
    Map<String, Map<String, String>>? custom,
    bool? followSeason,
    Map<String, String>? seasonThemes,
  }) =>
      OccasionConfig(
        auto: auto ?? this.auto,
        easter: easter ?? this.easter,
        resurrectionDays: resurrectionDays ?? this.resurrectionDays,
        schedule: schedule ?? this.schedule,
        custom: custom ?? this.custom,
        followSeason: followSeason ?? this.followSeason,
        seasonThemes: seasonThemes ?? this.seasonThemes,
      );

  /// The config with each preset's colour edits replaced by the corrected
  /// (readable) colours that differ from the preset — what is saved.
  OccasionConfig withReadableCustom() => copyWith(custom: {
        for (final k in custom.keys)
          if (paletteFor(k).diff(ThemePresets.palettes[k]!) case final d when d.isNotEmpty) k: d,
      });
}

extension DailyVerseConfigAdminSerialization on DailyVerseConfig {
  /// The English keys are written only when set, so a verse without English
  /// keeps the stored shape of before ADR-047.
  Map<String, dynamic> toMap() => {
        'mode': mode,
        'textAr': textAr,
        'refAr': refAr,
        if (textEn.isNotEmpty) 'textEn': textEn,
        if (refEn.isNotEmpty) 'refEn': refEn,
      };

  DailyVerseConfig copyWith({String? mode, String? textAr, String? refAr, String? textEn, String? refEn}) =>
      DailyVerseConfig(
        mode: mode ?? this.mode,
        textAr: textAr ?? this.textAr,
        refAr: refAr ?? this.refAr,
        textEn: textEn ?? this.textEn,
        refEn: refEn ?? this.refEn,
      );
}

extension SeasonPresetAdminSerialization on SeasonPreset {
  Map<String, dynamic> toMap() => {
        'seasonId': seasonId,
        'seasonKey': seasonKey,
        'appliedAt': appliedAt,
        if (startsAt != null) 'startsAt': startsAt,
        'endsAt': endsAt,
        'options': options,
        'previous': previous,
        // `{}` when nothing is staged (firestore.rules allows it); legacy
        // presets omit the key entirely.
        if (isStaged)
          'staged': {
            if (stagedLiveUrl.isNotEmpty) 'liveUrl': stagedLiveUrl,
            if (stagedLiveEndsAt != null) 'liveEndsAt': stagedLiveEndsAt,
          },
      };
}

extension MediaImageAdminSerialization on MediaImage {
  Map<String, dynamic> toMap() => {
        'source': source,
        if (url.isNotEmpty) 'url': url,
        if (mediaId.isNotEmpty) 'mediaId': mediaId,
        if (alt.isNotEmpty) 'alt': alt,
        if (w != null) 'w': w,
        if (h != null) 'h': h,
      };

  MediaImage copyWith({String? url, String? alt}) =>
      MediaImage(source: source, url: url ?? this.url, mediaId: mediaId, alt: alt ?? this.alt, w: w, h: h);
}

extension SynaxariumDataAdminSerialization on SynaxariumData {
  Map<String, dynamic> toMap() => {
        'source': 'api.katameros.app',
        'fetchedAt': ?fetchedAt?.toIso8601String(),
        'days': {for (final e in days.entries) e.key: e.value.toMap()},
      };
}
