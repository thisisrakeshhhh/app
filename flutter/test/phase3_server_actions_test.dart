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

  test('adjustStockOnServer validates reason/delta/token and calls POST /inventory/adjust', () async {
    final noReason = await api.adjustStockOnServer(productId: 'p1', deltaBaseUnits: 10, reason: '  ', token: 'tok');
    expect(noReason.ok, isFalse);

    final zero = await api.adjustStockOnServer(productId: 'p1', deltaBaseUnits: 0, reason: 'Count', token: 'tok');
    expect(zero.ok, isFalse);

    final okClient = MockClient((req) async {
      expect(req.method, 'POST');
      expect(req.url.path, '/inventory/adjust');
      final body = jsonDecode(req.body) as Map;
      expect(body['productId'], 'p1');
      expect(body['adjustment'], 12);
      expect(body['reason'], 'GRN inward');
      return http.Response(jsonEncode({'success': true}), 200);
    });
    final ok = await api.adjustStockOnServer(
      productId: 'p1',
      deltaBaseUnits: 12,
      reason: 'GRN inward',
      token: 'tok',
      client: okClient,
    );
    expect(ok.ok, isTrue);
  });

  test('submitCashHandoverOnServer & acknowledgeCashHandoverOnServer call real endpoints', () async {
    final badAmt = await api.submitCashHandoverOnServer(amountPaise: 0, notes: '', token: 'tok');
    expect(badAmt.ok, isFalse);

    final subClient = MockClient((req) async {
      expect(req.method, 'POST');
      expect(req.url.path, '/cash-handovers');
      return http.Response(jsonEncode({'id': 'ho_123'}), 201);
    });
    final sub = await api.submitCashHandoverOnServer(
      amountPaise: 150000,
      notes: 'Day end cash',
      token: 'tok',
      client: subClient,
    );
    expect(sub.ok, isTrue);
    expect(sub.handoverId, 'ho_123');

    final ackClient = MockClient((req) async {
      expect(req.method, 'POST');
      expect(req.url.path, '/cash-handovers/ho_123/acknowledge');
      return http.Response(jsonEncode({'success': true}), 200);
    });
    final ack = await api.acknowledgeCashHandoverOnServer(handoverId: 'ho_123', token: 'tok', client: ackClient);
    expect(ack.ok, isTrue);
  });

  test('resetStaffPasswordOnServer enforces min length 8 and handles 403/200', () async {
    final shortPwd = await api.resetStaffPasswordOnServer(employeeId: 'emp_1', newPassword: '123', token: 'tok');
    expect(shortPwd.ok, isFalse);

    final denyClient = MockClient((_) async => http.Response(jsonEncode({'error': 'Forbidden'}), 403));
    final deny = await api.resetStaffPasswordOnServer(
      employeeId: 'emp_1',
      newPassword: 'StrongPassword@1',
      token: 'tok',
      client: denyClient,
    );
    expect(deny.ok, isFalse);
    expect(deny.error, 'Forbidden');

    final okClient = MockClient((req) async {
      expect(req.method, 'PUT');
      expect(req.url.path, '/employees/emp_1/reset-password');
      return http.Response(jsonEncode({'success': true}), 200);
    });
    final ok = await api.resetStaffPasswordOnServer(
      employeeId: 'emp_1',
      newPassword: 'StrongPassword@1',
      token: 'tok',
      client: okClient,
    );
    expect(ok.ok, isTrue);
  });
}
