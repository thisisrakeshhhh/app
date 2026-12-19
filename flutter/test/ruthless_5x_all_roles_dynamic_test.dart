import 'dart:convert';
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:lala_distributor/data/auth/auth_repository.dart';
import 'package:lala_distributor/data/auth/secure_token_storage.dart';
import 'package:lala_distributor/data/local/app_database.dart';
import 'package:lala_distributor/data/local/local_repository.dart';
import 'package:lala_distributor/domain/auth/auth_models.dart';
import 'package:lala_distributor/domain/auth/tenant_boundary_gate.dart';
import 'package:lala_distributor/models/models.dart';
import 'package:lala_distributor/screens/dashboards/admin_dashboard.dart';
import 'package:lala_distributor/screens/dashboards/delivery_dashboard.dart';
import 'package:lala_distributor/screens/dashboards/sales_dashboard.dart';
import 'package:lala_distributor/screens/dashboards/warehouse_dashboard.dart';
import 'package:lala_distributor/screens/role_shell.dart';
import 'package:lala_distributor/screens/views/gst_invoice_dialog.dart';
import 'package:lala_distributor/services/api_service.dart';
import 'package:lala_distributor/services/auth_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const testBaseUrl = 'https://routeflow-api-staging.workers.dev';

  String makeJwt({String companyId = 'comp_dyn', required String role, required String name}) {
    final header = base64Url.encode(utf8.encode(jsonEncode({'alg': 'HS256', 'typ': 'JWT'})));
    final exp = (DateTime.now().millisecondsSinceEpoch ~/ 1000) + 3600;
    final payload = base64Url.encode(utf8.encode(jsonEncode({
      'sub': 'usr_${role.toLowerCase()}',
      'name': name,
      'company_id': companyId,
      'role': role,
      'exp': exp,
    })));
    return '$header.$payload.fake_sig';
  }

  AuthService createAuthWithRole(String role, String name) {
    final jwt = makeJwt(role: role, name: name);
    final mockClient = MockClient((request) async {
      return http.Response(
        jsonEncode({
          'access_token': jwt,
          'refresh_token': 'refresh_$role',
          'user': {'id': 'usr_$role', 'name': name, 'company_id': 'comp_dyn', 'role': role},
          'organizations': [{'id': 'comp_dyn', 'name': 'Dynamic Distributors', 'role': role}],
        }),
        200,
      );
    });

    final repo = HttpAuthRepository(baseUrl: testBaseUrl, client: mockClient);
    final storage = InMemoryTokenStorage();
    return AuthService(
      repository: repo,
      secureStorage: storage,
      tenantBoundaryGate: TenantBoundaryGate.permissiveForTesting(),
    );
  }

  group('Ruthless 5x Per-Role & Per-Feature Dynamic Data Verification', () {
    late AppDatabase db;
    late LocalRepository repository;
    late ApiService api;

    setUp(() async {
      db = AppDatabase(NativeDatabase.memory());
      repository = LocalRepository(db);
      api = ApiService.internalForTesting(database: db, localRepo: repository);
      await api.syncForTesting();
    });

    tearDown(() async {
      await Future.delayed(const Duration(milliseconds: 50));
      await db.close();
    });

    test('5x Full End-to-End Dynamic Lifecycle across Admin, Owner, Sales, Warehouse & Delivery', () async {
      for (int round = 1; round <= 5; round++) {
        final routeName = 'Dynamic Sector $round';
        final routeCode = 'DYN-0$round';
        final skuId = 'dyn_sku_$round';
        final skuName = 'Dynamic Crunch Pack $round';
        final shopId = 'dyn_shop_$round';
        final shopName = 'Dynamic Kirana $round';
        final truckNum = 'DL-0$round-DY-${1000 + round}';
        final driverName = 'Dynamic Driver $round';

        // =====================================================================
        // 1. ADMIN / OWNER: Dynamic Route, SKU & Truck Setup
        // =====================================================================
        await api.createRoute(
          name: routeName,
          code: routeCode,
          dayOfWeek: 'Monday',
        );
        final createdRoute = api.getDynamicBeatRoutes().firstWhere((r) => r['name'] == routeName && r['code'] == routeCode);
        final createdRouteId = createdRoute['id'] as String;

        final newSku = ProductItem(
          id: skuId,
          name: skuName,
          hindiName: skuName,
          category: 'Snacks',
          boxQty: 20,
          stripQty: 5,
          mrpPaise: 1000 * round,
          piecePricePaise: 40 * round,
          gstRate: 5.0,
          godownStockBoxes: 50,
          carStockBoxes: 0,
        );
        api.addProduct(newSku);
        expect(api.products.any((p) => p.id == skuId && p.name == skuName), isTrue);

        api.addDeliveryTruck(
          vehicleNumber: truckNum,
          vehicleModel: 'Dynamic Van Mk-$round',
          driverName: driverName,
          driverPhone: '+91 90000 0000$round',
          capacityBoxes: 200,
        );
        expect(api.carNumber, equals(truckNum));
        expect(api.activeTruck.driverName, equals(driverName));

        // =====================================================================
        // 2. SALES: Dynamic Shop (located & unlocated), Visit, Cart, COD Order
        // =====================================================================
        final dynamicShop = RetailerShop(
          id: shopId,
          name: shopName,
          ownerName: 'Owner $round',
          phone: '+91 98111 0000$round',
          address: 'Plot $round, $routeName',
          area: routeName,
          routeId: createdRouteId,
          latitude: round.isEven ? null : (26.25 + round * 0.01),
          longitude: round.isEven ? null : (73.01 + round * 0.01),
          creditLimitPaise: 500000,
          outstandingPaise: 0,
        );
        api.retailers.add(dynamicShop);
        api.setAssignedBeatShopIds([...api.assignedRouteShops.map((s) => s.id), shopId]);
        expect(api.assignedRouteShops.any((s) => s.id == shopId), isTrue,
            reason: 'Even unlocated dynamic shop on round $round must appear in assignedRouteShops');

        // Shop visit start & end
        api.startShopVisit(shopId);
        expect(api.activeVisitShopId, equals(shopId));
        api.endShopVisit(shopId);
        expect(api.activeVisitShopId, isNull);

        // Book dynamic COD order
        api.clearCart();
        api.addToCart(newSku, OrderUnit.box, 2);
        final order = api.placeOrder(shopId: shopId, paymentMode: 'COD');
        expect(order.shopId, equals(shopId));
        expect(order.shopName, equals(shopName));
        expect(order.stage, equals(OrderLifecycleStage.booking));
        final godownBeforeRestock = api.products.firstWhere((p) => p.id == skuId).godownStockBoxes;

        // =====================================================================
        // 3. OWNER APPROVAL + WAREHOUSE: Restock, Pick, Pack & Van Transfer
        // =====================================================================
        expect(api.startPickingOrder(order.id), isFalse);
        api.approveOrderByOwner(order.id);
        expect(api.startPickingOrder(order.id, workerName: 'Warehouse Op $round'), isTrue);

        final pickedOk = await api.completePickingOrder(
          order.id,
          pickedQtyByCartKey: {order.items.first.cartKey: order.items.first.quantity},
        );
        expect(pickedOk, isTrue);
        expect(order.effectiveWarehouseStage, equals(WarehouseTaskStage.waitingPacking));

        expect(api.completePackingOrder(order.id, cartonCount: 2), isTrue);
        expect(order.stage, equals(OrderLifecycleStage.readyStock));

        api.restockProduct(skuId, 10);
        expect(api.products.firstWhere((p) => p.id == skuId).godownStockBoxes, equals(godownBeforeRestock + 10));

        final transferred = await api.transferStockToCar(skuId, 5);
        expect(transferred, isTrue);
        expect(api.products.firstWhere((p) => p.id == skuId).carStockBoxes, equals(5));

        // =====================================================================
        // 4. DELIVERY: OTP Verification + Dynamic Driver Van Cash Settlement
        // =====================================================================
        final stopId = 'dyn_stop_$round';
        final otp = '${1000 + round * 111}';
        final stop = DeliveryStop(
          id: stopId,
          orderId: order.id,
          shopName: shopName,
          ownerName: 'Owner $round',
          phone: '+91 98111 0000$round',
          address: dynamicShop.address,
          area: routeName,
          codAmountPaise: order.totalPaise,
          serverOtp: otp,
          itemCount: 2,
        );
        api.deliveryStops.add(stop);

        expect(api.confirmDeliveryWithOtp(stopId, '0000'), isFalse);
        final cashBefore = api.driverCashCustodyRupees;

        expect(api.confirmDeliveryWithOtp(stopId, otp), isTrue);
        expect(api.driverCashCustodyRupees, closeTo(cashBefore + order.totalRupees, 0.01));

        final expectedUnsettled = api.unsettledDriverCashRupees;
        final voucher = api.recordVanSettlement(
          tripId: 'TRIP-$truckNum',
          driverId: api.activeTruck.id,
          driverName: driverName,
          carNumber: truckNum,
          settledAmountRupees: expectedUnsettled,
          expectedAmountRupees: expectedUnsettled,
          denominations: const {500: 1},
          coinsRupees: 0,
          inchargeName: 'Cashier $round',
          notes: 'Round $round dynamic closure',
        );
        expect(voucher.driverName, equals(driverName));
        expect(voucher.carNumber, equals(truckNum));
        expect(api.unsettledDriverCashRupees, closeTo(0.0, 0.01));
      }
    });

    testWidgets('5x Widget Render & Logout Verification across Sales, Warehouse, Delivery, Admin & Owner', (tester) async {
      final dynamicSku = ProductItem(
        id: 'ui_dyn_sku',
        name: 'UI Dynamic Item',
        hindiName: 'UI Dynamic Item',
        category: 'Beverages',
        boxQty: 12,
        stripQty: 6,
        mrpPaise: 2400,
        piecePricePaise: 150,
        gstRate: 12.0,
        godownStockBoxes: 30,
        carStockBoxes: 5,
      );
      api.addProduct(dynamicSku);
      api.addDeliveryTruck(
        vehicleNumber: 'KA-01-DY-9999',
        vehicleModel: 'Tata Intra V30',
        driverName: 'Dynamic UI Driver',
      );
      api.deliveryStops.add(DeliveryStop(
        id: 'ui_stop_1',
        orderId: 'ord_ui_1',
        shopName: 'Dynamic UI Kirana',
        ownerName: 'UI Owner',
        phone: '+91 99999 88888',
        address: 'Sector 99',
        area: 'Dynamic Sector 99',
        codAmountPaise: 50000,
        serverOtp: '4321',
        itemCount: 2,
      ));

      final roles = ['SALES', 'WAREHOUSE', 'DELIVERY', 'ADMIN', 'OWNER'];
      for (int round = 1; round <= 5; round++) {
        for (final role in roles) {
          final auth = createAuthWithRole(role, 'User $role $round');
          await auth.login('${role.toLowerCase()}_$round', 'RouteFlow@2026!');

          await tester.pumpWidget(
            MaterialApp(
              home: RoleShell(api: api, authService: auth),
            ),
          );
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 250));

          expect(find.byTooltip('Sign Out'), findsOneWidget, reason: '$role round $round missing Sign Out');

          if (role == 'DELIVERY') {
            expect(find.textContaining('KA-01-DY-9999'), findsOneWidget);
            expect(find.textContaining('[Sample Vehicle]'), findsNothing);
            expect(find.textContaining('Delivering:'), findsOneWidget);
          } else if (role == 'SALES') {
            expect(find.byType(SalesDashboard), findsOneWidget);
          } else if (role == 'WAREHOUSE') {
            expect(find.byType(WarehouseDashboard), findsOneWidget);
          } else if (role == 'ADMIN' || role == 'OWNER') {
            expect(find.byType(AdminDashboard), findsOneWidget);
          }

          await tester.tap(find.byTooltip('Sign Out'));
          await tester.pumpAndSettle();
          expect(auth.isAuthenticated, isFalse, reason: '$role round $round logout failed');
        }
      }

      final sampleOrder = DistributorOrder(
        id: 'ord_gst_1',
        orderNumber: 'ORD-DYN-1',
        shopId: 'shop_1',
        shopName: 'Dynamic UI Kirana',
        shopPhone: '+91 99999 88888',
        address: 'Sector 99',
        items: const [],
        totalPaise: 50000,
        taxablePaise: 42373,
        totalGstPaise: 7627,
        paymentMode: 'COD',
        otp: '1234',
        createdAt: DateTime(2026, 11, 27),
        assignedCarNumber: 'KA-01-DY-9999',
      );
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: GstInvoiceChallanDialog(order: sampleOrder, api: api),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.textContaining('Ramesh Choudhary'), findsNothing);
    });

    testWidgets('Cross-Role Propagation: Owner changing staff role updates login dashboard & fleet roster', (tester) async {
      HttpAuthRepository.clearRoleOverrides();
      addTearDown(HttpAuthRepository.clearRoleOverrides);

      // Ensure staff roster is initialized
      expect(api.staffList.any((s) => s.username == 'sales_rep'), isTrue);

      final roleSequence = ['DELIVERY', 'WAREHOUSE', 'ADMIN', 'SALES'];
      for (final targetRole in roleSequence) {
        // 1. Owner changes sales_rep (Vikram Rathore) to targetRole
        api.assignStaffRole(
          staffId: 'usr_sales_1',
          newRole: targetRole,
          callerRole: 'OWNER',
        );

        // Verify staffList & liveFleetRoster both updated
        expect(api.staffList.firstWhere((s) => s.id == 'usr_sales_1').role, equals(targetRole));
        expect(api.liveFleetStaff.firstWhere((f) => f.name == 'Vikram Rathore').role, equals(targetRole));

        // 2. Now sales_rep logs in via HttpAuthRepository -> MUST receive targetRole
        final mockClient = MockClient((request) async {
          return http.Response(
            jsonEncode({
              'access_token': makeJwt(role: 'SALES', name: 'Vikram Rathore'),
              'refresh_token': 'refresh_vikram',
              'user': {'id': 'usr_sales_1', 'name': 'Vikram Rathore', 'company_id': 'comp_dyn', 'role': 'SALES'},
              'organizations': [{'id': 'comp_dyn', 'name': 'Dynamic Distributors', 'role': 'SALES'}],
            }),
            200,
          );
        });
        final auth = AuthService(
          repository: HttpAuthRepository(baseUrl: testBaseUrl, client: mockClient),
          secureStorage: InMemoryTokenStorage(),
          tenantBoundaryGate: TenantBoundaryGate.permissiveForTesting(),
        );
        await auth.login('sales_rep', 'RouteFlow@2026!');
        expect(auth.currentRole, equals(targetRole));

        // 3. RoleShell mounts the newly assigned role's dashboard
        await tester.pumpWidget(MaterialApp(home: RoleShell(api: api, authService: auth)));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 250));

        if (targetRole == 'DELIVERY') {
          expect(find.byType(DeliveryDashboard), findsOneWidget);
        } else if (targetRole == 'WAREHOUSE') {
          expect(find.byType(WarehouseDashboard), findsOneWidget);
        } else if (targetRole == 'ADMIN') {
          expect(find.byType(AdminDashboard), findsOneWidget);
        } else if (targetRole == 'SALES') {
          expect(find.byType(SalesDashboard), findsOneWidget);
        }

        await auth.logout();
      }
    });
  });
}
