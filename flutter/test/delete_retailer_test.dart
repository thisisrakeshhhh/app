import 'dart:convert';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:lala_distributor/data/local/app_database.dart';
import 'package:lala_distributor/data/local/local_repository.dart';
import 'package:lala_distributor/models/models.dart';
import 'package:lala_distributor/services/api_service.dart';

void main() {
  late AppDatabase db;
  late LocalRepository repo;
  late ApiService api;

  RetailerShop makeShop(String id, String name) => RetailerShop(
        id: id,
        name: name,
        ownerName: 'Owner',
        phone: '9800011223',
        address: 'Main Road',
        area: 'Shastri Nagar',
        creditLimitPaise: 0,
        outstandingPaise: 0,
        syncStatus: 'SYNCED',
      );

  setUp(() async {
    db = AppDatabase(NativeDatabase.memory());
    repo = LocalRepository(db);
    api = ApiService.internalForTesting(database: db, localRepo: repo);
  });

  tearDown(() async {
    await db.close();
  });

  test('1. Server 200 soft-deletes and removes shop from local DB', () async {
    final shop = makeShop('ret_del_1', 'Delete Me Shop');
    await api.repository.upsertRetailer(shop);
    api.retailers.add(shop);

    final mock = MockClient((req) async {
      expect(req.method, 'DELETE');
      expect(req.url.path, '/retailers/ret_del_1');
      return http.Response(
        jsonEncode({'success': true, 'id': 'ret_del_1', 'isActive': false, 'affectedRoutes': 2}),
        200,
        headers: {'content-type': 'application/json'},
      );
    });

    final res = await api.deleteRetailerOnServer('ret_del_1', token: 'tok', client: mock);
    expect(res.ok, isTrue);
    expect(res.affectedRoutes, 2);
    expect(api.retailers.any((r) => r.id == 'ret_del_1'), isFalse);
    final local = await api.repository.getAllRetailers();
    expect(local.any((r) => r.id == 'ret_del_1'), isFalse);
  });

  test('2. Server 409 (dues / open orders) keeps shop locally and returns reason', () async {
    final shop = makeShop('ret_dues_1', 'Dues Shop');
    await api.repository.upsertRetailer(shop);
    api.retailers.add(shop);

    final mock = MockClient((req) async => http.Response(
          jsonEncode({
            'error': 'Cannot delete "Dues Shop": outstanding dues of ₹500.00 must be cleared first.',
            'code': 'RETAILER_HAS_DUES',
          }),
          409,
          headers: {'content-type': 'application/json'},
        ));

    final res = await api.deleteRetailerOnServer('ret_dues_1', token: 'tok', client: mock);
    expect(res.ok, isFalse);
    expect(res.error, contains('outstanding dues'));
    final local = await api.repository.getAllRetailers();
    expect(local.any((r) => r.id == 'ret_dues_1'), isTrue);
  });

  test('3. Offline error keeps shop locally and returns honest message', () async {
    final shop = makeShop('ret_off_1', 'Offline Shop');
    await api.repository.upsertRetailer(shop);
    api.retailers.add(shop);

    final mock = MockClient((req) async => throw http.ClientException('Network unreachable'));

    final res = await api.deleteRetailerOnServer('ret_off_1', token: 'tok', client: mock);
    expect(res.ok, isFalse);
    expect(res.error, contains('offline'));
    final local = await api.repository.getAllRetailers();
    expect(local.any((r) => r.id == 'ret_off_1'), isTrue);
  });
}
