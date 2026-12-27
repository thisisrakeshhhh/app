import 'dart:convert';
import 'dart:math';
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import '../../data/local/app_database.dart';
import '../../data/local/van_billing_outbox.dart';
import '../../domain/billing/gst_invoice_engine.dart';
import '../../services/api_service.dart';
import '../../services/auth_service.dart';
import '../../services/sync_worker.dart';
import '../../theme/airbnb_theme.dart';
import '../../theme/bahi_khata_theme.dart';

/// Unified Van-Sales Day Screen (Hindi + English, big sunlight-readable controls).
/// Wires directly to verified /van-day/* endpoints + shared BigInt gst_invoice_engine.dart.
/// Never displays "saved" or "closed" unless the server returns HTTP 2xx.
class VanDayScreen extends StatefulWidget {
  final ApiService api;
  final AuthService? authService;

  const VanDayScreen({
    super.key,
    required this.api,
    this.authService,
  });

  @override
  State<VanDayScreen> createState() => _VanDayScreenState();
}

class _VanDayScreenState extends State<VanDayScreen> with SingleTickerProviderStateMixin {
  late final TabController _tabs;
  bool _loading = false;
  bool _savingBill = false;
  String? _error;
  String? _info;

  List<Map<String, dynamic>> _products = [];
  List<Map<String, dynamic>> _retailers = [];
  Map<String, dynamic>? _companySettings;

  // Tab 1: Load / Unload (active trip loaded automatically from server — NO typed Trip ID)
  List<Map<String, dynamic>> _activeTrips = [];
  String? _activeTripId;
  final _loadQtyCtrl = TextEditingController(text: '100');
  String? _loadProductId;
  List<Map<String, dynamic>> _allocations = [];
  final Map<String, TextEditingController> _unloadRetCtrls = {};
  final Map<String, TextEditingController> _unloadDmgCtrls = {};

  // Tab 2: Van Bill
  String? _billRetailerId;
  String? _billProductId;
  final _billQtyCtrl = TextEditingController(text: '10');
  final _billFreeQtyCtrl = TextEditingController(text: '0');
  final _billSeqCtrl = TextEditingController(text: '1');
  final _deviceSeriesCtrl = TextEditingController();
  final _skipReasonCtrl = TextEditingController(text: 'Shop closed');
  String _paymentMode = 'CASH'; // CASH | UPI | UDHAAR | PART
  bool _upiManuallyConfirmed = false;
  Map<String, dynamic>? _lastInvoice;
  String? _assignedSeries;
  VanOutboxSummary _outboxSummary = const VanOutboxSummary(
    pendingCount: 0,
    rejectedCount: 0,
    syncedCount: 0,
    rejectedRows: [],
    pendingRows: [],
  );

  // Tab 3: Udhaar Ledger
  String? _ledgerRetailerId;
  final _openBalCtrl = TextEditingController(text: '500');
  final _receiptAmtCtrl = TextEditingController(text: '100');
  Map<String, dynamic>? _ledgerStatement;

  // Tab 4: Settlement — server calculates EVERYTHING except Cash Handed Over
  final _sCashHandCtrl = TextEditingController(text: '0');
  Map<String, dynamic>? _settlement;
  List<Map<String, dynamic>> _serverRejectedBills = [];

  @override
  void initState() {
    super.initState();
    _tabs = TabController(length: 4, vsync: this);
    _tabs.addListener(() {
      if (mounted) setState(() {});
    });
    _bootstrap();
  }

  @override
  void dispose() {
    _tabs.dispose();
    _loadQtyCtrl.dispose();
    for (final c in _unloadRetCtrls.values) {
      c.dispose();
    }
    for (final c in _unloadDmgCtrls.values) {
      c.dispose();
    }
    _billQtyCtrl.dispose();
    _billFreeQtyCtrl.dispose();
    _billSeqCtrl.dispose();
    _deviceSeriesCtrl.dispose();
    _skipReasonCtrl.dispose();
    _openBalCtrl.dispose();
    _receiptAmtCtrl.dispose();
    _sCashHandCtrl.dispose();
    super.dispose();
  }

  Future<Map<String, String>> _headers() async {
    final token = await widget.authService?.getValidAccessToken();
    if (token == null || token.isEmpty) {
      throw Exception('Sign in with a server account to use Van Day.');
    }
    return {'Content-Type': 'application/json', 'Authorization': 'Bearer $token'};
  }

  Uri _uri(String path) => Uri.parse('${widget.api.cloudflareUrl}$path');

  VanBillingOutbox get _outbox => VanBillingOutbox(widget.api.db);

  String? get _orgId =>
      widget.authService?.session?.activeOrganizationId ??
      widget.api.currentSession?.activeOrganizationId;
  String? get _userId =>
      widget.authService?.session?.userId ??
      widget.api.currentSession?.userId;

  Future<String?> _readMeta(String key) async {
    final row = await (widget.api.db.select(widget.api.db.databaseMetadata)
          ..where((t) => t.key.equals(key)))
        .getSingleOrNull();
    return row?.value;
  }

  Future<void> _writeMeta(String key, String value) async {
    await widget.api.db.into(widget.api.db.databaseMetadata).insertOnConflictUpdate(
          DatabaseMetadataCompanion.insert(
            key: key,
            value: value,
            updatedAt: DateTime.now(),
          ),
        );
  }

  Future<void> _refreshOutboxSummary() async {
    final orgId = _orgId;
    if (orgId == null || orgId.isEmpty) return;
    final summary = await _outbox.getSummary(organizationId: orgId, userId: _userId);
    if (mounted) setState(() => _outboxSummary = summary);
  }

  Future<void> _syncNow() async {
    final orgId = _orgId;
    final userId = _userId;
    if (orgId == null || userId == null) {
      return _msg(err: 'Sign in with a server account to sync.');
    }
    setState(() => _loading = true);
    try {
      final httpClient = http.Client();
      try {
        final worker = SyncWorker(
          db: widget.api.db,
          apiService: widget.api,
          httpClient: httpClient,
          baseUrl: widget.api.cloudflareUrl,
          authService: widget.authService,
        );
        final result = await worker.processPendingOutbox(
          organizationId: orgId,
          userId: userId,
        );
        await _refreshOutboxSummary();
        if (result.success) {
          _msg(info: 'Synced ${result.syncedCount} offline item(s).');
        } else {
          _msg(err: result.errorMessage ?? 'Sync incomplete.');
        }
      } finally {
        httpClient.close();
      }
    } catch (e) {
      _msg(err: 'Sync failed: $e');
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<int> _computeNextBillSeq({List<Map<String, dynamic>>? serverInvoices}) async {
    int maxSeq = 0;
    final series = _assignedSeries?.trim().toUpperCase();
    final savedSeq = int.tryParse((await _readMeta('van_next_bill_seq')) ?? '') ?? 0;
    if (savedSeq > maxSeq) maxSeq = savedSeq - 1;

    try {
      final rows = await (widget.api.db.select(widget.api.db.outboxMutations)
            ..where((t) => t.mutationType.equals('VAN_SALE')))
          .get();
      for (final row in rows) {
        try {
          final p = jsonDecode(row.payloadJson) as Map<String, dynamic>;
          final rowSeries = p['deviceSeries']?.toString().trim().toUpperCase();
          final rowSeq = (p['invoiceSeq'] as num?)?.toInt() ?? 0;
          if ((series == null || series.isEmpty || rowSeries == series) && rowSeq > maxSeq) {
            maxSeq = rowSeq;
          }
        } catch (_) {}
      }
    } catch (_) {}

    if (serverInvoices != null) {
      for (final inv in serverInvoices) {
        final invSeries = inv['device_series']?.toString().trim().toUpperCase();
        final invSeq = (inv['sequence_no'] as num?)?.toInt() ?? 0;
        if ((series == null || series.isEmpty || invSeries == series) && invSeq > maxSeq) {
          maxSeq = invSeq;
        }
      }
    }

    final next = maxSeq + 1;
    final currentUiSeq = int.tryParse(_billSeqCtrl.text.trim()) ?? 0;
    final effectiveNext = currentUiSeq > next ? currentUiSeq : next;
    await _writeMeta('van_next_bill_seq', '$effectiveNext');
    if (mounted) {
      _billSeqCtrl.text = '$effectiveNext';
    }
    return effectiveNext;
  }

  Future<void> _loadOfflineCache() async {
    await _loadCachedDeviceSeries();
    await _computeNextBillSeq();
    try {
      final pRaw = await _readMeta('van_cache_products');
      if (pRaw != null && pRaw.isNotEmpty) {
        _products = (jsonDecode(pRaw) as List).whereType<Map<String, dynamic>>().toList();
        if (_products.isNotEmpty) {
          _loadProductId ??= _products.first['id']?.toString();
          _billProductId ??= _products.first['id']?.toString();
        }
      }
      final rRaw = await _readMeta('van_cache_retailers');
      if (rRaw != null && rRaw.isNotEmpty) {
        _retailers = (jsonDecode(rRaw) as List).whereType<Map<String, dynamic>>().toList();
        if (_retailers.isNotEmpty) {
          _billRetailerId ??= _retailers.first['id']?.toString();
          _ledgerRetailerId ??= _retailers.first['id']?.toString();
        }
      }
      final tRaw = await _readMeta('van_cache_trips');
      if (tRaw != null && tRaw.isNotEmpty) {
        _activeTrips = (jsonDecode(tRaw) as List).whereType<Map<String, dynamic>>().toList();
      }
      final tid = await _readMeta('van_cache_active_trip_id');
      if (tid != null && tid.isNotEmpty) {
        _activeTripId ??= tid;
      } else if (_activeTrips.isNotEmpty) {
        _activeTripId ??= _activeTrips.first['id']?.toString();
      }
      final aRaw = await _readMeta('van_cache_allocations');
      if (aRaw != null && aRaw.isNotEmpty) {
        _allocations = (jsonDecode(aRaw) as List).whereType<Map<String, dynamic>>().toList();
      }
      final sRaw = await _readMeta('van_cache_company_settings');
      if (sRaw != null && sRaw.isNotEmpty) {
        _companySettings = jsonDecode(sRaw) as Map<String, dynamic>;
      }
    } catch (_) {}
    if (mounted) setState(() {});
  }

  Future<void> _saveOfflineCache() async {
    try {
      await Future.wait([
        _writeMeta('van_cache_products', jsonEncode(_products)),
        _writeMeta('van_cache_retailers', jsonEncode(_retailers)),
        _writeMeta('van_cache_trips', jsonEncode(_activeTrips)),
        if (_activeTripId != null && _activeTripId!.isNotEmpty)
          _writeMeta('van_cache_active_trip_id', _activeTripId!),
        _writeMeta('van_cache_allocations', jsonEncode(_allocations)),
        if (_companySettings != null)
          _writeMeta('van_cache_company_settings', jsonEncode(_companySettings)),
      ]);
    } catch (_) {}
  }

  Future<void> _bootstrap() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    // Load Drift offline cache FIRST so billing works immediately after force-close offline
    await Future.wait([
      _refreshOutboxSummary(),
      _loadOfflineCache(),
    ]);
    try {
      final h = await _headers();
      final results = await Future.wait([
        _ensureDeviceSeriesWithHeaders(h),
        http.get(_uri('/products'), headers: h),
        http.get(_uri('/retailers'), headers: h),
        http.get(_uri('/van-day/company-settings'), headers: h),
        http.get(_uri('/van-day/trips/active'), headers: h),
      ]);
      final pRes = results[1] as http.Response;
      final rRes = results[2] as http.Response;
      final sRes = results[3] as http.Response;
      final tRes = results[4] as http.Response;

      if (tRes.statusCode == 200) {
        final tj = jsonDecode(tRes.body) as Map<String, dynamic>;
        _activeTrips = ((tj['trips'] ?? []) as List).whereType<Map<String, dynamic>>().toList();
        if (_activeTrips.isNotEmpty) {
          _activeTripId = _activeTrips.first['id']?.toString();
        }
      }
      if (pRes.statusCode == 200) {
        final raw = jsonDecode(pRes.body);
        final list = (raw is List ? raw : (raw['products'] ?? [])) as List;
        _products = list.whereType<Map<String, dynamic>>().toList();
        if (_products.isNotEmpty) {
          _loadProductId ??= _products.first['id']?.toString();
          _billProductId ??= _products.first['id']?.toString();
        }
      }
      if (rRes.statusCode == 200) {
        final raw = jsonDecode(rRes.body);
        final list = (raw is List ? raw : (raw['retailers'] ?? [])) as List;
        _retailers = list.whereType<Map<String, dynamic>>().toList();
        if (_retailers.isNotEmpty) {
          _billRetailerId ??= _retailers.first['id']?.toString();
          _ledgerRetailerId ??= _retailers.first['id']?.toString();
        }
      }
      if (sRes.statusCode == 200) {
        _companySettings = jsonDecode(sRes.body) as Map<String, dynamic>;
      }
      if (_activeTripId != null && _activeTripId!.isNotEmpty) {
        await Future.wait([
          _refreshVanTrip(),
          _refreshServerRejectedBills(),
        ]);
      }
      try {
        final invRes = await http.get(_uri('/van-day/invoices'), headers: h);
        if (invRes.statusCode == 200) {
          final ij = jsonDecode(invRes.body) as Map<String, dynamic>;
          final invList = ((ij['invoices'] ?? []) as List).whereType<Map<String, dynamic>>().toList();
          await _computeNextBillSeq(serverInvoices: invList);
        } else {
          await _computeNextBillSeq();
        }
      } catch (_) {
        await _computeNextBillSeq();
      }
      await _saveOfflineCache();
    } catch (_) {
      // Offline mode: keep cached Drift data so billing works fully without network
      if (_products.isNotEmpty || _retailers.isNotEmpty) {
        _info = 'Offline mode — using cached data.';
      } else {
        _error = 'Offline and no cached data yet. Connect online once.';
      }
    }
    if (mounted) setState(() => _loading = false);
  }

  Future<void> _loadCachedDeviceSeries() async {
    final cachedSeries = await _readMeta('van_device_series');
    if (cachedSeries != null && cachedSeries.isNotEmpty) {
      _assignedSeries = cachedSeries;
      _deviceSeriesCtrl.text = cachedSeries;
    }
  }

  Future<void> _ensureDeviceSeriesWithHeaders(Map<String, String> h) async {
    var devId = await _readMeta('van_device_id');
    if (devId == null || devId.isEmpty) {
      final rnd = Random.secure();
      devId = 'dev_${DateTime.now().millisecondsSinceEpoch}_${rnd.nextInt(1 << 20).toRadixString(16)}';
      await _writeMeta('van_device_id', devId);
    }
    await _loadCachedDeviceSeries();
    try {
      final res = await http.post(
        _uri('/van-day/device-series'),
        headers: h,
        body: jsonEncode({'deviceId': devId}),
      );
      if (res.statusCode >= 200 && res.statusCode < 300) {
        final j = jsonDecode(res.body) as Map<String, dynamic>;
        final code = j['seriesCode']?.toString().trim().toUpperCase();
        if (code != null && code.isNotEmpty) {
          _assignedSeries = code;
          _deviceSeriesCtrl.text = code;
          await _writeMeta('van_device_series', code);
        }
      }
    } catch (_) {
      // Offline: keep cached server-assigned series if present; never fabricate 'A1'
    }
  }

  String _rs(num paise) => '₹${(paise / 100).toStringAsFixed(2)}';

  void _msg({String? err, String? info}) {
    if (!mounted) return;
    setState(() {
      _error = err;
      _info = info;
    });
  }

  Future<void> _refreshServerRejectedBills() async {
    final tripId = _activeTripId;
    if (tripId == null || tripId.isEmpty) return;
    try {
      final res = await http.get(
        _uri('/van-day/rejected-bills?tripId=$tripId&status=OPEN'),
        headers: await _headers(),
      );
      if (res.statusCode == 200 && mounted) {
        final j = jsonDecode(res.body) as Map<String, dynamic>;
        setState(() {
          _serverRejectedBills = ((j['rejectedBills'] ?? []) as List)
              .whereType<Map<String, dynamic>>()
              .toList();
        });
      }
    } catch (_) {}
  }

  Future<void> _resolveRejectedLocal(OutboxMutationEntry row, {required bool cancel}) async {
    final noteCtrl = TextEditingController(text: cancel ? 'Cancelled by salesman' : 'Corrected quantity');
    final qtyCtrl = TextEditingController();
    Map<String, dynamic>? parsed;
    if (!cancel) {
      try {
        parsed = jsonDecode(row.payloadJson) as Map<String, dynamic>;
        final lines = (parsed['lines'] as List?) ?? [];
        if (lines.isNotEmpty) {
          qtyCtrl.text = '${(lines.first as Map)['quantity'] ?? 1}';
        }
      } catch (_) {}
    }
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(cancel ? 'Cancel Rejected Bill' : 'Correct & Retry Bill'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text('Bill: ${row.provisionalBusinessId ?? row.id}'),
            const SizedBox(height: 8),
            if (!cancel)
              TextField(
                controller: qtyCtrl,
                keyboardType: TextInputType.number,
                decoration: const InputDecoration(labelText: 'Corrected Quantity', border: OutlineInputBorder()),
              ),
            const SizedBox(height: 8),
            TextField(
              controller: noteCtrl,
              decoration: const InputDecoration(labelText: 'Reason / Note (required)', border: OutlineInputBorder()),
            ),
          ],
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Close')),
          ElevatedButton(onPressed: () => Navigator.pop(ctx, true), child: Text(cancel ? 'Cancel (Keep Record)' : 'Save & Retry')),
        ],
      ),
    );
    if (ok != true || noteCtrl.text.trim().isEmpty) {
      noteCtrl.dispose();
      qtyCtrl.dispose();
      return;
    }
    if (cancel) {
      await _outbox.cancelRejectedMutation(id: row.id, reason: noteCtrl.text.trim());
    } else if (parsed != null) {
      final newQty = int.tryParse(qtyCtrl.text.trim()) ?? 0;
      final lines = (parsed['lines'] as List?) ?? [];
      if (newQty > 0 && lines.isNotEmpty) {
        (lines.first as Map)['quantity'] = newQty;
      }
      await _outbox.requeueRejectedMutation(id: row.id, correctedPayloadJson: jsonEncode(parsed));
    }
    // Also mark server-side van_rejected_bills row if present
    final serverMatch = _serverRejectedBills
        .where((b) => b['idempotency_key'] == row.idempotencyKey)
        .firstOrNull;
    if (serverMatch != null) {
      try {
        await http.post(
          _uri('/van-day/rejected-bills/${serverMatch['id']}/resolve'),
          headers: await _headers(),
          body: jsonEncode({
            'action': cancel ? 'CANCEL' : 'CORRECT',
            'note': noteCtrl.text.trim(),
          }),
        );
      } catch (_) {}
    }
    noteCtrl.dispose();
    qtyCtrl.dispose();
    await _refreshOutboxSummary();
    await _refreshServerRejectedBills();
    _msg(info: cancel ? 'Bill cancelled (record kept).' : 'Bill updated and queued for retry.');
  }

  Future<void> _loadVanStock() async {
    final tripId = _activeTripId;
    if (tripId == null || tripId.isEmpty) return _msg(err: 'No active trip assigned to you.');
    if (_loadProductId == null) return _msg(err: 'Select a product');
    final qty = int.tryParse(_loadQtyCtrl.text.trim()) ?? 0;
    if (qty <= 0) return _msg(err: 'Enter positive quantity');
    setState(() => _loading = true);
    try {
      final res = await http.post(
        _uri('/van-day/load'),
        headers: await _headers(),
        body: jsonEncode({
          'tripId': tripId,
          'items': [
            {'productId': _loadProductId, 'quantity': qty}
          ],
        }),
      );
      final j = jsonDecode(res.body);
      if (res.statusCode >= 300) throw Exception(j['error'] ?? 'HTTP ${res.statusCode}');
      _msg(info: 'Loaded $qty into active trip');
      await _refreshVanTrip();
    } catch (e) {
      _msg(err: '$e');
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _refreshVanTrip() async {
    final tripId = _activeTripId;
    if (tripId == null || tripId.isEmpty) return;
    final res = await http.get(_uri('/van-day/load/$tripId'), headers: await _headers());
    if (res.statusCode == 200) {
      final j = jsonDecode(res.body);
      final list = ((j['allocations'] ?? []) as List).whereType<Map<String, dynamic>>().toList();
      for (final a in list) {
        final id = a['id'].toString();
        final loaded = (a['allocated_qty'] as num?)?.toInt() ?? 0;
        final sold = (a['delivered_qty'] as num?)?.toInt() ?? 0;
        final ret = (a['returned_qty'] as num?)?.toInt() ?? 0;
        final dmg = (a['damaged_qty'] as num?)?.toInt() ?? 0;
        final rem = (loaded - sold - ret - dmg).clamp(0, loaded);
        final ctrl = _unloadRetCtrls[id];
        if (ctrl == null) {
          _unloadRetCtrls[id] = TextEditingController(text: '$rem');
        } else {
          // Always keep default pre-fill synchronized to remaining qty after sales
          ctrl.text = '$rem';
        }
        _unloadDmgCtrls.putIfAbsent(id, () => TextEditingController(text: '0'));
      }
      if (mounted) setState(() => _allocations = list);
    }
  }

  Future<void> _saveUnload(Map<String, dynamic> alloc) async {
    final allocId = alloc['id'].toString();
    final returnedQty = int.tryParse(_unloadRetCtrls[allocId]?.text.trim() ?? '0') ?? -1;
    final damagedQty = int.tryParse(_unloadDmgCtrls[allocId]?.text.trim() ?? '0') ?? -1;
    if (returnedQty < 0 || damagedQty < 0) {
      return _msg(err: 'Returned and damaged counts must be 0 or positive.');
    }
    setState(() => _loading = true);
    try {
      final res = await http.post(
        _uri('/van-day/unload'),
        headers: await _headers(),
        body: jsonEncode({
          'allocationId': allocId,
          'returnedQty': returnedQty,
          'damagedQty': damagedQty,
        }),
      );
      final j = jsonDecode(res.body);
      if (res.statusCode >= 300) throw Exception(j['error'] ?? 'HTTP ${res.statusCode}');
      _msg(info: 'Unloaded: returned $returnedQty, damaged $damagedQty (reconciled once).');
      await _refreshVanTrip();
    } catch (e) {
      _msg(err: '$e');
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _acceptVanTrip() async {
    final tripId = _activeTripId;
    if (tripId == null || tripId.isEmpty) return _msg(err: 'No active trip assigned.');
    setState(() => _loading = true);
    try {
      final res = await http.post(_uri('/van-day/load/$tripId/accept'), headers: await _headers());
      final j = jsonDecode(res.body);
      if (res.statusCode >= 300) throw Exception(j['error'] ?? 'HTTP ${res.statusCode}');
      _msg(info: 'Accepted ${j['acceptedRows']} allocation(s).');
      await _refreshVanTrip();
    } catch (e) {
      _msg(err: '$e');
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _saveInvoice() async {
    if (_billRetailerId == null || _billProductId == null) return _msg(err: 'Select shop and product');
    if (_assignedSeries == null || _assignedSeries!.isEmpty) {
      return _msg(err: 'Device bill series not assigned by server yet. Connect online once to assign.');
    }
    if (_paymentMode == 'UPI' && !_upiManuallyConfirmed) {
      return _msg(err: 'Confirm UPI payment received manually before saving.');
    }
    final qty = int.tryParse(_billQtyCtrl.text.trim()) ?? 0;
    final freeQty = int.tryParse(_billFreeQtyCtrl.text.trim()) ?? 0;
    final seq = int.tryParse(_billSeqCtrl.text.trim()) ?? 0;
    if (qty <= 0 || seq <= 0) return _msg(err: 'Quantity and sequence must be > 0');

    setState(() => _loading = true);
    try {
      final prod = _products.where((p) => p['id']?.toString() == _billProductId).firstOrNull;
      final unitPrice = (prod?['pricePaise'] as num?)?.toInt() ?? 0;
      final totalPaise = unitPrice * qty;
      final udhaarPaise = _paymentMode == 'UDHAAR'
          ? totalPaise
          : (_paymentMode == 'PART' ? totalPaise ~/ 2 : 0);
      final paidPaise = totalPaise - udhaarPaise;

      final res = await http.post(
        _uri('/van-day/invoices'),
        headers: await _headers(),
        body: jsonEncode({
          'buyerId': _billRetailerId,
          'tripId': _activeTripId,
          'paymentMode': _paymentMode,
          'paidPaise': paidPaise,
          'udhaarPaise': udhaarPaise,
          'deviceSeries': _assignedSeries,
          'sequenceNo': seq,
          'lines': [
            {'productId': _billProductId, 'quantity': qty, 'freeQuantity': freeQty}
          ],
        }),
      );
      final j = jsonDecode(res.body);
      if (res.statusCode >= 300) throw Exception(j['error'] ?? 'HTTP ${res.statusCode}');
      final nextSeq = seq + 1;
      await _writeMeta('van_next_bill_seq', '$nextSeq');
      setState(() {
        _lastInvoice = j['invoice'] as Map<String, dynamic>?;
        _billSeqCtrl.text = '$nextSeq';
      });
      await _refreshVanTrip();
      _msg(info: 'Invoice ${_lastInvoice?['invoiceNumber']} saved on server.');
    } catch (e) {
      _msg(err: '$e');
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _queueOfflineVanLoad() async {
    final orgId = _orgId;
    final userId = _userId;
    final tripId = _activeTripId;
    if (orgId == null || userId == null) return _msg(err: 'Sign in required.');
    if (tripId == null || tripId.isEmpty) return _msg(err: 'No active trip assigned.');
    if (_loadProductId == null) return _msg(err: 'Select a product');
    final qty = int.tryParse(_loadQtyCtrl.text.trim()) ?? 0;
    if (qty <= 0) return _msg(err: 'Enter positive quantity');
    await _outbox.enqueueVanLoad(
      organizationId: orgId,
      userId: userId,
      tripId: tripId,
      productId: _loadProductId!,
      quantity: qty,
    );
    await _refreshOutboxSummary();
    _msg(info: 'Van load queued offline in Drift.');
  }

  Future<void> _queueOfflineBill() async {
    if (_savingBill) return; // Double-tap guard: must create exactly 1 bill
    final orgId = _orgId;
    final userId = _userId;
    final tripId = _activeTripId;
    if (orgId == null || userId == null) return _msg(err: 'Sign in required.');
    if (tripId == null || tripId.isEmpty) return _msg(err: 'No active trip assigned.');
    if (_billRetailerId == null || _billProductId == null) return _msg(err: 'Select shop and product');
    final series = _assignedSeries;
    if (series == null || series.isEmpty) {
      return _msg(err: 'Device bill series not assigned by server yet. Connect online once.');
    }
    final qty = int.tryParse(_billQtyCtrl.text.trim()) ?? 0;
    if (qty <= 0) return _msg(err: 'Quantity must be > 0');

    setState(() => _savingBill = true);
    try {
      final typedSeq = int.tryParse(_billSeqCtrl.text.trim()) ?? 0;
      final minNext = await _computeNextBillSeq();
      final seq = typedSeq >= minNext ? typedSeq : minNext;
      final prod = _products.where((p) => p['id']?.toString() == _billProductId).firstOrNull;
      final unitPrice = (prod?['pricePaise'] as num?)?.toInt() ?? 0;
      final totalPaise = unitPrice * qty;
      final udhaarPaise = _paymentMode == 'UDHAAR'
          ? totalPaise
          : (_paymentMode == 'PART' ? totalPaise ~/ 2 : 0);
      final paidPaise = totalPaise - udhaarPaise;

      // Offline credit limit warning (never drops bill already given to shop)
      String? creditWarn;
      if (udhaarPaise > 0) {
        final shop = _retailers.where((r) => r['id']?.toString() == _billRetailerId).firstOrNull;
        final limit = ((shop?['credit_limit_paise'] ?? shop?['creditLimitPaise']) as num?)?.toInt() ?? 0;
        final outstanding = ((shop?['outstanding_amount_paise'] ?? shop?['outstandingAmountPaise']) as num?)?.toInt() ?? 0;
        if (limit > 0 && (outstanding + udhaarPaise) > limit) {
          creditWarn = ' ⚠️ Credit limit exceeded — flagged for Owner on sync.';
        }
      }

      final entry = await _outbox.enqueueVanBill(
        organizationId: orgId,
        userId: userId,
        tripId: tripId,
        retailerId: _billRetailerId!,
        deviceSeries: series,
        invoiceSeq: seq,
        paymentMode: _paymentMode,
        paidPaise: paidPaise,
        udhaarPaise: udhaarPaise,
        lines: [
          {
            'productId': _billProductId,
            'quantity': qty,
            'freeQuantity': int.tryParse(_billFreeQtyCtrl.text.trim()) ?? 0,
            'unitName': prod?['unit']?.toString() ?? 'packet',
            if (unitPrice > 0) 'unitPricePaise': unitPrice,
          }
        ],
      );
      final nextSeq = seq + 1;
      await _writeMeta('van_next_bill_seq', '$nextSeq');
      if (mounted) setState(() => _billSeqCtrl.text = '$nextSeq');
      await _refreshOutboxSummary();
      _msg(info: 'Bill ${entry.provisionalBusinessId} queued offline.${creditWarn ?? ''}');
    } catch (e) {
      _msg(err: 'Could not queue offline bill: $e');
    } finally {
      if (mounted) setState(() => _savingBill = false);
    }
  }

  Future<void> _queueOfflineSkipShop() async {
    final orgId = _orgId;
    final userId = _userId;
    if (orgId == null || userId == null) return _msg(err: 'Sign in required.');
    if (_billRetailerId == null) return _msg(err: 'Select a shop');
    final reason = _skipReasonCtrl.text.trim();
    if (reason.isEmpty) return _msg(err: 'Enter skip reason');
    await _outbox.enqueueSkipShop(
      organizationId: orgId,
      userId: userId,
      retailerId: _billRetailerId!,
      reason: reason,
    );
    await _refreshOutboxSummary();
    _msg(info: 'Skip shop queued offline in Drift.');
  }

  Future<void> _queueOfflineReceipt() async {
    final orgId = _orgId;
    final userId = _userId;
    if (orgId == null || userId == null) return _msg(err: 'Sign in required.');
    if (_ledgerRetailerId == null) return _msg(err: 'Select a shop');
    final rs = double.tryParse(_receiptAmtCtrl.text.trim()) ?? 0;
    final paise = (rs * 100).round();
    if (paise <= 0) return _msg(err: 'Enter positive receipt amount');
    await _outbox.enqueueReceipt(
      organizationId: orgId,
      userId: userId,
      retailerId: _ledgerRetailerId!,
      amountPaise: paise,
      paymentMode: 'CASH',
      tripId: _activeTripId,
    );
    await _refreshOutboxSummary();
    _msg(info: 'Receipt ${_rs(paise)} queued offline in Drift.');
  }

  Future<void> _fetchLedger() async {
    if (_ledgerRetailerId == null) return;
    setState(() => _loading = true);
    try {
      final res = await http.get(_uri('/van-day/ledger/$_ledgerRetailerId/statement'), headers: await _headers());
      final j = jsonDecode(res.body);
      if (res.statusCode >= 300) throw Exception(j['error'] ?? 'HTTP ${res.statusCode}');
      setState(() => _ledgerStatement = j as Map<String, dynamic>);
      _msg(info: 'Ledger loaded.');
    } catch (e) {
      _msg(err: '$e');
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _importOpeningBalance() async {
    if (_ledgerRetailerId == null) return;
    final rs = double.tryParse(_openBalCtrl.text.trim()) ?? 0;
    final paise = (rs * 100).round();
    if (paise <= 0) return _msg(err: 'Enter positive opening balance');
    setState(() => _loading = true);
    try {
      final res = await http.post(
        _uri('/van-day/ledger/opening-balance'),
        headers: await _headers(),
        body: jsonEncode({'retailerId': _ledgerRetailerId, 'amountPaise': paise}),
      );
      final j = jsonDecode(res.body);
      if (res.statusCode >= 300) throw Exception(j['error'] ?? 'HTTP ${res.statusCode}');
      _msg(info: 'Opening balance imported: ${_rs(paise)}');
      await _fetchLedger();
    } catch (e) {
      _msg(err: '$e');
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _computeSettlement() async {
    final tripId = _activeTripId;
    if (tripId == null || tripId.isEmpty) return _msg(err: 'No active trip assigned.');
    setState(() => _loading = true);
    try {
      // ONLY cashHandedOverPaise + tripId are sent — server calculates EVERYTHING else!
      final res = await http.post(
        _uri('/van-day/settlements/compute'),
        headers: await _headers(),
        body: jsonEncode({
          'tripId': tripId,
          'cashHandedOverPaise': ((double.tryParse(_sCashHandCtrl.text.trim()) ?? 0) * 100).round(),
        }),
      );
      final j = jsonDecode(res.body);
      if (res.statusCode >= 300) throw Exception(j['error'] ?? 'HTTP ${res.statusCode}');
      setState(() => _settlement = j['settlement'] as Map<String, dynamic>);
      _msg(info: 'Server computed settlement (shortage: ${_settlement?['shortageQty']}).');
    } catch (e) {
      _msg(err: '$e');
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _closeSettlement() async {
    final id = _settlement?['id']?.toString();
    if (id == null) return _msg(err: 'Compute settlement first');
    await _refreshOutboxSummary();
    setState(() => _loading = true);
    try {
      final res = await http.post(
        _uri('/van-day/settlements/$id/close'),
        headers: await _headers(),
        body: jsonEncode({
          'pendingBillCount': _outboxSummary.pendingCount,
          'rejectedBillCount': _outboxSummary.rejectedCount,
        }),
      );
      final j = jsonDecode(res.body);
      if (res.statusCode >= 300) throw Exception(j['error'] ?? 'HTTP ${res.statusCode}');
      setState(() => _settlement = {...?_settlement, 'status': 'CLOSED'});
      _msg(info: 'Settlement CLOSED and locked.');
    } catch (e) {
      _msg(err: '$e');
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Widget _banner() {
    if (_error != null) {
      return Container(
        margin: const EdgeInsets.all(12),
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(color: const Color(0xFFFEF2F2), borderRadius: BorderRadius.circular(10)),
        child: Text(_error!, style: const TextStyle(color: Color(0xFF991B1B), fontWeight: FontWeight.w600)),
      );
    }
    if (_info != null) {
      return Container(
        margin: const EdgeInsets.all(12),
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(color: const Color(0xFFECFDF5), borderRadius: BorderRadius.circular(10)),
        child: Text(_info!, style: const TextStyle(color: Color(0xFF065F46), fontWeight: FontWeight.w600)),
      );
    }
    return const SizedBox.shrink();
  }

  Widget _outboxStrip() {
    final pending = _outboxSummary.pendingCount;
    final rejected = _outboxSummary.rejectedCount;
    return Container(
      margin: const EdgeInsets.fromLTRB(12, 8, 12, 0),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(
        color: rejected > 0 ? const Color(0xFFFEF2F2) : const Color(0xFFF8FAFC),
        border: Border.all(color: rejected > 0 ? const Color(0xFFFCA5A5) : const Color(0xFFE2E8F0)),
        borderRadius: BorderRadius.circular(10),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  'Series: ${_assignedSeries ?? (_loading ? 'Loading…' : 'Unassigned')}  •  Pending: $pending  •  Rejected: $rejected',
                  style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 12),
                ),
              ),
              TextButton.icon(
                onPressed: _loading ? null : _syncNow,
                icon: const Icon(Icons.sync, size: 16),
                label: const Text('Sync Now'),
              ),
            ],
          ),
          if (_outboxSummary.rejectedRows.isNotEmpty) ...[
            const SizedBox(height: 6),
            ..._outboxSummary.rejectedRows.take(5).map(
                  (r) => Padding(
                    padding: const EdgeInsets.only(bottom: 4),
                    child: Row(
                      children: [
                        Expanded(
                          child: Text(
                            'Rejected ${r.mutationType} (${r.provisionalBusinessId ?? r.id}): ${r.lastErrorCode ?? 'UNKNOWN_ERROR'}',
                            style: const TextStyle(color: Color(0xFFB91C1C), fontSize: 11, fontWeight: FontWeight.w600),
                          ),
                        ),
                        TextButton(
                          onPressed: () => _resolveRejectedLocal(r, cancel: false),
                          child: const Text('Fix', style: TextStyle(fontSize: 11)),
                        ),
                        TextButton(
                          onPressed: () => _resolveRejectedLocal(r, cancel: true),
                          child: const Text('Cancel', style: TextStyle(fontSize: 11, color: Color(0xFFB91C1C))),
                        ),
                      ],
                    ),
                  ),
                ),
          ],
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Theme(
      data: BahiKhataTheme.light(),
      child: Scaffold(
        backgroundColor: BahiKhataColors.paper,
        resizeToAvoidBottomInset: true,
        appBar: AppBar(
          backgroundColor: BahiKhataColors.maroon,
          foregroundColor: Colors.white,
          title: const Text('Van Day • वैन दिन', style: TextStyle(fontWeight: FontWeight.w800)),
          bottom: TabBar(
            controller: _tabs,
            labelColor: Colors.white,
            unselectedLabelColor: Colors.white70,
            indicatorColor: BahiKhataColors.marigold,
            indicatorWeight: 3.5,
            isScrollable: true,
            tabs: const [
              Tab(text: 'Load / लोड'),
              Tab(text: 'Bill / बिल'),
              Tab(text: 'Udhaar / उधार'),
              Tab(text: 'Settle / हिसाब'),
            ],
          ),
        ),
        body: Column(
          children: [
            if (_loading) const LinearProgressIndicator(minHeight: 2, color: BahiKhataColors.marigold),
            _outboxStrip(),
            _banner(),
            Expanded(
              child: TabBarView(
                controller: _tabs,
                children: [_buildLoadTab(), _buildBillTab(), _buildLedgerTab(), _buildSettlementTab()],
              ),
            ),
            // Sticky action bar on Bill tab so Save buttons stay reachable above keyboard!
            if (_tabs.index == 1)
              Container(
                padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
                decoration: const BoxDecoration(
                  color: BahiKhataColors.paperCard,
                  border: Border(top: BorderSide(color: BahiKhataColors.ruleLine)),
                ),
                child: SafeArea(
                  top: false,
                  child: Row(
                    children: [
                      Expanded(
                        child: OutlinedButton.icon(
                          onPressed: _loading ? null : _queueOfflineBill,
                          style: OutlinedButton.styleFrom(
                            foregroundColor: BahiKhataColors.maroon,
                            side: const BorderSide(color: BahiKhataColors.maroon),
                          ),
                          icon: const Icon(Icons.cloud_off, size: 18),
                          label: const Text('Save Offline'),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: ElevatedButton(
                          onPressed: _loading ? null : _saveInvoice,
                          style: ElevatedButton.styleFrom(
                            backgroundColor: BahiKhataColors.maroon,
                            foregroundColor: Colors.white,
                          ),
                          child: const Text('Save Invoice / सेव', style: TextStyle(fontWeight: FontWeight.w800)),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _buildLoadTab() => ListView(
        padding: const EdgeInsets.all(16),
        children: [
          if (_activeTrips.isEmpty)
            Card(
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: Text(
                  _loading ? 'Loading active trip…' : 'No active trip assigned to you.',
                  style: const TextStyle(fontWeight: FontWeight.w700),
                ),
              ),
            )
          else if (_activeTrips.length == 1)
            Card(
              child: ListTile(
                leading: const Icon(Icons.local_shipping_outlined),
                title: Text('Active Trip: ${_activeTrips.first['tripNumber'] ?? _activeTripId}'),
                subtitle: Text('Status: ${_activeTrips.first['status'] ?? 'ACTIVE'}'),
              ),
            )
          else
            DropdownButtonFormField<String>(
              initialValue: _activeTripId,
              isExpanded: true,
              decoration: const InputDecoration(labelText: 'Active Trip', border: OutlineInputBorder()),
              items: _activeTrips
                  .map((t) => DropdownMenuItem(
                        value: t['id'].toString(),
                        child: Text('${t['tripNumber'] ?? t['id']} (${t['status']})'),
                      ))
                  .toList(),
              onChanged: (v) async {
                setState(() => _activeTripId = v);
                await _refreshVanTrip();
                await _refreshServerRejectedBills();
              },
            ),
          const SizedBox(height: 12),
          DropdownButtonFormField<String>(
            initialValue: _loadProductId,
            isExpanded: true,
            decoration: const InputDecoration(labelText: 'Product', border: OutlineInputBorder()),
            items: _products.map((p) => DropdownMenuItem(value: p['id'].toString(), child: Text('${p['name']}'))).toList(),
            onChanged: (v) => setState(() => _loadProductId = v),
          ),
          const SizedBox(height: 12),
          TextField(controller: _loadQtyCtrl, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'Quantity', border: OutlineInputBorder())),
          const SizedBox(height: 12),
          Row(children: [
            Expanded(child: ElevatedButton(onPressed: _loadVanStock, style: ElevatedButton.styleFrom(backgroundColor: AirbnbTheme.coral, foregroundColor: Colors.white), child: const Text('Load Van'))),
            const SizedBox(width: 8),
            Expanded(child: OutlinedButton(onPressed: _queueOfflineVanLoad, child: const Text('Queue Offline'))),
          ]),
          const SizedBox(height: 8),
          Row(children: [
            Expanded(child: OutlinedButton(onPressed: _acceptVanTrip, child: const Text('Accept Load'))),
            const SizedBox(width: 8),
            Expanded(child: OutlinedButton(onPressed: _refreshVanTrip, child: const Text('Refresh'))),
          ]),
          const SizedBox(height: 16),
          const Text('Unload & Shortage Count / अनलोड और कमी', style: TextStyle(fontWeight: FontWeight.w800, fontSize: 14)),
          const SizedBox(height: 8),
          ..._allocations.map((a) {
            final id = a['id'].toString();
            final loaded = (a['allocated_qty'] as num?)?.toInt() ?? 0;
            final sold = (a['delivered_qty'] as num?)?.toInt() ?? 0;
            final ret = (a['returned_qty'] as num?)?.toInt() ?? 0;
            final dmg = (a['damaged_qty'] as num?)?.toInt() ?? 0;
            final shortage = loaded - sold - ret - dmg;
            final reconciled = a['status'] == 'RECONCILED';
            _unloadRetCtrls.putIfAbsent(id, () => TextEditingController(text: '$shortage'));
            _unloadDmgCtrls.putIfAbsent(id, () => TextEditingController(text: '0'));
            return Card(
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Expanded(child: Text('${a['product_name'] ?? a['product_id']}', style: const TextStyle(fontWeight: FontWeight.w700))),
                        Text('${a['status']}', style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 11)),
                      ],
                    ),
                    const SizedBox(height: 6),
                    Wrap(
                      spacing: 10,
                      runSpacing: 2,
                      children: [
                        Text('Loaded: $loaded'),
                        Text('Sold: $sold'),
                        Text('Returned: $ret'),
                        Text('Damaged: $dmg'),
                      ],
                    ),
                    const SizedBox(height: 4),
                    Text(
                      'Shortage: $shortage',
                      style: TextStyle(
                        fontWeight: FontWeight.w800,
                        color: shortage == 0 ? const Color(0xFF059669) : const Color(0xFFB45309),
                      ),
                    ),
                    if (!reconciled) ...[
                      const SizedBox(height: 8),
                      Row(children: [
                        Expanded(
                          child: TextField(
                            controller: _unloadRetCtrls[id],
                            keyboardType: TextInputType.number,
                            decoration: const InputDecoration(labelText: 'Return', border: OutlineInputBorder(), isDense: true),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: TextField(
                            controller: _unloadDmgCtrls[id],
                            keyboardType: TextInputType.number,
                            decoration: const InputDecoration(labelText: 'Damaged', border: OutlineInputBorder(), isDense: true),
                          ),
                        ),
                        const SizedBox(width: 8),
                        ElevatedButton(
                          onPressed: _loading ? null : () => _saveUnload(a),
                          child: const Text('Unload'),
                        ),
                      ]),
                    ],
                  ],
                ),
              ),
            );
          }),
        ],
      );

  Widget _buildBillTab() {
    GstLineResult? preview;
    String? previewErr;
    final prod = _products.where((p) => p['id']?.toString() == _billProductId).firstOrNull;
    if (prod != null) {
      try {
        preview = computeGstLine(GstLineInput(
          hsnCode: prod['hsnCode']?.toString(),
          unitPricePaise: (prod['pricePaise'] as num?)?.toInt() ?? 0,
          quantity: int.tryParse(_billQtyCtrl.text) ?? 1,
          gstRateBps: (prod['gstRateBps'] as num?)?.toInt(),
          cessRateBps: (prod['cessRateBps'] as num?)?.toInt() ?? 0,
          pricesIncludeGst: _companySettings?['gstInclusive'] != false,
          isInterState: false,
        ));
      } catch (e) {
        previewErr = e.toString();
      }
    }
    final upiId = (_companySettings?['upiId'] ?? '').toString();
    final upiUri = (upiId.isNotEmpty && preview != null)
        ? 'upi://pay?pa=$upiId&am=${(preview.totalLinePaise / 100).toStringAsFixed(2)}&cu=INR'
        : null;

    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        DropdownButtonFormField<String>(
          initialValue: _billRetailerId,
          isExpanded: true,
          decoration: const InputDecoration(labelText: 'Shop / दुकान', border: OutlineInputBorder()),
          items: _retailers.map((r) => DropdownMenuItem(value: r['id'].toString(), child: Text('${r['name']}'))).toList(),
          onChanged: (v) => setState(() => _billRetailerId = v),
        ),
        const SizedBox(height: 12),
        DropdownButtonFormField<String>(
          initialValue: _billProductId,
          isExpanded: true,
          decoration: const InputDecoration(labelText: 'Product / सामान', border: OutlineInputBorder()),
          items: _products.map((p) => DropdownMenuItem(value: p['id'].toString(), child: Text('${p['name']}'))).toList(),
          onChanged: (v) => setState(() => _billProductId = v),
        ),
        const SizedBox(height: 12),
        Row(children: [
          Expanded(child: TextField(controller: _billQtyCtrl, keyboardType: TextInputType.number, onChanged: (_) => setState(() {}), decoration: const InputDecoration(labelText: 'Qty', border: OutlineInputBorder()))),
          const SizedBox(width: 8),
          Expanded(child: TextField(controller: _billFreeQtyCtrl, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'Free Qty', border: OutlineInputBorder()))),
        ]),
        const SizedBox(height: 12),
        Row(children: [
          Expanded(
            child: TextField(
              controller: _deviceSeriesCtrl,
              readOnly: true,
              decoration: InputDecoration(
                labelText: 'Server Series',
                hintText: _assignedSeries ?? 'Unassigned',
                border: const OutlineInputBorder(),
              ),
            ),
          ),
          const SizedBox(width: 8),
          Expanded(child: TextField(controller: _billSeqCtrl, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'Seq #', border: OutlineInputBorder()))),
        ]),
        const SizedBox(height: 12),
        if (previewErr != null)
          Text('Cannot bill: $previewErr', style: const TextStyle(color: Color(0xFFB91C1C), fontWeight: FontWeight.w700))
        else if (preview != null)
          Card(
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text('Taxable: ${_rs(preview.taxablePaise)}'),
                Text('CGST: ${_rs(preview.cgstPaise)}  •  SGST: ${_rs(preview.sgstPaise)}'),
                if (preview.cessPaise > 0) Text('Cess: ${_rs(preview.cessPaise)}'),
                Text('Total: ${_rs(preview.totalLinePaise)}', style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w900)),
              ]),
            ),
          ),
        const SizedBox(height: 8),
        Wrap(spacing: 8, children: ['CASH', 'UPI', 'UDHAAR', 'PART'].map((m) => ChoiceChip(label: Text(m), selected: _paymentMode == m, onSelected: (_) => setState(() => _paymentMode = m))).toList()),
        if (_paymentMode == 'UPI') ...[
          const SizedBox(height: 8),
          if (upiUri != null) SelectableText('UPI URI: $upiUri', style: const TextStyle(fontSize: 12)),
          CheckboxListTile(
            value: _upiManuallyConfirmed,
            onChanged: (v) => setState(() => _upiManuallyConfirmed = v ?? false),
            title: const Text('I confirm UPI payment received manually'),
          ),
        ],
        const SizedBox(height: 12),
        SizedBox(height: 50, child: ElevatedButton(onPressed: _saveInvoice, style: ElevatedButton.styleFrom(backgroundColor: AirbnbTheme.coral, foregroundColor: Colors.white), child: const Text('Save Invoice / बिल सेव करें', style: TextStyle(fontSize: 15, fontWeight: FontWeight.w800)))),
        const SizedBox(height: 8),
        Row(children: [
          Expanded(child: OutlinedButton.icon(onPressed: _queueOfflineBill, icon: const Icon(Icons.cloud_off, size: 18), label: const Text('Save Offline'))),
          const SizedBox(width: 8),
          Expanded(child: OutlinedButton.icon(onPressed: _queueOfflineSkipShop, icon: const Icon(Icons.skip_next, size: 18), label: const Text('Skip Shop'))),
        ]),
        const SizedBox(height: 8),
        TextField(controller: _skipReasonCtrl, decoration: const InputDecoration(labelText: 'Skip reason (if skipping shop)', border: OutlineInputBorder())),
        if (_lastInvoice != null) ...[
          const SizedBox(height: 12),
          Text('Saved: ${_lastInvoice!['invoiceNumber']} • ${_rs(_lastInvoice!['totalPaise'] ?? 0)}', style: const TextStyle(fontWeight: FontWeight.w800, color: Color(0xFF059669))),
        ],
      ],
    );
  }

  Widget _buildLedgerTab() => ListView(
        padding: const EdgeInsets.all(16),
        children: [
          DropdownButtonFormField<String>(
            initialValue: _ledgerRetailerId,
            isExpanded: true,
            decoration: const InputDecoration(labelText: 'Shop', border: OutlineInputBorder()),
            items: _retailers.map((r) => DropdownMenuItem(value: r['id'].toString(), child: Text('${r['name']}'))).toList(),
            onChanged: (v) => setState(() => _ledgerRetailerId = v),
          ),
          const SizedBox(height: 12),
          Row(children: [
            Expanded(child: TextField(controller: _openBalCtrl, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'Opening Balance (₹)', border: OutlineInputBorder()))),
            const SizedBox(width: 8),
            ElevatedButton(onPressed: _importOpeningBalance, child: const Text('Import')),
          ]),
          const SizedBox(height: 8),
          Row(children: [
            Expanded(child: TextField(controller: _receiptAmtCtrl, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'Receipt Amount (₹)', border: OutlineInputBorder()))),
            const SizedBox(width: 8),
            OutlinedButton(onPressed: _queueOfflineReceipt, child: const Text('Receipt Offline')),
          ]),
          const SizedBox(height: 8),
          OutlinedButton(onPressed: _fetchLedger, child: const Text('Load Statement & Ageing')),
          if (_ledgerStatement != null) ...[
            const SizedBox(height: 12),
            Text('Balance: ${_rs((_ledgerStatement!['balancePaise'] ?? 0) as num)}', style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w900)),
            const SizedBox(height: 6),
            Wrap(spacing: 8, children: [
              Chip(label: Text('0-7d: ${_rs(_ledgerStatement!['ageing']?['d0_7'] ?? 0)}')),
              Chip(label: Text('8-15d: ${_rs(_ledgerStatement!['ageing']?['d8_15'] ?? 0)}')),
              Chip(label: Text('16-30d: ${_rs(_ledgerStatement!['ageing']?['d16_30'] ?? 0)}')),
              Chip(label: Text('30+d: ${_rs(_ledgerStatement!['ageing']?['d30_plus'] ?? 0)}')),
            ]),
          ],
        ],
      );

  Widget _buildSettlementTab() {
    final blocked = _outboxSummary.pendingCount > 0 ||
        _outboxSummary.rejectedCount > 0 ||
        ((_settlement?['openRejectedBillsCount'] as num?)?.toInt() ?? 0) > 0;
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        const Text(
          'All quantities, cash expected, UPI & udhaar are calculated by the server. Enter only cash actually handed over.',
          style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: Color(0xFF475569)),
        ),
        const SizedBox(height: 12),
        TextField(
          controller: _sCashHandCtrl,
          keyboardType: TextInputType.number,
          decoration: const InputDecoration(
            labelText: 'Cash Handed Over (₹) / जमा नकद',
            border: OutlineInputBorder(),
          ),
        ),
        const SizedBox(height: 12),
        if (blocked)
          Container(
            margin: const EdgeInsets.only(bottom: 10),
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(color: const Color(0xFFFEF2F2), borderRadius: BorderRadius.circular(8)),
            child: const Text(
              'Day close blocked: sync pending bills and resolve rejected bills first.',
              style: TextStyle(color: Color(0xFF991B1B), fontWeight: FontWeight.w700, fontSize: 12),
            ),
          ),
        Row(children: [
          Expanded(child: ElevatedButton(onPressed: _loading ? null : _computeSettlement, child: const Text('Compute from Server'))),
          const SizedBox(width: 8),
          Expanded(
            child: ElevatedButton(
              onPressed: (_loading || blocked) ? null : _closeSettlement,
              style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFF0F172A), foregroundColor: Colors.white),
              child: const Text('Approve & Close'),
            ),
          ),
        ]),
        if (_settlement != null) ...[
          const SizedBox(height: 12),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text('Status: ${_settlement!['status']}', style: const TextStyle(fontWeight: FontWeight.w800)),
                const Divider(),
                Text('Loaded: ${_settlement!['loadedQty']} • Sold: ${_settlement!['soldQty']}'),
                Text('Returned: ${_settlement!['returnedQty']} • Damaged: ${_settlement!['damagedQty']}'),
                Text('Shortage Qty: ${_settlement!['shortageQty']}', style: const TextStyle(fontWeight: FontWeight.w700)),
                const Divider(),
                Text('Cash Expected: ${_rs((_settlement!['cashExpectedPaise'] ?? 0) as num)}'),
                Text('Cash Handed Over: ${_rs((_settlement!['cashHandedOverPaise'] ?? 0) as num)}'),
                Text('Cash Diff: ${_rs((_settlement!['cashDiffPaise'] ?? 0) as num)}', style: const TextStyle(fontWeight: FontWeight.w700)),
                Text('UPI Total: ${_rs((_settlement!['upiTotalPaise'] ?? 0) as num)}'),
                Text('Udhaar Total: ${_rs((_settlement!['udhaarTotalPaise'] ?? 0) as num)}'),
                if (((_settlement!['creditFlaggedCount'] as num?)?.toInt() ?? 0) > 0)
                  Text(
                    'Credit Limit Flagged Bills: ${_settlement!['creditFlaggedCount']}',
                    style: const TextStyle(color: Color(0xFFB45309), fontWeight: FontWeight.w800),
                  ),
              ]),
            ),
          ),
        ],
      ],
    );
  }
}
