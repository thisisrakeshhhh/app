import 'dart:convert';
import 'package:drift/drift.dart';
import '../../domain/billing/gst_invoice_engine.dart';
import 'app_database.dart';

/// Summary of van-day offline mutations stored in the existing Drift
/// [OutboxMutations] table.
class VanOutboxSummary {
  final int pendingCount;
  final int rejectedCount;
  final int syncedCount;
  final List<OutboxMutationEntry> rejectedRows;
  final List<OutboxMutationEntry> pendingRows;

  const VanOutboxSummary({
    required this.pendingCount,
    required this.rejectedCount,
    required this.syncedCount,
    required this.rejectedRows,
    required this.pendingRows,
  });
}

/// Offline-first queue helper for Van Day operations:
/// - [VAN_LOAD]
/// - [VAN_SALE] (atomic GST invoice with exact offline bill number,
///   deducts trip van stock ONLY — never touches godown/reserved stock)
/// - [VAN_RECEIPT] (udhaar payment collection)
/// - [SKIP_SHOP] (visited/skipped shop reason)
///
/// Reuses the existing Drift [OutboxMutations] table and [OutboxDao] so
/// [SyncWorker] pushes everything through `/sync/push` with full idempotency
/// and lease-based retry safety.
class VanBillingOutbox {
  static const List<String> vanMutationTypes = [
    'VAN_LOAD',
    'VAN_SALE',
    'VAN_RECEIPT',
    'SKIP_SHOP',
  ];

  final AppDatabase db;

  const VanBillingOutbox(this.db);

  Future<OutboxMutationEntry> enqueueVanLoad({
    required String organizationId,
    required String userId,
    required String tripId,
    required String productId,
    required int quantity,
    String? idempotencyKey,
    int? nowMs,
  }) {
    final ts = nowMs ?? DateTime.now().millisecondsSinceEpoch;
    final key = idempotencyKey ?? 'idem_van_load_${tripId}_${productId}_$ts';
    final mutId = 'mut_van_load_${ts}_${productId.hashCode.abs()}';
    return db.outboxDao.insertOrderMutationAtomic(
      id: mutId,
      organizationId: organizationId,
      userId: userId,
      idempotencyKey: key,
      mutationType: 'VAN_LOAD',
      provisionalBusinessId: 'PROV-LOAD-$ts',
      createdAtEpochMs: ts,
      payloadJson: jsonEncode({
        'tripId': tripId,
        'productId': productId,
        'quantity': quantity,
      }),
    );
  }

  Future<OutboxMutationEntry> enqueueVanBill({
    required String organizationId,
    required String userId,
    required String tripId,
    required String retailerId,
    required String deviceSeries,
    required int invoiceSeq,
    required List<Map<String, dynamic>> lines,
    required String paymentMode,
    required int paidPaise,
    required int udhaarPaise,
    String? invoiceNumber,
    int? invoiceDateMs,
    String? idempotencyKey,
    int? nowMs,
  }) {
    final ts = nowMs ?? DateTime.now().millisecondsSinceEpoch;
    final cleanTrip = tripId.trim();
    if (cleanTrip.isEmpty) {
      throw ArgumentError('tripId is required for VAN_SALE.');
    }
    final cleanSeries = deviceSeries.trim().toUpperCase();
    if (cleanSeries.isEmpty) {
      throw ArgumentError('Server-assigned deviceSeries is required before billing.');
    }
    final invDateMs = invoiceDateMs ?? ts;
    final fy = getIndianFinancialYearCode(DateTime.fromMillisecondsSinceEpoch(invDateMs, isUtc: true));
    final printedNumber = invoiceNumber ?? formatInvoiceNumber(cleanSeries, fy, invoiceSeq);
    final key = idempotencyKey ?? 'idem_van_sale_${cleanSeries}_${fy}_${invoiceSeq}_$retailerId';
    final mutId = 'mut_van_sale_${cleanSeries}_${invoiceSeq}_$ts';
    final payload = <String, dynamic>{
      'tripId': cleanTrip,
      'retailerId': retailerId,
      'deviceSeries': cleanSeries,
      'invoiceSeq': invoiceSeq,
      'invoiceNumber': printedNumber,
      'invoiceDateMs': invDateMs,
      'paymentMode': paymentMode,
      'paidPaise': paidPaise,
      'udhaarPaise': udhaarPaise,
      'lines': lines,
    };
    return db.outboxDao.insertOrderMutationAtomic(
      id: mutId,
      organizationId: organizationId,
      userId: userId,
      idempotencyKey: key,
      mutationType: 'VAN_SALE',
      provisionalBusinessId: printedNumber,
      createdAtEpochMs: ts,
      payloadJson: jsonEncode(payload),
    );
  }

  Future<OutboxMutationEntry> enqueueReceipt({
    required String organizationId,
    required String userId,
    required String retailerId,
    required int amountPaise,
    required String paymentMode,
    String? tripId,
    String? notes,
    String? idempotencyKey,
    int? nowMs,
  }) {
    final ts = nowMs ?? DateTime.now().millisecondsSinceEpoch;
    final key = idempotencyKey ?? 'idem_van_rcpt_${retailerId}_$ts';
    final mutId = 'mut_van_rcpt_${ts}_${retailerId.hashCode.abs()}';
    return db.outboxDao.insertOrderMutationAtomic(
      id: mutId,
      organizationId: organizationId,
      userId: userId,
      idempotencyKey: key,
      mutationType: 'VAN_RECEIPT',
      provisionalBusinessId: 'PROV-RCPT-$ts',
      createdAtEpochMs: ts,
      payloadJson: jsonEncode({
        'retailerId': retailerId,
        'amountPaise': amountPaise,
        'paymentMode': paymentMode,
        if (tripId != null && tripId.isNotEmpty) 'tripId': tripId,
        if (notes != null && notes.isNotEmpty) 'notes': notes,
      }),
    );
  }

  Future<OutboxMutationEntry> enqueueSkipShop({
    required String organizationId,
    required String userId,
    required String retailerId,
    required String reason,
    String? idempotencyKey,
    int? nowMs,
  }) {
    final ts = nowMs ?? DateTime.now().millisecondsSinceEpoch;
    final key = idempotencyKey ?? 'idem_van_skip_${retailerId}_$ts';
    final mutId = 'mut_van_skip_${ts}_${retailerId.hashCode.abs()}';
    return db.outboxDao.insertOrderMutationAtomic(
      id: mutId,
      organizationId: organizationId,
      userId: userId,
      idempotencyKey: key,
      mutationType: 'SKIP_SHOP',
      provisionalBusinessId: 'PROV-SKIP-$ts',
      createdAtEpochMs: ts,
      payloadJson: jsonEncode({
        'retailerId': retailerId,
        'reason': reason.trim(),
      }),
    );
  }

  /// Queries pending, rejected, and synced counts for van billing mutations
  /// strictly scoped to [organizationId].
  Future<VanOutboxSummary> getSummary({
    required String organizationId,
    String? userId,
  }) async {
    final query = db.select(db.outboxMutations)
      ..where((t) {
        final orgMatch = t.organizationId.equals(organizationId) &
            t.mutationType.isIn(vanMutationTypes);
        if (userId != null && userId.isNotEmpty) {
          return orgMatch & t.userId.equals(userId);
        }
        return orgMatch;
      })
      ..orderBy([(t) => OrderingTerm.desc(t.createdAtEpochMs)]);
    final rows = await query.get();
    final pendingRows = <OutboxMutationEntry>[];
    final rejectedRows = <OutboxMutationEntry>[];
    int syncedCount = 0;

    for (final row in rows) {
      if (row.syncStatus == 'SYNCED' || row.syncStatus == 'CANCELLED') {
        if (row.syncStatus == 'SYNCED') syncedCount++;
      } else if (row.syncStatus == 'FAILED_PERMANENT' ||
          row.syncStatus == 'PERMANENT_FAILURE' ||
          row.syncStatus == 'CONFLICT' ||
          row.syncStatus == 'REJECTED') {
        rejectedRows.add(row);
      } else {
        pendingRows.add(row);
      }
    }

    return VanOutboxSummary(
      pendingCount: pendingRows.length,
      rejectedCount: rejectedRows.length,
      syncedCount: syncedCount,
      rejectedRows: rejectedRows,
      pendingRows: pendingRows,
    );
  }

  /// Marks a rejected bill as CANCELLED while preserving its record permanently in Drift.
  Future<void> cancelRejectedMutation({
    required String id,
    required String reason,
  }) async {
    await (db.update(db.outboxMutations)..where((t) => t.id.equals(id))).write(
      OutboxMutationsCompanion(
        syncStatus: const Value('CANCELLED'),
        lastErrorCode: Value('CANCELLED: ${reason.trim()}'),
      ),
    );
  }

  /// Corrects a rejected bill's payload and requeues it as PENDING for the next sync.
  Future<void> requeueRejectedMutation({
    required String id,
    required String correctedPayloadJson,
  }) async {
    await (db.update(db.outboxMutations)..where((t) => t.id.equals(id))).write(
      OutboxMutationsCompanion(
        payloadJson: Value(correctedPayloadJson),
        syncStatus: const Value('PENDING'),
        lastErrorCode: const Value(null),
      ),
    );
  }
}
