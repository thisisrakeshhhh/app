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
  TestWidgetsFlutterBinding.ensureInitialized();

  late AppDatabase db;
  late LocalRepository repo;
  late ApiService api;

  setUp(() async {
    db = AppDatabase(NativeDatabase.memory());
    repo = LocalRepository(db);
    api = ApiService.internalForTesting(database: db, localRepo: repo);
    api.retailers.add(RetailerShop(
      id: 'ret_1',
      name: 'Test Kirana',
      ownerName: 'Ravi',
      phone: '9876543210',
      address: 'Main Rd',
      area: 'Jodhpur',
      classType: 'A',
      creditLimitPaise: 100000,
      outstandingPaise: 0,
    ));
  });

  tearDown(() async {
    await db.close();
  });

  test('updateRetailerCreditLimitOnServer updates only on 200 and refuses on 403/offline', () async {
    final failClient = MockClient((_) async => http.Response(jsonEncode({'error': 'Owner required'}), 403));
    final fail = await api.updateRetailerCreditLimitOnServer('ret_1', 500000, token: 'tok', client: failClient);
    expect(fail.ok, isFalse);
    expect(fail.error, 'Owner required');
    expect(api.retailers.firstWhere((r) => r.id == 'ret_1').creditLimitPaise, 100000);

    final okClient = MockClient((req) async {
      expect(req.method, 'PUT');
      expect(req.url.path, '/retailers/ret_1');
      final body = jsonDecode(req.body) as Map;
      expect(body['creditLimitPaise'], 500000);
      return http.Response(jsonEncode({'success': true}), 200);
    });
    final ok = await api.updateRetailerCreditLimitOnServer('ret_1', 500000, token: 'tok', client: okClient);
    expect(ok.ok, isTrue);
    expect(api.retailers.firstWhere((r) => r.id == 'ret_1').creditLimitPaise, 500000);
  });

  test('approveOrderOnServer refuses missing token and handles 409 honestly', () async {
    final noTok = await api.approveOrderOnServer('ord_1', token: null);
    expect(noTok.ok, isFalse);

    final failClient = MockClient((_) async => http.Response(jsonEncode({'error': 'Order already approved'}), 409));
    final fail = await api.approveOrderOnServer('ord_1', token: 'tok', client: failClient);
    expect(fail.ok, isFalse);
    expect(fail.error, 'Order already approved');
  });

  test('deactivateStaffOnServer refuses missing token/403 and sends PUT /employees/:id/deactivate on 200', () async {
    final noTok = await api.deactivateStaffOnServer('emp_1', token: '');
    expect(noTok.ok, isFalse);

    final failClient = MockClient((_) async => http.Response(jsonEncode({'error': 'Owner only'}), 403));
    final fail = await api.deactivateStaffOnServer('emp_1', token: 'tok', client: failClient);
    expect(fail.ok, isFalse);
    expect(fail.error, 'Owner only');

    String? calledPath;
    String? calledMethod;
    final okClient = MockClient((req) async {
      calledMethod = req.method;
      calledPath = req.url.path;
      return http.Response(jsonEncode({'success': true}), 200);
    });
    final ok = await api.deactivateStaffOnServer('emp_1', token: 'tok', client: okClient);
    expect(ok.ok, isTrue);
    expect(calledMethod, 'PUT');
    expect(calledPath, '/employees/emp_1/deactivate');
  });
}
