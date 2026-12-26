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
  String? _error;
  String? _info;

  List<Map<String, dynamic>> _products = [];
  List<Map<String, dynamic>> _retailers = [];
  Map<String, dynamic>? _companySettings;

  // Tab 1: Load / Unload
  final _tripCtrl = TextEditingController(text: 'trip_van_today');
  final _loadQtyCtrl = TextEditingController(text: '100');
  String? _loadProductId;
  List<Map<String, dynamic>> _allocations = [];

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

  // Tab 4: Settlement
  final _sLoadedCtrl = TextEditingController(text: '100');
  final _sSoldCtrl = TextEditingController(text: '90');
  final _sRetCtrl = TextEditingController(text: '5');
  final _sDmgCtrl = TextEditingController(text: '2');
  final _sCashExpCtrl = TextEditingController(text: '0');
  final _sCashHandCtrl = TextEditingController(text: '0');
  final _sUpiCtrl = TextEditingController(text: '0');
  final _sUdhaarCtrl = TextEditingController(text: '0');
  Map<String, dynamic>? _settlement;

  @override
  void initState() {
    super.initState();
    _tabs = TabController(length: 4, vsync: this);
    _bootstrap();
  }

  @override
  void dispose() {
    _tabs.dispose();
    _tripCtrl.dispose();
    _loadQtyCtrl.dispose();
    _billQtyCtrl.dispose();
    _billFreeQtyCtrl.dispose();
    _billSeqCtrl.dispose();
    _deviceSeriesCtrl.dispose();
    _skipReasonCtrl.dispose();
    _openBalCtrl.dispose();
    _receiptAmtCtrl.dispose();
    _sLoadedCtrl.dispose();
    _sSoldCtrl.dispose();
    _sRetCtrl.dispose();
    _sDmgCtrl.dispose();
    _sCashExpCtrl.dispose();
    _sCashHandCtrl.dispose();
    _sUpiCtrl.dispose();
    _sUdhaarCtrl.dispose();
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

  String? get _orgId => widget.api.currentSession?.activeOrganizationId;
  String? get _userId => widget.api.currentSession?.userId;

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

  Future<void> _ensureDeviceSeries() async {
    var devId = await _readMeta('van_device_id');
    if (devId == null || devId.isEmpty) {
      final rnd = Random.secure();
      devId = 'dev_${DateTime.now().millisecondsSinceEpoch}_${rnd.nextInt(1 << 20).toRadixString(16)}';
      await _writeMeta('van_device_id', devId);
    }

    final cachedSeries = await _readMeta('van_device_series');
    if (cachedSeries != null && cachedSeries.isNotEmpty) {
      _assignedSeries = cachedSeries;
      _deviceSeriesCtrl.text = cachedSeries;
    }

    try {
      final h = await _headers();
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

  Future<void> _bootstrap() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    await _refreshOutboxSummary();
    await _ensureDeviceSeries();
    try {
      final h = await _headers();
      final pRes = await http.get(_uri('/products'), headers: h);
      final rRes = await http.get(_uri('/retailers'), headers: h);
      final sRes = await http.get(_uri('/van-day/company-settings'), headers: h);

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
    } catch (e) {
      _error = 'Failed to load server data: $e';
    }
    if (mounted) setState(() => _loading = false);
  }

  String _rs(num paise) => '₹${(paise / 100).toStringAsFixed(2)}';

  void _msg({String? err, String? info}) {
    if (!mounted) return;
    setState(() {
      _error = err;
      _info = info;
    });
  }

  Future<void> _loadVanStock() async {
    if (_loadProductId == null) return _msg(err: 'Select a product');
    final qty = int.tryParse(_loadQtyCtrl.text.trim()) ?? 0;
    if (qty <= 0) return _msg(err: 'Enter positive quantity');
    setState(() => _loading = true);
    try {
      final res = await http.post(
        _uri('/van-day/load'),
        headers: await _headers(),
        body: jsonEncode({
          'tripId': _tripCtrl.text.trim(),
          'items': [
            {'productId': _loadProductId, 'quantity': qty}
          ],
        }),
      );
      final j = jsonDecode(res.body);
      if (res.statusCode >= 300) throw Exception(j['error'] ?? 'HTTP ${res.statusCode}');
      _msg(info: 'Loaded $qty into trip ${_tripCtrl.text.trim()}');
      await _refreshVanTrip();
    } catch (e) {
      _msg(err: '$e');
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _refreshVanTrip() async {
    final res = await http.get(_uri('/van-day/load/${_tripCtrl.text.trim()}'), headers: await _headers());
    if (res.statusCode == 200) {
      final j = jsonDecode(res.body);
      if (mounted) setState(() => _allocations = ((j['allocations'] ?? []) as List).whereType<Map<String, dynamic>>().toList());
    }
  }

  Future<void> _acceptVanTrip() async {
    setState(() => _loading = true);
    try {
      final res = await http.post(_uri('/van-day/load/${_tripCtrl.text.trim()}/accept'), headers: await _headers());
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
      final res = await http.post(
        _uri('/van-day/invoices'),
        headers: await _headers(),
        body: jsonEncode({
          'buyerId': _billRetailerId,
          'deviceSeries': _assignedSeries,
          'sequenceNo': seq,
          'lines': [
            {'productId': _billProductId, 'quantity': qty, 'freeQuantity': freeQty}
          ],
        }),
      );
      final j = jsonDecode(res.body);
      if (res.statusCode >= 300) throw Exception(j['error'] ?? 'HTTP ${res.statusCode}');
      setState(() {
        _lastInvoice = j['invoice'] as Map<String, dynamic>?;
        _billSeqCtrl.text = '${seq + 1}';
      });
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
    if (orgId == null || userId == null) return _msg(err: 'Sign in required.');
    if (_loadProductId == null) return _msg(err: 'Select a product');
    final qty = int.tryParse(_loadQtyCtrl.text.trim()) ?? 0;
    if (qty <= 0) return _msg(err: 'Enter positive quantity');
    await _outbox.enqueueVanLoad(
      organizationId: orgId,
      userId: userId,
      tripId: _tripCtrl.text.trim(),
      productId: _loadProductId!,
      quantity: qty,
    );
    await _refreshOutboxSummary();
    _msg(info: 'Van load queued offline in Drift.');
  }

  Future<void> _queueOfflineBill() async {
    final orgId = _orgId;
    final userId = _userId;
    if (orgId == null || userId == null) return _msg(err: 'Sign in required.');
    if (_billRetailerId == null || _billProductId == null) return _msg(err: 'Select shop and product');
    final series = _assignedSeries;
    if (series == null || series.isEmpty) {
      return _msg(err: 'Device bill series not assigned by server yet. Connect online once.');
    }
    final qty = int.tryParse(_billQtyCtrl.text.trim()) ?? 0;
    final seq = int.tryParse(_billSeqCtrl.text.trim()) ?? 0;
    if (qty <= 0 || seq <= 0) return _msg(err: 'Quantity and sequence must be > 0');
    final prod = _products.where((p) => p['id']?.toString() == _billProductId).firstOrNull;
    final unitPrice = (prod?['pricePaise'] as num?)?.toInt() ?? 0;
    final totalPaise = unitPrice * qty;
    final udhaarPaise = _paymentMode == 'UDHAAR'
        ? totalPaise
        : (_paymentMode == 'PART' ? totalPaise ~/ 2 : 0);
    final paidPaise = totalPaise - udhaarPaise;

    await _outbox.enqueueVanBill(
      organizationId: orgId,
      userId: userId,
      retailerId: _billRetailerId!,
      deviceSeries: series,
      invoiceSeq: seq,
      paymentMode: _paymentMode,
      paidPaise: paidPaise,
      udhaarPaise: udhaarPaise,
      totalAmountPaise: totalPaise,
      tripId: _tripCtrl.text.trim(),
      items: [
        {
          'productId': _billProductId,
          'orderedQuantity': qty,
          'orderedUnit': 'piece',
          'multiplierToBaseAtTime': 1,
          if (unitPrice > 0) 'unitPricePaiseAtTime': unitPrice,
          if (prod?['gstRateBps'] != null)
            'gstRate': ((prod!['gstRateBps'] as num) / 100.0),
        }
      ],
    );
    setState(() => _billSeqCtrl.text = '${seq + 1}');
    await _refreshOutboxSummary();
    _msg(info: 'Bill $series-$seq queued offline in Drift.');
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
    setState(() => _loading = true);
    try {
      final res = await http.post(
        _uri('/van-day/settlements/compute'),
        headers: await _headers(),
        body: jsonEncode({
          'loadedQty': int.tryParse(_sLoadedCtrl.text) ?? 0,
          'soldQty': int.tryParse(_sSoldCtrl.text) ?? 0,
          'returnedQty': int.tryParse(_sRetCtrl.text) ?? 0,
          'damagedQty': int.tryParse(_sDmgCtrl.text) ?? 0,
          'cashExpectedPaise': ((double.tryParse(_sCashExpCtrl.text) ?? 0) * 100).round(),
          'cashHandedOverPaise': ((double.tryParse(_sCashHandCtrl.text) ?? 0) * 100).round(),
          'upiTotalPaise': ((double.tryParse(_sUpiCtrl.text) ?? 0) * 100).round(),
          'udhaarTotalPaise': ((double.tryParse(_sUdhaarCtrl.text) ?? 0) * 100).round(),
        }),
      );
      final j = jsonDecode(res.body);
      if (res.statusCode >= 300) throw Exception(j['error'] ?? 'HTTP ${res.statusCode}');
      setState(() => _settlement = j['settlement'] as Map<String, dynamic>);
      _msg(info: 'Settlement computed (shortage: ${_settlement?['shortageQty']}).');
    } catch (e) {
      _msg(err: '$e');
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _closeSettlement() async {
    final id = _settlement?['id']?.toString();
    if (id == null) return _msg(err: 'Compute settlement first');
    setState(() => _loading = true);
    try {
      final res = await http.post(_uri('/van-day/settlements/$id/close'), headers: await _headers());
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
                  'Series: ${_assignedSeries ?? 'Unassigned'}  •  Pending: $pending  •  Rejected: $rejected',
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
            const SizedBox(height: 4),
            ..._outboxSummary.rejectedRows.take(5).map(
                  (r) => Text(
                    'Rejected ${r.mutationType} (${r.provisionalBusinessId ?? r.id}): ${r.lastErrorCode ?? 'UNKNOWN_ERROR'}',
                    style: const TextStyle(color: Color(0xFFB91C1C), fontSize: 11, fontWeight: FontWeight.w600),
                  ),
                ),
          ],
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Van Day • वैन दिन', style: TextStyle(fontWeight: FontWeight.w800)),
        bottom: TabBar(
          controller: _tabs,
          labelColor: AirbnbTheme.coral,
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
          if (_loading) const LinearProgressIndicator(minHeight: 2, color: AirbnbTheme.coral),
          _outboxStrip(),
          _banner(),
          Expanded(
            child: TabBarView(
              controller: _tabs,
              children: [_buildLoadTab(), _buildBillTab(), _buildLedgerTab(), _buildSettlementTab()],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildLoadTab() => ListView(
        padding: const EdgeInsets.all(16),
        children: [
          TextField(controller: _tripCtrl, decoration: const InputDecoration(labelText: 'Trip ID', border: OutlineInputBorder())),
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
          const SizedBox(height: 12),
          ..._allocations.map((a) => Card(
                child: ListTile(
                  title: Text('${a['product_name'] ?? a['product_id']}'),
                  subtitle: Text('Loaded: ${a['allocated_qty']} • Sold: ${a['delivered_qty']} • Ret: ${a['returned_qty']} • Dmg: ${a['damaged_qty']}'),
                  trailing: Text('${a['status']}', style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 11)),
                ),
              )),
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

  Widget _buildSettlementTab() => ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Row(children: [
            Expanded(child: TextField(controller: _sLoadedCtrl, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'Loaded', border: OutlineInputBorder()))),
            const SizedBox(width: 8),
            Expanded(child: TextField(controller: _sSoldCtrl, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'Sold', border: OutlineInputBorder()))),
          ]),
          const SizedBox(height: 10),
          Row(children: [
            Expanded(child: TextField(controller: _sRetCtrl, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'Returned', border: OutlineInputBorder()))),
            const SizedBox(width: 8),
            Expanded(child: TextField(controller: _sDmgCtrl, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'Damaged', border: OutlineInputBorder()))),
          ]),
          const SizedBox(height: 10),
          Row(children: [
            Expanded(child: TextField(controller: _sCashExpCtrl, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'Cash Expected ₹', border: OutlineInputBorder()))),
            const SizedBox(width: 8),
            Expanded(child: TextField(controller: _sCashHandCtrl, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'Cash Handed ₹', border: OutlineInputBorder()))),
          ]),
          const SizedBox(height: 12),
          Row(children: [
            Expanded(child: ElevatedButton(onPressed: _computeSettlement, child: const Text('Compute'))),
            const SizedBox(width: 8),
            Expanded(child: ElevatedButton(onPressed: _closeSettlement, style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFF0F172A), foregroundColor: Colors.white), child: const Text('Approve & Close'))),
          ]),
          if (_settlement != null) ...[
            const SizedBox(height: 12),
            Card(
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text('Status: ${_settlement!['status']}', style: const TextStyle(fontWeight: FontWeight.w800)),
                  Text('Shortage Qty: ${_settlement!['shortageQty']}'),
                  Text('Cash Diff: ${_rs((_settlement!['cashDiffPaise'] ?? 0) as num)}'),
                ]),
              ),
            ),
          ],
        ],
      );
}
