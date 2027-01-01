import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/document_lang.dart';
import '../../core/document_title.dart';
import '../../core/l10n.dart';
import '../../core/launch.dart';
import '../../core/theme.dart';
import '../../domain/bidi.dart';
import '../../domain/booking_policy.dart';
import '../../domain/cairo_time.dart';
import '../../domain/contact_categories.dart';
import '../../domain/features.dart';
import '../../domain/image_style.dart';
import '../../domain/item_detail.dart';
import '../../domain/models.dart';
import '../../domain/reminders.dart';
import '../../domain/rules.dart';
import '../../domain/schedule.dart' show ValidityWindow, isMeetingsPausedAt, isWithinValidityDates, nextValidWeeklyStart;
import '../../domain/season_preset.dart' show PresetOption, SeasonPreset;
import '../../domain/time_format.dart';
import '../../state/contact_providers.dart';
import '../../state/providers.dart';
import '../widgets/app_shell.dart';
import '../widgets/cards.dart';
import '../widgets/common.dart';
import '../widgets/feature_gate.dart';
import '../widgets/golden.dart';
import '../widgets/item_image.dart';
import '../widgets/poster_system.dart' show FocusRingInkWell, PosterSurfaceCard, PosterSurfaceVariant;
import '../widgets/program_details.dart';
import '../widgets/remind_me.dart';
import 'activities_page.dart' show activityIcon;
import 'education_page.dart' show meetingGroupOf, stageLabels;
import 'public_services_page.dart' show facilityIcon;

const Map<String, List<String>> itemDetailPageStrings = {
  'currentlyPaused': ['متوقف حاليًا', 'Currently paused'],
  'factValidity': ['فترة السريان', 'Active window'],
  'validFromDate': ['من {d}', 'From {d}'],
  'validUntilDate': ['حتى {d}', 'Until {d}'],
  'audienceLabel': ['الفئة', 'Audience'],
  'itemUnavailableHint': ['ربما أُخفي هذا العنصر أو لم تُفعَّل صفحة تفاصيله بعد.', 'This item may be hidden, or its details page is not switched on yet.'],
  'moreInfo': ['معلومات إضافية', 'More information'],
  'photos': ['الصور', 'Photos'],
  'photoOf': ['صورة {n} — {s}', 'Photo {n} — {s}'],
  'contactRegister': ['التواصل والتسجيل', 'Contact & registration'],
  'itemLinks': ['الروابط والصفحات', 'Links & pages'],
  'factDay': ['اليوم', 'Day'],
  'factTime': ['الموعد', 'Time'],
  'factNotes': ['ملاحظات', 'Notes'],
  'factHours': ['ساعات العمل', 'Hours'],
  'factYear': ['السنة', 'Year'],
  'factGregorian': ['بالتقويم الميلادي', 'Gregorian date'],
  'keyFacts': ['المعلومات الأساسية', 'Key information'],
  'relatedItems': ['من نفس القسم', 'More in this section'],
  'whatsappGroup': ['مجموعة واتساب', 'WhatsApp group'],
  'youtubeLink': ['يوتيوب', 'YouTube'],
};

/// Public detail page of one item (`/church-education/<id>`, `/about/priests/<id>`…,
/// ADR-020). Resolves the item from the collection stream the list page
/// already uses (no extra Firestore read); only the inline gallery images
/// (`media/{id}`) are fetched, lazily, when this page mounts.
class ItemDetailPage extends ConsumerWidget {
  final DetailKind kind;
  final String id;
  const ItemDetailPage({super.key, required this.kind, required this.id});

  StreamProvider<List<Object>> get _provider => switch (kind) {
        DetailKind.meeting => meetingsProvider,
        DetailKind.activity => activitiesProvider,
        DetailKind.facility => facilitiesProvider,
        DetailKind.priest => priestsProvider,
        DetailKind.saint => saintsProvider,
        DetailKind.milestone => milestonesProvider,
      };

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    registerStrings(itemDetailPageStrings);
    final provider = _provider;
    final items = ref.watch(provider);
    final parentPath = ref.watch(featuresProvider.select((f) => kind.parentPathIn(f)));
    final path = detailPathFor(kind, id);
    final parent = resolveBackTarget(parentPath, currentPath: path);
    return items.when(
      skipLoadingOnReload: true,
      loading: () => const PageBody(children: [
        SkeletonBox(height: 28, width: 220),
        SizedBox(height: 12),
        SkeletonBox(height: 160, radius: 16),
      ]),
      error: (_, _) {
        // Nothing to show: never let an error page be indexed under the item's URL.
        setDocumentRouteMeta(
          path: path,
          indexable: false,
          title: context.documentTitle(context.tr('itemUnavailable')),
        );
        return PageBody(children: [ErrorState(onRetry: () => ref.invalidate(provider))]);
      },
      data: (list) {
        Object? item;
        for (final o in list) {
          if (_idOf(o) == id) {
            item = o;
            break;
          }
        }
        final state = ref.watch(featuresProvider.select((f) => detailStateFor(
          item == null ? null : _detailsOf(item),
          features: f,
          visible: item != null && _publiclyListed(item),
          hasContent: item != null && detailItemHasContent(item),
          priestDeparted: item is Priest ? item.departed : null,
        )));
        if (state == DetailState.available) {
          if (kind == DetailKind.priest) {
            ref.watch(featuresProvider.select(
              (f) => (f.enabled(Sections.priests), f.enabled(Sections.departedPriests)),
            ));
          }
          final entry = _Entry.of(context, ref, item!);
          final topic = entry.title.isNotEmpty ? entry.title : context.tr('details');
          final desc = entry.summary.isNotEmpty
              ? entry.summary
              : (entry.subtitle.isNotEmpty ? entry.subtitle : entry.title);
          setDocumentRouteMeta(
            path: path,
            indexable: true,
            title: context.documentTitle(topic),
            description: desc,
            imageUrl: entry.cover?.url,
          );
          return _DetailView(
            entry: entry,
            parent: parent,
            kind: kind,
            id: id,
            related: _relatedTo(item, list, ref.read(featuresProvider)),
          );
        }
        final fallbackTitle = state == DetailState.sectionOff
            ? context.tr('sectionUnavailable')
            : context.tr('itemUnavailable');
        setDocumentRouteMeta(
          path: path,
          indexable: false,
          title: context.documentTitle(fallbackTitle),
        );
        return switch (state) {
          DetailState.sectionOff => const SectionUnavailable(),
          DetailState.unavailable => _Unavailable(parent: parent),
          DetailState.available => const SizedBox.shrink(),
        };
      },
    );
  }
}

/// Up to 3 other items of the same section whose own detail page is
/// available (same gating as this page: listed, not switched off, priests'
/// status section on), same group first. Read from the list already loaded:
/// no extra Firestore read.
List<Object> _relatedTo(Object self, List<Object> list, FeatureSettings features) {
  final group = _groupOf(self);
  bool opens(Object o) => detailItemOpens(o, features);
  return pickRelated([for (final o in list) if (o == self || opens(o)) o], self,
      sameGroup: group == null ? null : (o) => _groupOf(o) == group);
}

String _idOf(Object o) => detailItemId(o);

ItemDetails _detailsOf(Object o) => detailItemDetails(o);

/// Shown on its list page: visible.
bool _publiclyListed(Object o) => detailItemListed(o);

/// One labelled row of the "Key information" card (label above value, so
/// long Arabic values wrap cleanly at 320 px / 200% text).
/// Programme details of a meeting (ADR-041): venue (unless the free-text
/// hall is set), audience, speaker, topic, choir and the PDF / Drive link.
List<_Fact> _programFacts(BuildContext context, ProgramInfo p, ProgramOptions opts, {required bool hasPlace}) {
  if (p.isEmpty) return const [];
  final label = context.pick(p.attachmentLabelAr, p.attachmentLabelEn);
  return [
    if (!hasPlace) _Fact(Icons.meeting_room_outlined, context.tr('place'), venueLabel(context, opts, p.venue)),
    _Fact(Icons.groups_outlined, context.tr('audienceLabel'), audienceLabel(context, opts, p.audience)),
    _Fact(Icons.record_voice_over_outlined, context.tr('speakerLabel'), context.pick(p.speakerAr, p.speakerEn)),
    _Fact(Icons.menu_book_outlined, context.tr('topicLabel'), context.pick(p.topicAr, p.topicEn)),
    _Fact(Icons.music_note_outlined, context.tr('choirLabel'), context.pick(p.choirAr, p.choirEn)),
    if (p.hasAttachment)
      _Fact.widget(
        Icons.picture_as_pdf_outlined,
        context.tr('programPdf'),
        Align(
          alignment: AlignmentDirectional.centerStart,
          child: OutlinedButton.icon(
            key: const Key('programPdf'),
            onPressed: () => openUrl(p.attachmentUrl),
            icon: const Icon(Icons.open_in_new_rounded, size: 18),
            label: Text(label.isNotEmpty ? label : context.tr('programPdf')),
          ),
        ),
      ),
  ];
}

class _Fact {
  final IconData icon;
  final String label;
  final String text;

  /// Rich value (e.g. the bilingual time range) instead of [text].
  final Widget? child;
  const _Fact(this.icon, this.label, this.text) : child = null;
  const _Fact.widget(this.icon, this.label, Widget this.child) : text = '';

  bool get isEmpty => child == null && text.trim().isEmpty;
}

/// Everything the detail layout needs, read from one item.
class _Entry {
  final String title;
  final String subtitle;
  final IconData icon;
  final MediaImage? cover;

  /// Resolved display style of [cover] (ADR-023).
  final String imageStyle;
  final ItemDetails details;
  final List<Widget> pills;
  final List<_Fact> facts;
  final String summary;

  /// Weekly schedule for "Add to calendar" (ISO weekdays + "HH:mm" times);
  /// empty = no calendar button.
  final List<int> calendarDays;
  final String start, end;
  final DateTime? validFrom, validUntil;

  /// Both-language title saved with a reminder (ADR-057), so «تذكيراتي»
  /// follows the visitor's language later.
  final Map<String, String> reminderTitle;

  /// Happens at the church (meetings, activities, services): the
  /// page offers directions to the church.
  final bool onSite;

  /// Activities and facilities (like their cards): a mobile contact phone is also WhatsApp.
  final bool whatsappFromPhone;

  /// Halls facility: offers a direct "Book hall" action when contactForm is on.
  final bool isHall;

  /// Fallback external URL (e.g. Activity.link) when details.externalUrl is empty.
  final String fallbackExternalUrl;

  const _Entry({
    required this.title,
    required this.icon,
    required this.details,
    this.subtitle = '',
    this.cover,
    this.imageStyle = ImageStyles.card,
    this.pills = const [],
    this.facts = const [],
    this.summary = '',
    this.calendarDays = const [],
    this.start = '',
    this.end = '',
    this.validFrom,
    this.validUntil,
    this.reminderTitle = const {},
    this.onSite = false,
    this.whatsappFromPhone = false,
    this.isHall = false,
    this.fallbackExternalUrl = '',
  });

  static String _validityText(BuildContext context, DateTime? validFrom, DateTime? validUntil) {
    final ar = context.isAr;
    if (validFrom != null && validUntil != null) {
      return '${formatDate(CairoTime.calendarDate(validFrom), arabic: ar)} – '
          '${formatDate(CairoTime.calendarDate(validUntil), arabic: ar)}';
    }
    if (validFrom != null) {
      return context.tr('validFromDate', {'d': formatDate(CairoTime.calendarDate(validFrom), arabic: ar)});
    }
    if (validUntil != null) {
      return context.tr('validUntilDate', {'d': formatDate(CairoTime.calendarDate(validUntil), arabic: ar)});
    }
    return '';
  }

  static _Entry of(BuildContext context, WidgetRef ref, Object item) {
    final primary = context.pal.primary;
    String date(String s) => formatLooseDate(s, arabic: context.isAr);
    String styleFor(String col, String ov) =>
        ref.watch(featuresProvider.select((f) => f.imageStyleFor(col, ov)));
    switch (item) {
      case Meeting m:
        final stage = stageLabels[m.stage];
        final validity = m.weekday != null ? _validityText(context, m.validFrom, m.validUntil) : '';
        final opts = ref.watch(featuresProvider.select((f) => f.programOptions));
        return _Entry(
          title: context.pick(m.nameAr, m.nameEn),
          icon: Icons.school_rounded,
          details: m.details,
          cover: m.image,
          imageStyle: styleFor('meetings', m.imageStyle),
          pills: [if (stage != null) Pill(context.pick(stage[0], stage[1]), color: primary)],
          facts: [
            if (m.weekday != null) _Fact(Icons.calendar_today_outlined, context.tr('factDay'), weekdayLabel(context, m.weekday)),
            if (m.start.isNotEmpty) _Fact.widget(Icons.schedule_rounded, context.tr('factTime'), TimeRangeText(m.start, m.end)),
            if (validity.isNotEmpty) _Fact(Icons.date_range_outlined, context.tr('factValidity'), validity),
            _Fact(Icons.meeting_room_outlined, context.tr('place'), context.pick(m.hallAr, m.hallEn)),
            _Fact(Icons.info_outline, context.tr('factNotes'), m.notes),
            ..._programFacts(context, m.program, opts, hasPlace: m.hallAr.isNotEmpty || m.hallEn.isNotEmpty),
          ],
          calendarDays: [if (m.weekday != null) m.weekday!],
          validFrom: m.weekday != null ? m.validFrom : null,
          validUntil: m.weekday != null ? m.validUntil : null,
          reminderTitle: {'ar': m.nameAr, 'en': m.nameEn},
          start: m.start,
          end: m.end,
          onSite: true,
        );
      case Activity a:
        return _Entry(
          title: context.pick(a.titleAr, a.titleEn),
          icon: activityIcon(a.category),
          details: a.details,
          fallbackExternalUrl: a.link,
          cover: a.image,
          imageStyle: styleFor('activities', a.imageStyle),
          facts: [
            _Fact(
              Icons.schedule_rounded,
              context.tr('schedule'),
              isolateWesternNumeralsInText(context.pick(a.scheduleAr, a.scheduleEn), isRtl: context.isAr),
            ),
            _Fact(Icons.cake_outlined, context.tr('ages'), a.ageRange.isEmpty ? '' : formatWesternBidi(a.ageRange)),
          ],
          summary: context.pick(a.descAr, a.descEn),
          onSite: true,
          whatsappFromPhone: true,
        );
      case Facility f:
        return _Entry(
          title: context.pick(f.nameAr, f.nameEn),
          icon: facilityIcon(f.type),
          details: f.details,
          cover: f.image,
          imageStyle: styleFor('facilities', f.imageStyle),
          facts: [
            _Fact(
              Icons.schedule_rounded,
              context.tr('factHours'),
              isolateWesternNumeralsInText(context.pick(f.hoursAr, f.hoursEn), isRtl: context.isAr),
            ),
          ],
          summary: context.pick(f.descAr, f.descEn),
          onSite: true,
          whatsappFromPhone: true,
          isHall: f.type == 'halls',
        );
      case Priest p:
        final rank = context.tr(p.rank == 'hegumen' ? 'hegumen' : 'priest');
        return _Entry(
          title: context.isAr ? p.name : (p.nameEn.isNotEmpty ? p.nameEn : p.name),
          subtitle: rank,
          icon: p.departed ? Icons.local_florist_rounded : Icons.person_rounded,
          details: p.details,
          cover: p.displayImage,
          imageStyle: styleFor('priests', p.imageStyle),
          pills: [
            Pill(rank, color: context.pal.goldText),
            if (p.departed) Pill(context.tr('opt_departed'), color: context.pal.muted, icon: Icons.local_florist_outlined),
          ],
          facts: [
            if (p.ordinationDate.isNotEmpty) _Fact(Icons.event_outlined, context.tr('ordained'), date(p.ordinationDate)),
            if (p.hegumenDate.isNotEmpty)
              _Fact(Icons.workspace_premium_outlined, context.tr('hegumenSince'), date(p.hegumenDate)),
            if (p.departed && p.departedDate.isNotEmpty)
              _Fact(Icons.local_florist_outlined, context.tr('departedOn'), date(p.departedDate)),
          ],
          summary: context.pick(p.bioAr, p.bioEn),
        );
      case Saint s:
        return _Entry(
          title: context.pick(s.nameAr, s.nameEn),
          icon: Icons.auto_awesome_rounded,
          details: s.details,
          cover: s.image,
          imageStyle: styleFor('saints', s.imageStyle),
          facts: [
            _Fact(Icons.event, context.tr('feast'), context.pick(s.feastCopticAr, s.feastCopticEn)),
            _Fact(Icons.event_note_outlined, context.tr('factGregorian'), context.pick(s.feastGregorianAr, s.feastGregorian)),
          ],
          summary: context.pick(s.bioAr, s.bioEn),
        );
      case Milestone m:
        return _Entry(
          title: context.pick(m.titleAr, m.titleEn),
          icon: Icons.history_edu_rounded,
          details: m.details,
          cover: m.image,
          imageStyle: styleFor('milestones', m.imageStyle),
          facts: [if (m.year != null) _Fact(Icons.history_edu_outlined, context.tr('factYear'), localDigits(context, '${m.year}'))],
          summary: context.pick(m.descAr, m.descEn),
        );
    }
    return _Entry(title: '', icon: Icons.info_outline, details: _detailsOf(item));
  }
}

/// Card title of a related item (same wording as its detail page title).
String _titleOf(BuildContext context, Object o) => switch (o) {
      Meeting m => context.pick(m.nameAr, m.nameEn),
      Activity a => context.pick(a.titleAr, a.titleEn),
      Facility f => context.pick(f.nameAr, f.nameEn),
      Priest p => context.isAr ? p.name : (p.nameEn.isNotEmpty ? p.nameEn : p.name),
      Saint s => context.pick(s.nameAr, s.nameEn),
      Milestone m => context.pick(m.titleAr, m.titleEn),
      _ => '',
    };

/// Grouping used to suggest related items first: meetings by stage group,
/// activities by category, priests by serving / departed. Null = no grouping.
Object? _groupOf(Object o) => switch (o) {
      Meeting m => meetingGroupOf(m.stage),
      Activity a => a.category,
      Priest p => p.departed,
      _ => null,
    };

/// "Back to …" link at the top of the page body.
class _BackLink extends StatelessWidget {
  final String parent;
  const _BackLink({required this.parent});

  @override
  Widget build(BuildContext context) => Align(
        alignment: AlignmentDirectional.centerStart,
        child: TextButton.icon(
          key: const Key('detailBackLink'),
          onPressed: () => goBackTo(context, parent),
          icon: const Icon(Icons.arrow_back_rounded, size: 18),
          label: Text(backToLabel(context, parent)),
        ),
      );
}

class _Unavailable extends StatelessWidget {
  final String parent;
  const _Unavailable({required this.parent});

  @override
  Widget build(BuildContext context) => PageBody(key: const Key('itemUnavailable'), children: [
        const SizedBox(height: 40),
        Icon(Icons.visibility_off_rounded, size: 64, color: context.pal.muted),
        const SizedBox(height: 12),
        Text(context.tr('itemUnavailable'), textAlign: TextAlign.center, style: Theme.of(context).textTheme.titleLarge),
        const SizedBox(height: 6),
        Text(context.tr('itemUnavailableHint'),
            textAlign: TextAlign.center, style: TextStyle(color: context.pal.muted)),
        const SizedBox(height: 16),
        Center(
          child: FilledButton(
            key: const Key('unavailableBack'),
            onPressed: () => goBackTo(context, parent),
            child: Text(backToLabel(context, parent)),
          ),
        ),
      ]);
}

SeasonPreset? _hideMeetingsPreset(FeatureSettings f) =>
    f.seasonPreset?.has(PresetOption.hideMeetings) == true ? f.seasonPreset : null;

class _DetailView extends ConsumerWidget {
  final _Entry entry;
  final String parent;
  final DetailKind kind;
  final String id;

  /// Other items of the same section ("More in this section").
  final List<Object> related;
  const _DetailView(
      {required this.entry, required this.parent, required this.kind, required this.id, this.related = const []});

  /// Poster header: the kind's calligraphic accent above the title. Saints
  /// stand in a gold halo over the Nile at sunset (the posters' composition):
  /// their own icon when one is uploaded, otherwise the painted patron
  /// (decorative) or a drawn cross.
  Widget _header(BuildContext context, _Entry e, MediaImage? cover) {
    final accent = context.tr(switch (kind) {
      DetailKind.saint => 'accent_saint',
      DetailKind.priest => 'accent_priest',
      DetailKind.milestone => 'accent_milestone',
      DetailKind.meeting => 'accent_education',
      DetailKind.activity => 'accent_activities',
      DetailKind.facility => 'accent_services',
    });
    if (kind != DetailKind.saint) return PageHeader(title: e.title, subtitle: e.subtitle, icon: e.icon, accent: accent);
    final size = MediaQuery.sizeOf(context).width < 600 ? 200.0 : 270.0;
    final painting = ArtAssets.paintingForSaint(id);
    return PageHeader(
      title: e.title,
      subtitle: e.subtitle,
      icon: e.icon,
      accent: accent,
      backdrop: ArtAssets.nile,
      portrait: HaloPortrait(
        key: const Key('saintHalo'),
        size: size,
        child: ItemImage(
          key: cover == null ? null : const Key('detailCover'),
          image: cover,
          size: size,
          circle: true,
          alignment: kPortraitAlignment,
          label: e.title,
          placeholder: painting == null
              ? const HaloCrossFill()
              : ExcludeSemantics(
                  child: Image.asset(
                    painting,
                    fit: BoxFit.cover,
                    alignment: kPortraitAlignment,
                    cacheWidth: slotCacheWidth(context, painting, size),
                  ),
                ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final e = entry;
    final d = e.details;
    final primary = context.pal.primary;
    final showImages = d.showDetailImages && ref.watch(featuresProvider.select((f) => f.showImages));
    final cover = showImages ? e.cover : null;
    final gallery = showImages ? d.gallery : const <MediaImage>[];
    final longText = isolateWesternNumeralsInText(context.pick(d.detailsAr, d.detailsEn).trim(), isRtl: context.isAr);
    final summaryText = isolateWesternNumeralsInText(e.summary.trim(), isRtl: context.isAr);
    final facts = e.facts.where((x) => !x.isEmpty).toList();
    final contacts = d.showContacts ? _contactButtons(context, ref, e) : const <Widget>[];
    final note = d.showContacts
        ? isolateWesternNumeralsInText(context.pick(d.contactNoteAr, d.contactNoteEn).trim(), isRtl: context.isAr)
        : '';
    final links = ref.watch(featuresProvider.select((f) => itemSocialsShown(d, f))) ? _linkButtons(context, e) : const <Widget>[];
    final startMin = parseHm(e.start);
    final (:nextStart, :showPaused) = _resolveSchedule(ref, e, startMin);
    final pills = [
      ...e.pills,
      if (showPaused)
        Pill(
          context.tr('currentlyPaused'),
          key: const Key('detailPausedPill'),
          icon: Icons.pause_circle_outline_rounded,
          color: context.pal.muted,
        ),
    ];
    final actions = _quickActions(context, ref, e, nextStart: nextStart, startMin: startMin);
    final isPriest = kind == DetailKind.priest;

    return PageBody(
      key: const Key('itemDetailPage'),
      maxContentWidth: 880,
      header: _header(context, e, cover),
      children: [
        // Phones get the shell's Back arrow (INV-NAV-02); desktop keeps this link.
        if (shellIsWide(context)) ...[_BackLink(parent: parent), const SizedBox(height: 4)],
        if (isPriest) ...[
          _PriestHeaderCard(
            title: e.title,
            cover: cover,
            pills: pills,
            facts: facts,
          ),
          if (actions.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 12),
              child: _DetailFactsCard(facts: const [], actions: actions),
            ),
        ] else ...[
          if (pills.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: Wrap(spacing: 8, runSpacing: 6, crossAxisAlignment: WrapCrossAlignment.center, children: [
                ...pills,
              ]),
            ),
          // Saints show their icon in the header's halo instead (unless an
          // admin chose the banner style for them).
          if (cover != null && (kind != DetailKind.saint || e.imageStyle == ImageStyles.banner))
            Padding(
              padding: const EdgeInsets.only(bottom: Space.m),
              child: Center(
                child: ConstrainedBox(
                  constraints: BoxConstraints(maxWidth: e.imageStyle == ImageStyles.banner ? double.infinity : 640),
                  child: DetailCover(
                    key: const Key('detailCover'),
                    style: e.imageStyle,
                    image: cover,
                    label: e.title,
                    portrait: kind == DetailKind.saint || kind == DetailKind.priest || kind == DetailKind.meeting,
                  ),
                ),
              ),
            ),
          if (facts.isNotEmpty || actions.isNotEmpty)
            _DetailFactsCard(facts: facts, actions: actions),
        ],
        if (summaryText.isNotEmpty || longText.isNotEmpty)
          KeyedSubtree(
            key: const Key('detailDescriptionCard'),
            child: _DetailBioCard(summary: summaryText, longText: longText),
          ),
        if (d.extraFields.isNotEmpty) ...[
          SectionTitle(context.tr('moreInfo'), icon: Icons.list_alt_rounded),
          ResponsiveGrid(
            minItemWidth: 260,
            maxColumns: d.extraFields.length == 2 ? 2 : 3,
            children: [for (final c in d.extraFields) _FieldCard(field: c)],
          ),
        ],
        if (gallery.isNotEmpty) ...[
          SectionTitle(context.tr('photos'), icon: Icons.photo_library_outlined),
          Builder(builder: (context) {
            final labels = [
              for (var i = 0; i < gallery.length; i++)
                context.tr('photoOf', {'n': localDigits(context, '${i + 1}'), 's': e.title}),
            ];
            if (gallery.length == 1) {
              return Align(
                alignment: AlignmentDirectional.centerStart,
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 480),
                  child: KeyedSubtree(
                    key: const ValueKey('galleryThumb-0'),
                    child: FittedCover(
                      key: const Key('singleGalleryPhoto'),
                      image: gallery.first,
                      label: labels.first,
                      aspectRatio: 16 / 10,
                      maxHeight: 280,
                      radius: 14,
                      enlargeOnTap: true,
                    ),
                  ),
                ),
              );
            }
            return Wrap(spacing: 10, runSpacing: 10, children: [
              for (var i = 0; i < gallery.length; i++)
                ItemImage(
                  key: ValueKey('galleryThumb-$i'),
                  image: gallery[i],
                  size: 104,
                  circle: false,
                  label: labels[i],
                  onTap: () => showImageViewer(
                    context,
                    gallery[i],
                    loader: ref.read(mediaRepositoryProvider)?.load,
                    label: labels[i],
                    gallery: gallery,
                    galleryLabels: labels,
                    initialIndex: i,
                  ),
                  placeholder: Container(
                    width: 104,
                    height: 104,
                    decoration: BoxDecoration(color: context.pal.surfaceAlt, borderRadius: BorderRadius.circular(kIconTileRadius)),
                    child: Icon(Icons.image_outlined, color: primary),
                  ),
                ),
            ]);
          }),
        ],
        if (contacts.isNotEmpty || note.isNotEmpty) ...[
          SectionTitle(context.tr('contactRegister'), icon: Icons.call_rounded),
          if (contacts.isNotEmpty) Wrap(spacing: 8, runSpacing: 8, children: contacts),
          if (note.isNotEmpty)
            Container(
              key: const Key('detailContactNote'),
              margin: const EdgeInsets.only(top: 10),
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: context.pal.background,
                borderRadius: BorderRadius.circular(kBannerRadius),
                border: Border.all(color: context.pal.ornament.withValues(alpha: 0.5)),
              ),
              child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Icon(Icons.info_outline_rounded, color: context.pal.goldText),
                const SizedBox(width: 10),
                Expanded(child: Text(note, style: TextStyle(height: 1.6, color: context.pal.ink))),
              ]),
            ),
        ],
        if (links.isNotEmpty) ...[
          SectionTitle(context.tr('itemLinks'), icon: Icons.link_rounded, compact: true),
          if (links.length == 1)
            Center(
              child: Wrap(
                alignment: WrapAlignment.center,
                spacing: 8,
                runSpacing: 8,
                children: links,
              ),
            )
          else
            PosterSurfaceCard(
              variant: PosterSurfaceVariant.parchment,
              elevated: false,
              padding: const EdgeInsets.all(14),
              child: Center(
                child: Wrap(
                  alignment: WrapAlignment.center,
                  spacing: 8,
                  runSpacing: 8,
                  children: links,
                ),
              ),
            ),
        ],
        if (related.isNotEmpty) ...[
          SectionTitle(context.tr('relatedItems'), icon: Icons.grid_view_rounded, compact: true),
          Column(key: const Key('detailRelated'), crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            for (final o in related) _RelatedLink(kind: kind, id: _idOf(o), title: _titleOf(context, o), icon: e.icon),
          ]),
        ],
      ],
    );
  }

  ({DateTime? nextStart, bool showPaused}) _resolveSchedule(WidgetRef ref, _Entry e, int? startMin) {
    if (e.calendarDays.isEmpty) return (nextStart: null, showPaused: false);
    final isMeeting = kind == DetailKind.meeting;
    final pausePreset = isMeeting ? ref.watch(featuresProvider.select(_hideMeetingsPreset)) : null;
    final window = ValidityWindow(validFrom: e.validFrom, validUntil: e.validUntil);
    final hasValidity = e.validFrom != null || e.validUntil != null;
    final isAllowed = isMeeting ? (DateTime t) => !isMeetingsPausedAt(t, preset: pausePreset) : null;
    bool pausedAt(DateTime t, DateTime? next) =>
        isMeeting &&
        (isMeetingsPausedAt(t, preset: pausePreset) ||
            (hasValidity &&
                next == null &&
                (startMin != null || !isWithinValidityDates(e.validFrom, e.validUntil, CairoTime.fromInstant(t)))));
    ref.watch(nowProvider.select((n) {
      final t = n.value ?? DateTime.now();
      final next = nextValidWeeklyStart(e.calendarDays, startMin, t, window: window, isAllowed: isAllowed);
      return Object.hash(next?.millisecondsSinceEpoch, pausedAt(t, next));
    }));
    final now = ref.read(nowProvider).value ?? DateTime.now();
    final nextStart = nextValidWeeklyStart(e.calendarDays, startMin, now, window: window, isAllowed: isAllowed);
    return (nextStart: nextStart, showPaused: pausedAt(now, nextStart));
  }

  String? _resolveDetailHallRoute(WidgetRef ref) {
    final manualWeddingOff = ref.watch(featuresProvider.select((f) => f.weddingBookingOff));
    final stored = ref.watch(contactSettingsProvider).value ?? ContactSettings.defaults;
    final seasons = ref.watch(seasonsProvider).value ?? const <Season>[];
    final now = ref.watch(seasonsScheduleNowProvider);
    final effectiveOff = isWeddingBookingEffectivelyOff(
      weddingBookingOff: manualWeddingOff,
      seasons: seasons,
      now: now,
    );
    final effectiveCfg = effectiveContactSettings(
      stored: stored,
      weddingBookingOff: manualWeddingOff,
      seasons: seasons,
      now: now,
    );
    return resolveHallBookingRoute(effectiveCfg, weddingBookingOff: effectiveOff);
  }

  /// Add to calendar (weekly items), directions to the church (on-site
  /// items, while the contact-info section is on) and share (every page).
  List<Widget> _quickActions(
    BuildContext context,
    WidgetRef ref,
    _Entry e, {
    required DateTime? nextStart,
    required int? startMin,
  }) {
    final contactInfoOn = ref.watch(sectionEnabled(Sections.contactInfo));
    final settings = contactInfoOn ? ref.watch(settingsProvider).value : null;
    final contactFormOn = e.isHall && ref.watch(sectionEnabled(Sections.contactForm));
    final hallRoute = contactFormOn ? _resolveDetailHallRoute(ref) : null;
    final english = !context.isAr;
    final url = absoluteDetailUrl(kCanonicalOrigin, kind, id, english: english);
    return [
      if (hallRoute != null)
        ActionChipButton(
          key: const Key('detailBookHall'),
          icon: Icons.event_available_rounded,
          label: context.tr('bookHall'),
          semanticLabel: actionSemanticLabel(context.tr('bookHall'), e.title),
          color: context.pal.primary,
          onTap: () => context.go(hallRoute),
        ),
      if (nextStart != null && startMin != null)
        AddToCalendarButton(
          key: const Key('detailAddToCalendar'),
          uid: '${kind.name}-$id@maximos-domadios',
          title: e.title,
          startsAt: nextStart,
          endsAt: calendarEndsAt(nextStart, startMinutes: startMin, endMinutes: parseHm(e.end)),
          recurringWeekly: true,
          recurUntil: e.validUntil,
          description: url,
          location: calendarLocation(context, settings),
          filename: safeIcsFilename('${kind.name}_$id', fallback: kind.name),
        ),
      if (kind == DetailKind.meeting && nextStart != null)
        RemindMeButton(
          eventKey: EventKey.meeting(id),
          title: e.reminderTitle.isNotEmpty ? e.reminderTitle : {'ar': e.title, 'en': e.title},
          startsAt: nextStart,
          endsAt: calendarEndsAt(nextStart, startMinutes: startMin!, endMinutes: parseHm(e.end)),
          recurring: true,
          recurUntil: e.validUntil,
          location: calendarLocation(context, settings),
          description: url,
        ),
      if (e.onSite && settings != null && _hasDestination(settings))
        ActionChipButton(
          key: const Key('detailDirections'),
          icon: Icons.directions_rounded,
          label: context.tr('directions'),
          semanticLabel: actionSemanticLabel(context.tr('directions'), e.title),
          color: context.pal.barEdge ?? context.pal.bar,
          onTap: () => openUrl(mapsDirectionsUrl(settings)),
        ),
      ShareLinkButton(
        key: const Key('detailShare'),
        url: url,
        title: e.title,
      ),
    ];
  }

  List<Widget> _contactButtons(BuildContext context, WidgetRef ref, _Entry e) {
    final d = e.details;
    final phone = d.contactPhone.trim();
    final wa = d.whatsapp.trim().isNotEmpty
        ? d.whatsapp.trim()
        : (e.whatsappFromPhone && isEgyptianMobile(phone) ? phone : '');
    return [
      if (phone.isNotEmpty)
        ActionChipButton(
          key: const Key('detailCall'),
          icon: Icons.call,
          label: '${context.tr('call')} ${ltrIsolate(phone)}',
          semanticLabel: actionSemanticLabel('${context.tr('call')} ${ltrIsolate(phone)}', e.title),
          color: context.pal.bar,
          onTap: () => callPhone(phone),
        ),
      if (wa.isNotEmpty)
        ActionChipButton(
          key: const Key('detailWhatsapp'),
          icon: Icons.chat_rounded,
          label: context.tr('whatsapp'),
          semanticLabel: actionSemanticLabel(context.tr('whatsapp'), e.title),
          color: whatsappGreen,
          onTap: () => openWhatsApp(wa),
        ),
    ];
  }

  List<Widget> _linkButtons(BuildContext context, _Entry e) {
    final d = e.details;
    final pal = context.pal;
    final poster = pal.poster;
    Widget link(String key, IconData icon, String label, Color color, String url) {
      final sLabel = actionSemanticLabel(label, e.title);
      final pillBg = pal.dark ? pal.surface : poster.parchmentSurface;
      final medallionBg = poster.gold.withValues(alpha: pal.dark ? 0.24 : 0.16);
      final effectiveMedallionBg = Color.alphaBlend(medallionBg, pillBg);
      final iconColor = pal.dark
          ? poster.parchmentInk
          : readableOn(pal.primary, [effectiveMedallionBg, pillBg]);
      return OutlinedButton.icon(
        key: Key(key),
        style: OutlinedButton.styleFrom(
          backgroundColor: pillBg,
          foregroundColor: poster.parchmentInk,
          side: BorderSide(color: poster.goldBorder, width: 1.2),
          shape: const StadiumBorder(),
          minimumSize: const Size(48, 48),
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
          textStyle: const TextStyle(fontFamily: AppFonts.body, fontWeight: FontWeight.w700, fontSize: 13.5),
        ),
        onPressed: () => openUrl(url),
        icon: ExcludeSemantics(
          child: Container(
            width: 26,
            height: 26,
            decoration: BoxDecoration(
              color: effectiveMedallionBg,
              shape: BoxShape.circle,
              border: Border.all(color: poster.gold.withValues(alpha: 0.35), width: 0.8),
            ),
            child: Icon(icon, size: 15, color: iconColor),
          ),
        ),
        label: Semantics(label: sLabel, child: ExcludeSemantics(child: Text(label))),
      );
    }
    final external = d.externalUrl.trim().isNotEmpty ? d.externalUrl.trim() : e.fallbackExternalUrl.trim();
    final externalLabel = context.pick(d.externalLabelAr.trim(), d.externalLabelEn.trim());
    final isExtFb = _hostMatches(external, const ['facebook.com', 'fb.com', 'fb.me']);
    final isExtYt = _hostMatches(external, const ['youtube.com', 'youtu.be']);
    final isExtIg = _hostMatches(external, const ['instagram.com']);
    final extIcon = isExtFb
        ? Icons.facebook
        : isExtYt
            ? Icons.smart_display_rounded
            : isExtIg
                ? Icons.photo_camera_rounded
                : Icons.open_in_new_rounded;
    final extColor = isExtFb
        ? facebookBlue
        : isExtYt
            ? youtubeRed
            : isExtIg
                ? instagramPink
                : context.pal.primary;
    final extText = externalLabel.isNotEmpty
        ? externalLabel
        : isExtFb
            ? context.tr('facebookPage')
            : isExtYt
                ? context.tr('youtubeChannel')
                : isExtIg
                    ? context.tr('instagram')
                    : context.tr('openPage');
    return [
      if (d.whatsappUrl.trim().isNotEmpty)
        link('detailWhatsappGroup', Icons.groups_rounded, context.tr('whatsappGroup'), whatsappGreen, d.whatsappUrl.trim()),
      if (d.facebookUrl.trim().isNotEmpty)
        link('detailFacebook', Icons.facebook, context.tr('facebook'), facebookBlue, d.facebookUrl.trim()),
      if (d.youtubeUrl.trim().isNotEmpty)
        link('detailYoutube', Icons.smart_display_rounded, context.tr('youtubeLink'), youtubeRed, d.youtubeUrl.trim()),
      if (d.instagramUrl.trim().isNotEmpty)
        link('detailInstagram', Icons.photo_camera_rounded, context.tr('instagram'), instagramPink, d.instagramUrl.trim()),
      if (external.isNotEmpty) link('detailExternal', extIcon, extText, extColor, external),
    ];
  }
}

/// Cohesive priest profile header grouping portrait photo, name, rank pills,
/// and ordination/service dates into one balanced card.
class _PriestHeaderCard extends StatelessWidget {
  final String title;
  final MediaImage? cover;
  final List<Widget> pills;
  final List<_Fact> facts;
  const _PriestHeaderCard({
    required this.title,
    required this.cover,
    required this.pills,
    required this.facts,
  });

  @override
  Widget build(BuildContext context) {
    final pal = context.pal;
    final portrait = ItemImage(
      key: cover != null ? const Key('detailCover') : const Key('priestPortraitFallback'),
      image: cover,
      size: 120,
      circle: true,
      alignment: kPortraitAlignment,
      label: title,
      placeholder: CircleAvatar(
        radius: 60,
        backgroundColor: pal.surfaceAlt,
        child: Icon(Icons.person_rounded, size: 52, color: pal.primary),
      ),
    );
    final info = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          title,
          style: displayStyle(context, size: 22, color: pal.primary, height: 1.35),
        ),
        if (pills.isNotEmpty) ...[
          const SizedBox(height: 8),
          Wrap(spacing: 8, runSpacing: 6, crossAxisAlignment: WrapCrossAlignment.center, children: pills),
        ],
        if (facts.isNotEmpty) ...[
          const SizedBox(height: 12),
          Semantics(
            container: true,
            label: context.tr('keyFacts'),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [for (final x in facts) _FactRow(fact: x)],
            ),
          ),
        ],
      ],
    );

    return PosterSurfaceCard(
      key: const Key('priestHeroCard'),
      variant: PosterSurfaceVariant.parchment,
      padding: const EdgeInsets.all(Space.card),
      child: LayoutBuilder(
          builder: (context, c) {
            if (c.maxWidth < 520) {
              return Column(
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  portrait,
                  const SizedBox(height: Space.m),
                  SizedBox(width: double.infinity, child: info),
                ],
              );
            }
            return Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                portrait,
                const SizedBox(width: Space.l),
                Expanded(child: info),
              ],
            );
          },
      ),
    );
  }
}

/// One admin-defined "title: value" row.
class _FieldCard extends StatelessWidget {
  final CustomField field;
  const _FieldCard({required this.field});

  @override
  Widget build(BuildContext context) {
    final title = isolateWesternNumeralsInText(context.pick(field.titleAr, field.titleEn).trim(), isRtl: context.isAr);
    final value = isolateWesternNumeralsInText(context.pick(field.valueAr, field.valueEn).trim(), isRtl: context.isAr);
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: context.pal.background,
        borderRadius: BorderRadius.circular(kBannerRadius),
        border: Border.all(color: context.pal.ornament.withValues(alpha: 0.45)),
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        if (title.isNotEmpty)
          Text(title,
              style: TextStyle(fontWeight: FontWeight.w800, color: context.pal.primary, height: 1.4)),
        if (title.isNotEmpty && value.isNotEmpty) const SizedBox(height: 4),
        if (value.isNotEmpty) Text(value, style: TextStyle(height: 1.6, color: context.pal.ink)),
      ]),
    );
  }
}

/// Whether [mapsDirectionsUrl] has a destination (maps query, coordinates or
/// an address); otherwise the directions action is hidden.
bool _hasDestination(ChurchSettings s) =>
    s.mapsQuery.trim().isNotEmpty || (s.lat != null && s.lng != null) || s.addressAr.trim().isNotEmpty;

bool _hostMatches(String url, List<String> domains) {
  final host = Uri.tryParse(url.trim())?.host.toLowerCase() ?? '';
  if (host.isEmpty) return false;
  return domains.any((d) => host == d || host.endsWith('.$d'));
}

/// Top key-information card with inline quick actions (including "Share link")
/// placed on the end (left in RTL) side on wide screens and neatly below on
/// narrow mobile screens.
class _DetailFactsCard extends StatelessWidget {
  final List<_Fact> facts;
  final List<Widget> actions;
  const _DetailFactsCard({required this.facts, required this.actions});

  Widget _buildContent(BoxConstraints constraints) {
    if (facts.isEmpty) {
      return Align(
        alignment: AlignmentDirectional.centerStart,
        child: Wrap(key: const Key('detailActions'), spacing: 8, runSpacing: 8, children: actions),
      );
    }
    final factsCol = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (var i = 0; i < facts.length; i++)
          _FactRow(fact: facts[i], isLast: i == facts.length - 1),
      ],
    );
    if (actions.isEmpty) return factsCol;
    if (constraints.maxWidth >= 560) {
      return Row(
        key: const Key('detailFactsWideRow'),
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(child: factsCol),
          const SizedBox(width: 16),
          ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 320),
            child: Wrap(
              key: const Key('detailActions'),
              alignment: WrapAlignment.end,
              spacing: 8,
              runSpacing: 8,
              children: actions,
            ),
          ),
        ],
      );
    }
    if (constraints.maxWidth < 380) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          factsCol,
          const SizedBox(height: 12),
          Column(
            key: const Key('detailActions'),
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (var i = 0; i < actions.length; i++) ...[
                if (i > 0) const SizedBox(height: 8),
                SizedBox(width: double.infinity, child: actions[i]),
              ],
            ],
          ),
        ],
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        factsCol,
        const SizedBox(height: 12),
        Align(
          alignment: AlignmentDirectional.centerStart,
          child: Wrap(
            key: const Key('detailActions'),
            alignment: WrapAlignment.start,
            spacing: 8,
            runSpacing: 8,
            children: actions,
          ),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) => Semantics(
        container: true,
        label: context.tr('keyFacts'),
        child: PosterSurfaceCard(
          key: const Key('detailFacts'),
          variant: PosterSurfaceVariant.parchment,
          padding: const EdgeInsets.all(16),
          child: LayoutBuilder(builder: (context, constraints) => _buildContent(constraints)),
        ),
      );
}

/// Soft white card (~85% opacity in light mode, legible dark surface in dark
/// mode) wrapping the description and biography text on detail pages.
class _DetailBioCard extends StatelessWidget {
  final String summary;
  final String longText;
  const _DetailBioCard({required this.summary, required this.longText});

  @override
  Widget build(BuildContext context) {
    final pal = context.pal;
    return PosterSurfaceCard(
      key: const Key('detailBioCard'),
      variant: PosterSurfaceVariant.parchment,
      margin: const EdgeInsets.only(top: 12),
      padding: const EdgeInsets.all(18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (summary.isNotEmpty)
            Text(summary, style: TextStyle(height: 1.8, fontSize: 15, color: pal.ink)),
          if (summary.isNotEmpty && longText.isNotEmpty) const SizedBox(height: 12),
          if (longText.isNotEmpty)
            SelectableText(
              longText,
              key: const Key('detailText'),
              style: TextStyle(height: 1.8, fontSize: 15, color: pal.ink),
            ),
        ],
      ),
    );
  }
}

/// One labelled "Key information" row: icon, small label, value below.
class _FactRow extends StatelessWidget {
  final _Fact fact;
  final bool isLast;
  const _FactRow({required this.fact, this.isLast = false});

  @override
  Widget build(BuildContext context) {
    final primary = context.pal.primary;
    return Padding(
      padding: EdgeInsets.only(bottom: isLast ? 0 : 10),
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Padding(
          padding: const EdgeInsets.only(top: 2),
          child: Icon(fact.icon, size: 20, color: primary),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(fact.label, style: TextStyle(fontSize: 13, color: context.pal.poster.parchmentMuted, height: 1.4)),
            fact.child ??
                Text(fact.text, style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 15, height: 1.5)),
          ]),
        ),
      ]),
    );
  }
}

/// A "More in this section" row: the whole row opens the item's page.
class _RelatedLink extends StatelessWidget {
  final DetailKind kind;
  final String id;
  final String title;
  final IconData icon;
  const _RelatedLink({required this.kind, required this.id, required this.title, required this.icon});

  @override
  Widget build(BuildContext context) {
    final primary = context.pal.primary;
    final route = detailPathFor(kind, id);
    void open() => context.go(route);
    return PosterSurfaceCard(
      variant: PosterSurfaceVariant.parchment,
      elevated: false,
      margin: const EdgeInsets.only(bottom: 8),
      padding: EdgeInsets.zero,
      child: Material(
        type: MaterialType.transparency,
        child: Semantics(
          container: true,
          link: true,
          linkUrl: Uri.parse(route),
          label: actionSemanticLabel(context.tr('details'), title),
          child: FocusRingInkWell(
            inkWellKey: ValueKey('relatedLink-$id'),
            borderRadius: BorderRadius.circular(kPosterRadius),
            focusBorderColor: primary,
            onTap: open,
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 48),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                child: ExcludeSemantics(
                  child: Row(children: [
                    Icon(icon, color: primary),
                    const SizedBox(width: 12),
                    Expanded(child: Text(title, style: const TextStyle(fontWeight: FontWeight.w700, height: 1.4))),
                    const SizedBox(width: 8),
                    Icon(Icons.chevron_right_rounded, color: primary),
                  ]),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
