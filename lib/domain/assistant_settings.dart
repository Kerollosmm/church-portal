// "Ask the church" assistant settings (ADR-029): `settings/assistant`,
// edited in /admin → Assistant. A missing doc or a blank field means the code
// default below, so nothing has to be seeded. firestore.rules validAssistant
// mirrors the limits. Pure Dart.

import 'assistant_quota.dart' show parseSourceDomains;
import 'season_keys.dart';

String _s(Object? v) => v is String ? v.trim() : '';
int? _i(Object? v) => v is int ? v : (v is num && v == v.roundToDouble() ? v.toInt() : null);

/// Limits shared with firestore.rules (validAssistant) and the admin form.
class AssistantLimits {
  AssistantLimits._();
  static const modelMax = 60;
  static const instructionsMax = 4000;
  static const topicsMax = 2000;
  static const textMax = 500; // refusal / welcome per language
  static const suggestionsMax = 300; // per language, one suggestion per line
  static const faithReplyMax = 300; // reply for faith questions not in the data, per language
  static const sourceDomainsMax = 300;
  static const maxSuggestions = 3;
  static const maxFaqs = 15;
  static const faqQuestionMax = 160;
  static const faqAnswerMax = 300;

  /// Message length bounds (characters).
  static const maxCharsMin = 50, maxCharsMax = 1000, maxCharsDefault = 500;

  /// Questions per rolling minute.
  static const perMinuteMin = 1, perMinuteMax = 20, perMinuteDefault = 4;

  /// Questions per device per Cairo day (ADR-031; replaced the per-visit
  /// limit — a legacy `perSession` value is ignored).
  static const perDayMin = 1, perDayMax = 100, perDayDefault = 3;

  /// Questions per device per Cairo day while an exceptional season is
  /// active (ADR-042: Holy Week, Pascha, Nativity, revivals — not summer).
  static const perDaySeasonDefault = 6;
}

/// The default season keys that raise the daily limit to
/// [AssistantSettings.perDaySeason] while active (ADR-042; ADR-051 added
/// Great Lent, Kiahk and the Marian seasons: busy seasons with many visitor
/// questions). The general `fast`, the Apostles' fast, Nayrouz, Epiphany and
/// summer stay ordinary by default. An admin replaces the list with
/// `settings/assistant.exceptionalSeasons` ([AssistantSettings.exceptionalSeasons]).
const exceptionalSeasonKeys = [
  SeasonKeys.holyWeek, SeasonKeys.pascha, SeasonKeys.nativity, SeasonKeys.revivalMaximus, SeasonKeys.revivalMoses, //
  SeasonKeys.greatLent, SeasonKeys.kiahk, SeasonKeys.marian,
];

/// Which public sections an allowed-topic line needs (ADR-042): a line that
/// mentions one of the words is dropped when none of its sections is on, so
/// the assistant never offers meetings, activities… that the admin switched off.
/// Applies to the admin's own topic lines as well as the defaults.
const topicSectionWords = <List<String>, List<String>>{
  ['meeting', 'sunday school', 'اجتماع', 'مدارس الأحد', 'التربية الكنسية']: ['meetings'],
  ['activit', 'choir', 'نشاط', 'أنشطة', 'كورال']: ['activities'],
  ['public service', 'nursery', 'library', 'employment', 'خدمات عامة', 'الخدمات العامة', 'حضانة', 'مكتبة', 'توظيف']: ['services'],
  ['priest', 'father', 'كاهن', 'كهنة', 'الآباء', 'متنيح']: ['priests', 'departedPriests'],
  ['saint', 'قديس', 'شفيع', 'شفعاء']: ['saints'],
  // Separate groups: «history and milestones» needs both sections (Codex review on PR #33).
  ['history', 'تاريخ']: ['history'],
  ['milestone', 'محطات']: ['milestones'],
  ['announcement', 'notice', 'تنويه', 'إعلان']: ['alerts'],
  ['liturgy', 'mass', 'vespers', 'praise', 'season', 'قداس', 'عشية', 'تسبحة', 'موسم', 'مواسم']: ['schedule'],
  ['booking', 'contact form', 'حجز', 'نموذج المراسلة']: ['contactForm'],
  ['contact', 'location', 'direction', 'تواصل', 'العنوان']: ['contactInfo', 'contactForm'],
  ['donation', 'custom section', 'custom page', 'تبرع', 'أقسام مخصصة', 'صفحات مخصصة']: ['customSections', 'customPages'],
};

/// The section groups an allowed-topic [line] mentions: the line is kept
/// when every group has at least one section on; empty = always kept.
List<List<String>> topicSections(String line) {
  final l = line.toLowerCase();
  return [
    for (final e in topicSectionWords.entries)
      if (e.key.any(l.contains)) e.value,
  ];
}

/// The built-in /ask welcome (ADR-051, issue 7): it names only the topics
/// whose sections are on (liturgy times, meetings, contacts), so
/// it never offers a section the admin switched off. Used when the admin
/// left the welcome text blank.
String askIntroText({required bool arabic, required bool Function(String section) enabled}) {
  final parts = <(String, String)>[
    if (enabled('schedule')) ('مواعيد القداسات', 'liturgy times'),
    if (enabled('meetings')) ('الاجتماعات', 'meetings'),
    if (enabled('contactInfo') || enabled('contactForm')) ('طرق التواصل', 'contacts'),
  ];
  if (arabic) {
    final what = parts.isEmpty ? 'أسئلتك عن الكنيسة' : parts.map((p) => p.$1).join(' و');
    return 'أهلًا بك! أجيب عن $what، من بيانات الكنيسة الرسمية.';
  }
  final en = [for (final p in parts) p.$2];
  final what = switch (en.length) {
    0 => 'questions about the church',
    1 => 'questions about ${en.first}',
    _ => 'questions about ${en.sublist(0, en.length - 1).join(', ')} and ${en.last}',
  };
  return "Welcome! I answer $what using the church's official data.";
}

/// Model names the admin may enter: a Gemini model id (lower-case letters,
/// digits, dots and hyphens). Anything else falls back to the default.
final modelNameRe = RegExp(r'^gemini-[a-z0-9][a-z0-9.\-]{0,52}$');

/// Retired families that would only fail (Gemini 1.x / 2.x).
final _retiredModelRe = RegExp(r'^gemini-(1|2)(\.|-)');

bool isUsableModelName(String m) => modelNameRe.hasMatch(m) && !_retiredModelRe.hasMatch(m);

/// Counts non-empty lines in multiline text (matching `AssistantSettings.suggestions`
/// and `firestore.rules` `validSuggestions`).
int countNonEmptyLines(String raw) =>
    raw.split(RegExp(r'\r?\n')).where((l) => l.trim().isNotEmpty).length;

/// Compact Q&A row stored inline inside `settings/assistant.instructions`
/// (ADR-199) so editors can manage common questions without changing Firestore
/// rules or Worker schemas.
class AssistantFaq {
  final String question;
  final String answer;
  const AssistantFaq({required this.question, required this.answer});

  @override
  bool operator ==(Object other) =>
      other is AssistantFaq && other.question == question && other.answer == answer;

  @override
  int get hashCode => Object.hash(question, answer);
}

/// Plain-language tone presets for the admin assistant form (ADR-199).
/// Tapping a preset populates the persona text inside `instructions` so no
/// extra Firestore key is required.
class AssistantTonePreset {
  final String id;
  final String labelAr;
  final String labelEn;
  final String instructions;
  const AssistantTonePreset({
    required this.id,
    required this.labelAr,
    required this.labelEn,
    required this.instructions,
  });
}

const assistantTonePresets = <AssistantTonePreset>[
  AssistantTonePreset(
    id: 'warm_brief',
    labelAr: 'ودود ومختصر',
    labelEn: 'Warm & brief',
    instructions: 'أنت خادم ودود في مكتب استعلامات الكنيسة. أجب بلطف ووضوح وباختصار (في حدود 6 أسطر كحد أقصى)، '
        'واستخدم النقاط في القوائم مع كتابة المواعيد بوضوح مثل 06:30 صباحًا. '
        'لا تقدّم استشارات طبية أو قانونية أو إرشادًا روحيًا شخصيًا، بل وجّه الزائر إلى الأب الكاهن أو الاجتماع المناسب. '
        'لا تطلب أو تجمع أي بيانات شخصية.',
  ),
  AssistantTonePreset(
    id: 'formal_structured',
    labelAr: 'رسمي ومنظم',
    labelEn: 'Formal & structured',
    instructions: 'أنت مكتب الاستعلامات الرسمي للكنيسة. أجب بأسلوب مهذب ومنظم ومختصر في نقاط واضحة (في حدود 6 أسطر كحد أقصى) '
        'مع ذكر المواعيد بدقة مثل 06:30 صباحًا. '
        'لا تقدّم استشارات طبية أو قانونية أو إرشادًا روحيًا شخصيًا، واكتفِ بالتوجيه إلى الاجتماع أو الأب الكاهن المختص. '
        'لا تطلب أو تجمع أي بيانات شخصية.',
  ),
  AssistantTonePreset(
    id: 'pastoral_welcoming',
    labelAr: 'رعوي ومرحّب',
    labelEn: 'Pastoral & welcoming',
    instructions: 'أنت خادم مرحّب في مكتب خدمة واستعلامات الكنيسة. استقبل الزائر بترحيب دافئ وقدّم إجابة واضحة ومفيدة '
        '(في حدود 6 أسطر كحد أقصى) مع تنظيم القوائم في نقاط وتوضيح المواعيد مثل 06:30 صباحًا. '
        'في الأمور الروحية الشخصية، وجّه الزائر بلطف إلى أحد الآباء الكهنة أو الاجتماع المناسب. '
        'لا تطلب أو تجمع أي بيانات شخصية.',
  ),
];

/// Everyday-Arabic Coptic parish starter FAQ templates shown in the empty
/// `/admin` FAQ editor so non-technical servants can add and customize common
/// parish Q&As in one tap without fabricating fixed schedules or phone numbers.
const assistantStarterFaqTemplates = <AssistantFaq>[
  AssistantFaq(
    question: 'كيف أعرف مواعيد القداسات والعشيات؟',
    answer: 'تظهر أحدث مواعيد القداسات والعشيات والمناسبات الكنسية في صفحة المواعيد بالموقع، ويُرجى مراجعتها قبل الحضور في الأعياد والأصوام.',
  ),
  AssistantFaq(
    question: 'ما هو عنوان الكنيسة وكيف أصل إليها؟',
    answer: 'يمكنك معرفة العنوان التفصيلي وفتح موقع الكنيسة على الخريطة مباشرة من قسم التواصل والموقع في الموقع.',
  ),
  AssistantFaq(
    question: 'كيف أحجز قاعة للأفراح أو العزاء أو أتواصل مع الكنيسة؟',
    answer: 'يمكنك إرسال طلب حجز أو رسالة لمكتب الكنيسة من خلال صفحة التواصل، وسيتواصل معك أحد الخدام لتأكيد الموعد والتفاصيل.',
  ),
  AssistantFaq(
    question: 'كيف أنضم للاجتماعات أو مدارس الأحد والأنشطة؟',
    answer: 'يمكنك مراجعة جدول الاجتماعات ومدارس الأحد والأنشطة في الموقع، أو التواصل مع مكتب الكنيسة لمعرفة الاجتماع المناسب لسنك.',
  ),
];

const _faqSectionHeading = '## الأسئلة الشائعة';
const _faqContinuationIndent = '    ';
final _faqSectionRe = RegExp(r'(?:^|\r?\n)## الأسئلة الشائعة[ \t]*(?:\r?\n|$)');
final _faqLineBreakRe = RegExp(r'\r?\n');
final _faqQuestionPrefixRe = RegExp(r'^-?\s*س:\s*');
final _faqAnswerPrefixRe = RegExp(r'^ج:\s*');

bool _isFaqQuestionLine(String line) => line.startsWith('- س:') || line.startsWith('س:');

String _stripFaqAnswerPrefix(String line) =>
    line.startsWith('ج:') ? line.replaceFirst(_faqAnswerPrefixRe, '') : line;

class _FaqParser {
  final List<AssistantFaq> faqs = [];
  String? _currentQ;
  final List<String> _answerLines = [];

  void consumeLine(String rawLine) {
    final line = rawLine.trim();
    if (line.isEmpty) return;
    final isIndentedContinuation = _currentQ != null && rawLine.startsWith(_faqContinuationIndent);
    if (!isIndentedContinuation && _isFaqQuestionLine(line)) {
      flush();
      _currentQ = line.replaceFirst(_faqQuestionPrefixRe, '');
      return;
    }
    if (_currentQ == null) return;
    _answerLines.add(_answerLines.isEmpty ? _stripFaqAnswerPrefix(line) : line);
  }

  void flush() {
    final q = _currentQ?.trim();
    if (q == null) return;
    final a = _answerLines.join('\n').trim();
    _currentQ = null;
    _answerLines.clear();
    if (q.isEmpty && a.isEmpty) return;
    faqs.add(AssistantFaq(question: q, answer: a));
  }
}

/// Splits `settings/assistant.instructions` into its custom persona text and
/// structured inline FAQ rows (ADR-199). Legacy documents without the FAQ
/// heading return `(persona: raw.trim(), faqs: const [])`.
({String persona, List<AssistantFaq> faqs}) parseAssistantInstructions(String raw) {
  final trimmed = raw.trim();
  if (trimmed.isEmpty) return (persona: '', faqs: const []);
  final match = _faqSectionRe.firstMatch(trimmed);
  if (match == null) return (persona: trimmed, faqs: const []);

  final persona = trimmed.substring(0, match.start).trim();
  final parser = _FaqParser();
  for (final rawLine in trimmed.substring(match.end).split(_faqLineBreakRe)) {
    parser.consumeLine(rawLine);
  }
  parser.flush();
  return (persona: persona, faqs: parser.faqs.take(AssistantLimits.maxFaqs).toList());
}

String _singleLine(String s) => s.replaceAll(RegExp(r'\s*\r?\n\s*'), ' ').trim();

typedef _NormalizedFaq = ({String question, List<String> answerLines});

List<String> _normalizeAnswerLines(String raw) => raw
    .replaceAll('\r\n', '\n')
    .replaceAll('\r', '\n')
    .split('\n')
    .map((line) => line.trim())
    .where((line) => line.isNotEmpty)
    .toList();

List<_NormalizedFaq> _normalizeFaqs(List<AssistantFaq> faqs) => faqs
    .take(AssistantLimits.maxFaqs)
    .map((f) => (question: _singleLine(f.question), answerLines: _normalizeAnswerLines(f.answer)))
    .where((f) => f.question.isNotEmpty || f.answerLines.isNotEmpty)
    .toList();

void _writeFaqEntry(StringBuffer buf, _NormalizedFaq faq) {
  buf.writeln('- س: ${faq.question}');
  if (faq.answerLines.isEmpty) {
    buf.writeln('  ج:');
    return;
  }
  buf.writeln('  ج: ${faq.answerLines.first}');
  for (final cont in faq.answerLines.skip(1)) {
    buf.writeln('$_faqContinuationIndent$cont');
  }
}

/// Packs persona text and inline FAQ rows into a single `instructions` string
/// compatible with `ADR-198` rules and both client/Worker prompts (ADR-199).
String formatAssistantInstructions({
  required String persona,
  required List<AssistantFaq> faqs,
}) {
  final cleanPersona = persona.trim();
  final cleanFaqs = _normalizeFaqs(faqs);
  if (cleanFaqs.isEmpty) return cleanPersona;
  final buf = StringBuffer();
  if (cleanPersona.isNotEmpty) {
    buf
      ..writeln(cleanPersona)
      ..writeln();
  }
  buf.writeln(_faqSectionHeading);
  for (final f in cleanFaqs) {
    _writeFaqEntry(buf, f);
  }
  return buf.toString().trimRight();
}

/// The reply the model gives for an out-of-scope question; the app swaps it
/// for the admin's refusal message in the visitor's language.
const outOfScopeToken = '[[OUT_OF_SCOPE]]';

/// The reply the model gives for a faith / church question the church data
/// does not answer (ADR-031): the app swaps it for the admin's faith reply
/// plus a search link restricted to the source domains and the contact page.
const sourceSearchToken = '[[SOURCE_SEARCH]]';

class AssistantSettings {
  /// Admin-chosen model ('' = [defaultModel]).
  final String model;

  /// Persona / tone instructions ('' = [defaultInstructions]). The scope and
  /// grounding guardrails are always added by the app and cannot be removed.
  final String instructions;

  /// Allowed topics, one per line ('' = [defaultTopics]).
  final String topics;

  final String refusalAr, refusalEn;
  final String welcomeAr, welcomeEn;

  /// Suggested questions, one per line. Shown only when [showSuggestions]
  /// is on; when [showSuggestions] is false all starter chips are hidden on
  /// `/ask`, and when it is true with no visible custom questions
  /// `AssistantPage` falls back to `defaultAssistantSuggestions(...)`.
  final String suggestionsAr, suggestionsEn;

  /// "Show suggested questions" (default off). When false, hides all starter
  /// chips on `/ask`; when true, shows custom section-filtered questions or
  /// falls back in `AssistantPage` to `defaultAssistantSuggestions(...)` when
  /// none are visible.
  final bool showSuggestions;

  /// Shown (before the search and contact links) for faith / church questions
  /// the church data does not answer — '' = [defaultFaithReplyAr] / [defaultFaithReplyEn].
  final String faithReplyAr, faithReplyEn;

  /// The only sources for faith questions outside the church data (comma or
  /// newline separated; '' = [defaultSourceDomains]).
  final String sourceDomains;

  /// "Mention unconfirmed flags" (default off): when off, the `sample` items
  /// reach the model without the [UNCONFIRMED] marker and it never adds an
  /// "unconfirmed" disclaimer; when on, it may say so once, briefly, only
  /// when asked about that specific flagged item.
  final bool mentionUnconfirmed;

  /// Stored limits (null = default); read the clamped [maxChars],
  /// [perMinute] and [perDay].
  final int? rawMaxChars, rawPerMinute, rawPerDay;

  /// Stored daily limit during an exceptional season (null = default 6);
  /// read the clamped [perDaySeason].
  final int? rawPerDaySeason;

  /// The admin's list of exceptional season keys (ADR-051; null = not set,
  /// [exceptionalSeasonKeys] apply; an empty list = no season raises the
  /// limit). Read [exceptionalSeasons].
  final List<String>? rawExceptionalSeasons;

  const AssistantSettings({
    this.model = '',
    this.instructions = '',
    this.topics = '',
    this.refusalAr = '',
    this.refusalEn = '',
    this.welcomeAr = '',
    this.welcomeEn = '',
    this.suggestionsAr = '',
    this.suggestionsEn = '',
    this.showSuggestions = false,
    this.faithReplyAr = '',
    this.faithReplyEn = '',
    this.sourceDomains = '',
    this.mentionUnconfirmed = false,
    this.rawMaxChars,
    this.rawPerMinute,
    this.rawPerDay,
    this.rawPerDaySeason,
    this.rawExceptionalSeasons,
  });

  static const defaults = AssistantSettings();

  factory AssistantSettings.fromMap(Map<String, dynamic>? m) {
    if (m == null) return defaults;
    return AssistantSettings(
      model: _s(m['model']),
      instructions: _s(m['instructions']),
      topics: _s(m['topics']),
      refusalAr: _s(m['refusalAr']),
      refusalEn: _s(m['refusalEn']),
      welcomeAr: _s(m['welcomeAr']),
      welcomeEn: _s(m['welcomeEn']),
      suggestionsAr: _s(m['suggestionsAr']),
      suggestionsEn: _s(m['suggestionsEn']),
      showSuggestions: m['showSuggestions'] == true,
      faithReplyAr: _s(m['faithReplyAr']),
      faithReplyEn: _s(m['faithReplyEn']),
      sourceDomains: _s(m['sourceDomains']),
      mentionUnconfirmed: m['mentionUnconfirmed'] == true,
      rawMaxChars: _i(m['maxChars']),
      rawPerMinute: _i(m['perMinute']),
      rawPerDay: _i(m['perDay']),
      rawPerDaySeason: _i(m['perDaySeason']),
      rawExceptionalSeasons: m['exceptionalSeasons'] is List
          ? [
              for (final k in m['exceptionalSeasons'] as List)
                if (k is String && SeasonKeys.all.contains(k)) k,
            ]
          : null,
    );
  }

  /// The model actually requested: the admin's choice when it is a usable
  /// Gemini id, else [defaultModel].
  String effectiveModel(String defaultModel) => isUsableModelName(model) ? model : defaultModel;

  /// Parsed inline FAQ rows stored inside [instructions] (ADR-199).
  List<AssistantFaq> get faqs => parseAssistantInstructions(instructions).faqs;

  String get effectiveInstructions {
    if (instructions.isEmpty) return defaultInstructions;
    final parsed = parseAssistantInstructions(instructions);
    if (parsed.persona.isEmpty && parsed.faqs.isNotEmpty) {
      return '$defaultInstructions\n\n$instructions';
    }
    return instructions;
  }

  /// Allowed topics (non-empty lines, bullets stripped).
  List<String> get effectiveTopics {
    final lines = [
      for (final l in (topics.isNotEmpty ? topics : defaultTopics).split('\n'))
        if (l.replaceFirst(RegExp(r'^\s*[-*•]\s*'), '').trim().isNotEmpty) l.replaceFirst(RegExp(r'^\s*[-*•]\s*'), '').trim(),
    ];
    return lines.isEmpty ? defaultTopics.split('\n') : lines;
  }

  /// [effectiveTopics] without the lines whose sections are all switched
  /// off ([topicSections], ADR-042).
  List<String> topicsFor(bool Function(String section) enabled) => [
        for (final t in effectiveTopics)
          if (topicSections(t).every((group) => group.any(enabled))) t,
      ];

  String refusal(bool arabic, {bool Function(String section)? enabled}) {
    final custom = arabic ? refusalAr : refusalEn;
    if (custom.isNotEmpty) return custom;
    if (enabled == null) return arabic ? defaultRefusalAr : defaultRefusalEn;
    return _filteredDefaultRefusal(arabic: arabic, enabled: enabled);
  }

  static String _filteredDefaultRefusal({
    required bool arabic,
    required bool Function(String section) enabled,
  }) {
    final parts = <(String, String)>[
      if (enabled('schedule')) ('مواعيد القداسات', 'mass times'),
      if (enabled('meetings')) ('الاجتماعات', 'meeting times'),
      if (enabled('activities')) ('الأنشطة', 'activities'),
      if (enabled('priests') || enabled('departedPriests')) ('الآباء الكهنة', 'priests'),
      if (enabled('saints')) ('القديسين', 'saints'),
      if (enabled('contactInfo') || enabled('contactForm')) ('التواصل والعنوان', 'contact and location'),
      if (enabled('contactForm')) ('الحجوزات', 'bookings'),
      if (enabled('customSections') || enabled('customPages')) ('التبرعات', 'donations'),
    ];
    if (parts.isEmpty) {
      return arabic
          ? 'عذرًا، أنا مساعد الكنيسة وأجيب فقط عن أسئلة الكنيسة والإيمان القبطي الأرثوذكسي. كيف أساعدك؟'
          : "Sorry, I'm the church's assistant and can only help with questions about this church and the Coptic Orthodox faith. How can I help?";
    }
    if (arabic) {
      final list = parts.map((p) => p.$1).join(' و');
      return 'عذرًا، أنا مساعد الكنيسة وأجيب فقط عن أسئلة الكنيسة وخدماتها: $list. كيف أساعدك في شيء من ذلك؟';
    }
    final en = [for (final p in parts) p.$2];
    final list = en.length == 1 ? en.first : '${en.sublist(0, en.length - 1).join(', ')} and ${en.last}';
    return "Sorry, I'm the church's assistant and can only help with questions about this church and its services: "
        '$list. How can I help with one of those?';
  }

  /// The faith-question reply in each language (admin text or default).
  String faithReply(bool arabic) => arabic
      ? (faithReplyAr.isNotEmpty ? faithReplyAr : defaultFaithReplyAr)
      : (faithReplyEn.isNotEmpty ? faithReplyEn : defaultFaithReplyEn);

  /// Allowed source domains (validated; default st-takla.org).
  List<String> get effectiveSourceDomains =>
      parseSourceDomains(sourceDomains, fallback: const [defaultSourceDomains]);

  /// '' = the app's built-in welcome text.
  String welcome(bool arabic) => arabic ? welcomeAr : welcomeEn;

  /// The admin-configured chips: none when [showSuggestions] is false (which
  /// hides all starter chips on `/ask`). When [showSuggestions] is true,
  /// returns the custom section-filtered questions; if none are visible,
  /// `AssistantPage` falls back to `defaultAssistantSuggestions(...)`. With
  /// [enabled], a suggestion about a switched-off section is dropped
  /// ([topicSections], ADR-051 issue 7), like the allowed topics.
  List<String> visibleSuggestions(bool arabic, [bool Function(String section)? enabled]) => showSuggestions
      ? [
          for (final q in suggestions(arabic))
            if (enabled == null || topicSections(q).every((group) => group.any(enabled))) q,
        ]
      : const [];

  /// Up to three suggested questions for [arabic] (admin text only).
  List<String> suggestions(bool arabic) => [
        for (final l in (arabic ? suggestionsAr : suggestionsEn).split('\n'))
          if (l.trim().isNotEmpty) l.trim(),
      ].take(AssistantLimits.maxSuggestions).toList();

  int get maxChars => _clamp(rawMaxChars, AssistantLimits.maxCharsMin, AssistantLimits.maxCharsMax,
      AssistantLimits.maxCharsDefault);
  int get perMinute => _clamp(rawPerMinute, AssistantLimits.perMinuteMin, AssistantLimits.perMinuteMax,
      AssistantLimits.perMinuteDefault);
  int get perDay =>
      _clamp(rawPerDay, AssistantLimits.perDayMin, AssistantLimits.perDayMax, AssistantLimits.perDayDefault);

  /// Daily limit while an exceptional season is active (ADR-042, default 6).
  int get perDaySeason => _clamp(rawPerDaySeason, AssistantLimits.perDayMin, AssistantLimits.perDayMax,
      AssistantLimits.perDaySeasonDefault);

  /// The season keys that raise the daily limit: the admin's list, else the
  /// defaults ([exceptionalSeasonKeys]).
  List<String> get exceptionalSeasons => rawExceptionalSeasons ?? exceptionalSeasonKeys;

  /// The daily limit that applies now: [perDaySeason] while one of
  /// [activeSeasonKeys] is in [exceptionalSeasons], else [perDay].
  /// A season never lowers the ordinary limit (an admin's perDay 10 with the
  /// default season limit 6 stays 10; Sentry review on PR #33).
  int perDayFor(Iterable<String> activeSeasonKeys) =>
      activeSeasonKeys.any(exceptionalSeasons.contains) && perDaySeason > perDay ? perDaySeason : perDay;

  /// These settings with [perDay] = [perDayFor] the active seasons, so the
  /// limiter and the "daily limit reached" text both use the season limit.
  AssistantSettings withSeasonLimit(Iterable<String> activeSeasonKeys) => AssistantSettings(
        model: model,
        instructions: instructions,
        topics: topics,
        refusalAr: refusalAr,
        refusalEn: refusalEn,
        welcomeAr: welcomeAr,
        welcomeEn: welcomeEn,
        suggestionsAr: suggestionsAr,
        suggestionsEn: suggestionsEn,
        showSuggestions: showSuggestions,
        faithReplyAr: faithReplyAr,
        faithReplyEn: faithReplyEn,
        sourceDomains: sourceDomains,
        mentionUnconfirmed: mentionUnconfirmed,
        rawMaxChars: rawMaxChars,
        rawPerMinute: rawPerMinute,
        rawPerDay: perDayFor(activeSeasonKeys),
        rawPerDaySeason: rawPerDaySeason,
        rawExceptionalSeasons: rawExceptionalSeasons,
      );

  static int _clamp(int? v, int lo, int hi, int def) => v == null ? def : (v < lo ? lo : (v > hi ? hi : v));

  static const defaultInstructions =
      'You are the friendly information desk of the church. Be warm, polite and brief (at most about 6 lines). '
      'Use bullet points for lists and give times like 06:30 AM. '
      'Do not give medical, legal or spiritual-direction advice beyond pointing to the right meeting or priest. '
      'Do not ask for or collect personal data.';

  static const defaultTopics = 'Liturgy / mass, vespers and praise times, and holy seasons\n'
      'Daily Bible readings (Katameros) and Synaxarium (page /readings)\n'
      'Sunday school and meetings\n'
      'Activities and choirs\n'
      'Public services\n'
      'Priests and departed fathers\n'
      'Patron saints\n'
      'Church history and milestones\n'
      'Announcements\n'
      'Contact details, location and directions\n'
      'Hall bookings and the contact form\n'
      'Donations page\n'
      'The custom sections and pages of this website';

  static const defaultSourceDomains = 'st-takla.org';
  static const defaultFaithReplyAr =
      'لم أجد إجابة هذا السؤال في بيانات موقع الكنيسة. يمكنك البحث في موقع الأنبا تكلا هيمانوت أو التواصل معنا:';
  static const defaultFaithReplyEn =
      "I couldn't find this in the church's website data. You can search St-Takla.org or contact us:";

  static const defaultRefusalAr =
      'عذرًا، أنا مساعد الكنيسة وأجيب فقط عن أسئلة الكنيسة وخدماتها: مواعيد القداسات والاجتماعات والأنشطة والآباء الكهنة والقديسين والتواصل والعنوان والحجوزات والتبرعات. كيف أساعدك في شيء من ذلك؟';
  static const defaultRefusalEn =
      "Sorry, I'm the church's assistant and can only help with questions about this church and its services: "
      'mass and meeting times, activities, priests, saints, contact, location, bookings and donations. '
      'How can I help with one of those?';
}
