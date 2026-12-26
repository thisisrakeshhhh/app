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

  group('Offline Van Billing — Real Flutter Drift Outbox -> Local D1 Wire Test', () {
    late Process serverProcess;
    late String baseUrl;
    late http.Client client;
    late String salesToken;
    late String ownerToken;
    late Directory tempDir;

    const orgId = 'comp_1';
    const salesUserId = 'user_sales';

    setUpAll(() async {
      client = http.Client();
      tempDir = await Directory.systemTemp.createTemp('routidrow_van_offline_');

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

      // Re-requesting same deviceId returns the exact same series idempotently
      final d1Again = await client.post(
        Uri.parse('$baseUrl/van-day/device-series'),
        headers: {'Content-Type': 'application/json', 'Authorization': 'Bearer $salesToken'},
        body: jsonEncode({'deviceId': 'vivo_test_dev_1'}),
      );
      expect(d1Again.statusCode, 200);
      expect(jsonDecode(d1Again.body)['seriesCode'], s1);

      // A second device gets a distinct series code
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

    test('Offline load + 3 bills + receipt + skip -> restart app -> reconnect -> sync twice -> exact server state', () async {
      // Snapshot initial server state for P2 and R1/R2/R3
      final pBeforeRes = await client.get(
        Uri.parse('$baseUrl/products'),
        headers: {'Authorization': 'Bearer $salesToken'},
      );
      expect(pBeforeRes.statusCode, 200);
      final pBeforeRaw = jsonDecode(pBeforeRes.body);
      final pBeforeList = (pBeforeRaw is List ? pBeforeRaw : (pBeforeRaw as Map)['products'] as List);
      final p2Before = pBeforeList.cast<Map>().firstWhere((p) => p['id'] == 'P2');
      final initialP2Stock = (p2Before['stock_quantity'] ?? p2Before['stockQuantity']) as num;
      final initialP2Reserved = (p2Before['reserved_quantity'] ?? p2Before['reservedQuantity'] ?? 0) as num;
      final unitPriceP2 = ((p2Before['price_paise'] ?? p2Before['pricePaise']) as num).toInt();

      final rBeforeRes = await client.get(
        Uri.parse('$baseUrl/retailers'),
        headers: {'Authorization': 'Bearer $salesToken'},
      );
      expect(rBeforeRes.statusCode, 200);
      final rBeforeRaw = jsonDecode(rBeforeRes.body);
      final rBeforeList = (rBeforeRaw is List ? rBeforeRaw : rBeforeRaw['retailers'] as List).cast<Map>();
      num balOf(String id) => (rBeforeList.firstWhere((r) => r['id'] == id)['outstanding_amount_paise'] ??
          rBeforeList.firstWhere((r) => r['id'] == id)['outstandingAmountPaise'] ??
          0) as num;
      final r1Before = balOf('R1');
      final r2Before = balOf('R2');
      final r3Before = balOf('R3');

      final oBeforeRes = await client.get(
        Uri.parse('$baseUrl/orders'),
        headers: {'Authorization': 'Bearer $ownerToken'},
      );
      expect(oBeforeRes.statusCode, 200);
      final oBeforeRaw = jsonDecode(oBeforeRes.body);
      final initialOrderCount = (oBeforeRaw is List ? oBeforeRaw : (oBeforeRaw['orders'] as List)).length;

      // Get server-assigned series for this device
      final seriesRes = await client.post(
        Uri.parse('$baseUrl/van-day/device-series'),
        headers: {'Content-Type': 'application/json', 'Authorization': 'Bearer $salesToken'},
        body: jsonEncode({'deviceId': 'vivo_offline_e2e_dev'}),
      );
      expect(seriesRes.statusCode, anyOf(200, 201));
      final series = jsonDecode(seriesRes.body)['seriesCode'] as String;
      expect(series, isNot('A1'));

      // === PHASE 1: GO OFFLINE — persist into real SQLite file ===
      final dbFile = File('${tempDir.path}/van_offline_test.sqlite');
      final db1 = AppDatabase(NativeDatabase(dbFile));
      final outbox1 = VanBillingOutbox(db1);

      await outbox1.enqueueVanLoad(
        organizationId: orgId,
        userId: salesUserId,
        tripId: 'trip_offline_e2e_1',
        productId: 'P2',
        quantity: 20,
      );

      // Bill 1: R1 — 5 units CASH (udhaar = 0)
      final bill1 = await outbox1.enqueueVanBill(
        organizationId: orgId,
        userId: salesUserId,
        retailerId: 'R1',
        deviceSeries: series,
        invoiceSeq: 1,
        paymentMode: 'CASH',
        paidPaise: unitPriceP2 * 5,
        udhaarPaise: 0,
        totalAmountPaise: unitPriceP2 * 5,
        items: [
          {'productId': 'P2', 'orderedQuantity': 5, 'orderedUnit': 'piece', 'multiplierToBaseAtTime': 1}
        ],
      );

      // Bill 2: R2 — 3 units UDHAAR (udhaar = full line)
      await outbox1.enqueueVanBill(
        organizationId: orgId,
        userId: salesUserId,
        retailerId: 'R2',
        deviceSeries: series,
        invoiceSeq: 2,
        paymentMode: 'UDHAAR',
        paidPaise: 0,
        udhaarPaise: unitPriceP2 * 3,
        totalAmountPaise: unitPriceP2 * 3,
        items: [
          {'productId': 'P2', 'orderedQuantity': 3, 'orderedUnit': 'piece', 'multiplierToBaseAtTime': 1}
        ],
      );

      // Bill 3: R3 — 2 units PART (half cash, half udhaar)
      final partTotal = unitPriceP2 * 2;
      final partUdhaar = partTotal ~/ 2;
      await outbox1.enqueueVanBill(
        organizationId: orgId,
        userId: salesUserId,
        retailerId: 'R3',
        deviceSeries: series,
        invoiceSeq: 3,
        paymentMode: 'PART',
        paidPaise: partTotal - partUdhaar,
        udhaarPaise: partUdhaar,
        totalAmountPaise: partTotal,
        items: [
          {'productId': 'P2', 'orderedQuantity': 2, 'orderedUnit': 'piece', 'multiplierToBaseAtTime': 1}
        ],
      );

      // Receipt on R2: Rs 100 (10000 paise)
      await outbox1.enqueueReceipt(
        organizationId: orgId,
        userId: salesUserId,
        retailerId: 'R2',
        amountPaise: 10000,
        paymentMode: 'CASH',
        notes: 'Partial udhaar collection',
      );

      // Skip shop R4
      await outbox1.enqueueSkipShop(
        organizationId: orgId,
        userId: salesUserId,
        retailerId: 'R4',
        reason: 'Owner not available',
      );

      final beforeRestart = await outbox1.getSummary(organizationId: orgId, userId: salesUserId);
      expect(beforeRestart.pendingCount, 6);
      expect(beforeRestart.rejectedCount, 0);

      // === PHASE 2: RESTART APP — close DB & reopen same SQLite file ===
      await db1.close();
      final db2 = AppDatabase(NativeDatabase(dbFile));
      final outbox2 = VanBillingOutbox(db2);
      final afterRestart = await outbox2.getSummary(organizationId: orgId, userId: salesUserId);
      expect(afterRestart.pendingCount, 6, reason: 'All 6 offline mutations must survive app restart');
      expect(afterRestart.rejectedCount, 0);

      // === PHASE 3: RECONNECT & SYNC TWICE ===
      final worker = SyncWorker(
        db: db2,
        apiService: makeApi(db2),
        httpClient: client,
        baseUrl: baseUrl,
        accessTokenProvider: () async => salesToken,
      );

      final sync1 = await worker.processPendingOutbox(organizationId: orgId, userId: salesUserId);
      expect(sync1.success, isTrue, reason: 'First sync failed: ${sync1.errorMessage}');
      expect(sync1.syncedCount, 6);

      // Sync a second time — must be a complete no-op with zero duplicates
      final sync2 = await worker.processPendingOutbox(organizationId: orgId, userId: salesUserId);
      expect(sync2.success, isTrue);
      expect(sync2.syncedCount, 0);

      // Also replay the exact same first bill payload over HTTP to prove server idempotency
      final bill1Row = (await (db2.select(db2.outboxMutations)
                ..where((t) => t.id.equals(bill1.id)))
              .getSingleOrNull()) ??
          bill1;
      final replayRes = await client.post(
        Uri.parse('$baseUrl/sync/push'),
        headers: {'Content-Type': 'application/json', 'Authorization': 'Bearer $salesToken'},
        body: jsonEncode({
          'clientBatchId': 'replay_check_1',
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

      // === PHASE 4: VERIFY SERVER STATE (3 BILLS, EXACT STOCK, EXACT UDHAAR) ===
      final oAfterRes = await client.get(
        Uri.parse('$baseUrl/orders'),
        headers: {'Authorization': 'Bearer $ownerToken'},
      );
      expect(oAfterRes.statusCode, 200);
      final oAfterRaw = jsonDecode(oAfterRes.body);
      final afterOrderCount = (oAfterRaw is List ? oAfterRaw : (oAfterRaw['orders'] as List)).length;
      expect(afterOrderCount - initialOrderCount, 3, reason: 'Server must have EXACTLY 3 new bills');

      final pAfterRes = await client.get(
        Uri.parse('$baseUrl/products'),
        headers: {'Authorization': 'Bearer $salesToken'},
      );
      final pAfterRaw = jsonDecode(pAfterRes.body);
      final pAfterList = (pAfterRaw is List ? pAfterRaw : (pAfterRaw as Map)['products'] as List);
      final p2After = pAfterList.cast<Map>().firstWhere((p) => p['id'] == 'P2');
      final afterP2Stock = (p2After['stock_quantity'] ?? p2After['stockQuantity']) as num;
      final afterP2Reserved = (p2After['reserved_quantity'] ?? p2After['reservedQuantity'] ?? 0) as num;
      expect(afterP2Stock, initialP2Stock - 20, reason: 'VAN_LOAD of 20 must deduct godown stock by 20');
      expect(afterP2Reserved, initialP2Reserved + 10, reason: '3 bills (5+3+2=10) must reserve 10 units');

      final rAfterRes = await client.get(
        Uri.parse('$baseUrl/retailers'),
        headers: {'Authorization': 'Bearer $salesToken'},
      );
      final rAfterRaw = jsonDecode(rAfterRes.body);
      final rAfterList = (rAfterRaw is List ? rAfterRaw : rAfterRaw['retailers'] as List).cast<Map>();
      num afterBalOf(String id) => (rAfterList.firstWhere((r) => r['id'] == id)['outstanding_amount_paise'] ??
          rAfterList.firstWhere((r) => r['id'] == id)['outstandingAmountPaise'] ??
          0) as num;
      expect(afterBalOf('R1'), r1Before, reason: 'R1 cash bill must not increase udhaar');
      expect(afterBalOf('R2'), r2Before + (unitPriceP2 * 3) - 10000,
          reason: 'R2 udhaar bill + receipt must match exact balance');
      expect(afterBalOf('R3'), r3Before + partUdhaar,
          reason: 'R3 part-payment bill must add only udhaar portion');

      final finalSummary = await outbox2.getSummary(organizationId: orgId, userId: salesUserId);
      expect(finalSummary.pendingCount, 0);
      expect(finalSummary.rejectedCount, 0);
      expect(finalSummary.syncedCount, 6);

      await db2.close();
    });
  });
}
