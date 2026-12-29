import 'package:material_ui/material_ui.dart';

import 'domain/item_detail.dart';
import 'ui/admin/admin_page.dart' deferred as admin_page;
import 'ui/pages/about_page.dart' deferred as about_page;
import 'ui/pages/activities_page.dart' deferred as activities_page;
import 'ui/pages/assistant_page.dart' deferred as assistant_page;
import 'ui/pages/category_page.dart' deferred as category_page;
import 'ui/pages/contact_page.dart' deferred as contact_page;
import 'ui/pages/custom_page.dart' deferred as custom_page;
import 'ui/pages/donations_page.dart' deferred as donations_page;
import 'ui/pages/education_page.dart' deferred as education_page;
import 'ui/pages/item_detail_page.dart' deferred as item_detail_page;
import 'ui/pages/mass_schedule_page.dart' deferred as mass_schedule_page;
import 'ui/pages/news_page.dart' deferred as news_page;
import 'ui/pages/not_found_page.dart' deferred as not_found_page;
import 'ui/pages/notification_health_page.dart' deferred as health_page;
import 'ui/pages/notifications_page.dart' deferred as notifications_page;
import 'ui/pages/public_services_page.dart' deferred as public_services_page;
import 'ui/pages/readings_page.dart' deferred as readings_page;
import 'ui/pages/search_page.dart' deferred as search_page;
import 'ui/widgets/assistant_gate.dart' deferred as assistant_gate;
import 'ui/widgets/deferred_loader.dart';

Widget _webDeferred(
  String source,
  Future<void> Function() loadLibrary,
  WidgetBuilder builder, {
  bool fullScreen = false,
}) =>
    DeferredLoader(
      source: source,
      loadLibrary: loadLibrary,
      builder: builder,
      fullScreen: fullScreen,
    );

Future<void> preloadNotificationRoutes() => Future.wait([
      health_page.loadLibrary(),
      notifications_page.loadLibrary(),
    ]);

Widget adminPage() =>
    _webDeferred('admin_page', admin_page.loadLibrary, (_) => admin_page.AdminPage(), fullScreen: true);
Widget aboutPage({String? highlightId}) =>
    _webDeferred('about_page', about_page.loadLibrary, (_) => about_page.AboutPage(highlightId: highlightId));
Widget massSchedulePage({String? initialDay, String? initialSeason, String? highlightId}) => _webDeferred(
      'mass_schedule_page',
      mass_schedule_page.loadLibrary,
      (_) => mass_schedule_page.MassSchedulePage(
        initialDay: initialDay,
        initialSeason: initialSeason,
        highlightId: highlightId,
      ),
    );
Widget educationPage({String? initialFilter, String? highlightId}) => _webDeferred(
      'education_page',
      education_page.loadLibrary,
      (_) => education_page.EducationPage(initialFilter: initialFilter, highlightId: highlightId),
    );
Widget activitiesPage({String? initialCategory, String? highlightId}) => _webDeferred(
      'activities_page',
      activities_page.loadLibrary,
      (_) => activities_page.ActivitiesPage(initialCategory: initialCategory, highlightId: highlightId),
    );
Widget publicServicesPage({String? highlightId}) => _webDeferred(
      'public_services_page',
      public_services_page.loadLibrary,
      (_) => public_services_page.PublicServicesPage(highlightId: highlightId),
    );
Widget contactPage({String? highlightId, String? initialCategory, String? initialSubtype}) => _webDeferred(
      'contact_page',
      contact_page.loadLibrary,
      (_) => contact_page.ContactPage(
        highlightId: highlightId,
        initialCategory: initialCategory,
        initialSubtype: initialSubtype,
      ),
    );
Widget searchPage({required String initialQuery}) =>
    _webDeferred('search_page', search_page.loadLibrary, (_) => search_page.SearchPage(initialQuery: initialQuery));
Widget notificationsPage() =>
    _webDeferred('notifications_page', notifications_page.loadLibrary, (_) => notifications_page.NotificationsPage());
Widget newsPage() => _webDeferred('news_page', news_page.loadLibrary, (_) => news_page.NewsPage());
Widget categoryPage({required String slug, String? highlightId}) => _webDeferred(
      'category_page',
      category_page.loadLibrary,
      (_) => category_page.CategoryPage(slug: slug, highlightId: highlightId),
    );
Widget customPage({required String slug}) =>
    _webDeferred('custom_page', custom_page.loadLibrary, (_) => custom_page.CustomPageView(slug: slug));
Widget donationsPage({String? initialCategoryId}) => _webDeferred(
      'donations_page',
      donations_page.loadLibrary,
      (_) => donations_page.DonationsPage(initialCategoryId: initialCategoryId),
    );
Widget notificationHealthPage() =>
    _webDeferred('notification_health_page', health_page.loadLibrary, (_) => health_page.NotificationHealthPage());
Widget readingsPage({required String dateIso, String? initialTab}) => _webDeferred(
      'readings_page',
      readings_page.loadLibrary,
      (_) => readings_page.ReadingsPage(dateIso: dateIso, initialTab: initialTab),
    );
Widget itemDetailPage({required DetailKind kind, required String id}) => _webDeferred(
      'item_detail_page',
      item_detail_page.loadLibrary,
      (_) => item_detail_page.ItemDetailPage(kind: kind, id: id),
    );
Widget assistantPage() =>
    _webDeferred('assistant_page', assistant_page.loadLibrary, (_) => assistant_page.AssistantPage());
Widget assistantGatePage() => _webDeferred(
      'assistant_gate',
      assistant_gate.loadLibrary,
      (_) => assistant_gate.AssistantGate(builder: (_) => assistantPage()),
    );
Widget notFoundPage() =>
    _webDeferred('not_found_page', not_found_page.loadLibrary, (_) => not_found_page.NotFoundPage());
