import 'dart:convert';
import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:lala_distributor/data/local/app_database.dart';
import 'package:lala_distributor/data/local/local_repository.dart';
import 'package:lala_distributor/models/models.dart';
import 'package:lala_distributor/services/api_service.dart';

void main() {
  test('upsertRetailer preserves createdAt so newly added shop stays first after server refresh', () async {
    final db = AppDatabase(NativeDatabase.memory());
    final repo = LocalRepository(db);
    final api = ApiService.internalForTesting(database: db, localRepo: repo, seed: false);

    try {
      final older = RetailerShop(
        id: 'shop_old',
        name: 'Old Kirana',
        ownerName: 'Owner A',
        phone: '9800000001',
        address: 'Lane 1',
        area: 'Area 1',
        creditLimitPaise: 0,
        outstandingPaise: 0,
        syncStatus: 'SYNCED',
      );
      final newer = RetailerShop(
        id: 'shop_new',
        name: 'New Kirana',
        ownerName: 'Owner B',
        phone: '9800000002',
        address: 'Lane 2',
        area: 'Area 2',
        creditLimitPaise: 0,
        outstandingPaise: 0,
        syncStatus: 'SYNCED',
      );

      await repo.upsertRetailer(older);
      final oldTime = DateTime.fromMillisecondsSinceEpoch(
        (DateTime.now().subtract(const Duration(hours: 1)).millisecondsSinceEpoch ~/ 1000) * 1000,
      );
      await (db.update(db.retailers)..where((t) => t.id.equals('shop_old')))
          .write(RetailersCompanion(createdAt: Value(oldTime)));
      await repo.upsertRetailer(newer);

      final beforeRows = await (db.select(db.retailers)).get();
      final oldCreatedBefore = beforeRows.firstWhere((r) => r.id == 'shop_old').createdAt;
      final newCreatedBefore = beforeRows.firstWhere((r) => r.id == 'shop_new').createdAt;
      expect(newCreatedBefore.isAfter(oldCreatedBefore), isTrue);

      final beforeOrder = (await repo.getAllRetailers()).map((r) => r.id).toList();
      expect(beforeOrder, equals(['shop_new', 'shop_old']));

      // Server returns old shop first and new shop second (plus updates name of old shop).
      final client = MockClient((req) async {
        return http.Response(
          jsonEncode([
            {
              'id': 'shop_old',
              'name': 'Old Kirana Updated',
              'ownerName': 'Owner A',
              'contactNumber': '9800000001',
              'address': 'Lane 1',
              'beatId': '',
              'creditLimitPaise': 0,
              'outstandingAmountPaise': 0,
              'isActive': 1,
            },
            {
              'id': 'shop_new',
              'name': 'New Kirana',
              'ownerName': 'Owner B',
              'contactNumber': '9800000002',
              'address': 'Lane 2',
              'beatId': '',
              'creditLimitPaise': 0,
              'outstandingAmountPaise': 0,
              'isActive': 1,
            },
          ]),
          200,
        );
      });

      final ok = await api.refreshRetailersFromServer('fake_token', client: client);
      expect(ok, isTrue);

      final afterOrder = (await repo.getAllRetailers()).map((r) => r.id).toList();
      expect(afterOrder, equals(['shop_new', 'shop_old']));
      expect(api.retailers.map((r) => r.id).toList(), equals(['shop_new', 'shop_old']));

      final afterRows = await (db.select(db.retailers)).get();
      final oldCreatedAfter = afterRows.firstWhere((r) => r.id == 'shop_old').createdAt;
      final newCreatedAfter = afterRows.firstWhere((r) => r.id == 'shop_new').createdAt;
      expect(oldCreatedAfter, equals(oldCreatedBefore));
      expect(newCreatedAfter, equals(newCreatedBefore));
      expect(afterRows.firstWhere((r) => r.id == 'shop_old').name, equals('Old Kirana Updated'));
    } finally {
      await db.close();
    }
  });
}
