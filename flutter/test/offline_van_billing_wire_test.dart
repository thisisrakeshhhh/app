import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:drift/drift.dart' as drift;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:lala_distributor/data/local/app_database.dart';
import 'package:lala_distributor/data/local/local_repository.dart';
import 'package:lala_distributor/data/local/van_billing_outbox.dart';
import 'package:lala_distributor/domain/auth/auth_models.dart';
import 'package:lala_distributor/services/api_service.dart';
import 'package:lala_distributor/services/sync_worker.dart';

void main() {
  setUpAll(() {
    drift.driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
  });

  group('Offline Van Billing — Real VAN_SALE Drift Outbox -> Local D1 Wire Test', () {
    late Process serverProcess;
    late String baseUrl;
    late http.Client client;
    late String salesToken;
    late String ownerToken;
    late String adminToken;
    late String deliveryToken;
    late Directory tempDir;

    const orgId = 'comp_1';
    const salesUserId = 'user_sales';

    setUpAll(() async {
      client = http.Client();
      tempDir = await Directory.systemTemp.createTemp('routidrow_van_sale_');

      final completer = Completer<String>();
      serverProcess = await Process.start(
        'node',
        ['test/run-isolated-server.mjs'],
        workingDirectory: '../backend',
      );

      serverProcess.stdout
          .transform(utf8.decoder)
          .transform(const LineSplitter())
          .listen((line) {
        if (line.startsWith('SERVER_READY: ') && !completer.isCompleted) {
          completer.complete(line.substring('SERVER_READY: '.length).trim());
        }
      });

      serverProcess.stderr
          .transform(utf8.decoder)
          .transform(const LineSplitter())
          .listen((_) {});

      baseUrl = await completer.future.timeout(
        const Duration(seconds: 25),
        onTimeout: () => throw TimeoutException('Isolated D1 server did not start in 25s'),
      );

      final sRes = await client.post(
        Uri.parse('$baseUrl/auth/login'),
        headers: {'Content-Type': 'application/json'},
        body: jsonEncode({'username': 'sales', 'password': 'password123'}),
      );
      expect(sRes.statusCode, 200, reason: 'Sales login failed: ${sRes.body}');
      salesToken = jsonDecode(sRes.body)['access_token'] as String;

      final oRes = await client.post(
        Uri.parse('$baseUrl/auth/login'),
        headers: {'Content-Type': 'application/json'},
        body: jsonEncode({'username': 'owner', 'password': 'password123'}),
      );
      expect(oRes.statusCode, 200, reason: 'Owner login failed: ${oRes.body}');
      ownerToken = jsonDecode(oRes.body)['access_token'] as String;

      final aRes = await client.post(
        Uri.parse('$baseUrl/auth/login'),
        headers: {'Content-Type': 'application/json'},
        body: jsonEncode({'username': 'admin', 'password': 'password123'}),
      );
      expect(aRes.statusCode, 200, reason: 'Admin login failed: ${aRes.body}');
      adminToken = jsonDecode(aRes.body)['access_token'] as String;

      final dRes = await client.post(
        Uri.parse('$baseUrl/auth/login'),
        headers: {'Content-Type': 'application/json'},
        body: jsonEncode({'username': 'delivery', 'password': 'password123'}),
      );
      expect(dRes.statusCode, 200, reason: 'Delivery login failed: ${dRes.body}');
      deliveryToken = jsonDecode(dRes.body)['access_token'] as String;
    });

    tearDownAll(() async {
      client.close();
      serverProcess.kill();
      if (await tempDir.exists()) {
        try {
          await tempDir.delete(recursive: true);
        } catch (_) {}
      }
    });

    ApiService makeApi(AppDatabase db) => ApiService.internalForTesting(
          database: db,
          localRepo: LocalRepository(db),
          sessionProvider: () => const UserSession(
            userId: salesUserId,
            name: 'Rakesh Kumar',
            activeOrganizationId: orgId,
            activeRole: 'SALES',
            organizations: [
              OrganizationMembership(id: orgId, name: 'Demo Corp', role: 'SALES', isActive: true),
            ],
          ),
        );

    test('Server assigns unique device bill series (no hard-coded A1)', () async {
      final d1 = await client.post(
        Uri.parse('$baseUrl/van-day/device-series'),
        headers: {'Content-Type': 'application/json', 'Authorization': 'Bearer $salesToken'},
        body: jsonEncode({'deviceId': 'vivo_test_dev_1'}),
      );
      expect(d1.statusCode, anyOf(200, 201), reason: d1.body);
      final s1 = jsonDecode(d1.body)['seriesCode'] as String;
      expect(s1, isNot('A1'));
      expect(s1, isNotEmpty);

      final d1Again = await client.post(
        Uri.parse('$baseUrl/van-day/device-series'),
        headers: {'Content-Type': 'application/json', 'Authorization': 'Bearer $salesToken'},
        body: jsonEncode({'deviceId': 'vivo_test_dev_1'}),
      );
      expect(d1Again.statusCode, 200);
      expect(jsonDecode(d1Again.body)['seriesCode'], s1);

      final d2 = await client.post(
        Uri.parse('$baseUrl/van-day/device-series'),
        headers: {'Content-Type': 'application/json', 'Authorization': 'Bearer $salesToken'},
        body: jsonEncode({'deviceId': 'vivo_test_dev_2'}),
      );
      expect(d2.statusCode, 201);
      final s2 = jsonDecode(d2.body)['seriesCode'] as String;
      expect(s2, isNot(s1));
      expect(s2, isNot('A1'));
    });

    test('Load 20 -> offline bill 5+3+2 as VAN_SALE -> restart -> sync twice -> exact GST invoices, van=10, godown-20, reserved=0 -> reject oversell -> return 10 & settle shortage 0', () async {
      // 0. Create a GST-configured product (price ₹100.00 = 10000 paise, HSN 21069099, GST 5%, godown stock 100)
      final createProdRes = await client.post(
        Uri.parse('$baseUrl/products'),
        headers: {'Content-Type': 'application/json', 'Authorization': 'Bearer $ownerToken'},
        body: jsonEncode({
          'name': 'Masala Namkeen 200g',
          'category': 'Namkeen',
          'pricePaise': 10000,
          'stockQuantity': 100,
          'unit': 'packet',
          'hsnCode': '21069099',
          'gstRateBps': 500,
          'cessRateBps': 0,
        }),
      );
      expect(createProdRes.statusCode, anyOf(200, 201), reason: createProdRes.body);
      final createProdBody = jsonDecode(createProdRes.body) as Map;
      final prodId = (createProdBody['id'] ?? (createProdBody['product'] as Map?)?['id']) as String;
      const unitPrice = 10000;

      // Snapshot initial retailer balances
      final rBeforeRes = await client.get(
        Uri.parse('$baseUrl/retailers'),
        headers: {'Authorization': 'Bearer $salesToken'},
      );
      expect(rBeforeRes.statusCode, 200);
      final rBeforeRaw = jsonDecode(rBeforeRes.body);
      final rBeforeList = (rBeforeRaw is List ? rBeforeRaw : rBeforeRaw['retailers'] as List).cast<Map>();
      num balOf(List<Map> list, String id) {
        final row = list.firstWhere((r) => r['id'] == id);
        return (row['outstanding_amount_paise'] ?? row['outstandingAmountPaise'] ?? 0) as num;
      }

      final r1Before = balOf(rBeforeList, 'R1');
      final r2Before = balOf(rBeforeList, 'R2');
      final r3Before = balOf(rBeforeList, 'R3');

      // Server-assigned device series
      final seriesRes = await client.post(
        Uri.parse('$baseUrl/van-day/device-series'),
        headers: {'Content-Type': 'application/json', 'Authorization': 'Bearer $salesToken'},
        body: jsonEncode({'deviceId': 'vivo_van_sale_e2e_dev'}),
      );
      expect(seriesRes.statusCode, anyOf(200, 201));
      final series = jsonDecode(seriesRes.body)['seriesCode'] as String;
      expect(series, isNot('A1'));

      // 1. Load 20 units to trip_van_real_1 as owner (godown 100 -> 80, reserved stays 0)
      const tripId = 'trip_van_real_1';
      final loadRes = await client.post(
        Uri.parse('$baseUrl/van-day/load'),
        headers: {'Content-Type': 'application/json', 'Authorization': 'Bearer $ownerToken'},
        body: jsonEncode({
          'tripId': tripId,
          'driverUserId': salesUserId,
          'items': [
            {'productId': prodId, 'quantity': 20}
          ],
        }),
      );
      expect(loadRes.statusCode, 201, reason: loadRes.body);

      // Snapshot allocations for unload later
      final allocRes = await client.get(
        Uri.parse('$baseUrl/van-day/load/$tripId'),
        headers: {'Authorization': 'Bearer $ownerToken'},
      );
      expect(allocRes.statusCode, 200);
      final allocationId = ((jsonDecode(allocRes.body)['allocations'] as List).first as Map)['id'] as String;

      // === PHASE 1: GO OFFLINE — persist 3 VAN_SALE bills (5+3+2) + receipt + skip into real SQLite ===
      final dbFile = File('${tempDir.path}/van_sale_offline.sqlite');
      final db1 = AppDatabase(NativeDatabase(dbFile));
      final outbox1 = VanBillingOutbox(db1);

      // Bill 1: R1 — 5 units CASH (₹500.00 = 50000 paise)
      final bill1 = await outbox1.enqueueVanBill(
        organizationId: orgId,
        userId: salesUserId,
        tripId: tripId,
        retailerId: 'R1',
        deviceSeries: series,
        invoiceSeq: 1,
        paymentMode: 'CASH',
        paidPaise: 5 * unitPrice,
        udhaarPaise: 0,
        lines: [
          {'productId': prodId, 'quantity': 5, 'unitName': 'packet', 'unitPricePaise': unitPrice}
        ],
      );

      // Bill 2: R2 — 3 units UDHAAR (₹300.00 = 30000 paise)
      final bill2 = await outbox1.enqueueVanBill(
        organizationId: orgId,
        userId: salesUserId,
        tripId: tripId,
        retailerId: 'R2',
        deviceSeries: series,
        invoiceSeq: 2,
        paymentMode: 'UDHAAR',
        paidPaise: 0,
        udhaarPaise: 3 * unitPrice,
        lines: [
          {'productId': prodId, 'quantity': 3, 'unitName': 'packet', 'unitPricePaise': unitPrice}
        ],
      );

      // Bill 3: R3 — 2 units PART (₹100 cash + ₹100 udhaar)
      final bill3 = await outbox1.enqueueVanBill(
        organizationId: orgId,
        userId: salesUserId,
        tripId: tripId,
        retailerId: 'R3',
        deviceSeries: series,
        invoiceSeq: 3,
        paymentMode: 'PART',
        paidPaise: unitPrice,
        udhaarPaise: unitPrice,
        lines: [
          {'productId': prodId, 'quantity': 2, 'unitName': 'packet', 'unitPricePaise': unitPrice}
        ],
      );

      // Old-udhaar CASH receipt on R2: ₹100 (10000 paise) linked to this trip
      await outbox1.enqueueReceipt(
        organizationId: orgId,
        userId: salesUserId,
        tripId: tripId,
        retailerId: 'R2',
        amountPaise: 10000,
        paymentMode: 'CASH',
        notes: 'Old udhaar cash collection',
      );

      // Old-udhaar UPI receipt on R1: ₹50 (5000 paise) linked to this trip (MUST stay separate from cash expected!)
      await outbox1.enqueueReceipt(
        organizationId: orgId,
        userId: salesUserId,
        tripId: tripId,
        retailerId: 'R1',
        amountPaise: 5000,
        paymentMode: 'UPI',
        notes: 'Old udhaar UPI collection',
      );

      // Skip shop R4
      await outbox1.enqueueSkipShop(
        organizationId: orgId,
        userId: salesUserId,
        retailerId: 'R4',
        reason: 'Shop closed',
      );

      final beforeRestart = await outbox1.getSummary(organizationId: orgId, userId: salesUserId);
      expect(beforeRestart.pendingCount, 6);
      expect(beforeRestart.rejectedCount, 0);

      final printedNums = [
        bill1.provisionalBusinessId!,
        bill2.provisionalBusinessId!,
        bill3.provisionalBusinessId!,
      ];

      // === PHASE 2: RESTART APP — close & reopen SQLite file ===
      await db1.close();
      final db2 = AppDatabase(NativeDatabase(dbFile));
      final outbox2 = VanBillingOutbox(db2);
      final afterRestart = await outbox2.getSummary(organizationId: orgId, userId: salesUserId);
      expect(afterRestart.pendingCount, 6, reason: 'All 6 offline mutations must survive restart');

      // === PHASE 3: RECONNECT & SYNC TWICE ===
      final worker = SyncWorker(
        db: db2,
        apiService: makeApi(db2),
        httpClient: client,
        baseUrl: baseUrl,
        accessTokenProvider: () async => salesToken,
      );

      final sync1 = await worker.processPendingOutbox(organizationId: orgId, userId: salesUserId);
      expect(sync1.success, isTrue, reason: 'Sync 1 failed: ${sync1.errorMessage}');
      expect(sync1.syncedCount, 6);

      final sync2 = await worker.processPendingOutbox(organizationId: orgId, userId: salesUserId);
      expect(sync2.success, isTrue);
      expect(sync2.syncedCount, 0);

      // Replay bill 1 directly over HTTP to prove server idempotency (never duplicates / never renumbers)
      final bill1Row = await (db2.select(db2.outboxMutations)..where((t) => t.id.equals(bill1.id))).getSingle();
      final replayRes = await client.post(
        Uri.parse('$baseUrl/sync/push'),
        headers: {'Content-Type': 'application/json', 'Authorization': 'Bearer $salesToken'},
        body: jsonEncode({
          'clientBatchId': 'replay_van_sale_1',
          'organizationId': orgId,
          'userId': salesUserId,
          'mutations': [
            {
              'mutationId': bill1Row.id,
              'sequenceOrder': bill1Row.sequenceOrder,
              'idempotencyKey': bill1Row.idempotencyKey,
              'mutationType': bill1Row.mutationType,
              'provisionalBusinessId': bill1Row.provisionalBusinessId,
              'payload': jsonDecode(bill1Row.payloadJson),
            }
          ],
        }),
      );
      expect(replayRes.statusCode, 200);
      expect(jsonDecode(replayRes.body)['results'][0]['cached'], isTrue);

      // === PHASE 4: VERIFY EXACT GST INVOICES, VAN=10, GODOWN-20, RESERVED=0, UDHAAR ===
      final invRes = await client.get(
        Uri.parse('$baseUrl/van-day/invoices'),
        headers: {'Authorization': 'Bearer $ownerToken'},
      );
      expect(invRes.statusCode, 200);
      final invoices = (jsonDecode(invRes.body)['invoices'] as List).cast<Map>();
      expect(invoices.length, 3, reason: 'Must have EXACTLY 3 GST invoices (no duplicates, no CREATE_ORDER)');
      final storedNums = invoices.map((i) => i['invoice_number'] as String).toSet();
      expect(storedNums, printedNums.toSet(), reason: 'Offline printed numbers must match server exactly (never renumbered)');

      // Van stock remaining = 10
      final vanAfterRes = await client.get(
        Uri.parse('$baseUrl/van-day/load/$tripId'),
        headers: {'Authorization': 'Bearer $ownerToken'},
      );
      final vanRow = ((jsonDecode(vanAfterRes.body)['allocations'] as List).first as Map);
      expect(vanRow['allocated_qty'], 20);
      expect(vanRow['delivered_qty'], 10);
      expect(vanRow['available_qty'], 10, reason: 'Van remaining must be 20 - (5+3+2) = 10');

      // Godown down by 20 ONLY (100 -> 80), reserved UNCHANGED (0)
      final pAfterRes = await client.get(
        Uri.parse('$baseUrl/products'),
        headers: {'Authorization': 'Bearer $salesToken'},
      );
      final pAfterRaw = jsonDecode(pAfterRes.body);
      final pAfterList = (pAfterRaw is List ? pAfterRaw : (pAfterRaw as Map)['products'] as List).cast<Map>();
      final prodAfter = pAfterList.firstWhere((p) => p['id'] == prodId);
      expect((prodAfter['stock_quantity'] ?? prodAfter['stockQuantity']) as num, 80,
          reason: 'Godown stock must drop by 20 only (from VAN_LOAD), NOT by VAN_SALE');
      expect((prodAfter['reserved_quantity'] ?? prodAfter['reservedQuantity'] ?? 0) as num, 0,
          reason: 'Reserved stock MUST remain unchanged (0) for VAN_SALE');

      // Udhaar exact
      final rAfterRes = await client.get(
        Uri.parse('$baseUrl/retailers'),
        headers: {'Authorization': 'Bearer $salesToken'},
      );
      final rAfterRaw = jsonDecode(rAfterRes.body);
      final rAfterList = (rAfterRaw is List ? rAfterRaw : rAfterRaw['retailers'] as List).cast<Map>();
      expect(balOf(rAfterList, 'R1'), r1Before - 5000, reason: 'R1 cash bill adds 0 udhaar; old-udhaar UPI receipt reduces by 5000');
      expect(balOf(rAfterList, 'R2'), r2Before + 30000 - 10000, reason: 'R2 udhaar 300 - receipt 100');
      expect(balOf(rAfterList, 'R3'), r3Before + 10000, reason: 'R3 part payment adds 100 udhaar');

      // === PHASE 5: OVERSALE (> VAN STOCK) MUST BE REJECTED & KEPT ON SCREEN ===
      final oversell = await outbox2.enqueueVanBill(
        organizationId: orgId,
        userId: salesUserId,
        tripId: tripId,
        retailerId: 'R1',
        deviceSeries: series,
        invoiceSeq: 4,
        paymentMode: 'CASH',
        paidPaise: 11 * unitPrice,
        udhaarPaise: 0,
        lines: [
          {'productId': prodId, 'quantity': 11, 'unitName': 'packet', 'unitPricePaise': unitPrice}
        ],
      );

      final syncOversell = await worker.processPendingOutbox(organizationId: orgId, userId: salesUserId);
      expect(syncOversell.hasPermanentFailure, isTrue, reason: 'Bill exceeding van stock (11 > 10) must be rejected');

      final afterRejectSummary = await outbox2.getSummary(organizationId: orgId, userId: salesUserId);
      expect(afterRejectSummary.rejectedCount, 1, reason: 'Rejected bill must stay visible (not lost)');
      expect(afterRejectSummary.rejectedRows.first.id, oversell.id);
      expect(afterRejectSummary.rejectedRows.first.lastErrorCode, contains('INSUFFICIENT_VAN_STOCK'));

      // Confirm invoice count is STILL 3
      final invStill3 = await client.get(
        Uri.parse('$baseUrl/van-day/invoices'),
        headers: {'Authorization': 'Bearer $ownerToken'},
      );
      expect((jsonDecode(invStill3.body)['invoices'] as List).length, 3);

      // === PHASE 6: RETURN 10 (ONCE), FAKE SETTLEMENT NUMBERS, BLOCK CLOSE, AUTH CHECKS, CREDIT LIMIT FLAG ===
      // Salesman active trip auto-lookup
      final activeRes = await client.get(
        Uri.parse('$baseUrl/van-day/trips/active'),
        headers: {'Authorization': 'Bearer $salesToken'},
      );
      expect(activeRes.statusCode, 200);
      expect((jsonDecode(activeRes.body)['trips'] as List).any((t) => t['id'] == tripId), isTrue);

      // Different user (delivery) MUST be blocked (403) from another salesman's trip
      final wrongTripRes = await client.get(
        Uri.parse('$baseUrl/van-day/load/$tripId'),
        headers: {'Authorization': 'Bearer $deliveryToken'},
      );
      expect(wrongTripRes.statusCode, 403);
      final wrongSettleRes = await client.post(
        Uri.parse('$baseUrl/van-day/settlements/compute'),
        headers: {'Content-Type': 'application/json', 'Authorization': 'Bearer $deliveryToken'},
        body: jsonEncode({'tripId': tripId, 'cashHandedOverPaise': 0}),
      );
      expect(wrongSettleRes.statusCode, 403);

      // Credit-limit exceed check: Bill on a shop whose credit limit is lower than udhaar -> COMMITTED & FLAGGED (never dropped)
      final lowShopRes = await client.post(
        Uri.parse('$baseUrl/retailers'),
        headers: {'Content-Type': 'application/json', 'Authorization': 'Bearer $ownerToken'},
        body: jsonEncode({
          'name': 'Low Credit Shop',
          'contactNumber': '9811112233',
          'classification': 'A',
          'creditLimitPaise': 5000, // ₹50 limit
        }),
      );
      expect(lowShopRes.statusCode, anyOf(200, 201), reason: lowShopRes.body);
      final lowShopJson = jsonDecode(lowShopRes.body) as Map;
      final lowShopId = (lowShopJson['id'] ?? (lowShopJson['retailer'] as Map?)?['id']) as String;
      final clPushRes = await client.post(
        Uri.parse('$baseUrl/sync/push'),
        headers: {'Content-Type': 'application/json', 'Authorization': 'Bearer $salesToken'},
        body: jsonEncode({
          'clientBatchId': 'cl_test_1',
          'organizationId': orgId,
          'userId': salesUserId,
          'mutations': [
            {
              'mutationId': 'mut_cl_1',
              'sequenceOrder': 99,
              'idempotencyKey': 'idem_cl_test_1',
              'mutationType': 'VAN_SALE',
              'payload': {
                'tripId': tripId,
                'retailerId': lowShopId,
                'deviceSeries': series,
                'invoiceSeq': 5,
                'paymentMode': 'UDHAAR',
                'lines': [
                  {'productId': prodId, 'quantity': 1, 'unitName': 'packet', 'unitPricePaise': unitPrice}
                ],
              },
            }
          ],
        }),
      );
      expect(clPushRes.statusCode, 200);
      final clResult = (jsonDecode(clPushRes.body)['results'] as List).first as Map;
      expect(clResult['status'], 'COMMITTED', reason: 'Bill already given to shop MUST NOT be dropped');
      expect(clResult['creditLimitExceeded'], isTrue);

      // Return remaining 9 (since 10 were sold in bills 1-3 + 1 in credit-limit bill = 11 sold, 9 left)
      final unloadRes = await client.post(
        Uri.parse('$baseUrl/van-day/unload'),
        headers: {'Content-Type': 'application/json', 'Authorization': 'Bearer $ownerToken'},
        body: jsonEncode({
          'allocationId': allocationId,
          'returnedQty': 9,
          'damagedQty': 0,
        }),
      );
      expect(unloadRes.statusCode, 200, reason: unloadRes.body);

      // Second unload MUST fail (409) — godown updated exactly once
      final unload2Res = await client.post(
        Uri.parse('$baseUrl/van-day/unload'),
        headers: {'Content-Type': 'application/json', 'Authorization': 'Bearer $ownerToken'},
        body: jsonEncode({
          'allocationId': allocationId,
          'returnedQty': 1,
          'damagedQty': 0,
        }),
      );
      expect(unload2Res.statusCode, 409);

      // Godown restored from 80 -> 89 (net 11 sold)
      final pFinalRes = await client.get(
        Uri.parse('$baseUrl/products'),
        headers: {'Authorization': 'Bearer $salesToken'},
      );
      final pFinalRaw = jsonDecode(pFinalRes.body);
      final pFinalList = (pFinalRaw is List ? pFinalRaw : (pFinalRaw as Map)['products'] as List).cast<Map>();
      final prodFinal = pFinalList.firstWhere((p) => p['id'] == prodId);
      expect((prodFinal['stock_quantity'] ?? prodFinal['stockQuantity']) as num, 89);
      expect((prodFinal['reserved_quantity'] ?? prodFinal['reservedQuantity'] ?? 0) as num, 0);

      // Send FAKED settlement numbers — server MUST IGNORE them and calculate from D1!
      // Actual D1: loaded=20, sold=11, returned=9, damaged=0, shortage=0
      // Cash expected = 50000 (R1 cash bill) + 10000 (R3 part cash) + 10000 (R2 old-udhaar cash receipt) = 70000
      // Hand over 60000 (less by the 10000 cash receipt) -> cashDiffPaise MUST be -10000 (₹100 cash shortage!)
      // UPI total = 5000 (R1 UPI receipt — kept separate from cash expected!)
      // Udhaar total = 30000 (R2) + 10000 (R3 part) + 10000 (lowShop) = 50000
      final settleRes = await client.post(
        Uri.parse('$baseUrl/van-day/settlements/compute'),
        headers: {'Content-Type': 'application/json', 'Authorization': 'Bearer $salesToken'},
        body: jsonEncode({
          'tripId': tripId,
          'loadedQty': 999,
          'soldQty': 1,
          'returnedQty': 998,
          'damagedQty': 50,
          'cashExpectedPaise': 1,
          'upiTotalPaise': 999999,
          'udhaarTotalPaise': 0,
          'cashHandedOverPaise': 60000,
        }),
      );
      expect(settleRes.statusCode, 200, reason: settleRes.body);
      final settlement = jsonDecode(settleRes.body)['settlement'] as Map;
      final settlementId = settlement['id'] as String;
      expect(settlement['loadedQty'], 20);
      expect(settlement['soldQty'], 11);
      expect(settlement['returnedQty'], 9);
      expect(settlement['damagedQty'], 0);
      expect(settlement['shortageQty'], 0);
      expect(settlement['cashExpectedPaise'], 70000);
      expect(settlement['cashHandedOverPaise'], 60000);
      expect(settlement['cashDiffPaise'], -10000, reason: 'Handing over ₹100 less must show -10000 paise cash shortage');
      expect(settlement['upiTotalPaise'], 5000, reason: 'UPI receipt stays strictly separate from cash expected');
      expect(settlement['udhaarTotalPaise'], 50000);
      expect(settlement['creditFlaggedCount'], 1);
      expect(settlement['openRejectedBillsCount'], 1);

      // Salesman MUST be blocked (403) from closing a day
      final salesCloseRes = await client.post(
        Uri.parse('$baseUrl/van-day/settlements/$settlementId/close'),
        headers: {'Content-Type': 'application/json', 'Authorization': 'Bearer $salesToken'},
        body: jsonEncode({'pendingBillCount': 0, 'rejectedBillCount': 0}),
      );
      expect(salesCloseRes.statusCode, 403);

      // Closing with a pending bill on phone MUST be blocked (409)
      final pendingCloseRes = await client.post(
        Uri.parse('$baseUrl/van-day/settlements/$settlementId/close'),
        headers: {'Content-Type': 'application/json', 'Authorization': 'Bearer $ownerToken'},
        body: jsonEncode({'pendingBillCount': 1, 'rejectedBillCount': 0}),
      );
      expect(pendingCloseRes.statusCode, 409);

      // Closing while server has OPEN rejected bill MUST be blocked (409)
      final rejCloseRes = await client.post(
        Uri.parse('$baseUrl/van-day/settlements/$settlementId/close'),
        headers: {'Content-Type': 'application/json', 'Authorization': 'Bearer $ownerToken'},
        body: jsonEncode({'pendingBillCount': 0, 'rejectedBillCount': 0}),
      );
      expect(rejCloseRes.statusCode, 409);

      // Cancel the rejected bill (keeping audit record permanently)
      final rejListRes = await client.get(
        Uri.parse('$baseUrl/van-day/rejected-bills?tripId=$tripId'),
        headers: {'Authorization': 'Bearer $ownerToken'},
      );
      expect(rejListRes.statusCode, 200);
      final rejBills = (jsonDecode(rejListRes.body)['rejectedBills'] as List).cast<Map>();
      expect(rejBills.length, 1);
      final rejId = rejBills.first['id'] as String;
      final resolveRes = await client.post(
        Uri.parse('$baseUrl/van-day/rejected-bills/$rejId/resolve'),
        headers: {'Content-Type': 'application/json', 'Authorization': 'Bearer $ownerToken'},
        body: jsonEncode({'action': 'CANCEL', 'note': 'Oversell bill cancelled after check'}),
      );
      expect(resolveRes.statusCode, 200);

      // Record is still kept with status CANCELLED
      final rejAfterRes = await client.get(
        Uri.parse('$baseUrl/van-day/rejected-bills?tripId=$tripId'),
        headers: {'Authorization': 'Bearer $ownerToken'},
      );
      expect(((jsonDecode(rejAfterRes.body)['rejectedBills'] as List).first as Map)['status'], 'CANCELLED');

      // Now ADMIN can close the day (200 CLOSED)
      final adminCloseRes = await client.post(
        Uri.parse('$baseUrl/van-day/settlements/$settlementId/close'),
        headers: {'Content-Type': 'application/json', 'Authorization': 'Bearer $adminToken'},
        body: jsonEncode({'pendingBillCount': 0, 'rejectedBillCount': 0}),
      );
      expect(adminCloseRes.statusCode, 200, reason: adminCloseRes.body);
      expect(jsonDecode(adminCloseRes.body)['status'], 'CLOSED');

      await db2.close();
    });
  });
}
