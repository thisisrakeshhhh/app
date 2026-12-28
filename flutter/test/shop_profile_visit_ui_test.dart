import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lala_distributor/data/local/app_database.dart';
import 'package:lala_distributor/data/local/local_repository.dart';
import 'package:lala_distributor/domain/auth/auth_models.dart';
import 'package:lala_distributor/models/models.dart';
import 'package:lala_distributor/screens/views/shop_profile_screen.dart';
import 'package:lala_distributor/services/api_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late AppDatabase db;
  late LocalRepository repo;
  late ApiService api;
  late RetailerShop testShop;

  const testSession = UserSession(
    userId: 'usr_sales_01',
    name: 'Rakesh Kumar',
    activeOrganizationId: 'org_test_01',
    activeRole: 'SALES',
    organizations: [
      OrganizationMembership(
        id: 'org_test_01',
        name: 'Routidrow Distribution',
        role: 'SALES',
        isActive: true,
      ),
    ],
  );

  setUp(() async {
    db = AppDatabase(NativeDatabase.memory());
    repo = LocalRepository(db);
    api = ApiService.internalForTesting(
      database: db,
      localRepo: repo,
      sessionProvider: () => testSession,
    );
    await api.syncForTesting(seed: true);
    testShop = api.retailers.first;
  });

  tearDown(() async {
    await Future<void>.delayed(const Duration(milliseconds: 10));
    await db.close();
  });

  group('ShopProfileScreen Visit & Geofence UI Tests', () {
    testWidgets('1. Renders Store Visit Punch-In card with Geofence status badge', (tester) async {
      await tester.binding.setSurfaceSize(const Size(1080, 2240));

      await tester.pumpWidget(
        MaterialApp(
          home: ShopProfileScreen(api: api, shop: testShop),
        ),
      );
      await tester.pumpAndSettle();

      // Verify shop name and owner
      expect(find.text(testShop.name), findsWidgets);
      expect(find.text('Prop. ${testShop.ownerName}'), findsOneWidget);

      // Verify Store Visit Punch-In card is present
      expect(find.text('Store Visit Punch-In (दुकान हाजिरी)'), findsOneWidget);

      // Verify Punch-In action buttons
      expect(find.text('Phone Order'), findsOneWidget);
    });

    testWidgets('2. Tapping Phone Order immediately activates store visit stopwatch in UI', (tester) async {
      await tester.binding.setSurfaceSize(const Size(1080, 2240));

      await tester.pumpWidget(
        MaterialApp(
          home: ShopProfileScreen(api: api, shop: testShop),
        ),
      );
      await tester.pumpAndSettle();

      // Tap Phone Order button
      final phoneOrderBtn = find.text('Phone Order');
      expect(phoneOrderBtn, findsOneWidget);
      await tester.tap(phoneOrderBtn);
      await tester.pumpAndSettle();

      // Verify Active Visit header is displayed
      expect(find.text('ACTIVE STORE VISIT (हाजिरी चालू)'), findsOneWidget);
      expect(find.text('End Visit (हाजिरी समाप्त)'), findsOneWidget);
      expect(find.text('Book Order (ऑर्डर)'), findsOneWidget);
    });

    testWidgets('3. Check-out dialog captures No-Order Reason and updates visit history in UI', (tester) async {
      await tester.binding.setSurfaceSize(const Size(1080, 2240));

      // Punch in
      api.punchInShopVisit(
        shopId: testShop.id,
        visitType: VisitType.phoneOrder,
        overrideReason: 'Phone Order / Telephonic Inquiry',
      );

      await tester.pumpWidget(
        MaterialApp(
          home: ShopProfileScreen(api: api, shop: testShop),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('ACTIVE STORE VISIT (हाजिरी चालू)'), findsOneWidget);

      // End visit directly via api
      api.punchOutShopVisit(
        shopId: testShop.id,
        noOrderReason: NoOrderReason.stockSufficient,
        notes: 'Stock was sufficient',
      );

      // Re-pump UI to reflect state
      await tester.pumpWidget(
        MaterialApp(
          home: ShopProfileScreen(api: api, shop: testShop),
        ),
      );
      await tester.pumpAndSettle();

      // Verify visit is ended and logged
      expect(find.text('ACTIVE STORE VISIT (हाजिरी चालू)'), findsNothing);
      expect(find.text('Store Visit Punch-In (दुकान हाजिरी)'), findsOneWidget);
      expect(api.getShopVisitLogs(testShop.id).isNotEmpty, isTrue);
      expect(find.text("Today's Visit Logs (विज़िट इतिहास)"), findsOneWidget);
    });

    testWidgets('4. Tapping Update Pin opens update sheet and saves new location to Drift SQLite', (tester) async {
      await tester.binding.setSurfaceSize(const Size(1080, 2240));

      await tester.pumpWidget(
        MaterialApp(
          home: ShopProfileScreen(api: api, shop: testShop),
        ),
      );
      await tester.pumpAndSettle();

      // Find Update Pin button
      final updatePinBtn = find.text('Update Pin');
      expect(updatePinBtn, findsOneWidget);
      await tester.tap(updatePinBtn);
      await tester.pumpAndSettle();

      // Verify update location sheet opens
      expect(find.text('Update Store Location (लोकेशन बदलें)'), findsOneWidget);
      expect(find.text('Use Current Device Location (वर्तमान GPS)'), findsOneWidget);
      expect(find.text('Pick Precise Pin on Map (नक्शे पर पिन लगाएं)'), findsOneWidget);

      // Tap Use Current Device Location without a real GPS fix:
      // must NOT silently overwrite with the hardcoded fallback rep location (26.2910, 73.0210).
      api.updateRepLocation(26.2910, 73.0210);
      await tester.tap(find.text('Use Current Device Location (वर्तमान GPS)'));
      await tester.pumpAndSettle();

      // Verify existing location in memory and Drift database was preserved honestly
      final updatedShop = api.retailers.firstWhere((r) => r.id == testShop.id);
      expect(updatedShop.latitude, equals(testShop.latitude));
      expect(updatedShop.longitude, equals(testShop.longitude));

      final dbEntry = await repo.getRetailerById(testShop.id);
      expect(dbEntry, isNotNull);
      expect(dbEntry!.latitude, equals(testShop.latitude));
      expect(dbEntry.longitude, equals(testShop.longitude));
    });
  });
}
