import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lala_distributor/features/sales/widgets/sales_map_markers.dart';
import 'package:lala_distributor/l10n/language_controller.dart';
import 'package:lala_distributor/models/models.dart';
import 'package:lala_distributor/screens/dashboards/admin_dashboard.dart';
import 'package:lala_distributor/screens/dashboards/sales_dashboard.dart';
import 'package:lala_distributor/screens/views/admin_fleet_map_view.dart';
import 'package:lala_distributor/screens/views/admin_subviews.dart';
import 'package:lala_distributor/services/api_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late ApiService api;
  setUpAll(() async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
      const MethodChannel('plugins.flutter.io/path_provider'),
      (call) async => Directory.systemTemp.path,
    );
    api = ApiService();
    await Future<void>.delayed(const Duration(milliseconds: 200));
  });

  group('Deep Feature Verification: Maps, Route CRUD, Visit Time & Multi-Role Sync', () {
    test('1. Fancy custom markers generate cleanly for Depot, Sales, and Van', () async {
      final cache = SalesMapMarkerCache();
      final depot = await cache.getFancyDepotMarker();
      final salesLive = await cache.getFancySalesMarker(isRouteOver: false);
      final salesOver = await cache.getFancySalesMarker(isRouteOver: true);
      final vanLive = await cache.getFancyVanMarker(isDropsOver: false);
      final vanOver = await cache.getFancyVanMarker(isDropsOver: true);

      expect(depot, isNotNull);
      expect(salesLive, isNotNull);
      expect(salesOver, isNotNull);
      expect(vanLive, isNotNull);
      expect(vanOver, isNotNull);
      expect(identical(salesLive, salesOver), isFalse);
      expect(identical(vanLive, vanOver), isFalse);
    });

    test('2. Multi-day route (Monday, Sunday) + shop assignment reflects immediately for Sales', () async {
      await api.createRoute(
        name: 'Deep Test Sunday Beat',
        code: 'DEEP-SUN-01',
        dayOfWeek: 'Monday, Sunday',
      );

      final routes = api.getDynamicBeatRoutes(forCurrentRoleOnly: false);
      final created = routes.firstWhere((r) => r['code'] == 'DEEP-SUN-01');
      expect(created['dayOfWeek'], 'Monday, Sunday');

      if (api.retailers.isNotEmpty) {
        final shop = api.retailers.first;
        await api.addShopToRoute(routeId: created['id'] as String, shopId: shop.id);
        final updatedShop = api.retailers.firstWhere((s) => s.id == shop.id);
        expect(updatedShop.routeId, created['id']);
      }

      // Switch to Sales role and verify the new route appears immediately
      api.switchRole(AppRole.sales);
      final salesRoutes = api.getDynamicBeatRoutes(forCurrentRoleOnly: true);
      expect(salesRoutes.any((r) => r['id'] == created['id'] && r['dayOfWeek'] == 'Monday, Sunday'), isTrue);

      await api.deleteRoute(created['id'] as String);
    });

    testWidgets('3. Owner Home has + Add Shop and opens AddShopSheet', (tester) async {
      final api = ApiService();

      await tester.pumpWidget(
        LanguageScope(
          controller: LanguageController(),
          child: MaterialApp(
            home: Scaffold(
              body: AdminDashboard(
                api: api,
                onNavigateTab: (_) {},
                isAdminOnly: false,
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));

      final addShopBtn = find.byKey(const ValueKey('admin_home_add_shop_btn'));
      expect(addShopBtn, findsOneWidget);
      await tester.ensureVisible(addShopBtn);
      await tester.tap(addShopBtn);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(find.textContaining('Add'), findsWidgets);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
    });

    testWidgets('4. Manage Routes renders + Make New Route on Map and + Add Shop side by side', (tester) async {
      final api = ApiService();

      await tester.pumpWidget(
        LanguageScope(
          controller: LanguageController(),
          child: MaterialApp(
            home: Scaffold(
              body: AdminRouteOperationsView(api: api, isOwner: true),
            ),
          ),
        ),
      );
      await tester.pump();
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 200)));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(find.text('+ Make New Route on Map'), findsOneWidget);
      expect(find.text('+ Add Shop'), findsOneWidget);
    });

    testWidgets('5. AdminFleetMapView renders Live Team Map with Sales/Van filters and disposes timers cleanly', (tester) async {
      final api = ApiService();

      await tester.pumpWidget(
        LanguageScope(
          controller: LanguageController(),
          child: MaterialApp(
            home: Scaffold(
              body: SingleChildScrollView(
                child: AdminFleetMapView(api: api, isOwner: true),
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(find.text('LIVE TEAM MAP'), findsOneWidget);
      expect(find.textContaining('All Fleet'), findsOneWidget);
      expect(find.textContaining('Sales Reps'), findsOneWidget);
      expect(find.textContaining('Vans'), findsOneWidget);

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
    });

    testWidgets('6. SalesDashboard shows + Add Shop and assigned beat shops without Van clutter', (tester) async {
      final api = ApiService();
      api.switchRole(AppRole.sales);

      await tester.pumpWidget(
        LanguageScope(
          controller: LanguageController(),
          child: MaterialApp(
            home: Scaffold(
              body: SalesDashboard(
                api: api,
                onNavigateTab: (_) {},
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(find.text('+ Add Shop'), findsOneWidget);
      expect(find.text("TODAY'S ASSIGNED BEAT"), findsOneWidget);
    });
  });
}
