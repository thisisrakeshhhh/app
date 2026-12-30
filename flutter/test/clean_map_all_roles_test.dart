import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';
import 'package:lala_distributor/screens/dashboards/sales_dashboard.dart';
import 'package:lala_distributor/screens/views/admin_fleet_map_view.dart';
import 'package:lala_distributor/screens/views/admin_subviews.dart';
import 'package:lala_distributor/screens/views/delivery_subviews.dart';
import 'package:lala_distributor/screens/views/sales_route_map_view.dart';
import 'package:lala_distributor/screens/views/warehouse_pick_pack_view.dart';
import 'package:lala_distributor/services/api_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
      const MethodChannel('plugins.flutter.io/path_provider'),
      (MethodCall methodCall) async => '.',
    );
  });

  late ApiService api;

  setUp(() {
    api = ApiService();
  });

  group('Clean Map Architecture Verification Across All Roles', () {
    testWidgets('1. SalesDashboard: Overview mode hides shop pins and renders clean road lines with tap targets', (tester) async {
      await tester.binding.setSurfaceSize(const Size(412, 900));

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SalesDashboard(api: api, onNavigateTab: (_) {}),
          ),
        ),
      );

      await tester.pumpAndSettle(const Duration(milliseconds: 600));

      final mapFinder = find.byType(GoogleMap);
      expect(mapFinder, findsOneWidget);

      final GoogleMap map = tester.widget(mapFinder);

      // In overview ('all' beats), shop markers must NOT be present
      final shopMarkers = map.markers.where((m) => m.markerId.value.startsWith('shop_'));
      expect(shopMarkers, isEmpty, reason: 'All shop pins must be hidden in overview mode');

      // Wide tap target polylines must exist
      final tapPolylines = map.polylines.where((p) => p.polylineId.value.startsWith('tap_target_'));
      expect(tapPolylines, isNotEmpty, reason: 'Wide tap target polylines must be provided for roads');
      for (final p in tapPolylines) {
        expect(p.consumeTapEvents, isTrue);
        expect(p.width, equals(38));
      }
    });

    testWidgets('2. SalesRouteMapView: Overview mode hides shop pins; reveals pins upon selecting a route', (tester) async {
      await tester.binding.setSurfaceSize(const Size(412, 900));

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SalesRouteMapView(
              api: api,
              initialShowGoogleMaps: true,
              onNavigateTab: (_) {},
            ),
          ),
        ),
      );

      await tester.pump(const Duration(milliseconds: 300));
      await tester.pump(const Duration(milliseconds: 300));

      final mapFinder = find.byType(GoogleMap);
      expect(mapFinder, findsOneWidget);

      GoogleMap map = tester.widget(mapFinder);

      // In overview mode, no individual shop pins
      final shopMarkers = map.markers.where((m) =>
          !m.markerId.value.startsWith('delivery_staff_') &&
          m.markerId.value != 'sales_rep_live_location' &&
          m.markerId.value != 'godown_central_depot');
      expect(shopMarkers, isEmpty, reason: 'Shop pins must be hidden in overview');

      // Tapping a specific route chip reveals that route's lettered shop pins
      final routeChipFinder = find.text('Sardarpura Beat');
      if (routeChipFinder.evaluate().isNotEmpty) {
        await tester.tap(routeChipFinder.first);
        await tester.pump(const Duration(milliseconds: 300));
        await tester.pump(const Duration(milliseconds: 300));

        map = tester.widget(mapFinder);
        final routeShopMarkers = map.markers.where((m) =>
            !m.markerId.value.startsWith('delivery_staff_') &&
            m.markerId.value != 'sales_rep_live_location' &&
            m.markerId.value != 'godown_central_depot');
        expect(routeShopMarkers, isNotEmpty, reason: 'Route shop pins must appear when route is selected');
      }
    });

    testWidgets('3. AdminFleetMapView: Overview mode shows all GPS shop pins and tap target polylines', (tester) async {
      await tester.binding.setSurfaceSize(const Size(412, 900));

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: AdminFleetMapView(api: api, isOwner: true, height: 380),
          ),
        ),
      );

      await tester.pump(const Duration(milliseconds: 300));
      await tester.pump(const Duration(milliseconds: 300));

      final mapFinder = find.byType(GoogleMap);
      expect(mapFinder, findsOneWidget);

      final GoogleMap map = tester.widget(mapFinder);

      // Overview mode displays all active shops with valid GPS coordinates
      final expectedShopCount = api.retailers.where((r) => r.latitude != null && r.longitude != null).length;
      final adminShopMarkers = map.markers.where((m) => m.markerId.value.startsWith('admin_shop_'));
      expect(adminShopMarkers.length, equals(expectedShopCount), reason: 'Admin overview must show all GPS shop pins');

      // Polylines have tap targets
      final tapTargets = map.polylines.where((p) => p.polylineId.value.startsWith('tap_fleet_road_'));
      expect(tapTargets, isNotEmpty);
      for (final p in tapTargets) {
        expect(p.consumeTapEvents, isTrue);
        expect(p.width, equals(38));
      }
    });

    testWidgets('4. AdminRouteOperationsView: Territory map renders depot & colored road corridors without shop pins', (tester) async {
      await tester.binding.setSurfaceSize(const Size(412, 900));

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: AdminRouteOperationsView(api: api, isOwner: true),
          ),
        ),
      );

      await tester.pump(const Duration(milliseconds: 300));
      await tester.pump(const Duration(milliseconds: 300));

      // Open Territory Map
      final territoryMapBtn = find.text('Territory Map');
      if (territoryMapBtn.evaluate().isNotEmpty) {
        await tester.tap(territoryMapBtn.first);
        await tester.pump(const Duration(milliseconds: 300));
        await tester.pump(const Duration(milliseconds: 300));

        final mapFinder = find.byType(GoogleMap);
        expect(mapFinder, findsOneWidget);

        final GoogleMap map = tester.widget(mapFinder);

        // In overview: Only central depot marker, 0 shop markers, 0 clutter pins
        expect(map.markers.length, equals(1));
        expect(map.markers.first.markerId.value, equals('depot_central'));

        // Wide tap target polylines present for every dynamic route
        final tapTargets = map.polylines.where((p) => p.polylineId.value.startsWith('tap_map_'));
        expect(tapTargets, isNotEmpty);
        for (final p in tapTargets) {
          expect(p.consumeTapEvents, isTrue);
          expect(p.width, equals(38));
        }
      }
    });

    testWidgets('5. Delivery Trips Overview: Renders clean delivery corridors without stop pins in overview', (tester) async {
      await tester.binding.setSurfaceSize(const Size(412, 900));

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: DeliveryTripsView(api: api),
          ),
        ),
      );

      await tester.pump(const Duration(milliseconds: 300));
      await tester.pump(const Duration(milliseconds: 300));

      final mapFinder = find.byType(GoogleMap);
      expect(mapFinder, findsOneWidget);

      final GoogleMap map = tester.widget(mapFinder);

      // In overview mode: Only van & depot markers, 0 delivery stop pins
      final stopPins = map.markers.where((m) =>
          m.markerId.value != 'delivery_van_current' &&
          m.markerId.value != 'godown_depot_origin');
      expect(stopPins, isEmpty, reason: 'Stop pins must be hidden in delivery overview');

      // Polylines have wide tap target
      final delTapPolylines = map.polylines.where((p) => p.polylineId.value.startsWith('tap_del_road_'));
      expect(delTapPolylines, isNotEmpty);
      for (final p in delTapPolylines) {
        expect(p.consumeTapEvents, isTrue);
        expect(p.width, equals(38));
      }
    });

    testWidgets('6. WarehousePickingView: Packing Dispatch Map renders clean corridors without shop pins in overview', (tester) async {
      await tester.binding.setSurfaceSize(const Size(412, 900));

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: WarehousePickingView(api: api),
          ),
        ),
      );

      await tester.pump(const Duration(milliseconds: 300));
      await tester.pump(const Duration(milliseconds: 300));

      // Toggle Route Map
      final routeMapBtn = find.text('Route Map');
      if (routeMapBtn.evaluate().isNotEmpty) {
        await tester.tap(routeMapBtn.first);
        await tester.pump(const Duration(milliseconds: 300));
        await tester.pump(const Duration(milliseconds: 300));

        final mapFinder = find.byType(GoogleMap);
        expect(mapFinder, findsOneWidget);

        final GoogleMap map = tester.widget(mapFinder);

        // In overview mode: Only godown depot origin, 0 packing shop pins
        expect(map.markers.length, equals(1));
        expect(map.markers.first.markerId.value, equals('godown_origin'));

        // Wide tap targets for dispatch corridors
        final whTapPolylines = map.polylines.where((p) => p.polylineId.value.startsWith('tap_wh_road_'));
        expect(whTapPolylines, isNotEmpty);
        for (final p in whTapPolylines) {
          expect(p.consumeTapEvents, isTrue);
          expect(p.width, equals(38));
        }
      }
    });
  });
}
