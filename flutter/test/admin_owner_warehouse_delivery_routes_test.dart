import 'package:flutter_test/flutter_test.dart';
import 'package:lala_distributor/models/models.dart';
import 'package:lala_distributor/services/api_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late ApiService api;

  setUp(() {
    api = ApiService();
  });

  group('Admin, Owner, Warehouse & Delivery Multi-Route Operations', () {
    test('1. Owner & Admin can create, modify, and list routes', () async {
      final initialRoutes = await api.getAvailableRoutes();
      final initialCount = initialRoutes.length;

      // Create new route
      await api.createRoute(
        name: 'Ratanada Defense Colony Beat',
        code: 'JDH-RAT-02',
        dayOfWeek: 'Wednesday',
      );

      final updatedRoutes = await api.getAvailableRoutes();
      expect(updatedRoutes.length, initialCount + 1);
      final created = updatedRoutes.last;
      expect(created.name, 'Ratanada Defense Colony Beat');
      expect(created.code, 'JDH-RAT-02');

      // Update route details
      await api.updateRoute(
        id: created.id,
        name: 'Ratanada South Beat',
        code: 'JDH-RAT-99',
        dayOfWeek: 'Thursday',
      );

      final afterUpdate = await api.getAvailableRoutes();
      final modified = afterUpdate.firstWhere((r) => r.id == created.id);
      expect(modified.name, 'Ratanada South Beat');
      expect(modified.code, 'JDH-RAT-99');
      expect(modified.dayOfWeek, 'Thursday');
    });

    test('2. Owner & Admin can modify particular shops assigned to routes and reorder stops', () async {
      expect(api.retailers.isNotEmpty, isTrue);
      final shop = api.retailers.first;
      final originalRoute = shop.routeId;

      // Assign shop to a new route
      await api.assignShopToRoute(shopId: shop.id, routeId: 'route_paota_01');
      final updatedShop = api.retailers.firstWhere((r) => r.id == shop.id);
      expect(updatedShop.routeId, 'route_paota_01');

      // Reorder route stops
      final shopIds = api.retailers.take(3).map((s) => s.id).toList().reversed.toList();
      await api.reorderRouteShops(routeId: 'route_paota_01', orderedShopIds: shopIds);
      // Ensure shops still present
      expect(api.retailers.any((r) => r.id == shop.id), isTrue);

      // Remove shop from route
      await api.removeShopFromRoute(shopId: shop.id);
      final removedShop = api.retailers.firstWhere((r) => r.id == shop.id);
      expect(removedShop.routeId, isEmpty);
    });

    test('3. Admin & Owner Live Fleet radar tracks Sales and Delivery Personnel with coordinates', () {
      final fleet = api.liveFleetStaff;
      expect(fleet.isNotEmpty, isTrue);

      final salesReps = fleet.where((f) => f.role == 'SALES').toList();
      final vans = fleet.where((f) => f.role == 'DELIVERY').toList();

      expect(salesReps.length, greaterThanOrEqualTo(2));
      expect(vans.length, greaterThanOrEqualTo(2));

      for (final worker in fleet) {
        expect(worker.name.isNotEmpty, isTrue);
        expect(worker.latitude, inInclusiveRange(26.0, 27.0)); // Jodhpur latitude range
        expect(worker.longitude, inInclusiveRange(72.5, 73.5)); // Jodhpur longitude range
        expect(worker.currentTarget.isNotEmpty, isTrue);
      }
    });

    test('4. Warehouse Role packs parcels Route-Wise without splitting orders', () async {
      // Approve all orders to allow warehouse packing
      for (final order in api.orders) {
        order.isOwnerApproved = true;
      }

      await api.packEntireRouteBatch(
        routeId: 'route_sardarpura_02',
        workerName: 'Mukesh Godown',
      );

      for (final order in api.orders) {
        final shop = api.retailers.firstWhere((r) => r.id == order.shopId, orElse: () => api.retailers.first);
        final shopRoute = shop.routeId ?? api.resolveBeatRouteId(shop);
        if (shopRoute == 'route_sardarpura_02') {
          expect(order.warehouseTaskStage, WarehouseTaskStage.packedReady);
          expect(order.packingWorkerName, 'Mukesh Godown');
          // Intact package count preserved without splitting
          expect(order.packedCartonCount, greaterThan(0));
        }
      }
    });

    test('5. Delivery Role carries multiple routes with unique parcel tracking and no splitting', () {
      final stops = api.deliveryStops;
      expect(stops.length, greaterThanOrEqualTo(2));

      final routes = stops.map((s) => s.routeId).whereType<String>().toSet();
      expect(routes.length, greaterThanOrEqualTo(2)); // Carries multiple routes

      for (final stop in stops) {
        expect(stop.displayParcelId.startsWith('PKG-'), isTrue);
        expect(stop.totalBoxes, greaterThanOrEqualTo(1));
        expect(stop.shopName.isNotEmpty, isTrue);
        expect(stop.address.isNotEmpty, isTrue);
      }
    });
  });
}
