import 'dart:convert';
import 'dart:io';

import 'package:church_portal/app.dart';
import 'package:church_portal/core/theme.dart';
import 'package:church_portal/data/content_repository.dart';
import 'package:church_portal/data/local_notifications.dart';
import 'package:church_portal/data/media_repository.dart';
import 'package:church_portal/data/seed_data.dart';
import 'package:church_portal/domain/cairo_time.dart';
import 'package:church_portal/domain/models.dart';
import 'package:church_portal/domain/notify_plan.dart';
import 'package:church_portal/state/notify_providers.dart';
import 'package:church_portal/state/providers.dart';
import 'package:church_portal/ui/pages/home_page.dart';
import 'package:church_portal/ui/widgets/cards.dart';
import 'package:church_portal/ui/widgets/common.dart';
import 'package:church_portal/ui/widgets/coptic_cross.dart';
import 'package:church_portal/ui/widgets/golden.dart';
import 'package:church_portal/ui/widgets/item_image.dart';
import 'package:church_portal/ui/widgets/map_embed.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

class _FakeLocalNotifier implements LocalNotifier {
  @override
  Future<void> initialize({void Function(String? payload)? onSelectNotification}) async {}
  @override
  Future<bool> requestPermissions() async => true;
  @override
  Future<bool> areNotificationsEnabled() async => true;
  @override
  Future<bool> canScheduleExactAlarms() async => true;
  @override
  Future<void> schedulePlan(List<PlannedNotification> plan, {String? lang}) async {}
  @override
  Future<void> cancel(int id) async {}
  @override
  Future<void> cancelAll() async {}
  @override
  Future<void> showInstant(int id, String title, String body, {String? channelId, String? payload}) async {}
  @override
  Future<int> pendingCount() async => 0;
  @override
  Future<String?> getLaunchPayload() async => null;
}

class _FixedLocale extends LocaleNotifier {
  final Locale locale;
  _FixedLocale(this.locale);
  @override
  Locale build() => locale;
}

final _now = CairoTime.at(2026, 11, 2, 5 * 60).toUtc(); // Monday 2 Nov 2026, 05:00 Cairo

SeedData _seed({bool pushEnabled = false}) {
  final raw = jsonDecode(File('assets/seed/seed.json').readAsStringSync()) as Map<String, dynamic>;
  if (pushEnabled) {
    final features = Map<String, dynamic>.from(raw['settings']['features'] as Map);
    features['push'] = true;
    raw['settings']['features'] = features;
  }
  return SeedData(raw);
}

List<SemanticsNode> _allSemanticsNodes(WidgetTester tester, {bool includeMerged = false}) {
  var root = tester.getSemantics(find.byType(MaterialApp));
  while (root.parent != null) {
    root = root.parent!;
  }
  final out = <SemanticsNode>[];
  void visit(SemanticsNode n) {
    if (includeMerged || !n.isMergedIntoParent) {
      out.add(n);
    }
    n.visitChildren((child) {
      visit(child);
      return true;
    });
  }
  visit(root);
  return out;
}

Widget _wrapWidget(Widget child, {required Locale locale, SeedData? seed}) {
  final s = seed ?? _seed();
  return ProviderScope(
    overrides: [
      repositoryProvider.overrideWithValue(SeedRepository(s)),
      nowProvider.overrideWith((_) => Stream.value(_now)),
      localNotifierProvider.overrideWithValue(_FakeLocalNotifier()),
      localeProvider.overrideWith(() => _FixedLocale(locale)),
    ],
    child: MaterialApp(
      locale: locale,
      supportedLocales: const [Locale('ar'), Locale('en')],
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      theme: buildTheme(locale),
      home: Directionality(
        textDirection: locale.languageCode == 'ar' ? TextDirection.rtl : TextDirection.ltr,
        child: Scaffold(body: SingleChildScrollView(child: child)),
      ),
    ),
  );
}

Future<void> _pumpRoute(
  WidgetTester tester, {
  required Locale locale,
  required Size size,
  SeedData? seed,
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);

  final container = ProviderContainer(overrides: [
    repositoryProvider.overrideWithValue(SeedRepository(seed ?? _seed())),
    nowProvider.overrideWith((_) => Stream.value(_now)),
    localNotifierProvider.overrideWithValue(_FakeLocalNotifier()),
    localeProvider.overrideWith(() => _FixedLocale(locale)),
  ]);
  addTearDown(container.dispose);

  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: const ChurchPortalApp(),
    ),
  );
  await tester.pumpAndSettle();
}

final _png1x1 = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg==',
);

void main() {
  for (final locale in const [Locale('ar'), Locale('en')]) {
    final isAr = locale.languageCode == 'ar';
    final langTag = isAr ? 'RTL ar' : 'LTR en';

    testWidgets('decorative visuals are excluded from semantics ($langTag)', (tester) async {
      final sem = tester.ensureSemantics();

      await tester.pumpWidget(_wrapWidget(
        Column(
          children: [
            const CopticCross(size: 32),
            const SealTab(width: 68, height: 96),
            const HaloCrossFill(),
            const SkeletonBox(height: 18, width: 120),
            const TextScrim(child: Text('scrim-label')),
            TitleRibbon(isAr ? 'شريط العنوان' : 'Title ribbon', icon: Icons.place_outlined),
            Pill(isAr ? 'موسم نشط' : 'Active season', icon: Icons.auto_awesome),
            IconLine(Icons.place_outlined, isAr ? 'العصافرة' : 'El-Asafra'),
            const Text('sentinel-leaf'),
          ],
        ),
        locale: locale,
      ));
      await tester.pump();

      final nodes = _allSemanticsNodes(tester);
      final labels = [for (final n in nodes) if (n.label.isNotEmpty) n.label];
      // Real text remains readable.
      expect(labels.any((l) => l.contains('scrim-label')), isTrue);
      expect(labels.any((l) => l.contains(isAr ? 'شريط العنوان' : 'Title ribbon')), isTrue);
      expect(labels.any((l) => l.contains(isAr ? 'موسم نشط' : 'Active season')), isTrue);
      expect(labels.any((l) => l.contains(isAr ? 'العصافرة' : 'El-Asafra')), isTrue);
      expect(labels.any((l) => l.contains('sentinel-leaf')), isTrue);
      // Purely decorative CopticCross / SealTab / HaloCrossFill / SkeletonBox add zero image or empty container leaves.
      expect(nodes.where((n) => n.flagsCollection.isImage), isEmpty);
      expect(
        nodes.where((n) => n.label.isEmpty && !n.hasChildren && !n.flagsCollection.isButton && n.tooltip.isEmpty),
        isEmpty,
      );
      sem.dispose();
    });

    testWidgets('content images keep semanticLabel without stray empty child nodes ($langTag)', (tester) async {
      final sem = tester.ensureSemantics();

      final alt = isAr ? 'صورة قداس العيد' : 'Feast liturgy photo';
      await tester.pumpWidget(_wrapWidget(
        SizedBox(
          width: 120,
          height: 90,
          child: MediaImageView(
            image: MediaImage.inline('m1', alt: alt),
            loader: (_) async => _png1x1,
            semanticLabel: alt,
            cache: MediaCache(),
            placeholder: const SizedBox.shrink(),
          ),
        ),
        locale: locale,
      ));
      await tester.pump();
      await tester.pump();
      await tester.runAsync(() => Future.delayed(const Duration(milliseconds: 50)));
      await tester.pumpAndSettle();

      final nodes = _allSemanticsNodes(tester);
      expect(find.byType(Image), findsOneWidget);
      final imgNodes = nodes.where((n) => n.flagsCollection.isImage && n.label.contains(alt)).toList();
      expect(
        imgNodes,
        hasLength(1),
        reason: 'nodes: ${nodes.map((n) => 'id=${n.id} img=${n.flagsCollection.isImage} label=${n.label}').join(' | ')}',
      );
      expect(imgNodes.single.hasChildren, isFalse);
      sem.dispose();
    });

    testWidgets('single-action DirectoryCard merges into one tapable node with full labels ($langTag)', (tester) async {
      final sem = tester.ensureSemantics();

      final title = isAr ? 'مواعيد القداسات' : 'Mass schedule';
      final sub = isAr ? 'جدول القداسات والعشيات' : 'Weekly & seasonal schedule';
      await tester.pumpWidget(_wrapWidget(
        DirectoryCard(
          icon: Icons.access_time_filled_rounded,
          title: title,
          subtitle: sub,
          onTap: () {},
        ),
        locale: locale,
      ));
      await tester.pumpAndSettle();

      final nodes = _allSemanticsNodes(tester);
      final tapNodes = nodes.where((n) => n.getSemanticsData().hasAction(SemanticsAction.tap)).toList();
      expect(tapNodes, hasLength(1));
      final data = tapNodes.single.getSemanticsData();
      expect(data.label, contains(title));
      expect(data.label, contains(sub));
      expect(data.label, contains(isAr ? 'اعرف المزيد' : 'Learn more'));
      var anyUnmergedChild = false;
      tapNodes.single.visitChildren((c) {
        if (!c.isMergedIntoParent) anyUnmergedChild = true;
        return true;
      });
      expect(anyUnmergedChild, isFalse);
      sem.dispose();
    });

    testWidgets('multi-action cards keep each action separately focusable ($langTag)', (tester) async {
      final sem = tester.ensureSemantics();

      final seed = _seed(pushEnabled: true);
      final phone = const PhoneEntry(
        labelAr: 'تليفون الكنيسة',
        labelEn: 'Church office',
        number: '01001234567',
        isMobile: true,
      );
      final liturgy = seed.liturgies.first;

      await tester.pumpWidget(_wrapWidget(
        Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            PhoneRow(phone: phone),
            const NextMassCard(showFullScheduleLink: true),
            LiturgyCard(liturgy: liturgy, showWeekday: true),
            ChurchMap(
              settings: seed.settings,
              mapView: (ctx, url, fallback) => fallback,
            ),
          ],
        ),
        locale: locale,
        seed: seed,
      ));
      await tester.pumpAndSettle();

      final allNodes = _allSemanticsNodes(tester);
      final allText = allNodes.map((n) => n.label).join('\n');

      // PhoneRow: label + number readable; Call & WhatsApp buttons stay 2 distinct tapable nodes.
      final phoneButtons = find.descendant(of: find.byType(PhoneRow), matching: find.byType(IconButton));
      expect(phoneButtons, findsNWidgets(2));
      final phoneButtonIds = {
        for (final el in phoneButtons.evaluate()) tester.getSemantics(find.byWidget(el.widget)).id,
      };
      expect(phoneButtonIds, hasLength(2));
      expect(allText, contains('01001234567'));

      // NextMassCard: title & time readable; Full schedule + action buttons stay distinct tapable nodes.
      expect(allText, contains(isAr ? liturgy.nameAr : liturgy.nameEn));
      expect(allText, contains(isAr ? 'ص' : 'AM'));
      final nextSchedule = find.descendant(
        of: find.byType(NextMassCard),
        matching: find.text(isAr ? 'الجدول الكامل' : 'Full schedule'),
      );
      final nextRemindOrShare = find.descendant(
        of: find.byType(NextMassCard),
        matching: find.byWidgetPredicate(
          (w) => w is AddToCalendarButton || (w is Text && (w.data == (isAr ? 'ذكّرني' : 'Remind me'))),
        ),
      );
      expect(nextSchedule, findsOneWidget);
      expect(nextRemindOrShare, findsWidgets);
      expect(
        tester.getSemantics(nextSchedule).id,
        isNot(tester.getSemantics(nextRemindOrShare.first).id),
      );

      // LiturgyCard: Remind me & Add to calendar stay distinct tapable nodes; title readable.
      final litRemind = find.descendant(
        of: find.byType(LiturgyCard),
        matching: find.text(isAr ? 'ذكّرني' : 'Remind me'),
      );
      final litCalendar = find.descendant(
        of: find.byType(LiturgyCard),
        matching: find.byKey(ValueKey('liturgyCalendar-${liturgy.id}')),
      );
      expect(litRemind, findsOneWidget);
      expect(litCalendar, findsOneWidget);
      expect(tester.getSemantics(litRemind).id, isNot(tester.getSemantics(litCalendar).id));

      // ChurchMap: address readable; Open in Google Maps & Directions stay distinct tapable buttons.
      final mapOpenBtn = find.descendant(
        of: find.byType(ChurchMap),
        matching: find.text(isAr ? 'افتح في خرائط جوجل' : 'Open in Google Maps'),
      );
      final mapDirBtn = find.descendant(
        of: find.byType(ChurchMap),
        matching: find.text(isAr ? 'الاتجاهات (GPS)' : 'Directions (GPS)'),
      );
      expect(tester.getSemantics(mapOpenBtn).id, isNot(tester.getSemantics(mapDirBtn).id));
      expect(allText, contains(isAr ? seed.settings.addressAr : seed.settings.addressEn));
      sem.dispose();
    });

    testWidgets('HomePage preserves heading semantics and excludes painted saint decorative art ($langTag)',
        (tester) async {
      final sem = tester.ensureSemantics();

      await _pumpRoute(tester, locale: locale, size: const Size(1400, 900));
      final nodes = _allSemanticsNodes(tester);
      final headers = nodes.where((n) => n.flagsCollection.isHeader).map((n) => n.label).toList();
      expect(headers, isNotEmpty);

      final heroText = tester.widget<PosterHeading>(find.byKey(const Key('heroTitle'))).title;
      expect(headers.any((h) => h.contains(heroText)), isTrue);

      // Decorative painted saints (when saint.image == null) must not emit empty image nodes.
      final unnamedImgs = nodes.where((n) => n.flagsCollection.isImage && n.label.trim().isEmpty).toList();
      expect(unnamedImgs, isEmpty);
      sem.dispose();
    });
  }
}
