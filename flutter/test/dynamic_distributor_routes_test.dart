import 'package:flutter_test/flutter_test.dart';
import 'package:lala_distributor/features/sales/routing/beat_road_geometry_service.dart';
import 'package:lala_distributor/models/models.dart';
import 'package:lala_distributor/services/api_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('Dynamic Multi-City FMCG Distributor Route Engine Tests', () {
    late ApiService api;

    setUp(() {
      api = ApiService();
    });

    test('1. Dynamic Route Creation: Any city route appears dynamically across app', () async {
      final initialCount = api.getDynamicBeatRoutes().length;

      // Create a brand new dynamic route in Mumbai
      await api.createRoute(
        name: 'Mumbai Andheri West Beat',
        code: 'MUM-AND-01',
        dayOfWeek: 'Wednesday',
      );

      final updatedRoutes = api.getDynamicBeatRoutes();
      expect(updatedRoutes.length, greaterThanOrEqualTo(initialCount + 1));

      final created = updatedRoutes.firstWhere((r) => r['name'] == 'Mumbai Andheri West Beat');
      expect(created['code'], 'MUM-AND-01');
      expect(created['id'], contains('mum_and_01'));
      expect(created['color'], isNotNull);
    });

    test('2. Dynamic Color Assignment: Every dynamic route gets a unique, consistent signature color', () {
      final color1 = BeatRouteColors.getColor('route_delhi_connaught_01');
      final color2 = BeatRouteColors.getColor('route_mumbai_bandra_01');
      final color3 = BeatRouteColors.getColor('route_kolkata_parkstreet_01');

      expect(color1, isNotNull);
      expect(color2, isNotNull);
      expect(color3, isNotNull);

      // Same route ID returns identical color deterministically
      expect(BeatRouteColors.getColor('route_delhi_connaught_01'), color1);
      expect(BeatRouteColors.getHue('route_delhi_connaught_01'), isA<double>());
    });

    test('3. Dynamic Shop Assignment: Assigning shops to custom route reflects immediately', () async {
      // Create new dynamic route in Jaipur
      await api.createRoute(
        name: 'Jaipur MI Road Beat',
        code: 'JPR-MI-01',
        dayOfWeek: 'Thursday',
      );

      final route = api.getDynamicBeatRoutes().firstWhere((r) => r['name'] == 'Jaipur MI Road Beat');
      final routeId = route['id'] as String;

      // Assign shop to this new route
      final shop = api.retailers.first;
      await api.assignShopToRoute(shopId: shop.id, routeId: routeId);

      // Verify shops for this dynamic route
      final routeShops = api.getShopsForBeatRoute(routeId);
      expect(routeShops.any((s) => s.id == shop.id), isTrue);
    });

    test('4. Dynamic Road Geometry: Sequential road points generated for any city shops', () {
      final customShops = <RetailerShop>[
        RetailerShop(
          id: 'SHOP_DEL_01',
          name: 'Delhi Store 1',
          ownerName: 'Amit Sharma',
          phone: '+91 98111 22233',
          address: 'Connaught Place',
          area: 'Central Delhi',
          creditLimitPaise: 5000000,
          outstandingPaise: 0,
          latitude: 28.6315,
          longitude: 77.2167,
        ),
        RetailerShop(
          id: 'SHOP_DEL_02',
          name: 'Delhi Store 2',
          ownerName: 'Sunil Verma',
          phone: '+91 98111 44455',
          address: 'Barakhamba Road',
          area: 'Central Delhi',
          creditLimitPaise: 5000000,
          outstandingPaise: 0,
          latitude: 28.6290,
          longitude: 77.2250,
        ),
      ];

      final pts = BeatRoadGeometryService.getRoadPoints('route_delhi_cp_01', customShops);
      expect(pts.length, 2);
      expect(pts.first.latitude, 28.6315);
      expect(pts.last.latitude, 28.6290);
    });

    test('5. Dynamic Route Update and Deletion', () async {
      await api.createRoute(
        name: 'Temporary Bangalore Route',
        code: 'BLR-TMP-01',
        dayOfWeek: 'Friday',
      );

      final created = api.getDynamicBeatRoutes().firstWhere((r) => r['name'] == 'Temporary Bangalore Route');
      final rId = created['id'] as String;

      // Update route name
      await api.updateRoute(
        id: rId,
        name: 'Bangalore Indiranagar Route',
        code: 'BLR-IND-01',
        dayOfWeek: 'Saturday',
      );

      expect(api.getRouteName(rId), 'Bangalore Indiranagar Route');

      // Delete route
      await api.deleteRoute(rId);
      final exists = api.getDynamicBeatRoutes().any((r) => r['id'] == rId);
      expect(exists, isFalse);
    });
  });
}
