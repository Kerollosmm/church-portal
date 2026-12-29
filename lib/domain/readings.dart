import 'coptic_calendar.dart';
import 'rules.dart' show toWesternDigits;

export 'bidi.dart' show formatBidiScriptureRef;

enum ReadingSpacing { paragraph, line }

class ReadingVerse {
  final String? number;
  final String text;
  const ReadingVerse({this.number, required this.text});
  factory ReadingVerse.fromJson(Map<String, dynamic> json) {
    final n = _cleanApiText(json['number']?.toString());
    return ReadingVerse(number: n.isEmpty ? null : n, text: _cleanApiText(json['text']));
  }
  Map<String, dynamic> toJson() => {if (number != null && number!.isNotEmpty) 'number': number, 'text': text};
}

final RegExp _inlineVerseRe = RegExp(r'(?:^|\s)(?:\(([0-9٠-٩]{1,3})\)|\[([0-9٠-٩]{1,3})\])\s*');

String formatVerseNumber(String number, {required bool arabic}) => toWesternDigits(number.trim());

ReadingVerse? _verseAt(String raw, List<RegExpMatch> matches, int i) {
  final m = matches[i];
  final body = raw.substring(m.end, i + 1 < matches.length ? matches[i + 1].start : raw.length).trim();
  if (body.isEmpty) return null;
  final numStr = (m.group(1) ?? m.group(2) ?? '').trim();
  return ReadingVerse(number: numStr.isEmpty ? null : numStr, text: body);
}

List<ReadingVerse> _parseInlineVerses(String raw, List<RegExpMatch> matches) {
  final lead = raw.substring(0, matches.first.start).trim();
  return [if (lead.isNotEmpty) ReadingVerse(text: lead), ...Iterable<int>.generate(matches.length).map((i) => _verseAt(raw, matches, i)).nonNulls];
}

List<ReadingVerse> parseReadingVerses(ReadingItem item, {required bool isAr}) {
  if (item.verses.isNotEmpty && (isAr || item.textEn.isEmpty)) return item.verses;
  final raw = item.text(isAr).trim();
  if (raw.isEmpty) return const [];
  final matches = _inlineVerseRe.allMatches(raw).toList();
  final inline = matches.length >= 2 ? _parseInlineVerses(raw, matches) : const <ReadingVerse>[];
  if (inline.isNotEmpty) return List.unmodifiable(inline);
  return List.unmodifiable(raw.split(RegExp(r'\n+')).map((l) => l.trim()).where((l) => l.isNotEmpty).map((t) => ReadingVerse(text: t)));
}

/// English Bible book names (1..66) matching `tool/fetch_readings.js`
/// ("refs-only" policy: Arabic Van Dyck text + English references).
const Map<int, String> bibleBooksEn = {
  1: 'Genesis',
  2: 'Exodus',
  3: 'Leviticus',
  4: 'Numbers',
  5: 'Deuteronomy',
  6: 'Joshua',
  7: 'Judges',
  8: 'Ruth',
  9: '1 Samuel',
  10: '2 Samuel',
  11: '1 Kings',
  12: '2 Kings',
  13: '1 Chronicles',
  14: '2 Chronicles',
  15: 'Ezra',
  16: 'Nehemiah',
  17: 'Esther',
  18: 'Job',
  19: 'Psalms',
  20: 'Proverbs',
  21: 'Ecclesiastes',
  22: 'Song of Solomon',
  23: 'Isaiah',
  24: 'Jeremiah',
  25: 'Lamentations',
  26: 'Ezekiel',
  27: 'Daniel',
  28: 'Hosea',
  29: 'Joel',
  30: 'Amos',
  31: 'Obadiah',
  32: 'Jonah',
  33: 'Micah',
  34: 'Nahum',
  35: 'Habakkuk',
  36: 'Zephaniah',
  37: 'Haggai',
  38: 'Zechariah',
  39: 'Malachi',
  40: 'Matthew',
  41: 'Mark',
  42: 'Luke',
  43: 'John',
  44: 'Acts',
  45: 'Romans',
  46: '1 Corinthians',
  47: '2 Corinthians',
  48: 'Galatians',
  49: 'Ephesians',
  50: 'Philippians',
  51: 'Colossians',
  52: '1 Thessalonians',
  53: '2 Thessalonians',
  54: '1 Timothy',
  55: '2 Timothy',
  56: 'Titus',
  57: 'Philemon',
  58: 'Hebrews',
  59: 'James',
  60: '1 Peter',
  61: '2 Peter',
  62: '1 John',
  63: '2 John',
  64: '3 John',
  65: 'Jude',
  66: 'Revelation',
};

/// Converts `YYYY-MM-DD` to `dd-MM-yyyy` for `api.katameros.app/readings/gregorian`.
String formatKatamerosApiDate(String dateIso) {
  final parts = dateIso.trim().split('-');
  if (parts.length != 3) return dateIso;
  return '${parts[2]}-${parts[1]}-${parts[0]}';
}

final RegExp _wsRe = RegExp(r'\s+');
final RegExp _htmlTagRe = RegExp(r'<[^>]+>');
final RegExp _tashkeelRe = RegExp(r'[\u064B-\u065F\u0670]');
final RegExp _vespersRe = RegExp(r'عشية|vespers', caseSensitive: false);
final RegExp _matinsRe = RegExp(r'باكر|matins', caseSensitive: false);
final RegExp _liturgyRe = RegExp(r'قداس|liturgy', caseSensitive: false);
final RegExp _lakkanRe = RegExp(r'لقان|lakk?an', caseSensitive: false);
final RegExp _funeralRe = RegExp(r'جناز|funeral', caseSensitive: false);
final RegExp _paschaRe = RegExp(r'بصخ[ةه]|pascha', caseSensitive: false);
final RegExp _hourHintRe = RegExp(r'ساع[ةه]|بصخ[ةه]|pascha|hour', caseSensitive: false);
final RegExp _nightHintRe = RegExp(r'ليل[ةه]?|مساء|مسائ|night|eve', caseSensitive: false);
final RegExp _dayHintRe = RegExp(r'يوم|نهار|صباح|day', caseSensitive: false);
final RegExp _eleventhHourRe = RegExp(r'الحادي[ةه]\s*عشر[ةه]?|(?<![0-9٠-٩])(?:11(?:th)?|١١)(?![0-9٠-٩])|eleventh', caseSensitive: false);
final RegExp _twelfthHourRe = RegExp(r'الثاني[ةه]\s*عشر[ةه]?|(?<![0-9٠-٩])(?:12(?:th)?|١٢)(?![0-9٠-٩])|twelfth', caseSensitive: false);
final RegExp _firstHourRe = RegExp(r'الأولى|الاولى|الأول|الاول|أولى|اولى|(?<![0-9٠-٩])(?:1(?:st)?|١)(?![0-9٠-٩])|first', caseSensitive: false);
final RegExp _thirdHourRe = RegExp(r'الثالث[ةه]|ثالث[ةه]|(?<![0-9٠-٩])(?:3(?:rd)?|٣)(?![0-9٠-٩])|third', caseSensitive: false);
final RegExp _sixthHourRe = RegExp(r'السادس[ةه]|سادس[ةه]|(?<![0-9٠-٩])(?:6(?:th)?|٦)(?![0-9٠-٩])|sixth', caseSensitive: false);
final RegExp _ninthHourRe = RegExp(r'التاسع[ةه]|تاسع[ةه]|(?<![0-9٠-٩])(?:9(?:th)?|٩)(?![0-9٠-٩])|ninth', caseSensitive: false);
final RegExp _psalmGospelRe = RegExp(r'مزمور.*إنجيل|psalm.*gospel', caseSensitive: false);
final RegExp _paulineRe = RegExp(r'بولس|pauline', caseSensitive: false);
final RegExp _catholicRe = RegExp(r'كاثوليكون|catholic', caseSensitive: false);
final RegExp _actsRe = RegExp(r'ابرك|إبرك|acts', caseSensitive: false);
final RegExp _synaxarRe = RegExp(r'سنكسار|synaxar', caseSensitive: false);
final RegExp _prophecyRe = RegExp(r'نبو[ةه]|نبوات|prophec', caseSensitive: false);

final Set<String> _otProphecyBooksEn = {
  for (var id = 1; id <= 39; id++)
    if (id != 19 && bibleBooksEn.containsKey(id)) bibleBooksEn[id]!,
};

String _stripTashkeel(String s) => s.replaceAll(_tashkeelRe, '');

bool _isGenericOtherTitle(String s) => s.trim().toLowerCase() == 'other';

bool _isGenericReadingTitle(String s) => s.trim().toLowerCase() == 'reading';

bool _isOldTestamentProphecyRef(String refEn) {
  final trimmed = refEn.trim();
  if (trimmed.isEmpty) return false;
  final firstPassage = trimmed.split(';').first.trim();
  for (final book in _otProphecyBooksEn) {
    if (firstPassage == book || firstPassage.startsWith('$book ')) return true;
  }
  return false;
}

({String kind, String titleAr, String titleEn}) _normalizeReadingMetadata({
  required String kind,
  required String titleAr,
  required String titleEn,
  required String refEn,
  required String introAr,
}) {
  var normalizedKind = kind.trim().isEmpty ? 'other' : kind.trim();
  var normalizedTitleAr = titleAr.trim();
  var normalizedTitleEn = titleEn.trim();

  final isProphecy = normalizedKind == 'prophecy' ||
      (normalizedKind == 'other' &&
          (_prophecyRe.hasMatch(_stripTashkeel(normalizedTitleAr)) ||
              ((normalizedTitleAr.isEmpty || _isGenericReadingTitle(normalizedTitleAr)) &&
                  (_prophecyRe.hasMatch(_stripTashkeel(introAr)) || _isOldTestamentProphecyRef(refEn)))));

  if (isProphecy) {
    normalizedKind = 'prophecy';
    if (normalizedTitleAr.isEmpty || _isGenericReadingTitle(normalizedTitleAr)) {
      normalizedTitleAr = 'النبوة';
    }
    if (normalizedTitleEn.isEmpty || _isGenericReadingTitle(normalizedTitleEn)) {
      normalizedTitleEn = 'Prophecy';
    }
  } else if (normalizedKind == 'other' &&
      (normalizedTitleAr.isEmpty || _isGenericReadingTitle(normalizedTitleAr))) {
    normalizedTitleAr = 'قراءة';
    if (normalizedTitleEn.isEmpty) {
      normalizedTitleEn = 'Reading';
    }
  }

  return (kind: normalizedKind, titleAr: normalizedTitleAr, titleEn: normalizedTitleEn);
}

String? _paschaHourLabelEn(String normalizedTitle) {
  if (_eleventhHourRe.hasMatch(normalizedTitle)) return 'Eleventh Hour';
  if (_twelfthHourRe.hasMatch(normalizedTitle)) return 'Twelfth Hour';
  if (_firstHourRe.hasMatch(normalizedTitle)) return 'First Hour';
  if (_thirdHourRe.hasMatch(normalizedTitle)) return 'Third Hour';
  if (_sixthHourRe.hasMatch(normalizedTitle)) return 'Sixth Hour';
  if (_ninthHourRe.hasMatch(normalizedTitle)) return 'Ninth Hour';
  return null;
}

({String key, String titleEn}) _classifySection(String titleAr, {int? sectionId}) {
  final normalized = _stripTashkeel(titleAr);
  if (sectionId == 1 || _vespersRe.hasMatch(normalized)) {
    return (key: 'vespers', titleEn: 'Vespers');
  }
  if (sectionId == 2 || _matinsRe.hasMatch(normalized)) {
    return (key: 'matins', titleEn: 'Matins');
  }
  if (sectionId != 3 && _lakkanRe.hasMatch(normalized)) {
    return (key: 'lakkan', titleEn: 'Lakkan');
  }
  if (sectionId != 3 && _funeralRe.hasMatch(normalized)) {
    return (key: 'funeral', titleEn: 'General Funeral');
  }
  if (sectionId == 3 || _liturgyRe.hasMatch(normalized)) {
    return (key: 'liturgy', titleEn: 'Liturgy');
  }
  if (_lakkanRe.hasMatch(normalized)) {
    return (key: 'lakkan', titleEn: 'Lakkan');
  }
  if (_funeralRe.hasMatch(normalized)) {
    return (key: 'funeral', titleEn: 'General Funeral');
  }
  if (_hourHintRe.hasMatch(normalized)) {
    final hour = _paschaHourLabelEn(normalized);
    final isNight = _nightHintRe.hasMatch(normalized);
    final isDay = !isNight && _dayHintRe.hasMatch(normalized);
    final period = isNight ? ' (Night)' : (isDay ? ' (Day)' : '');
    if (hour != null) {
      return (key: 'pascha', titleEn: '$hour$period');
    }
    if (_paschaRe.hasMatch(normalized)) {
      return (key: 'pascha', titleEn: 'Pascha$period');
    }
    return (key: 'pascha', titleEn: '');
  }
  return (key: 'other', titleEn: '');
}

String _cleanApiText(dynamic value) => value is String ? value.replaceAll(_wsRe, ' ').trim() : '';

String _stripApiHtml(dynamic value) =>
    value is String ? value.replaceAll(_htmlTagRe, ' ').replaceAll(_wsRe, ' ').trim() : '';

int? _asInt(dynamic value) => value is int ? value : int.tryParse('${value ?? ''}');

Map<String, dynamic> _asStringMap(dynamic value) {
  if (value is Map<String, dynamic>) return value;
  if (value is Map) return Map<String, dynamic>.from(value);
  return const {};
}

/// Domain models for Katameros daily readings (ADR-058 / PR B §3.5).
///
/// Pure Dart model representing the day's readings loaded from static Hosting
/// JSON `/data/readings/<YYYY-MM-DD>.json` or live `api.katameros.app`.
/// Tolerant parser handles missing sections or unexpected reading kinds gracefully.
class DayReadings {
  final String date;
  final String coptic;
  final String titleAr;
  final String titleEn;
  final List<ReadingsSection> sections;
  final String source;
  final String bibleAr;
  final String bibleEn;

  const DayReadings({
    required this.date,
    required this.coptic,
    required this.titleAr,
    required this.titleEn,
    required this.sections,
    required this.source,
    required this.bibleAr,
    required this.bibleEn,
  });

  /// The Liturgy Gospel reading if present (used for daily notification summary:
  /// «قراءات اليوم — {feast}» / «إنجيل القداس: {ref}»).
  ReadingItem? get liturgyGospel {
    for (final sec in sections) {
      if (sec.key == 'liturgy') {
        for (final r in sec.readings) {
          if (r.kind == 'gospel') return r;
        }
      }
    }
    // Fallback: search any gospel
    for (final sec in sections) {
      for (final r in sec.readings) {
        if (r.kind == 'gospel') return r;
      }
    }
    return null;
  }

  /// Title for display in current locale.
  String title(bool isAr) {
    if (isAr) return titleAr.isNotEmpty ? titleAr : titleEn;
    return titleEn.isNotEmpty ? titleEn : titleAr;
  }

  factory DayReadings.fromJson(Map<String, dynamic> json) {
    final rawSections = json['sections'];
    final List<ReadingsSection> sectionsList = [];
    if (rawSections is List) {
      for (final s in rawSections) {
        if (s is Map<String, dynamic>) {
          sectionsList.add(ReadingsSection.fromJson(s));
        } else if (s is Map) {
          sectionsList.add(ReadingsSection.fromJson(Map<String, dynamic>.from(s)));
        }
      }
    }

    return DayReadings(
      date: json['date'] as String? ?? '',
      coptic: json['coptic'] as String? ?? '',
      titleAr: json['titleAr'] as String? ?? '',
      titleEn: json['titleEn'] as String? ?? '',
      sections: List.unmodifiable(sectionsList),
      source: json['source'] as String? ?? 'api.katameros.app',
      bibleAr: json['bibleAr'] as String? ?? 'Van Dyck',
      bibleEn: json['bibleEn'] as String? ?? 'refs-only',
    );
  }

  /// Normalizes a raw `api.katameros.app/readings/gregorian/<dd-MM-yyyy>?languageId=3`
  /// response into a [DayReadings] matching `parseKatamerosDay` in `tool/fetch_readings.js`.
  factory DayReadings.fromKatamerosApi(Map<String, dynamic> raw, String dateIso) {
    final rawSections = raw['sections'] is List ? raw['sections'] as List : const [];
    final sectionsList = <ReadingsSection>[];

    for (final rawSec in rawSections) {
      final s = _asStringMap(rawSec);
      final sId = _asInt(s['id']);
      final titleAr = _cleanApiText(s['title']);
      final classified = _classifySection(titleAr, sectionId: sId);
      final key = classified.key;
      final titleEn = classified.titleEn;

      final readingsList = <ReadingItem>[];
      final rawSubs = s['subSections'] is List ? s['subSections'] as List : const [];
      for (final rawSub in rawSubs) {
        final sub = _asStringMap(rawSub);
        final subId = _asInt(sub['id']);
        final subTitle = _cleanApiText(sub['title']);
        final subReadings = sub['readings'] is List ? sub['readings'] as List : const [];

        for (final rawReading in subReadings) {
          final r = _asStringMap(rawReading);
          var kind = 'other';
          var rTitleAr = _cleanApiText(r['title']);
          var rTitleEn = 'Reading';
          final normalizedSubTitle = _stripTashkeel(subTitle);

          if (subId == 1 || _psalmGospelRe.hasMatch(normalizedSubTitle)) {
            final hasPsalm = readingsList.any((x) => x.kind == 'psalm');
            if (!hasPsalm) {
              kind = 'psalm';
              rTitleAr = 'المزمور';
              rTitleEn = 'Psalm';
            } else {
              kind = 'gospel';
              rTitleAr = 'الإنجيل';
              rTitleEn = 'Gospel';
            }
          } else if (subId == 3 || _paulineRe.hasMatch(normalizedSubTitle)) {
            kind = 'pauline';
            rTitleAr = 'البولس';
            rTitleEn = 'Pauline Epistle';
          } else if (subId == 4 || _catholicRe.hasMatch(normalizedSubTitle)) {
            kind = 'catholic';
            rTitleAr = 'الكاثوليكون';
            rTitleEn = 'Catholic Epistle';
          } else if (subId == 5 || _actsRe.hasMatch(normalizedSubTitle)) {
            kind = 'acts';
            rTitleAr = 'الإبركسيس';
            rTitleEn = 'Acts of the Apostles';
          } else if (subId == 10 || _synaxarRe.hasMatch(normalizedSubTitle)) {
            kind = 'synaxarium';
            rTitleAr = rTitleAr.isNotEmpty ? rTitleAr : 'السنكسار';
            rTitleEn = 'Synaxarium';
          } else if (_prophecyRe.hasMatch(normalizedSubTitle)) {
            kind = 'prophecy';
            rTitleAr = rTitleAr.isNotEmpty
                ? rTitleAr
                : (subTitle.isNotEmpty ? subTitle : 'النبوة');
            rTitleEn = 'Prophecy';
          } else {
            rTitleAr = rTitleAr.isNotEmpty ? rTitleAr : subTitle;
          }

          final passages = r['passages'] is List ? r['passages'] as List : const [];
          final refArParts = <String>[];
          final refEnParts = <String>[];
          final verseTexts = <String>[];
          final structuredVerses = <ReadingVerse>[];

          for (final rawPassage in passages) {
            final p = _asStringMap(rawPassage);
            final bookAr = _cleanApiText(p['bookTranslation']);
            final bookId = _asInt(p['bookId']);
            final bookEn = (bookId != null ? bibleBooksEn[bookId] : null) ??
                (bookId == 19 ? 'Psalms' : bookAr);
            final ref = _cleanApiText(p['ref']);
            if (bookAr.isNotEmpty || ref.isNotEmpty) {
              refArParts.add('$bookAr $ref'.trim());
            }
            if (bookEn.isNotEmpty || ref.isNotEmpty) {
              refEnParts.add('$bookEn $ref'.trim());
            }
            final verses = p['verses'] is List ? p['verses'] as List : const [];
            for (final rawVerse in verses) {
              final v = _asStringMap(rawVerse);
              final vt = _cleanApiText(v['text']);
              if (vt.isEmpty) continue;
              verseTexts.add(vt);
              final vn = _cleanApiText(v['number']?.toString());
              structuredVerses.add(ReadingVerse(number: vn.isEmpty ? null : vn, text: vt));
            }
          }

          var textAr = verseTexts.join(' ');
          if (textAr.isEmpty && r['html'] != null) {
            textAr = _stripApiHtml(r['html']);
          }

          final refEn = refEnParts.join('; ');
          final introAr = _cleanApiText(r['introduction']);
          final normalizedReading = _normalizeReadingMetadata(
            kind: kind,
            titleAr: rTitleAr,
            titleEn: rTitleEn,
            refEn: refEn,
            introAr: introAr,
          );

          readingsList.add(ReadingItem(
            kind: normalizedReading.kind,
            titleAr: normalizedReading.titleAr,
            titleEn: normalizedReading.titleEn,
            refAr: refArParts.join('; '),
            refEn: refEn,
            introAr: introAr,
            introEn: '',
            textAr: textAr,
            textEn: '',
            conclusionAr: _cleanApiText(r['conclusion']),
            conclusionEn: '',
            verses: List.unmodifiable(structuredVerses),
          ));
        }
      }

      sectionsList.add(ReadingsSection(
        key: key,
        titleAr: titleAr,
        titleEn: titleEn,
        readings: List.unmodifiable(readingsList),
      ));
    }

    var coptic = _cleanApiText(raw['copticDate']);
    if (coptic.isEmpty) {
      final parts = dateIso.trim().split('-');
      if (parts.length == 3) {
        final y = int.tryParse(parts[0]);
        final m = int.tryParse(parts[1]);
        final d = int.tryParse(parts[2]);
        if (y != null && m != null && d != null) {
          final cd = CopticDate.fromGregorian(DateTime.utc(y, m, d));
          coptic = '${cd.day}/${cd.month}/${cd.year}';
        }
      }
    }

    return DayReadings(
      date: dateIso,
      coptic: coptic,
      titleAr: _cleanApiText(raw['title']),
      titleEn: '',
      sections: List.unmodifiable(sectionsList),
      source: 'api.katameros.app',
      bibleAr: 'Van Dyck',
      bibleEn: 'refs-only',
    );
  }

  Map<String, dynamic> toJson() => {
        'date': date,
        'coptic': coptic,
        'titleAr': titleAr,
        'titleEn': titleEn,
        'sections': sections.map((s) => s.toJson()).toList(),
        'source': source,
        'bibleAr': bibleAr,
        'bibleEn': bibleEn,
      };
}

class ReadingsSection {
  final String key; // vespers, matins, liturgy, pascha, lakkan, funeral, or other
  final String titleAr;
  final String titleEn;
  final List<ReadingItem> readings;

  const ReadingsSection({
    required this.key,
    required this.titleAr,
    required this.titleEn,
    required this.readings,
  });

  String title(bool isAr) {
    if (isAr) return titleAr.isNotEmpty ? titleAr : titleEn;
    return titleEn.isNotEmpty ? titleEn : titleAr;
  }

  factory ReadingsSection.fromJson(Map<String, dynamic> json) {
    final rawReadings = json['readings'];
    final List<ReadingItem> items = [];
    if (rawReadings is List) {
      for (final r in rawReadings) {
        if (r is Map<String, dynamic>) {
          items.add(ReadingItem.fromJson(r));
        } else if (r is Map) {
          items.add(ReadingItem.fromJson(Map<String, dynamic>.from(r)));
        }
      }
    }

    final rawKey = (json['key'] as String? ?? 'other').trim();
    final titleAr = (json['titleAr'] as String? ?? '').trim();
    final rawTitleEn = (json['titleEn'] as String? ?? '').trim();

    var key = rawKey.isEmpty ? 'other' : rawKey;
    var titleEn = rawTitleEn;
    if (key == 'other' || _isGenericOtherTitle(titleEn)) {
      final classified = _classifySection(titleAr);
      if (key == 'other' && classified.key != 'other') {
        key = classified.key;
      }
      if (titleEn.isEmpty || _isGenericOtherTitle(titleEn)) {
        titleEn = classified.titleEn;
      }
    }

    return ReadingsSection(
      key: key,
      titleAr: titleAr,
      titleEn: titleEn,
      readings: List.unmodifiable(items),
    );
  }

  Map<String, dynamic> toJson() => {
        'key': key,
        'titleAr': titleAr,
        'titleEn': titleEn,
        'readings': readings.map((r) => r.toJson()).toList(),
      };
}

class ReadingItem {
  final String kind; // psalm, gospel, pauline, catholic, acts, prophecy, synaxarium, other
  final String titleAr;
  final String titleEn;
  final String refAr;
  final String refEn;
  final String introAr;
  final String introEn;
  final String textAr;
  final String textEn;
  final String conclusionAr;
  final String conclusionEn;
  final List<ReadingVerse> verses;

  const ReadingItem({
    required this.kind,
    required this.titleAr,
    required this.titleEn,
    required this.refAr,
    required this.refEn,
    required this.introAr,
    required this.introEn,
    required this.textAr,
    required this.textEn,
    required this.conclusionAr,
    required this.conclusionEn,
    this.verses = const [],
  });

  String title(bool isAr) {
    if (isAr) return titleAr.isNotEmpty ? titleAr : titleEn;
    return titleEn.isNotEmpty ? titleEn : titleAr;
  }

  String reference(bool isAr) {
    if (isAr) return refAr.isNotEmpty ? refAr : refEn;
    return refEn.isNotEmpty ? refEn : refAr;
  }

  bool isReferenceRtl(bool isAr) => isAr || (refEn.isEmpty && refAr.isNotEmpty);

  String intro(bool isAr) {
    if (isAr) return introAr;
    return introEn.isNotEmpty ? introEn : introAr;
  }

  bool isIntroRtl(bool isAr) => isAr || (introEn.isEmpty && introAr.isNotEmpty);

  String text(bool isAr) {
    if (isAr) return textAr;
    return textEn.isNotEmpty ? textEn : textAr;
  }

  bool isTextRtl(bool isAr) => isAr || (textEn.isEmpty && textAr.isNotEmpty);

  String conclusion(bool isAr) {
    if (isAr) return conclusionAr;
    return conclusionEn.isNotEmpty ? conclusionEn : conclusionAr;
  }

  bool isConclusionRtl(bool isAr) => isAr || (conclusionEn.isEmpty && conclusionAr.isNotEmpty);

  factory ReadingItem.fromJson(Map<String, dynamic> json) {
    final rawVerses = json['verses'];
    final parsedVerses = rawVerses is List
        ? rawVerses.map((rv) => ReadingVerse.fromJson(_asStringMap(rv))).where((v) => v.text.isNotEmpty).toList()
        : const <ReadingVerse>[];
    final refAr = json['refAr'] as String? ?? '';
    final refEn = json['refEn'] as String? ?? '';
    final introAr = json['introAr'] as String? ?? '';
    final normalized = _normalizeReadingMetadata(
      kind: json['kind'] as String? ?? 'other',
      titleAr: json['titleAr'] as String? ?? '',
      titleEn: json['titleEn'] as String? ?? '',
      refEn: refEn,
      introAr: introAr,
    );

    return ReadingItem(
      kind: normalized.kind,
      titleAr: normalized.titleAr,
      titleEn: normalized.titleEn,
      refAr: refAr,
      refEn: refEn,
      introAr: introAr,
      introEn: json['introEn'] as String? ?? '',
      textAr: json['textAr'] as String? ?? '',
      textEn: json['textEn'] as String? ?? '',
      conclusionAr: json['conclusionAr'] as String? ?? '',
      conclusionEn: json['conclusionEn'] as String? ?? '',
      verses: List.unmodifiable(parsedVerses),
    );
  }

  Map<String, dynamic> toJson() => {
        'kind': kind,
        'titleAr': titleAr,
        'titleEn': titleEn,
        'refAr': refAr,
        'refEn': refEn,
        'introAr': introAr,
        'introEn': introEn,
        'textAr': textAr,
        'textEn': textEn,
        'conclusionAr': conclusionAr,
        'conclusionEn': conclusionEn,
        if (verses.isNotEmpty) 'verses': verses.map((v) => v.toJson()).toList(),
      };
}

/// A jump target in the Katameros section outline bar.
class ReadingsOutlineEntry {
  /// Stable identifier matching the target item's key (e.g. `section_vespers`,
  /// `section_liturgy`, `reading_liturgy_0`).
  final String id;

  /// Owning section key (`vespers`, `matins`, `liturgy`, `other`).
  final String sectionKey;
  final String? sectionId;

  /// Index within [ReadingsSection.readings], or `null` when targeting the
  /// section header itself.
  final int? readingIndex;

  /// Reading kind when [readingIndex] is non-null (e.g. `pauline`, `gospel`).
  final String? kind;

  final String labelAr;
  final String labelEn;

  const ReadingsOutlineEntry({
    required this.id,
    required this.sectionKey,
    this.sectionId,
    this.readingIndex,
    this.kind,
    required this.labelAr,
    required this.labelEn,
  });

  String get sectionAnchorId => sectionId ?? id;
  bool get isSectionHeader => readingIndex == null;

  String label(bool isAr) {
    if (isAr) return labelAr.isNotEmpty ? labelAr : labelEn;
    return labelEn.isNotEmpty ? labelEn : labelAr;
  }
}

const Map<String, (String ar, String en)> _keySubReadingLabels = {
  'pauline': ('البولس', 'Pauline'),
  'catholic': ('الكاثوليكون', 'Catholic'),
  'acts': ('الإبركسيس', 'Acts'),
  'synaxarium': ('السنكسار', 'Synaxarium'),
  'gospel': ('الإنجيل', 'Gospel'),
};

/// Stable anchor ID for the [sectionOrdinal]-th non-empty section with [sectionKey].
String readingsSectionAnchorId(String sectionKey, int sectionOrdinal) =>
    sectionOrdinal == 0 ? 'section_$sectionKey' : 'section_${sectionKey}_$sectionOrdinal';

/// Stable anchor ID for reading [readingIndex] inside the [sectionOrdinal]-th
/// non-empty section with [sectionKey].
String readingsItemAnchorId(String sectionKey, int sectionOrdinal, int readingIndex) =>
    sectionOrdinal == 0
        ? 'reading_${sectionKey}_$readingIndex'
        : 'reading_${sectionKey}_${sectionOrdinal}_$readingIndex';

ReadingsOutlineEntry? _sectionOutlineEntry(ReadingsSection section, String sectionId) {
  final secAr = section.titleAr.isNotEmpty ? section.titleAr : section.titleEn;
  final secEn = section.titleEn.isNotEmpty ? section.titleEn : section.titleAr;
  if (secAr.isEmpty && secEn.isEmpty) return null;
  return ReadingsOutlineEntry(
    id: sectionId,
    sectionKey: section.key,
    labelAr: secAr,
    labelEn: secEn,
  );
}

void _appendLiturgySubReadings(
  ReadingsSection section,
  int sectionOrdinal,
  List<ReadingsOutlineEntry> entries,
) {
  final seenKinds = <String>{};
  final secAnchorId = readingsSectionAnchorId(section.key, sectionOrdinal);
  for (var i = 0; i < section.readings.length; i++) {
    final reading = section.readings[i];
    final labels = _keySubReadingLabels[reading.kind];
    if (labels == null || !seenKinds.add(reading.kind)) continue;
    entries.add(ReadingsOutlineEntry(
      id: readingsItemAnchorId(section.key, sectionOrdinal, i),
      sectionKey: section.key,
      sectionId: secAnchorId,
      readingIndex: i,
      kind: reading.kind,
      labelAr: labels.$1,
      labelEn: labels.$2,
    ));
  }
}

void _appendSectionOutline(
  ReadingsSection section,
  Map<String, int> seenSectionCounts,
  List<ReadingsOutlineEntry> entries,
) {
  if (section.readings.isEmpty) return;
  final count = seenSectionCounts[section.key] ?? 0;
  seenSectionCounts[section.key] = count + 1;
  final sectionId = readingsSectionAnchorId(section.key, count);

  final headerEntry = _sectionOutlineEntry(section, sectionId);
  if (headerEntry != null) {
    entries.add(headerEntry);
  }
  if (section.key == 'liturgy') {
    _appendLiturgySubReadings(section, count, entries);
  }
}

/// Derives ordered jump-bar targets from [readings.sections].
///
/// Emits a target for each non-empty liturgical section (Vespers, Matins,
/// Liturgy, or custom sections), plus key sub-readings inside Liturgy
/// (Pauline, Catholic, Acts, Synaxarium, Gospel), deduplicated by kind.
List<ReadingsOutlineEntry> buildReadingsOutline(DayReadings readings) {
  final entries = <ReadingsOutlineEntry>[];
  final seenSectionCounts = <String, int>{};

  for (final section in readings.sections) {
    _appendSectionOutline(section, seenSectionCounts, entries);
  }

  return List.unmodifiable(entries);
}

/// Resolves the active [ReadingsOutlineEntry.id] while scrolling Katameros readings.
///
/// [anchorTops] maps mounted outline entry IDs to their global top Y offset in
/// logical pixels. Unmounted sliver anchors (absent from [anchorTops]) are
/// ignored. Resets to `outline.first.id` when [scrollOffset] <= `24.0`, picks
/// the last mounted entry whose top is at or above [thresholdY], and falls back
/// to the entry immediately preceding the first mounted entry when all mounted
/// anchors lie below [thresholdY]. Returns `null` when [outline] is empty or
/// when no outline anchors are mounted while scrolled past `24.0`.
String? resolveActiveReadingsOutlineId({
  required List<ReadingsOutlineEntry> outline,
  required Map<String, double> anchorTops,
  required double thresholdY,
  required double scrollOffset,
}) {
  if (outline.isEmpty) return null;
  if (scrollOffset <= 24.0) return outline.first.id;

  String? activeId;
  int? firstMountedIndex;
  for (var i = 0; i < outline.length; i++) {
    final entry = outline[i];
    final top = anchorTops[entry.id];
    if (top == null) continue;
    firstMountedIndex ??= i;
    if (top <= thresholdY) {
      activeId = entry.id;
    }
  }
  if (activeId != null) return activeId;
  if (firstMountedIndex == null) return null;
  return firstMountedIndex > 0 ? outline[firstMountedIndex - 1].id : outline.first.id;
}

