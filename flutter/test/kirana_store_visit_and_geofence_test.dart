import 'package:flutter_test/flutter_test.dart';
import 'package:lala_distributor/models/models.dart';
import 'package:lala_distributor/services/api_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late ApiService api;

  setUp(() {
    api = ApiService();
  });

  group('Kirana Store Visit & Geofence Punch-In Engine Tests', () {
    test('1. Geofence Distance Calculation accurately flags inside vs outside 150m radius', () {
      final shop = api.retailers.first;
      // Set shop coordinates
      final shopLat = 26.2800;
      final shopLng = 73.0200;
      final testShop = shop.copyWith(latitude: shopLat, longitude: shopLng);

      // Rep is 40 meters away
      api.updateRepLocation(26.2803, 73.0202);
      final distInside = api.calculateDistanceToShop(testShop);
      expect(distInside, greaterThan(0));
      expect(distInside, lessThan(100));
      expect(api.isWithinGeofence(testShop), isTrue);

      // Rep is ~2.5 kilometers away
      api.updateRepLocation(26.2600, 73.0000);
      final distOutside = api.calculateDistanceToShop(testShop);
      expect(distOutside, greaterThan(1500));
      expect(api.isWithinGeofence(testShop), isFalse);
    });

    test('2. Physical In-Store Punch-In creates verified visit log and starts shop stopwatch', () {
      final shop = api.retailers.firstWhere((r) => r.latitude != null && r.latitude! < 28.0);
      api.updateRepLocation(shop.latitude!, shop.longitude!);

      final log = api.punchInShopVisit(
        shopId: shop.id,
        visitType: VisitType.inStore,
      );

      expect(log.shopId, equals(shop.id));
      expect(log.isActive, isTrue);
      expect(log.visitType, equals(VisitType.inStore));
      expect(log.inGeofence, isTrue);
      expect(shop.isCheckedIn, isTrue);
      expect(shop.visitedToday, isTrue);
      expect(api.activeVisitShopId, equals(shop.id));
      expect(api.getActiveVisitForShop(shop.id)?.id, equals(log.id));
    });

    test('3. Out-of-Geofence Punch-In records FMCG authorization reason and Phone Order flag', () {
      final shop = api.retailers.first;
      // Rep is far away
      api.updateRepLocation(26.2000, 73.0000);

      final log = api.punchInShopVisit(
        shopId: shop.id,
        visitType: VisitType.phoneOrder,
        overrideReason: 'Phone Order / Telephonic Inquiry',
        notes: 'Emergency biscuit carton refill requested by retailer',
      );

      expect(log.inGeofence, isFalse);
      expect(log.distanceMeters, greaterThan(5000));
      expect(log.visitType, equals(VisitType.phoneOrder));
      expect(log.overrideReason, contains('Phone Order'));
      expect(log.notes, contains('Emergency biscuit'));
    });

    test('4. Order placement during active visit automatically binds order details to visit audit log', () {
      final shop = api.retailers.first;
      api.punchInShopVisit(shopId: shop.id, visitType: VisitType.inStore);

      final prod = api.products.first;
      api.addToCart(prod, OrderUnit.piece, 10);
      final order = api.placeOrder(shopId: shop.id, paymentMode: 'COD');

      final activeLog = api.getActiveVisitForShop(shop.id);
      expect(activeLog, isNotNull);
      expect(activeLog!.orderPlaced, isTrue);
      expect(activeLog.orderAmountPaise, equals(order.totalPaise));
      expect(activeLog.orderId, equals(order.id));
    });

    test('5. Check-out / Punch-out logs visit duration and captures No-Order Reason when applicable', () {
      final shop = api.retailers[1];
      api.punchInShopVisit(shopId: shop.id, visitType: VisitType.inStore);

      // Check out without order
      final closedLog = api.punchOutShopVisit(
        shopId: shop.id,
        noOrderReason: NoOrderReason.stockSufficient,
        notes: 'Retailer godown full, will order next Monday',
      );

      expect(closedLog, isNotNull);
      expect(closedLog!.isActive, isFalse);
      expect(closedLog.checkOutTime, isNotNull);
      expect(closedLog.noOrderReason, equals(NoOrderReason.stockSufficient));
      expect(closedLog.notes, contains('Retailer godown full'));
      expect(shop.isCheckedIn, isFalse);
      expect(api.activeVisitShopId, isNull);

      final history = api.getShopVisitLogs(shop.id);
      expect(history.length, equals(1));
      expect(history.first.id, equals(closedLog.id));
    });
  });
}
