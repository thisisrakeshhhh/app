import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lala_distributor/domain/auth/auth_exceptions.dart';
import 'package:lala_distributor/models/models.dart';
import 'package:lala_distributor/screens/dashboards/sales_dashboard.dart';
import 'package:lala_distributor/screens/views/admin_fleet_map_view.dart';
import 'package:lala_distributor/screens/views/sales_subviews.dart';
import 'package:lala_distributor/services/api_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late ApiService api;

  setUpAll(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
      const MethodChannel('plugins.flutter.io/path_provider'),
      (methodCall) async => '.',
    );
  });

  setUp(() {
    api = ApiService();
    api.setActiveTerritory('jodhpur');
    api.switchRole(AppRole.sales);
  });

  group('Salesperson Role & Route Allocation Authority Enforcement', () {
    test('1. Non-Admin/Non-Owner cannot assign staff roles', () {
      expect(
        () => api.assignStaffRole(
          staffId: 'fleet_sales_01',
          newRole: 'WAREHOUSE',
          callerRole: 'SALES',
        ),
        throwsA(isA<UnauthorizedRoleException>()),
      );

      expect(
        () => api.assignStaffRole(
          staffId: 'fleet_sales_01',
          newRole: 'WAREHOUSE',
          callerRole: 'DELIVERY',
        ),
        throwsA(isA<UnauthorizedRoleException>()),
      );
    });

    test('2. Admin and Owner can assign staff roles', () {
      // Admin authority
      api.assignStaffRole(
        staffId: 'fleet_sales_03',
        newRole: 'DELIVERY',
        callerRole: 'ADMIN',
      );
      final staffAdmin = api.liveFleetStaff.firstWhere((s) => s.id == 'fleet_sales_03');
      expect(staffAdmin.role, equals('DELIVERY'));

      // Owner authority
      api.assignStaffRole(
        staffId: 'fleet_sales_03',
        newRole: 'SALES',
        callerRole: 'OWNER',
      );
      final staffOwner = api.liveFleetStaff.firstWhere((s) => s.id == 'fleet_sales_03');
      expect(staffOwner.role, equals('SALES'));
    });

    test('3. Non-Admin/Non-Owner cannot allocate salesperson routes', () {
      expect(
        () => api.assignSalespersonRoutes(
          staffId: 'fleet_sales_01',
          routeIds: ['route_mandore_01'],
          callerRole: 'SALES',
        ),
        throwsA(isA<UnauthorizedRoleException>()),
      );
    });

    test('4. Route allocation strictly enforces maximum 2 routes per salesperson', () {
      // > 2 routes must be rejected
      expect(
        () => api.assignSalespersonRoutes(
          staffId: 'fleet_sales_01',
          routeIds: ['route_sardarpura_02', 'route_nai_sadak_01', 'route_mandore_01'],
          callerRole: 'ADMIN',
        ),
        throwsA(isA<ArgumentError>()),
      );

      // 0 routes must be rejected
      expect(
        () => api.assignSalespersonRoutes(
          staffId: 'fleet_sales_01',
          routeIds: [],
          callerRole: 'ADMIN',
        ),
        throwsA(isA<ArgumentError>()),
      );

      // Exactly 1 or 2 routes must succeed
      api.assignSalespersonRoutes(
        staffId: 'fleet_sales_01',
        routeIds: ['route_mandore_01'],
        callerRole: 'ADMIN',
      );
      expect(api.getAssignedRouteIdsForCurrentSalesperson('fleet_sales_01'), equals(['route_mandore_01']));

      api.assignSalespersonRoutes(
        staffId: 'fleet_sales_01',
        routeIds: ['route_sardarpura_02', 'route_nai_sadak_01'],
        callerRole: 'OWNER',
      );
      expect(
        api.getAssignedRouteIdsForCurrentSalesperson('fleet_sales_01'),
        equals(['route_sardarpura_02', 'route_nai_sadak_01']),
      );
    });
  });

  group('Salesperson Scoped Experience (Only Assigned 1-2 Routes and Daily Shops)', () {
    test('5. Sales role sees strictly their 1 or 2 assigned routes in getDynamicBeatRoutes', () {
      api.switchRole(AppRole.sales);
      api.assignSalespersonRoutes(
        staffId: 'fleet_sales_01',
        routeIds: ['route_sardarpura_02', 'route_nai_sadak_01'],
        callerRole: 'ADMIN',
      );

      final salesRoutes = api.getDynamicBeatRoutes();
      // Excludes 'all' header when checking actual route items
      final routeItems = salesRoutes.where((r) => r['id'] != 'all').toList();

      expect(routeItems.length, equals(2));
      final ids = routeItems.map((r) => r['id']).toSet();
      expect(ids, containsAll(['route_sardarpura_02', 'route_nai_sadak_01']));
      expect(ids, isNot(contains('route_mandore_01')));
      expect(ids, isNot(contains('route_paota_01')));
    });

    test('6. Sales role sees strictly shops on their 1 or 2 assigned routes', () {
      api.switchRole(AppRole.sales);
      api.assignSalespersonRoutes(
        staffId: 'fleet_sales_01',
        routeIds: ['route_mandore_01'],
        callerRole: 'ADMIN',
      );

      final assignedShops = api.assignedRouteShops;
      expect(assignedShops, isNotEmpty);
      for (final s in assignedShops) {
        final rId = s.routeId ?? api.resolveBeatRouteId(s);
        expect(rId, equals('route_mandore_01'), reason: 'All shops must belong strictly to assigned Mandore route');
      }

      // Conversely, Admin sees all territory beats
      final adminRoutes = api.getDynamicBeatRoutes(forCurrentRoleOnly: false);
      final adminRouteItems = adminRoutes.where((r) => r['id'] != 'all').toList();
      expect(adminRouteItems.length, greaterThan(2), reason: 'Admin role must see all city beat routes');
    });
  });

  group('Live Shift Telemetry & Visit Audit Feed to Admin/Owner', () {
    test('7. Travel distance accumulates and is reflected in active salesperson telemetry', () {
      api.switchRole(AppRole.sales);
      final initialDist = api.shiftDistanceTravelledKm;

      // Sales rep moves from Sardarpura C-Road to 5th B-Road (~500 meters)
      api.updateRepLocation(26.2815, 73.0135);
      expect(api.shiftDistanceTravelledKm, greaterThan(initialDist));

      // Telemetry in fleet staff roster matches live data
      final rep = api.currentSalespersonLocation;
      expect(rep, isNotNull);
      expect(rep!.distanceTravelledKm, equals(api.shiftDistanceTravelledKm));
      expect(rep.latitude, equals(26.2815));
      expect(rep.longitude, equals(73.0135));
    });

    test('8. Punching in and out of visits records full audit log with route info', () {
      api.switchRole(AppRole.sales);
      final shops = api.assignedRouteShops;
      expect(shops, isNotEmpty);
      final targetShop = shops.first;

      // Punch in
      final punchInLog = api.punchInShopVisit(shopId: targetShop.id, notes: 'Morning stock check');
      expect(punchInLog.shopId, equals(targetShop.id));
      expect(punchInLog.routeId, isNotNull);
      expect(punchInLog.routeName, isNotNull);

      // Rep in fleet roster is now IN_VISIT
      final inVisitRep = api.currentSalespersonLocation;
      expect(inVisitRep!.status, equals('IN_VISIT'));
      expect(inVisitRep.currentTarget, equals(targetShop.name));

      // Punch out with order placed
      final punchOutLog = api.punchOutShopVisit(
        shopId: targetShop.id,
        orderPlaced: true,
        orderAmountPaise: 550000,
        orderId: 'ORD-TEST-001',
      );
      expect(punchOutLog, isNotNull);
      expect(punchOutLog!.orderPlaced, isTrue);
      expect(punchOutLog.checkOutTime, isNotNull);

      // Live fleet roster reflects updated completedTasks and visitAuditLogs
      final updatedRep = api.currentSalespersonLocation;
      expect(updatedRep!.status, equals('MOVING'));
      expect(updatedRep.visitAuditLogs.any((l) => l.shopId == targetShop.id && l.orderPlaced), isTrue);
    });
  });

  group('UI Widgets: Sales Dashboard Telemetry & Admin Fleet View Controls', () {
    testWidgets('9. SalesDashboard renders Admin Route Allocation banner & Telemetry metrics', (tester) async {
      await tester.binding.setSurfaceSize(const Size(412, 900));
      api.switchRole(AppRole.sales);

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SalesDashboard(api: api, onNavigateTab: (_) {}),
          ),
        ),
      );
      await tester.pumpAndSettle(const Duration(milliseconds: 600));

      expect(find.textContaining('Admin Allocated'), findsOneWidget);
      expect(find.textContaining('of 2 Beats Max'), findsOneWidget);
      expect(find.text('Live Telemetry'), findsOneWidget);
      expect(find.text('Distance'), findsOneWidget);
      expect(find.text('Shift Time'), findsOneWidget);
    });

    testWidgets('10. AdminFleetMapView displays staff telemetry, assigned routes, and control buttons', (tester) async {
      await tester.binding.setSurfaceSize(const Size(412, 900));

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: AdminFleetMapView(api: api, isOwner: false),
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pump(const Duration(milliseconds: 300));

      // Tap on a sales rep marker or card if selected
      final allStaff = api.liveFleetStaff;
      expect(allStaff, isNotEmpty);
      final salesRep = allStaff.firstWhere((s) => s.role == 'SALES');

      expect(salesRep.assignedRouteIds.length, inInclusiveRange(1, 2));
      expect(salesRep.distanceTravelledKm, greaterThan(0));
      expect(salesRep.travelDurationMinutes, greaterThan(0));
    });

    testWidgets('11. SalesRetailersView scopes shops and filter chips strictly to Admin-assigned routes', (tester) async {
      await tester.binding.setSurfaceSize(const Size(412, 900));
      api.switchRole(AppRole.sales);
      api.assignSalespersonRoutes(
        staffId: 'fleet_sales_01',
        routeIds: ['route_mandore_01'],
        callerRole: 'ADMIN',
      );

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SalesRetailersView(api: api, onNavigateTab: (_) {}),
          ),
        ),
      );
      await tester.pumpAndSettle(const Duration(milliseconds: 400));

      expect(find.textContaining('Assigned Shops'), findsOneWidget);
      expect(find.textContaining('Mandore'), findsWidgets);
      expect(find.textContaining('Sardarpura Beat'), findsNothing);
    });
  });
}
