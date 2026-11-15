import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lala_distributor/data/local/app_database.dart';
import 'package:lala_distributor/data/local/local_repository.dart';
import 'package:lala_distributor/models/models.dart';
import 'package:lala_distributor/domain/auth/auth_models.dart';
import 'package:lala_distributor/services/api_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late AppDatabase db;
  late LocalRepository repository;
  late ApiService api;

  const testSession = UserSession(
    userId: 'usr_warehouse_test',
    name: 'Manoj Kumar',
    activeRole: 'WAREHOUSE',
    activeOrganizationId: 'org_test_dist',
    organizations: [
      OrganizationMembership(
        id: 'org_test_dist',
        name: 'Test FMCG Distributors',
        role: 'WAREHOUSE',
        isActive: true,
      ),
    ],
  );

  setUp(() async {
    db = AppDatabase(NativeDatabase.memory());
    repository = LocalRepository(db);
    api = ApiService.internalForTesting(
      database: db,
      localRepo: repository,
      sessionProvider: () => testSession,
      seed: true,
    );
    await api.syncForTesting(seed: true);
  });

  tearDown(() async {
    await db.close();
  });

  group('Checkpoint 7: Warehouse Batch FEFO Commitment & Barcode Scanning', () {
    test('1. FEFO auto-allocation plans earliest-expiry batches first', () async {
      final now = DateTime.now();

      // Seed 3 batches for RB-NAM-01 with different expiries
      final bOld = ProductBatch(
        id: 'test_b_old',
        productId: 'RB-NAM-01',
        batchNo: 'BATCH-OLD-EXP-15D',
        mfgDate: now.subtract(const Duration(days: 90)),
        expiryDate: now.add(const Duration(days: 15)), // 15 days left
        rackBin: 'Rack A-01',
        receivedQuantity: 600, // 10 boxes (600 pcs)
        remainingQuantity: 600,
        committedQuantity: 0,
        status: BatchStatus.active,
        createdAt: now.subtract(const Duration(days: 90)),
        updatedAt: now,
      );

      final bMid = ProductBatch(
        id: 'test_b_mid',
        productId: 'RB-NAM-01',
        batchNo: 'BATCH-MID-EXP-90D',
        mfgDate: now.subtract(const Duration(days: 30)),
        expiryDate: now.add(const Duration(days: 90)), // 90 days left
        rackBin: 'Rack B-02',
        receivedQuantity: 1200, // 20 boxes (1200 pcs)
        remainingQuantity: 1200,
        committedQuantity: 0,
        status: BatchStatus.active,
        createdAt: now.subtract(const Duration(days: 30)),
        updatedAt: now,
      );

      final bFresh = ProductBatch(
        id: 'test_b_fresh',
        productId: 'RB-NAM-01',
        batchNo: 'BATCH-FRESH-EXP-365D',
        mfgDate: now,
        expiryDate: now.add(const Duration(days: 365)), // 365 days left
        rackBin: 'Rack C-03',
        receivedQuantity: 1800, // 30 boxes (1800 pcs)
        remainingQuantity: 1800,
        committedQuantity: 0,
        status: BatchStatus.active,
        createdAt: now,
        updatedAt: now,
      );

      await repository.upsertBatch(bFresh);
      await repository.upsertBatch(bOld);
      await repository.upsertBatch(bMid);

      // Verify FEFO sorting: earliest expiry must come first
      final batches = await repository.getBatchesForProduct('RB-NAM-01');
      expect(batches.length, 3);
      expect(batches[0].batchNo, 'BATCH-OLD-EXP-15D');
      expect(batches[1].batchNo, 'BATCH-MID-EXP-90D');
      expect(batches[2].batchNo, 'BATCH-FRESH-EXP-365D');

      // Request 900 pieces (15 boxes):
      // Should take all 600 pcs from bOld, and 300 pcs remainder from bMid
      final plan = await api.getFefoPickingPlan(
        productId: 'RB-NAM-01',
        requiredPieces: 900,
      );

      expect(plan.length, 2);
      expect(plan[0].batch.batchNo, 'BATCH-OLD-EXP-15D');
      expect(plan[0].allocatedPieces, 600);
      expect(plan[1].batch.batchNo, 'BATCH-MID-EXP-90D');
      expect(plan[1].allocatedPieces, 300);
    });

    test('2. Committing FEFO allocations updates SQLite remainingQuantity & status', () async {
      final now = DateTime.now();
      final b1 = ProductBatch(
        id: 'test_commit_b1',
        productId: 'RB-NAM-01',
        batchNo: 'BATCH-COMM-01',
        mfgDate: now.subtract(const Duration(days: 60)),
        expiryDate: now.add(const Duration(days: 30)),
        rackBin: 'Rack A-05',
        receivedQuantity: 300,
        remainingQuantity: 300,
        committedQuantity: 0,
        status: BatchStatus.active,
        createdAt: now,
        updatedAt: now,
      );

      await repository.upsertBatch(b1);

      // Plan 300 pieces
      final plan = await api.getFefoPickingPlan(productId: 'RB-NAM-01', requiredPieces: 300);
      expect(plan.length, 1);
      expect(plan[0].allocatedPieces, 300);

      // Commit FEFO picking
      await api.commitFefoPicking(orderId: 'ORD-TEST-001', allocations: plan);

      // Query database directly to verify persistence
      final updated = await repository.getBatchesForProduct('RB-NAM-01', activeOnly: false);
      final commBatch = updated.firstWhere((b) => b.id == 'test_commit_b1');

      expect(commBatch.remainingQuantity, 0);
      expect(commBatch.committedQuantity, 300);
      expect(commBatch.status, BatchStatus.depleted);
    });

    test('3. Barcode formatting and helper checks', () {
      final now = DateTime.now();
      final b = ProductBatch(
        id: 'b_sku_1',
        productId: 'RB-NAM-01',
        batchNo: 'BATCH-26A-01',
        mfgDate: now,
        expiryDate: now.add(const Duration(days: 30)),
        rackBin: 'Rack A-01',
        receivedQuantity: 1000,
        remainingQuantity: 1000,
        createdAt: now,
        updatedAt: now,
      );

      expect(b.barcode, 'RB-NAM-01-BATCH-26A-01');
      expect(b.daysUntilExpiry, 30);
      expect(b.isExpired, isFalse);

      final alloc = BatchPickAllocation(batch: b, allocatedPieces: 600);
      expect(alloc.isScanned, isFalse);

      final scannedAlloc = alloc.copyWith(isScanned: true, scannedAt: now);
      expect(scannedAlloc.isScanned, isTrue);
      expect(scannedAlloc.allocatedPieces, 600);
    });

    test('4. Auto-seeds default FEFO batches when product has none', () async {
      // RB-NAM-02 has no batches yet
      final batches = await repository.getBatchesForProduct('RB-NAM-02');
      expect(batches.length, 3);
      // Batch 1 has earliest expiry (in 30 days)
      expect(batches[0].batchNo, 'BATCH-26A-01');
      expect(batches[0].daysUntilExpiry, inInclusiveRange(28, 31));
      // Batch 2 has mid expiry (in 150 days)
      expect(batches[1].batchNo, 'BATCH-26B-02');
      // Batch 3 has latest expiry (in 365 days)
      expect(batches[2].batchNo, 'BATCH-26C-03');
    });

    test('5. FEFO priority verification detects attempt to pick newer batch first', () async {
      final now = DateTime.now();
      final bOld = ProductBatch(
        id: 'test_p_old',
        productId: 'RB-NAM-01',
        batchNo: 'BATCH-PRIO-01',
        expiryDate: now.add(const Duration(days: 10)),
        receivedQuantity: 500,
        remainingQuantity: 500,
        createdAt: now,
        updatedAt: now,
      );
      final bNew = ProductBatch(
        id: 'test_p_new',
        productId: 'RB-NAM-01',
        batchNo: 'BATCH-PRIO-02',
        expiryDate: now.add(const Duration(days: 100)),
        receivedQuantity: 500,
        remainingQuantity: 500,
        createdAt: now,
        updatedAt: now,
      );

      final allocOld = BatchPickAllocation(batch: bOld, allocatedPieces: 500);
      final allocNew = BatchPickAllocation(batch: bNew, allocatedPieces: 500);
      final itemAllocations = [allocOld, allocNew];

      final scannedBatchIds = <String>{};

      // Helper simulating FEFO validator:
      bool checkFefoViolation(BatchPickAllocation target) {
        final targetExp = target.batch.expiryDate ?? DateTime(2099);
        final earlierUnscanned = itemAllocations.where((a) {
          if (a.batch.id == target.batch.id) return false;
          if (scannedBatchIds.contains(a.batch.id)) return false;
          final aExp = a.batch.expiryDate ?? DateTime(2099);
          return aExp.isBefore(targetExp);
        }).toList();
        return earlierUnscanned.isNotEmpty;
      }

      // Trying to pick bNew before bOld must trigger FEFO violation
      expect(checkFefoViolation(allocNew), isTrue);

      // Picking bOld first must NOT trigger violation
      expect(checkFefoViolation(allocOld), isFalse);

      // Once bOld is scanned:
      scannedBatchIds.add(bOld.id);

      // Now bNew can be picked without violation
      expect(checkFefoViolation(allocNew), isFalse);
    });
  });
}
