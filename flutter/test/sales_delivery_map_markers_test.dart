import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';
import 'package:lala_distributor/features/sales/routing/beat_road_geometry_service.dart';
import 'package:lala_distributor/screens/dashboards/sales_dashboard.dart';
import 'package:lala_distributor/screens/views/admin_fleet_map_view.dart';
import 'package:lala_distributor/screens/views/sales_route_map_view.dart';
import 'package:lala_distributor/services/api_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late ApiService api;

  setUp(() {
    api = ApiService();
  });

  group('Hardcore Verification: Map Road Lines & Sales/Delivery Staff Locations', () {
    test('1. Sales Rep GPS and Delivery Vans are present in live fleet roster with valid coords', () {
      final fleet = api.liveFleetStaff;
      expect(fleet, isNotEmpty);

      // Check Sales Representatives
      final salesReps = fleet.where((s) => s.role == 'SALES').toList();
      expect(salesReps.length, greaterThanOrEqualTo(2));
      for (final rep in salesReps) {
        expect(rep.name, isNotEmpty);
        expect(rep.latitude, inInclusiveRange(26.20, 26.35));
        expect(rep.longitude, inInclusiveRange(72.95, 73.10));
        expect(rep.vehicleOrBeat, isNotEmpty);
      }

      // Check Delivery Personnel
      final deliveryDrivers = fleet.where((s) => s.role == 'DELIVERY').toList();
      expect(deliveryDrivers.length, greaterThanOrEqualTo(2));
      for (final driver in deliveryDrivers) {
        expect(driver.name, isNotEmpty);
        expect(driver.latitude, inInclusiveRange(26.20, 26.35));
        expect(driver.longitude, inInclusiveRange(72.95, 73.10));
        expect(driver.vehicleOrBeat, isNotEmpty);
      }
    });

    test('2. BeatRoadGeometryService guarantees non-empty road polylines for all beats', () {
      final beats = [
        'route_sardarpura_02',
        'route_nai_sadak_01',
        'route_paota_01',
        'route_mandore_01',
        'route_basni_01',
        'route_ratanada_01',
        'route_shastri_01',
        'route_chopasni_01',
        'route_masuria_01',
      ];

      for (final b in beats) {
        final points = BeatRoadGeometryService.getRoadPoints(b);
        expect(points, isNotEmpty, reason: '$b must have road points');
        expect(points.length, greaterThan(15), reason: '$b must follow realistic street curves');
      }
    });

    testWidgets('3. SalesDashboard renders Sales Rep location & Delivery Fleet markers on map', (tester) async {
      await tester.binding.setSurfaceSize(const Size(412, 900));

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SalesDashboard(
              api: api,
              onNavigateTab: (_) {},
            ),
          ),
        ),
      );

      // Let initial delayed frames settle
      await tester.pumpAndSettle(const Duration(milliseconds: 600));

      // Locate GoogleMap in SalesDashboard
      final mapFinder = find.byType(GoogleMap);
      expect(mapFinder, findsOneWidget);

      final GoogleMap mapWidget = tester.widget(mapFinder);

      // 1. Verify genuine Google Maps locator is enabled & fake sales rep marker is removed
      expect(mapWidget.myLocationEnabled, isTrue, reason: 'Genuine Google Maps blue GPS dot must be enabled');
      expect(mapWidget.myLocationButtonEnabled, isTrue, reason: 'Genuine Google Maps locator button must be enabled');
      final hasSalesRepMarker = mapWidget.markers.any((m) => m.markerId.value == 'sales_rep_live_location');
      expect(hasSalesRepMarker, isFalse, reason: 'Fake hardcoded sales rep pin must be removed');

      // 2. Verify Delivery Fleet personnel markers are present
      final deliveryMarkers = mapWidget.markers.where((m) => m.markerId.value.startsWith('delivery_staff_')).toList();
      expect(deliveryMarkers, isNotEmpty, reason: 'Delivery vans must be visible on the sales map');

      // 3. Verify road polylines are non-empty and guidance line is drawn
      expect(mapWidget.polylines, isNotEmpty, reason: 'Road polylines must be drawn on map');
      final hasGuidanceLine = mapWidget.polylines.any((p) => p.polylineId.value == 'sales_rep_live_guidance_line');
      expect(hasGuidanceLine, isTrue, reason: 'Guidance path from sales rep to target stop must be drawn');
    });

    testWidgets('4. SalesRouteMapView renders Sales Rep, Delivery Vans & Godown markers with road lines', (tester) async {
      await tester.binding.setSurfaceSize(const Size(412, 900));

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SalesRouteMapView(
              api: api,
              onNavigateTab: (_) {},
              initialShowGoogleMaps: true,
            ),
          ),
        ),
      );

      await tester.pumpAndSettle(const Duration(milliseconds: 600));

      final mapFinder = find.byType(GoogleMap);
      expect(mapFinder, findsOneWidget);

      final GoogleMap mapWidget = tester.widget(mapFinder);

      // Verify genuine Google Maps locator is enabled & fake sales rep pin is removed
      expect(mapWidget.myLocationEnabled, isTrue);
      expect(mapWidget.myLocationButtonEnabled, isTrue);
      final hasSalesRep = mapWidget.markers.any((m) => m.markerId.value == 'sales_rep_live_location');
      expect(hasSalesRep, isFalse);

      // Verify Godown marker
      final hasGodown = mapWidget.markers.any((m) => m.markerId.value == 'godown_central_depot');
      expect(hasGodown, isTrue);

      // Verify Delivery Van markers
      final hasDelivery = mapWidget.markers.any((m) => m.markerId.value.startsWith('delivery_staff_'));
      expect(hasDelivery, isTrue);

      // Verify road polylines
      expect(mapWidget.polylines, isNotEmpty);
      final hasGuidance = mapWidget.polylines.any((p) => p.polylineId.value == 'sales_rep_route_guidance');
      expect(hasGuidance, isTrue);
    });

    testWidgets('5. AdminFleetMapView renders Depot, Sales, Delivery staff, and road network', (tester) async {
      await tester.binding.setSurfaceSize(const Size(412, 900));

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: AdminFleetMapView(
              api: api,
              isOwner: true,
              height: 380,
            ),
          ),
        ),
      );

      await tester.pumpAndSettle(const Duration(milliseconds: 600));

      final mapFinder = find.byType(GoogleMap);
      expect(mapFinder, findsOneWidget);

      final GoogleMap mapWidget = tester.widget(mapFinder);

      // Verify Central Godown Depot marker
      final hasDepot = mapWidget.markers.any((m) => m.markerId.value == 'depot_central');
      expect(hasDepot, isTrue);

      // Verify staff pins (both sales and delivery)
      final allStaff = api.liveFleetStaff;
      for (final staff in allStaff) {
        final hasStaffMarker = mapWidget.markers.any((m) => m.markerId.value == staff.id);
        expect(hasStaffMarker, isTrue, reason: 'Staff member ${staff.name} must be pinned on Admin radar');
      }

      // Verify road network polylines (9 beat corridors + depot feeders)
      expect(mapWidget.polylines.length, greaterThanOrEqualTo(9));
      final hasSardarpuraRoad = mapWidget.polylines.any((p) => p.polylineId.value == 'fleet_road_route_sardarpura_02');
      expect(hasSardarpuraRoad, isTrue);
      final hasNaiSadakRoad = mapWidget.polylines.any((p) => p.polylineId.value == 'fleet_road_route_nai_sadak_01');
      expect(hasNaiSadakRoad, isTrue);
      final hasPaotaRoad = mapWidget.polylines.any((p) => p.polylineId.value == 'fleet_road_route_paota_01');
      expect(hasPaotaRoad, isTrue);
    });
  });
}
