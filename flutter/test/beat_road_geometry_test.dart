import 'package:flutter_test/flutter_test.dart';
import 'package:lala_distributor/features/sales/routing/beat_road_geometry_service.dart';
import 'package:lala_distributor/models/models.dart';

void main() {
  group('BeatRoadGeometryService - Road Following Polyline Verification', () {
    test('Verified baseline road geometry decodes for all Jodhpur beat routes', () {
      final routes = [
        'route_sardarpura_02',
        'route_nai_sadak_01',
        'route_mandore_01',
        'route_paota_01',
        'route_basni_01',
        'route_ratanada_01',
        'route_shastri_01',
        'route_chopasni_01',
        'route_masuria_01',
      ];

      for (final routeId in routes) {
        final points = BeatRoadGeometryService.getRoadPoints(routeId, []);
        expect(points, isNotEmpty, reason: '$routeId should have road points');
        expect(points.length, greaterThan(15), reason: '$routeId should have high-resolution street geometry, got ${points.length}');

        // Verify coordinates are in Jodhpur city bounding box
        for (final pt in points) {
          expect(pt.latitude, inInclusiveRange(26.15, 26.40), reason: '$routeId lat ${pt.latitude} in Jodhpur bounds');
          expect(pt.longitude, inInclusiveRange(72.90, 73.15), reason: '$routeId lng ${pt.longitude} in Jodhpur bounds');
        }
      }
    });

    test('Verified baseline road geometry decodes for Chandigarh beat routes', () {
      final chdRoutes = [
        'route_chd_mohali_01',
        'route_chd_sec35_43',
        'route_chd_mohali',
      ];

      for (final routeId in chdRoutes) {
        final points = BeatRoadGeometryService.getRoadPoints(routeId, []);
        expect(points, isNotEmpty, reason: '$routeId should have road points');
        expect(points.length, greaterThan(10));
      }
    });

    test('Fallback gracefully uses shops coordinates when route has no baseline', () {
      final List<RetailerShop> dummyShops = [
        RetailerShop(id: 's1', name: 'Shop 1', ownerName: 'O1', phone: '1', address: 'A1', area: 'Area1', latitude: 26.29, longitude: 73.02, creditLimitPaise: 5000000, outstandingPaise: 0),
        RetailerShop(id: 's2', name: 'Shop 2', ownerName: 'O2', phone: '2', address: 'A2', area: 'Area2', latitude: 26.30, longitude: 73.03, creditLimitPaise: 5000000, outstandingPaise: 0),
      ];
      final points = BeatRoadGeometryService.getRoadPoints('unknown_custom_route', dummyShops);
      expect(points.length, equals(2));
      expect(points[0].latitude, equals(26.29));
      expect(points[1].latitude, equals(26.30));
    });
  });
}
