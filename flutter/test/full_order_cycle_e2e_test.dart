import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lala_distributor/data/local/app_database.dart';
import 'package:lala_distributor/data/local/local_repository.dart';
import 'package:lala_distributor/domain/auth/auth_models.dart';
import 'package:lala_distributor/models/models.dart';
import 'package:lala_distributor/services/api_service.dart';

void main() {
  group('Multi-Cycle Buying & Delivery Lifecycle Stress Test', () {
    test('3 consecutive buying cycles (COD, Credit mixed-unit, Out-of-Route + new vehicle) complete without breaking', () async {
      final db = AppDatabase(NativeDatabase.memory());
      final repo = LocalRepository(db);
      const session = UserSession(
        userId: 'usr_sales_ramesh',
        name: 'Ramesh Sharma',
        activeOrganizationId: 'org_jodhpur_dist',
        activeRole: 'SALES',
        organizations: [
          OrganizationMembership(
            id: 'org_jodhpur_dist',
            name: 'Jodhpur Central Depot',
            role: 'SALES',
            isActive: true,
          ),
        ],
      );

      final api = ApiService.internalForTesting(
        database: db,
        localRepo: repo,
        sessionProvider: () => session,
      );
      await api.syncForTesting(seed: true);

      try {
        final shop1 = api.retailers.first;
        final product1 = api.products.first;
        final product2 = api.products.length > 1 ? api.products[1] : api.products.first;
        final initialStops = api.deliveryStops.length;
        var expectedCashPaise = api.driverCashCustodyPaise;

        // --- CYCLE 1: COD Box Order ---
        api.selectShop(shop1);
        api.addToCart(product1, OrderUnit.box, 2);
        final order1 = await api.confirmOrderDurable(shopId: shop1.id, paymentMode: 'COD');
        expect(order1.stage, OrderLifecycleStage.booking);

        api.approveOrderByOwner(order1.id);
        expect(api.pickAndPackOrder(order1.id), isTrue);
        expect(
          api.confirmOrderHandoverToDriver(
            order1.id,
            handedOverBy: 'Manish',
            receivedByDriver: api.activeTruck.driverName,
            vehicleNumber: api.activeTruck.vehicleNumber,
          ),
          isTrue,
        );
        expect(api.deliveryStops.length, initialStops + 1);
        final stop1 = api.deliveryStops.firstWhere((s) => s.orderId == order1.id);
        expect(stop1.codAmountPaise, order1.totalPaise);

        api.markDeliveryComplete(stop1.id);
        expectedCashPaise += order1.totalPaise;
        expect(order1.stage, OrderLifecycleStage.delivered);
        expect(api.driverCashCustodyPaise, expectedCashPaise);

        // --- CYCLE 2: Credit Order with Mixed Units (Strip + Piece) ---
        api.selectShop(shop1);
        api.addToCart(product1, OrderUnit.strip, 3);
        api.addToCart(product2, OrderUnit.piece, 5);
        final order2 = await api.confirmOrderDurable(shopId: shop1.id, paymentMode: 'Credit');
        api.approveOrderByOwner(order2.id);
        expect(api.pickAndPackOrder(order2.id), isTrue);
        expect(
          api.confirmOrderHandoverToDriver(
            order2.id,
            handedOverBy: 'Manish',
            receivedByDriver: api.activeTruck.driverName,
            vehicleNumber: api.activeTruck.vehicleNumber,
          ),
          isTrue,
        );
        expect(api.deliveryStops.length, initialStops + 2);
        final stop2 = api.deliveryStops.firstWhere((s) => s.orderId == order2.id);
        expect(stop2.codAmountPaise, 0);

        api.markDeliveryComplete(stop2.id);
        expect(order2.stage, OrderLifecycleStage.delivered);
        expect(api.driverCashCustodyPaise, expectedCashPaise);

        // --- CYCLE 3: Add Vehicle + Out-of-Route Shop + COD Order ---
        api.addDeliveryTruck(
          vehicleNumber: 'RJ-19-CYC-99',
          vehicleModel: 'Bolero Pickup',
          driverName: 'Vikram Singh',
        );
        expect(api.activeTruck.vehicleNumber, 'RJ-19-CYC-99');

        final newShop = await api.quickAddShop(
          shopName: 'Balaji Kirana Out-of-Route',
          ownerName: 'Mahesh',
          phone: '9829012345',
          area: 'Ratanada',
          latitude: 26.27,
          longitude: 73.03,
        );
        api.selectShop(newShop);
        api.addToCart(product2, OrderUnit.box, 1);
        final order3 = await api.confirmOrderDurable(shopId: newShop.id, paymentMode: 'COD');
        api.approveOrderByOwner(order3.id);
        expect(api.pickAndPackOrder(order3.id), isTrue);
        expect(
          api.confirmOrderHandoverToDriver(
            order3.id,
            handedOverBy: 'Manish',
            receivedByDriver: api.activeTruck.driverName,
            vehicleNumber: api.activeTruck.vehicleNumber,
          ),
          isTrue,
        );
        expect(api.deliveryStops.length, initialStops + 3);
        final stop3 = api.deliveryStops.firstWhere((s) => s.orderId == order3.id);

        api.confirmAndStartDeliveryTrip();
        expect(api.isDeliveryTripStarted, isTrue);

        api.markDeliveryComplete(stop3.id);
        expectedCashPaise += order3.totalPaise;
        expect(order3.stage, OrderLifecycleStage.delivered);
        expect(api.driverCashCustodyPaise, expectedCashPaise);
      } finally {
        await db.close();
      }
    });
  });
}
