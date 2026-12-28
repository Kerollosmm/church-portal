import 'package:flutter/foundation.dart' show SynchronousFuture;
import 'package:material_ui/material_ui.dart';

import 'domain/item_detail.dart';
import 'ui/admin/admin_page.dart';
import 'ui/pages/about_page.dart';
import 'ui/pages/activities_page.dart';
import 'ui/pages/assistant_page.dart';
import 'ui/pages/category_page.dart';
import 'ui/pages/contact_page.dart';
import 'ui/pages/custom_page.dart';
import 'ui/pages/donations_page.dart';
import 'ui/pages/education_page.dart';
import 'ui/pages/item_detail_page.dart';
import 'ui/pages/mass_schedule_page.dart';
import 'ui/pages/news_page.dart';
import 'ui/pages/not_found_page.dart';
import 'ui/pages/notification_health_page.dart';
import 'ui/pages/notifications_page.dart';
import 'ui/pages/public_services_page.dart';
import 'ui/pages/readings_page.dart';
import 'ui/pages/search_page.dart';
import 'ui/widgets/assistant_gate.dart';
import 'ui/widgets/deferred_loader.dart';

Future<void> _alreadyLoaded() => SynchronousFuture<void>(null);

Widget _syncDeferred(String source, WidgetBuilder builder, {bool fullScreen = false}) =>
    DeferredLoader(
      source: source,
      loadLibrary: _alreadyLoaded,
      builder: builder,
      fullScreen: fullScreen,
      immediate: true,
    );

Future<void> preloadNotificationRoutes() => SynchronousFuture<void>(null);

Widget adminPage() => _syncDeferred('admin_page', (_) => const AdminPage(), fullScreen: true);
Widget aboutPage({String? highlightId}) =>
    _syncDeferred('about_page', (_) => AboutPage(highlightId: highlightId));
Widget massSchedulePage({String? initialDay, String? initialSeason, String? highlightId}) => _syncDeferred(
      'mass_schedule_page',
      (_) => MassSchedulePage(initialDay: initialDay, initialSeason: initialSeason, highlightId: highlightId),
    );
Widget educationPage({String? initialFilter, String? highlightId}) =>
    _syncDeferred('education_page', (_) => EducationPage(initialFilter: initialFilter, highlightId: highlightId));
Widget activitiesPage({String? initialCategory, String? highlightId}) =>
    _syncDeferred('activities_page', (_) => ActivitiesPage(initialCategory: initialCategory, highlightId: highlightId));
Widget publicServicesPage({String? highlightId}) =>
    _syncDeferred('public_services_page', (_) => PublicServicesPage(highlightId: highlightId));
Widget contactPage({String? highlightId, String? initialCategory, String? initialSubtype}) => _syncDeferred(
      'contact_page',
      (_) => ContactPage(
        highlightId: highlightId,
        initialCategory: initialCategory,
        initialSubtype: initialSubtype,
      ),
    );
Widget searchPage({required String initialQuery}) =>
    _syncDeferred('search_page', (_) => SearchPage(initialQuery: initialQuery));
Widget notificationsPage() => _syncDeferred('notifications_page', (_) => const NotificationsPage());
Widget newsPage() => _syncDeferred('news_page', (_) => const NewsPage());
Widget categoryPage({required String slug, String? highlightId}) =>
    _syncDeferred('category_page', (_) => CategoryPage(slug: slug, highlightId: highlightId));
Widget customPage({required String slug}) =>
    _syncDeferred('custom_page', (_) => CustomPageView(slug: slug));
Widget donationsPage({String? initialCategoryId}) =>
    _syncDeferred('donations_page', (_) => DonationsPage(initialCategoryId: initialCategoryId));
Widget notificationHealthPage() =>
    _syncDeferred('notification_health_page', (_) => const NotificationHealthPage());
Widget readingsPage({required String dateIso, String? initialTab}) =>
    _syncDeferred('readings_page', (_) => ReadingsPage(dateIso: dateIso, initialTab: initialTab));
Widget itemDetailPage({required DetailKind kind, required String id}) =>
    _syncDeferred('item_detail_page', (_) => ItemDetailPage(kind: kind, id: id));
Widget assistantPage() => _syncDeferred('assistant_page', (_) => const AssistantPage());
Widget assistantGatePage() => _syncDeferred(
      'assistant_gate',
      (_) => AssistantGate(builder: (_) => assistantPage()),
    );
Widget notFoundPage() => _syncDeferred('not_found_page', (_) => const NotFoundPage());
