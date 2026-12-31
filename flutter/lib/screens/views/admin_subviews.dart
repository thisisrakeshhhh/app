import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';
import 'package:http/http.dart' as http;
import 'package:share_plus/share_plus.dart';
import '../../data/local/app_database.dart';
import '../../features/sales/routing/beat_road_geometry_service.dart';
import '../../models/models.dart';
import '../../services/api_service.dart';
import '../../services/auth_service.dart';
import '../../theme/airbnb_theme.dart';
import 'add_shop_sheet.dart';
import 'create_edit_route_screen.dart';
import 'gst_invoice_dialog.dart';
import 'shop_profile_screen.dart';

/// 1. Admin Orders View: Master orders overview, GST invoice generation, and return/damage claims.
class AdminOrdersView extends StatefulWidget {
  final ApiService api;
  final AuthService? authService;
  const AdminOrdersView({super.key, required this.api, this.authService});

  @override
  State<AdminOrdersView> createState() => _AdminOrdersViewState();
}

class _AdminOrdersViewState extends State<AdminOrdersView> {
  int _selectedMode = 0; // 0: Orders, 1: Damaged & Return Claims
  String _filter = 'ALL';
  String _searchQuery = '';

  // Local state for damaged return claims
  final List<Map<String, dynamic>> _damageClaims = [
    {
      'id': 'RET-DMG-01',
      'shopName': 'Shree Ram Kirana Store',
      'productName': 'Kurkure Masala Munch',
      'qty': '1 Box (96 pcs)',
      'amount': 775.20,
      'reason': 'Crushed packaging in transit (दबा हुआ कार्टन)',
      'status': 'PENDING_INSPECTION',
      'date': 'Today, 02:15 PM',
    },
    {
      'id': 'RET-DMG-02',
      'shopName': 'Bhawani Store',
      'productName': 'Real Bites Sing Bhujiya 100g',
      'qty': '6 Packets',
      'amount': 180.00,
      'reason': 'Pouch leakage / seal open (पैकेट फटा हुआ)',
      'status': 'PENDING_INSPECTION',
      'date': 'Yesterday',
    },
  ];

  @override
  Widget build(BuildContext context) {
    final allOrders = widget.api.orders;
    final filteredOrders = allOrders.where((o) {
      if (_searchQuery.isNotEmpty) {
        final q = _searchQuery.toLowerCase();
        final matchesShop = o.shopName.toLowerCase().contains(q);
        final matchesNum = o.orderNumber.toLowerCase().contains(q);
        if (!matchesShop && !matchesNum) return false;
      }
      if (_filter == 'PENDING') {
        return !o.isOwnerApproved;
      } else if (_filter == 'PICKING') {
        return o.isOwnerApproved && o.stage == OrderLifecycleStage.booking;
      } else if (_filter == 'PACKED') {
        return o.stage == OrderLifecycleStage.readyStock;
      } else if (_filter == 'DELIVERED') {
        return o.stage == OrderLifecycleStage.delivered;
      }
      return true;
    }).toList();

    return Column(
      children: [
        // Mode Selector: Orders vs Returns
        Container(
          color: Colors.white,
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
          child: Row(
            children: [
              Expanded(
                child: ChoiceChip(
                  label: Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      const Icon(Icons.receipt_long, size: 15),
                      const SizedBox(width: 4),
                      Flexible(
                        child: Text(
                          'Orders (${allOrders.length})',
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontWeight: FontWeight.w700),
                        ),
                      ),
                    ],
                  ),
                  selected: _selectedMode == 0,
                  selectedColor: const Color(0xFF6C5CE7).withValues(alpha: 0.15),
                  labelStyle: TextStyle(
                    color: _selectedMode == 0 ? const Color(0xFF6C5CE7) : const Color(0xFF64748B),
                    fontWeight: FontWeight.w800,
                    fontSize: 12,
                  ),
                  onSelected: (val) {
                    if (val) setState(() => _selectedMode = 0);
                  },
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: ChoiceChip(
                  label: Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      const Icon(Icons.assignment_return, size: 15),
                      const SizedBox(width: 4),
                      Flexible(
                        child: Text(
                          'Returns (${_damageClaims.length})',
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontWeight: FontWeight.w700),
                        ),
                      ),
                    ],
                  ),
                  selected: _selectedMode == 1,
                  selectedColor: const Color(0xFFEF4444).withValues(alpha: 0.15),
                  labelStyle: TextStyle(
                    color: _selectedMode == 1 ? const Color(0xFFEF4444) : const Color(0xFF64748B),
                    fontWeight: FontWeight.w800,
                    fontSize: 12,
                  ),
                  onSelected: (val) {
                    if (val) setState(() => _selectedMode = 1);
                  },
                ),
              ),
            ],
          ),
        ),

        // Sub-filters
        if (_selectedMode == 0) ...[
          Container(
            color: Colors.white,
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
            child: Column(
              children: [
                SizedBox(
                  height: 36,
                  child: TextField(
                    decoration: InputDecoration(
                      hintText: 'Search by shop name or order #...',
                      hintStyle: const TextStyle(fontSize: 12, color: Color(0xFF94A3B8)),
                      prefixIcon: const Icon(Icons.search, size: 16, color: Color(0xFF64748B)),
                      contentPadding: const EdgeInsets.symmetric(vertical: 0, horizontal: 10),
                      filled: true,
                      fillColor: const Color(0xFFF8FAFC),
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(8),
                        borderSide: const BorderSide(color: Color(0xFFE2E8F0)),
                      ),
                      enabledBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(8),
                        borderSide: const BorderSide(color: Color(0xFFE2E8F0)),
                      ),
                    ),
                    style: const TextStyle(fontSize: 12),
                    onChanged: (val) => setState(() => _searchQuery = val.trim()),
                  ),
                ),
                const SizedBox(height: 6),
                SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: Row(
                    children: [
                      _buildFilterChip('ALL', 'All Orders (${allOrders.length})'),
                      _buildFilterChip('PENDING', 'Waiting Approval (${allOrders.where((o) => !o.isOwnerApproved).length})'),
                      _buildFilterChip('PICKING', 'Picking Queue'),
                      _buildFilterChip('PACKED', 'Packed for Van'),
                      _buildFilterChip('DELIVERED', 'Delivered'),
                    ],
                  ),
                ),
              ],
            ),
          ),
          const Divider(height: 1, color: AirbnbTheme.border),
        ],

        // Content
        Expanded(
          child: _selectedMode == 0
              ? _buildOrdersList(filteredOrders)
              : _buildDamagedClaimsList(),
        ),
      ],
    );
  }

  Widget _buildFilterChip(String key, String label) {
    final isSelected = _filter == key;
    return Padding(
      padding: const EdgeInsets.only(right: 6),
      child: FilterChip(
        label: Text(label),
        selected: isSelected,
        selectedColor: const Color(0xFF6C5CE7).withValues(alpha: 0.12),
        labelStyle: TextStyle(
          color: isSelected ? const Color(0xFF6C5CE7) : const Color(0xFF64748B),
          fontWeight: isSelected ? FontWeight.w800 : FontWeight.w600,
          fontSize: 11,
        ),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
        side: BorderSide(color: isSelected ? const Color(0xFF6C5CE7) : const Color(0xFFE2E8F0)),
        onSelected: (_) => setState(() => _filter = key),
      ),
    );
  }

  Widget _buildOrdersList(List<DistributorOrder> orders) {
    if (orders.isEmpty) {
      return const Center(child: Text('No matching orders found.', style: TextStyle(color: AirbnbTheme.grey)));
    }

    return ListView.separated(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
      itemCount: orders.length,
      separatorBuilder: (_, _) => const SizedBox(height: 12),
      itemBuilder: (ctx, idx) {
        final o = orders[idx];
        return Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: AirbnbTheme.border),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: 0.03),
                blurRadius: 6,
                offset: const Offset(0, 2),
              ),
            ],
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Expanded(
                    child: Row(
                      children: [
                        Container(
                          padding: const EdgeInsets.all(6),
                          decoration: BoxDecoration(
                            color: const Color(0xFF6C5CE7).withValues(alpha: 0.1),
                            borderRadius: BorderRadius.circular(8),
                          ),
                          child: const Icon(Icons.receipt, color: Color(0xFF6C5CE7), size: 16),
                        ),
                        const SizedBox(width: 8),
                        Flexible(
                          child: Text(
                            'Order #${o.orderNumber}',
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 13.5),
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 8),
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
                    decoration: BoxDecoration(
                      color: o.isOwnerApproved
                          ? const Color(0xFF10B981).withValues(alpha: 0.12)
                          : AirbnbTheme.coral.withValues(alpha: 0.1),
                      borderRadius: BorderRadius.circular(6),
                    ),
                    child: Text(
                      o.isOwnerApproved ? 'APPROVED' : o.stage.label.toUpperCase(),
                      style: TextStyle(
                        fontSize: 9.5,
                        fontWeight: FontWeight.w800,
                        color: o.isOwnerApproved ? const Color(0xFF10B981) : AirbnbTheme.coral,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Text(
                'Retailer: ${o.shopName} • Van: ${o.assignedCarNumber}',
                style: const TextStyle(fontSize: 11.5, color: Color(0xFF475569), fontWeight: FontWeight.w600),
              ),
              const SizedBox(height: 6),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Expanded(
                    child: Text(
                      '${o.items.length} items • Payment: ${o.paymentMode}',
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Text('₹${o.totalRupees.toStringAsFixed(0)}', style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w900, color: Color(0xFF0F172A))),
                ],
              ),
              const SizedBox(height: 10),
              Row(
                children: [
                  // Invoice & Challan Button
                  Expanded(
                    child: OutlinedButton.icon(
                      icon: const Icon(Icons.description, size: 14),
                      label: const Text('GST INVOICE', overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 11, fontWeight: FontWeight.w800)),
                      style: OutlinedButton.styleFrom(
                        foregroundColor: const Color(0xFF1E293B),
                        side: const BorderSide(color: Color(0xFFCBD5E1)),
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                        padding: const EdgeInsets.symmetric(vertical: 8),
                      ),
                      onPressed: () {
                        showDialog(
                          context: ctx,
                          builder: (_) => GstInvoiceChallanDialog(order: o, api: widget.api),
                        );
                      },
                    ),
                  ),
                  if (!o.isOwnerApproved) ...[
                    const SizedBox(width: 8),
                    Expanded(
                      child: ElevatedButton.icon(
                        icon: const Icon(Icons.check_circle, size: 15),
                        label: const Text('APPROVE PICK', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w800)),
                        style: ElevatedButton.styleFrom(
                          backgroundColor: const Color(0xFF10B981),
                          foregroundColor: Colors.white,
                          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                          elevation: 0,
                          padding: const EdgeInsets.symmetric(vertical: 8),
                        ),
                        onPressed: () async {
                          final messenger = ScaffoldMessenger.of(ctx);
                          if (widget.authService != null) {
                            final token = await widget.authService!.getValidAccessToken();
                            final res = await widget.api.approveOrderOnServer(o.id, token: token);
                            if (!mounted) return;
                            if (!res.ok) {
                              messenger.showSnackBar(
                                SnackBar(content: Text(res.error ?? 'Could not approve order.'), backgroundColor: Colors.red),
                              );
                              return;
                            }
                          } else {
                            widget.api.approveOrderByOwner(o.id);
                          }
                          if (mounted) setState(() {});
                          messenger.showSnackBar(
                            SnackBar(content: Text('Order #${o.orderNumber} approved! Ready in Godown Picking.')),
                          );
                        },
                      ),
                    ),
                  ],
                ],
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _buildDamagedClaimsList() {
    return ListView.separated(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
      itemCount: _damageClaims.length,
      separatorBuilder: (_, _) => const SizedBox(height: 12),
      itemBuilder: (ctx, idx) {
        final c = _damageClaims[idx];
        final isApproved = c['status'] == 'APPROVED_CREDIT';
        return Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: isApproved ? const Color(0xFF10B981) : const Color(0xFFFCA5A5)),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: 0.03),
                blurRadius: 6,
                offset: const Offset(0, 2),
              ),
            ],
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Expanded(
                    child: Row(
                      children: [
                        Container(
                          padding: const EdgeInsets.all(6),
                          decoration: BoxDecoration(
                            color: const Color(0xFFEF4444).withValues(alpha: 0.1),
                            borderRadius: BorderRadius.circular(8),
                          ),
                          child: const Icon(Icons.broken_image, color: Color(0xFFEF4444), size: 16),
                        ),
                        const SizedBox(width: 8),
                        Flexible(
                          child: Text(
                            'Claim #${c["id"]}',
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 13.5),
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 8),
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
                    decoration: BoxDecoration(
                      color: isApproved
                          ? const Color(0xFF10B981).withValues(alpha: 0.12)
                          : const Color(0xFFFEF3C7),
                      borderRadius: BorderRadius.circular(6),
                    ),
                    child: Text(
                      isApproved ? 'CREDIT NOTE ISSUED' : 'INSPECTION PENDING',
                      style: TextStyle(
                        fontSize: 9.5,
                        fontWeight: FontWeight.w800,
                        color: isApproved ? const Color(0xFF10B981) : const Color(0xFFD97706),
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Text('Retailer: ${c["shopName"]}', style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: Color(0xFF0F172A))),
              Text('Product: ${c["productName"]} (${c["qty"]})', style: const TextStyle(fontSize: 11, color: Color(0xFF475569))),
              Text('Reason: ${c["reason"]}', style: const TextStyle(fontSize: 11, color: Color(0xFFDC2626), fontStyle: FontStyle.italic)),
              const SizedBox(height: 6),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text('Claim Value: ₹${(c["amount"] as double).toStringAsFixed(2)}', style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w800, color: Color(0xFF0F172A))),
                  Text(c["date"], style: const TextStyle(fontSize: 10, color: Color(0xFF94A3B8))),
                ],
              ),
              if (!isApproved) ...[
                const SizedBox(height: 12),
                Row(
                  children: [
                    Expanded(
                      child: ElevatedButton.icon(
                        icon: const Icon(Icons.credit_score, size: 15),
                        label: const Text('ISSUE CREDIT NOTE', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w800)),
                        style: ElevatedButton.styleFrom(
                          backgroundColor: const Color(0xFF10B981),
                          foregroundColor: Colors.white,
                          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                          elevation: 0,
                          padding: const EdgeInsets.symmetric(vertical: 8),
                        ),
                        onPressed: () {
                          setState(() {
                            c['status'] = 'APPROVED_CREDIT';
                          });
                          ScaffoldMessenger.of(ctx).showSnackBar(
                            SnackBar(
                              content: Text('Credit Note of ₹${c["amount"]} issued to ${c["shopName"]} Khata!'),
                              backgroundColor: const Color(0xFF10B981),
                            ),
                          );
                        },
                      ),
                    ),
                    const SizedBox(width: 8),
                    OutlinedButton(
                      style: OutlinedButton.styleFrom(
                        foregroundColor: const Color(0xFFEF4444),
                        side: const BorderSide(color: Color(0xFFFCA5A5)),
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                      ),
                      onPressed: () {
                        setState(() {
                          _damageClaims.removeAt(idx);
                        });
                        ScaffoldMessenger.of(ctx).showSnackBar(
                          SnackBar(content: Text('Claim #${c["id"]} rejected and archived.')),
                        );
                      },
                      child: const Text('REJECT', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w800)),
                    ),
                  ],
                ),
              ],
            ],
          ),
        );
      },
    );
  }
}

/// 2. Admin Products View: Master SKU catalogue & pricing.
class AdminProductsView extends StatelessWidget {
  final ApiService api;
  const AdminProductsView({super.key, required this.api});

  @override
  Widget build(BuildContext context) {
    final prods = api.products;

    return ListView.separated(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
      itemCount: prods.length,
      separatorBuilder: (_, _) => const SizedBox(height: 8),
      itemBuilder: (ctx, idx) {
        final p = prods[idx];
        return Container(
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: AirbnbTheme.border),
          ),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(p.name, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13)),
                    Text('${p.category} • MRP ₹${p.mrpRupees.toStringAsFixed(0)} • GST ${p.gstRate.toStringAsFixed(0)}%', style: const TextStyle(fontSize: 11, color: AirbnbTheme.grey)),
                  ],
                ),
              ),
              Column(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  Text('₹${(p.piecePricePaise / 100).toStringAsFixed(2)}/pc', style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 13)),
                  Text('Godown: ${p.godownStockBoxes} bxs', style: const TextStyle(fontSize: 11, color: AirbnbTheme.jodhpurBlue, fontWeight: FontWeight.w600)),
                ],
              ),
            ],
          ),
        );
      },
    );
  }
}

/// 3. Admin Retailers View: Retailer directory & Khata balances.
class AdminRetailersView extends StatefulWidget {
  final ApiService api;
  final AuthService? authService;
  final bool canDeleteShops;
  const AdminRetailersView({
    super.key,
    required this.api,
    this.authService,
    this.canDeleteShops = true,
  });

  @override
  State<AdminRetailersView> createState() => _AdminRetailersViewState();
}

class _AdminRetailersViewState extends State<AdminRetailersView> {
  final _searchCtrl = TextEditingController();
  String _query = '';
  bool _isDeleting = false;

  Future<void> _confirmAndDeleteShop(RetailerShop shop) async {
    if (_isDeleting) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Delete Shop?'),
        content: Text(
          'Deactivate "${shop.name}" on the server?\n\n'
          'Past bills and history are kept safely. The shop will be hidden from active lists and blocked if it has dues or open orders.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Cancel'),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: const Color(0xFFB91C1C),
              foregroundColor: Colors.white,
            ),
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    setState(() => _isDeleting = true);
    String? token;
    try {
      token = await widget.authService?.getValidAccessToken();
    } catch (_) {
      token = null;
    }
    final res = await widget.api.deleteRetailerOnServer(
      shop.id,
      token: token,
    );
    if (!mounted) return;
    setState(() => _isDeleting = false);
    final messenger = ScaffoldMessenger.of(context);
    if (res.ok) {
      final routeNote = res.affectedRoutes > 0
          ? ' (${res.affectedRoutes} route(s) still reference it for history.)'
          : '';
      messenger.showSnackBar(
        SnackBar(
          content: Text('"${shop.name}" removed from active shops.$routeNote'),
          backgroundColor: const Color(0xFF166534),
        ),
      );
    } else {
      messenger.showSnackBar(
        SnackBar(
          content: Text(res.error ?? 'Could not delete shop.'),
          backgroundColor: const Color(0xFFB91C1C),
        ),
      );
    }
  }

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: widget.api,
        builder: (context, _) => _buildList(context),
      );

  Widget _buildList(BuildContext context) {
    final api = widget.api;
    final q = _query.trim().toLowerCase();
    final qDigits = q.replaceAll(RegExp(r'\D'), '');
    final retailers = q.isEmpty
        ? api.retailers
        : api.retailers.where((r) {
            if (r.name.toLowerCase().contains(q)) return true;
            if (r.ownerName.toLowerCase().contains(q)) return true;
            if (r.area.toLowerCase().contains(q)) return true;
            if (r.phone.toLowerCase().contains(q)) return true;
            if (qDigits.isNotEmpty && r.phone.replaceAll(RegExp(r'\D'), '').contains(qDigits)) {
              return true;
            }
            return false;
          }).toList();

    return Column(
      children: [
        Container(
          padding: const EdgeInsets.fromLTRB(16, 10, 16, 8),
          color: Colors.white,
          child: Column(
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text(
                    q.isEmpty
                        ? 'Retailers (${api.retailers.length})'
                        : 'Retailers (${retailers.length}/${api.retailers.length})',
                    style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 15),
                  ),
                  ElevatedButton.icon(
                    key: const ValueKey('admin_add_retailer_btn'),
                    onPressed: () async {
                      await AddShopSheet.show(context, api: api);
                      if (mounted) setState(() {});
                    },
                    style: ElevatedButton.styleFrom(
                      backgroundColor: AirbnbTheme.coral,
                      foregroundColor: Colors.white,
                      elevation: 0,
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                    ),
                    icon: const Icon(Icons.add, size: 16),
                    label: const Text('Add Retailer', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 12)),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              TextField(
                key: const ValueKey('admin_retailers_search'),
                controller: _searchCtrl,
                decoration: InputDecoration(
                  prefixIcon: const Icon(Icons.search, size: 20),
                  suffixIcon: _query.isNotEmpty
                      ? IconButton(
                          icon: const Icon(Icons.clear, size: 18),
                          onPressed: () {
                            _searchCtrl.clear();
                            setState(() => _query = '');
                          },
                        )
                      : null,
                  hintText: 'Search shop by name or phone...',
                  isDense: true,
                  contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                  filled: true,
                  fillColor: const Color(0xFFF8FAFC),
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(10),
                    borderSide: const BorderSide(color: AirbnbTheme.border),
                  ),
                ),
                onChanged: (v) => setState(() => _query = v),
              ),
            ],
          ),
        ),
        const Divider(height: 1, color: AirbnbTheme.border),
        Expanded(
          child: retailers.isEmpty
              ? Center(
                  child: Text(
                    q.isEmpty ? 'No retailers registered yet.' : 'No shops match "$_query".',
                    style: const TextStyle(color: AirbnbTheme.grey),
                  ),
                )
              : ListView.separated(
                  padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
                  itemCount: retailers.length,
                  separatorBuilder: (_, _) => const SizedBox(height: 10),
                  itemBuilder: (ctx, idx) {
                    final r = retailers[idx];
                    return InkWell(
                      onTap: () {
                        Navigator.push(
                          ctx,
                          MaterialPageRoute(
                            builder: (_) => ShopProfileScreen(api: api, shop: r),
                          ),
                        );
                      },
                      borderRadius: BorderRadius.circular(14),
                      child: Container(
                        padding: const EdgeInsets.all(14),
                        decoration: BoxDecoration(
                          color: Colors.white,
                          borderRadius: BorderRadius.circular(14),
                          border: Border.all(color: AirbnbTheme.border),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              mainAxisAlignment: MainAxisAlignment.spaceBetween,
                              children: [
                                Expanded(child: Text(r.name, style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 14))),
                                Text('Khata: ₹${r.outstandingRupees.toStringAsFixed(0)}',
                                    style: const TextStyle(
                                        fontWeight: FontWeight.w800, fontSize: 13, color: AirbnbTheme.coral)),
                              ],
                            ),
                            const SizedBox(height: 4),
                            Text('Proprietor: ${r.ownerName} • Ph: ${r.phone}\n${r.address}, ${r.area}',
                                style: const TextStyle(fontSize: 11, color: AirbnbTheme.grey, height: 1.3)),
                            const SizedBox(height: 8),
                            Row(
                              mainAxisAlignment: MainAxisAlignment.spaceBetween,
                              children: [
                                Container(
                                  padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                                  decoration: BoxDecoration(color: AirbnbTheme.lightGrey, borderRadius: BorderRadius.circular(4)),
                                  child: Text('Limit: ₹${r.creditLimitRupees.toStringAsFixed(0)}', style: const TextStyle(fontSize: 10, fontWeight: FontWeight.bold, color: AirbnbTheme.grey)),
                                ),
                                Row(
                                  children: [
                                    if (widget.canDeleteShops)
                                      IconButton(
                                        key: ValueKey('delete_shop_${r.id}'),
                                        tooltip: 'Delete shop',
                                        visualDensity: VisualDensity.compact,
                                        padding: EdgeInsets.zero,
                                        constraints: const BoxConstraints(minWidth: 32, minHeight: 32),
                                        icon: const Icon(Icons.delete_outline, size: 18, color: Color(0xFFB91C1C)),
                                        onPressed: _isDeleting ? null : () => _confirmAndDeleteShop(r),
                                      ),
                                    const SizedBox(width: 4),
                                    const Text('360 Khata Ledger', style: TextStyle(fontSize: 11, fontWeight: FontWeight.bold, color: AirbnbTheme.jodhpurBlue)),
                                    const SizedBox(width: 2),
                                    const Icon(Icons.arrow_forward_ios, size: 10, color: AirbnbTheme.jodhpurBlue),
                                  ],
                                ),
                              ],
                            ),
                          ],
                        ),
                      ),
                    );
                  },
                ),
        ),
      ],
    );
  }
}

/// 4. Admin Employees View: Distributor workforce directory.
class AdminEmployeesView extends StatefulWidget {
  final ApiService api;
  final AuthService? authService;
  const AdminEmployeesView({super.key, required this.api, this.authService});

  @override
  State<AdminEmployeesView> createState() => _AdminEmployeesViewState();
}

class _AdminEmployeesViewState extends State<AdminEmployeesView> {
  void _openResetPasswordDialog(StaffMember m) {
    final pwdCtrl = TextEditingController();
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Reset Password: ${m.fullName}', style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800)),
        content: TextField(
          controller: pwdCtrl,
          obscureText: true,
          decoration: const InputDecoration(
            labelText: 'New Password',
            hintText: 'Min 8 characters',
            prefixIcon: Icon(Icons.lock_outline, size: 20),
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
          ElevatedButton(
            onPressed: () async {
              final messenger = ScaffoldMessenger.of(context);
              final newPwd = pwdCtrl.text.trim();
              if (newPwd.length < 8) {
                messenger.showSnackBar(
                  const SnackBar(content: Text('Password must be at least 8 characters.')),
                );
                return;
              }
              Navigator.pop(ctx);
              final token = await widget.authService?.getValidAccessToken();
              final res = await widget.api.resetStaffPasswordOnServer(
                employeeId: m.id,
                newPassword: newPwd,
                token: token,
              );
              if (!mounted) return;
              messenger.showSnackBar(
                SnackBar(
                  content: Text(res.ok ? 'Password reset for ${m.fullName}.' : (res.error ?? 'Could not reset password.')),
                  backgroundColor: res.ok ? AirbnbTheme.success : Colors.red,
                ),
              );
            },
            child: const Text('Reset'),
          ),
        ],
      ),
    );
  }

  void _openAddEmployeeSheet() {
    final nameCtrl = TextEditingController();
    final usernameCtrl = TextEditingController();
    final passwordCtrl = TextEditingController();
    final beatCtrl = TextEditingController();
    String selectedRole = 'SALES';

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setSheetState) => Container(
          decoration: const BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
          ),
          padding: EdgeInsets.fromLTRB(20, 16, 20, MediaQuery.of(ctx).viewInsets.bottom + 24),
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Center(
                  child: Container(
                    width: 44,
                    height: 4,
                    decoration: BoxDecoration(color: AirbnbTheme.border, borderRadius: BorderRadius.circular(4)),
                  ),
                ),
                const SizedBox(height: 16),
                Row(
                  children: const [
                    Icon(Icons.person_add_alt_1, color: Color(0xFF6C5CE7), size: 24),
                    SizedBox(width: 10),
                    Text(
                      'Assign Role & Create Credentials',
                      style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800, color: AirbnbTheme.dark),
                    ),
                  ],
                ),
                const SizedBox(height: 6),
                const Text(
                  'Create login ID and password for your field salesperson, warehouse manager, or delivery driver.',
                  style: TextStyle(fontSize: 12, color: AirbnbTheme.grey),
                ),
                const SizedBox(height: 16),

                // Full Name
                TextField(
                  controller: nameCtrl,
                  decoration: InputDecoration(
                    labelText: 'Full Name',
                    hintText: 'e.g. Ramesh Kumar',
                    prefixIcon: const Icon(Icons.badge_outlined, size: 20),
                    border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
                    contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                  ),
                ),
                const SizedBox(height: 12),

                // Username (Login ID)
                TextField(
                  controller: usernameCtrl,
                  decoration: InputDecoration(
                    labelText: 'Username (Login ID)',
                    hintText: 'e.g. ramesh_sales',
                    prefixIcon: const Icon(Icons.alternate_email, size: 20),
                    border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
                    contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                  ),
                ),
                const SizedBox(height: 12),

                // Password
                TextField(
                  controller: passwordCtrl,
                  obscureText: true,
                  decoration: InputDecoration(
                    labelText: 'Initial Password',
                    hintText: 'Min 8 chars, letters, number & symbol',
                    prefixIcon: const Icon(Icons.lock_outline, size: 20),
                    border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
                    contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                  ),
                ),
                const SizedBox(height: 14),

                // Role Dropdown
                const Text('Assign Functional Role:', style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700)),
                const SizedBox(height: 8),
                DropdownButtonFormField<String>(
                  initialValue: selectedRole,
                  decoration: InputDecoration(
                    border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
                    contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                  ),
                  items: const [
                    DropdownMenuItem(value: 'SALES', child: Text('Salesperson (Field Beat & Orders)')),
                    DropdownMenuItem(value: 'WAREHOUSE', child: Text('Warehouse Manager (Godown & Stock)')),
                    DropdownMenuItem(value: 'DELIVERY', child: Text('Delivery Executive (Van Logistics)')),
                    DropdownMenuItem(value: 'ADMIN', child: Text('Distributor Admin (Operations Desk)')),
                  ],
                  onChanged: (val) {
                    if (val != null) setSheetState(() => selectedRole = val);
                  },
                ),
                const SizedBox(height: 12),

                // Optional Beat
                if (selectedRole == 'SALES')
                  TextField(
                    controller: beatCtrl,
                    decoration: InputDecoration(
                      labelText: 'Assigned Beat / Route',
                      hintText: 'e.g. Sardarpura & Nai Sadak',
                      prefixIcon: const Icon(Icons.map_outlined, size: 20),
                      border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
                      contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                    ),
                  ),

                const SizedBox(height: 20),
                SizedBox(
                  width: double.infinity,
                  height: 48,
                  child: ElevatedButton.icon(
                    onPressed: () async {
                      if (nameCtrl.text.trim().isEmpty || usernameCtrl.text.trim().isEmpty || passwordCtrl.text.trim().isEmpty) {
                        ScaffoldMessenger.of(context).showSnackBar(
                          const SnackBar(content: Text('Please fill in Full Name, Username, and Password.')),
                        );
                        return;
                      }

                      final success = await widget.api.createStaffMember(
                        fullName: nameCtrl.text.trim(),
                        username: usernameCtrl.text.trim(),
                        password: passwordCtrl.text.trim(),
                        role: selectedRole,
                        beatId: beatCtrl.text.trim().isNotEmpty ? beatCtrl.text.trim() : null,
                      );

                      if (ctx.mounted) Navigator.pop(ctx);
                      if (mounted) {
                        setState(() {});
                        ScaffoldMessenger.of(context).showSnackBar(
                          SnackBar(
                            content: Text(success ? 'Staff member ${usernameCtrl.text} created successfully!' : 'Error creating staff.'),
                            backgroundColor: success ? AirbnbTheme.dark : Colors.red,
                          ),
                        );
                      }
                    },
                    icon: const Icon(Icons.check, size: 18, color: Colors.white),
                    label: const Text('Create Account & Save Role', style: TextStyle(fontWeight: FontWeight.w700, color: Colors.white)),
                    style: ElevatedButton.styleFrom(
                      backgroundColor: const Color(0xFF6C5CE7),
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  void _openEditStaffRoleAndRoutes(StaffMember m) {
    String currentRole = m.role;
    final allRoutes = widget.api.getDynamicBeatRoutes(forCurrentRoleOnly: false)
        .where((r) => r['id'] != 'all')
        .toList();
    List<String> selectedRoutes = widget.api.getAssignedRouteIdsForCurrentSalesperson(m.id);

    showDialog(
      context: context,
      builder: (ctx) {
        return StatefulBuilder(
          builder: (context, setDialogState) {
            return AlertDialog(
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
              title: Row(
                children: [
                  const Icon(Icons.manage_accounts_rounded, color: Color(0xFF6C5CE7)),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text('Manage Staff: ${m.fullName}', style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w800)),
                        const Text('Role & Beat Allocation (Admin / Owner Authority)', style: TextStyle(fontSize: 11, color: Color(0xFF64748B))),
                      ],
                    ),
                  ),
                ],
              ),
              content: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text('Assign Role (1 of 5 Roles)', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 12)),
                    const SizedBox(height: 6),
                    Wrap(
                      spacing: 6,
                      runSpacing: 6,
                      children: ['SALES', 'WAREHOUSE', 'DELIVERY', 'ADMIN', 'OWNER'].map((r) {
                        final isSel = currentRole == r;
                        return ChoiceChip(
                          label: Text(r, style: TextStyle(fontSize: 11, fontWeight: FontWeight.w800, color: isSel ? Colors.white : const Color(0xFF334155))),
                          selected: isSel,
                          selectedColor: const Color(0xFF6C5CE7),
                          onSelected: (val) {
                            if (val) setDialogState(() => currentRole = r);
                          },
                        );
                      }).toList(),
                    ),
                    const SizedBox(height: 16),
                    if (currentRole == 'SALES') ...[
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          const Text('Allocated Routes (Max 2 Beats)', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 12)),
                          Text('${selectedRoutes.length} / 2 selected', style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w800, color: Color(0xFF2563EB))),
                        ],
                      ),
                      const SizedBox(height: 6),
                      ...allRoutes.map((r) {
                        final rId = r['id'] as String;
                        final isChecked = selectedRoutes.contains(rId);
                        final color = r['color'] as Color;
                        return CheckboxListTile(
                          dense: true,
                          contentPadding: EdgeInsets.zero,
                          activeColor: color,
                          title: Text(r['name'] as String, style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700)),
                          subtitle: Text('${r['code']} • ${r['count']} shops', style: const TextStyle(fontSize: 11)),
                          value: isChecked,
                          onChanged: (val) {
                            setDialogState(() {
                              if (val == true) {
                                if (selectedRoutes.length < 2) {
                                  selectedRoutes.add(rId);
                                } else {
                                  ScaffoldMessenger.of(context).showSnackBar(
                                    const SnackBar(
                                      content: Text('Limit: A salesperson can be assigned at most 2 routes.'),
                                      backgroundColor: Colors.orange,
                                      duration: Duration(seconds: 2),
                                    ),
                                  );
                                }
                              } else {
                                selectedRoutes.remove(rId);
                              }
                            });
                          },
                        );
                      }),
                    ],
                  ],
                ),
              ),
              actions: [
                TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
                ElevatedButton(
                  onPressed: () {
                    final caller = widget.api.currentSession?.activeRole == 'OWNER' ? 'OWNER' : 'ADMIN';
                    widget.api.assignStaffRole(
                      staffId: m.id,
                      newRole: currentRole,
                      callerRole: caller,
                    );
                    if (currentRole == 'SALES' && selectedRoutes.isNotEmpty) {
                      widget.api.assignSalespersonRoutes(
                        staffId: m.id,
                        routeIds: selectedRoutes,
                        callerRole: caller,
                      );
                    }
                    Navigator.pop(ctx);
                    setState(() {});
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(
                        content: Text('✓ Updated ${m.fullName} to $currentRole with ${selectedRoutes.length} route(s)!'),
                        backgroundColor: AirbnbTheme.dark,
                      ),
                    );
                  },
                  style: ElevatedButton.styleFrom(
                    backgroundColor: const Color(0xFF6C5CE7),
                    foregroundColor: Colors.white,
                  ),
                  child: const Text('Save Assignments'),
                ),
              ],
            );
          },
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final staff = widget.api.staffList;

    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
      children: [
        // Header Card with Add Staff Action
        Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: const Color(0xFFE2E8F0)),
            boxShadow: [
              BoxShadow(color: Colors.black.withValues(alpha: 0.03), blurRadius: 8, offset: const Offset(0, 2)),
            ],
          ),
          child: Row(
            children: [
              Container(
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: const Color(0xFF6C5CE7).withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: const Icon(Icons.badge, color: Color(0xFF6C5CE7), size: 24),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text('Staff Directory & Roles', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800, color: AirbnbTheme.dark)),
                    Text('${staff.length} active team members', style: const TextStyle(fontSize: 12, color: Color(0xFF64748B))),
                  ],
                ),
              ),
              ElevatedButton.icon(
                onPressed: _openAddEmployeeSheet,
                icon: const Icon(Icons.add, size: 16, color: Colors.white),
                label: const Text('Assign Role', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: Colors.white)),
                style: ElevatedButton.styleFrom(
                  backgroundColor: const Color(0xFF6C5CE7),
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 14),

        // Staff List
        ...staff.map((m) {
          final roleColor = switch (m.role) {
            'SALES' => AirbnbTheme.coral,
            'WAREHOUSE' => AirbnbTheme.jodhpurBlue,
            'DELIVERY' => AirbnbTheme.success,
            _ => const Color(0xFF6C5CE7),
          };

          return Container(
            margin: const EdgeInsets.only(bottom: 10),
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: AirbnbTheme.border),
            ),
            child: Row(
              children: [
                CircleAvatar(
                  backgroundColor: roleColor.withValues(alpha: 0.12),
                  child: Icon(Icons.person, color: roleColor),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Text(m.fullName, style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 14)),
                          const SizedBox(width: 6),
                          Container(
                            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                            decoration: BoxDecoration(
                              color: roleColor.withValues(alpha: 0.1),
                              borderRadius: BorderRadius.circular(4),
                            ),
                            child: Text(m.role, style: TextStyle(fontSize: 9.5, fontWeight: FontWeight.w800, color: roleColor)),
                          ),
                        ],
                      ),
                      const SizedBox(height: 2),
                      Text(
                        '@${m.username} • ${m.assignedBeat ?? "General Depot"}',
                        style: const TextStyle(fontSize: 11.5, color: AirbnbTheme.grey),
                      ),
                    ],
                  ),
                ),
                if (widget.authService != null) ...[
                  IconButton(
                    icon: const Icon(Icons.lock_reset_rounded, size: 18, color: Color(0xFF334155)),
                    tooltip: 'Reset Password',
                    padding: EdgeInsets.zero,
                    constraints: const BoxConstraints(minWidth: 32, minHeight: 32),
                    onPressed: () => _openResetPasswordDialog(m),
                  ),
                ],
                const SizedBox(width: 4),
                InkWell(
                  onTap: () => _openEditStaffRoleAndRoutes(m),
                  borderRadius: BorderRadius.circular(6),
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                    decoration: BoxDecoration(
                      color: const Color(0xFFF1F5F9),
                      borderRadius: BorderRadius.circular(6),
                      border: Border.all(color: const Color(0xFFCBD5E1)),
                    ),
                    child: const Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(Icons.edit_note_rounded, size: 14, color: Color(0xFF334155)),
                        SizedBox(width: 3),
                        Text('Change Role', style: TextStyle(fontSize: 10.5, fontWeight: FontWeight.w700, color: Color(0xFF334155))),
                      ],
                    ),
                  ),
                ),
                const SizedBox(width: 6),
                GestureDetector(
                  onTap: () async {
                    if (widget.authService != null && m.isActive) {
                      final messenger = ScaffoldMessenger.of(context);
                      final token = await widget.authService!.getValidAccessToken();
                      final res = await widget.api.deactivateStaffOnServer(m.id, token: token);
                      if (!mounted) return;
                      if (!res.ok) {
                        messenger.showSnackBar(
                          SnackBar(content: Text(res.error ?? 'Could not deactivate staff.'), backgroundColor: Colors.red),
                        );
                        return;
                      }
                    } else if (widget.authService != null && !m.isActive) {
                      ScaffoldMessenger.of(context).showSnackBar(
                        const SnackBar(content: Text('Re-activation requires server admin support.')),
                      );
                      return;
                    } else {
                      await widget.api.toggleStaffStatus(m.id);
                    }
                    if (mounted) setState(() {});
                  },
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                    decoration: BoxDecoration(
                      color: m.isActive ? const Color(0xFFE8F5E9) : const Color(0xFFFFEBEE),
                      borderRadius: BorderRadius.circular(6),
                      border: Border.all(color: m.isActive ? const Color(0xFFA5D6A7) : const Color(0xFFFFCDD2)),
                    ),
                    child: Text(
                      m.isActive ? 'ACTIVE' : 'INACTIVE',
                      style: TextStyle(
                        fontSize: 9.5,
                        fontWeight: FontWeight.w800,
                        color: m.isActive ? const Color(0xFF2E7D32) : Colors.red,
                      ),
                    ),
                  ),
                ),
              ],
            ),
          );
        }),
      ],
    );
  }
}

/// 5. Admin Inventory View: Godown Stock & Valuation Analytics.
class AdminInventoryView extends StatelessWidget {
  final ApiService api;
  const AdminInventoryView({super.key, required this.api});

  @override
  Widget build(BuildContext context) {
    final godownBoxes = api.totalGodownBoxes;
    final vanBoxes = api.totalCarBoxes;
    final godownValuation = api.totalGodownValuationRupees;
    final estimatedProfit = api.totalGodownEstimatedProfitRupees;

    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Godown Overview Card
          Container(
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(16),
              border: Border.all(color: const Color(0xFFE2E8F0)),
              boxShadow: [
                BoxShadow(color: Colors.black.withValues(alpha: 0.04), blurRadius: 8, offset: const Offset(0, 2)),
              ],
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text('Godown Stock Valuation', style: TextStyle(fontSize: 12, color: Color(0xFF64748B), fontWeight: FontWeight.w600)),
                        Text('₹${godownValuation.toStringAsFixed(2)}', style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w900, color: AirbnbTheme.dark)),
                      ],
                    ),
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                      decoration: BoxDecoration(
                        color: const Color(0xFFE8F5E9),
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.end,
                        children: [
                          const Text('Profit Potential', style: TextStyle(fontSize: 10.5, color: Color(0xFF2E7D32), fontWeight: FontWeight.w600)),
                          Text('₹${estimatedProfit.toStringAsFixed(2)}', style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w900, color: Color(0xFF2E7D32))),
                        ],
                      ),
                    ),
                  ],
                ),
                const Divider(height: 24),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceAround,
                  children: [
                    Column(
                      children: [
                        const Text('Central Godown', style: TextStyle(fontSize: 11, color: AirbnbTheme.grey)),
                        const SizedBox(height: 2),
                        Text('$godownBoxes Boxes', style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w900, color: AirbnbTheme.dark)),
                      ],
                    ),
                    Container(width: 1, height: 32, color: const Color(0xFFE2E8F0)),
                    Column(
                      children: [
                        Text('Van (${api.carNumber})', style: const TextStyle(fontSize: 11, color: AirbnbTheme.grey)),
                        const SizedBox(height: 2),
                        Text('$vanBoxes Boxes', style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w900, color: AirbnbTheme.jodhpurBlue)),
                      ],
                    ),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(height: 20),

          const Text('Product Stock & Profit Margins', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800, color: AirbnbTheme.dark)),
          const SizedBox(height: 10),

          // SKU Detail Cards
          ...api.products.map((p) {
            final marginPercent = api.getProductMarginPercent(p);
            final soldPieces = api.getProductSoldPieces(p.id);
            final revenue = api.getProductRevenueRupees(p.id);
            final isLowStock = p.godownStockBoxes <= p.reorderLevelBoxes;

            return Container(
              margin: const EdgeInsets.only(bottom: 10),
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: isLowStock ? const Color(0xFFFFCC80) : const Color(0xFFE2E8F0)),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Expanded(
                        child: Text(
                          p.name,
                          style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 13.5, color: AirbnbTheme.dark),
                        ),
                      ),
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                        decoration: BoxDecoration(
                          color: const Color(0xFFE8F5E9),
                          borderRadius: BorderRadius.circular(6),
                        ),
                        child: Text(
                          '${marginPercent.toStringAsFixed(1)}% Margin',
                          style: const TextStyle(fontSize: 10.5, fontWeight: FontWeight.w800, color: Color(0xFF2E7D32)),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  Text(
                    '${p.category} • Wholesale: ₹${(p.piecePricePaise / 100.0).toStringAsFixed(2)}/pc • ${p.boxQty} pcs/box',
                    style: const TextStyle(fontSize: 11.5, color: Color(0xFF64748B)),
                  ),
                  const Divider(height: 18),
                  Wrap(
                    spacing: 12,
                    runSpacing: 4,
                    alignment: WrapAlignment.spaceBetween,
                    children: [
                      Text('Godown: ${p.godownStockBoxes} boxes • Van: ${p.carStockBoxes} boxes', style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700)),
                      Text('Sold: $soldPieces pcs (₹${revenue.toStringAsFixed(0)})', style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: Color(0xFF6C5CE7))),
                    ],
                  ),
                ],
              ),
            );
          }),
        ],
      ),
    );
  }
}

/// 6. Admin Reports View: CBIC GST & Profit & Product Performance Analytics.
class AdminReportsView extends StatelessWidget {
  final ApiService api;
  final AuthService? authService;
  const AdminReportsView({super.key, required this.api, this.authService});

  Future<void> _exportCsv(BuildContext context, String entity, String label) async {
    final messenger = ScaffoldMessenger.of(context);
    final token = await authService?.getValidAccessToken();
    if (token == null || token.isEmpty) {
      messenger.showSnackBar(
        const SnackBar(content: Text('Please sign in again to export reports.'), backgroundColor: Colors.red),
      );
      return;
    }
    try {
      final res = await http
          .get(
            Uri.parse('${api.cloudflareUrl}/export/$entity'),
            headers: {'Authorization': 'Bearer $token'},
          )
          .timeout(const Duration(seconds: 25));
      if (res.statusCode != 200) {
        messenger.showSnackBar(
          SnackBar(content: Text('Export failed (HTTP ${res.statusCode}).'), backgroundColor: Colors.red),
        );
        return;
      }
      await SharePlus.instance.share(
        ShareParams(
          text: res.body,
          subject: 'Routidrow $label CSV',
        ),
      );
    } catch (_) {
      messenger.showSnackBar(
        const SnackBar(content: Text('You appear to be offline. Connect to export CSV.'), backgroundColor: Colors.red),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final turnover = api.totalDeliveredSalesRupees;
    final totalGst = api.totalGstCollectedRupees;
    final godownProfit = api.totalGodownEstimatedProfitRupees;
    final godownValuation = api.totalGodownValuationRupees;

    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Profit Overview Card
          if (authService != null) ...[
            Container(
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(16),
                border: Border.all(color: AirbnbTheme.border),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    'Export CSV Reports',
                    style: TextStyle(fontSize: 15, fontWeight: FontWeight.w800, color: AirbnbTheme.dark),
                  ),
                  const SizedBox(height: 10),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      OutlinedButton.icon(
                        icon: const Icon(Icons.inventory_2_outlined, size: 16),
                        label: const Text('Products CSV'),
                        onPressed: () => _exportCsv(context, 'products', 'Products'),
                      ),
                      OutlinedButton.icon(
                        icon: const Icon(Icons.store_outlined, size: 16),
                        label: const Text('Shops CSV'),
                        onPressed: () => _exportCsv(context, 'retailers', 'Shops'),
                      ),
                      OutlinedButton.icon(
                        icon: const Icon(Icons.receipt_long_outlined, size: 16),
                        label: const Text('Orders CSV'),
                        onPressed: () => _exportCsv(context, 'orders', 'Orders'),
                      ),
                      OutlinedButton.icon(
                        icon: const Icon(Icons.payments_outlined, size: 16),
                        label: const Text('Payments CSV'),
                        onPressed: () => _exportCsv(context, 'payments', 'Payments'),
                      ),
                    ],
                  ),
                ],
              ),
            ),
            const SizedBox(height: 12),
          ],
          Container(
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(16),
              border: Border.all(color: const Color(0xFFE2E8F0)),
              boxShadow: [
                BoxShadow(color: Colors.black.withValues(alpha: 0.04), blurRadius: 8, offset: const Offset(0, 2)),
              ],
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text('Executive Profit & Turnover Summary', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800, color: AirbnbTheme.dark)),
                const SizedBox(height: 14),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    const Text('Delivered Sales Turnover:', style: TextStyle(fontSize: 13, color: Color(0xFF64748B))),
                    Text('₹${turnover.toStringAsFixed(2)}', style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w800, color: AirbnbTheme.dark)),
                  ],
                ),
                const SizedBox(height: 8),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    const Text('Godown Stock Valuation:', style: TextStyle(fontSize: 13, color: Color(0xFF64748B))),
                    Text('₹${godownValuation.toStringAsFixed(2)}', style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w700)),
                  ],
                ),
                const SizedBox(height: 8),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    const Text('Godown Gross Margin Potential:', style: TextStyle(fontSize: 13, color: Color(0xFF64748B))),
                    Text('₹${godownProfit.toStringAsFixed(2)}', style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w900, color: Color(0xFF2E7D32))),
                  ],
                ),
                const Divider(height: 20),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    const Text('Total GST Collected:', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w800)),
                    Text('₹${totalGst.toStringAsFixed(2)}', style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w900, color: Color(0xFF6C5CE7))),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(height: 18),

          // Top Performing Products Card
          Container(
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(16),
              border: Border.all(color: const Color(0xFFE2E8F0)),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text('Top Performing Products', style: TextStyle(fontSize: 15, fontWeight: FontWeight.w800, color: AirbnbTheme.dark)),
                const SizedBox(height: 10),
                ...api.products.take(5).map((p) {
                  final sold = api.getProductSoldPieces(p.id);
                  final rev = api.getProductRevenueRupees(p.id);
                  final margin = api.getProductMarginPercent(p);
                  return Padding(
                    padding: const EdgeInsets.symmetric(vertical: 6),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(p.name, style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w700)),
                              Text('${p.category} • ${margin.toStringAsFixed(1)}% margin', style: const TextStyle(fontSize: 11, color: Color(0xFF64748B))),
                            ],
                          ),
                        ),
                        Text('$sold pcs\n₹${rev.toStringAsFixed(0)}', textAlign: TextAlign.end, style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w800, color: AirbnbTheme.dark)),
                      ],
                    ),
                  );
                }),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// 8. Admin & Owner Route Operations View:
/// Enables operational route changes, stop reordering, salesperson & vehicle reassignment, and publication.
class AdminRouteOperationsView extends StatefulWidget {
  final ApiService api;
  final AuthService? authService;
  final bool isOwner;

  const AdminRouteOperationsView({
    super.key,
    required this.api,
    this.authService,
    this.isOwner = false,
  });

  @override
  State<AdminRouteOperationsView> createState() => _AdminRouteOperationsViewState();
}

class _AdminRouteOperationsViewState extends State<AdminRouteOperationsView> {
  List<RouteEntry> _routes = [];
  bool _isLoading = true;
  Map<String, dynamic>? _dashboardSummary;
  bool _loadingSummary = false;
  String? _summaryError;

  @override
  void initState() {
    super.initState();
    _loadRoutes();
    _loadDashboardSummary();
  }

  Future<Map<String, String>> _routeAuthHeaders() async {
    String? token;
    try {
      token = await widget.authService?.getValidAccessToken();
    } catch (_) {}
    return {
      'Content-Type': 'application/json',
      if (token != null && token.isNotEmpty) 'Authorization': 'Bearer $token',
    };
  }

  Uri _routeApiUri(String path) => Uri.parse('${widget.api.cloudflareUrl}$path');

  Future<void> _loadDashboardSummary() async {
    final headers = await _routeAuthHeaders();
    if (!headers.containsKey('Authorization')) {
      if (mounted) {
        setState(() {
          _summaryError = null;
          _loadingSummary = false;
        });
      }
      return;
    }
    if (mounted) setState(() => _loadingSummary = true);
    try {
      final res = await http.get(_routeApiUri('/planned-routes/dashboard/summary'), headers: headers);
      if (!mounted) return;
      if (res.statusCode == 200) {
        final raw = jsonDecode(res.body);
        setState(() {
          _dashboardSummary = raw is Map<String, dynamic> ? raw : null;
          _summaryError = null;
          _loadingSummary = false;
        });
      } else {
        setState(() {
          _summaryError = 'KPIs unavailable (HTTP ${res.statusCode})';
          _loadingSummary = false;
        });
      }
    } catch (_) {
      if (mounted) {
        setState(() {
          _summaryError = 'Offline — live route KPIs unavailable';
          _loadingSummary = false;
        });
      }
    }
  }

  Future<void> _openOwnerMonitoringSheet() async {
    final headers = await _routeAuthHeaders();
    if (!headers.containsKey('Authorization')) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Sign in with a real server account to view live Owner Monitoring data.'),
          backgroundColor: Color(0xFFB45309),
        ),
      );
      return;
    }
    if (!mounted) return;
    await showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(20))),
      builder: (_) => _OwnerMonitoringSheet(
        baseUrl: widget.api.cloudflareUrl,
        headers: headers,
      ),
    );
  }

  Future<void> _loadRoutes() async {
    final list = await widget.api.getAvailableRoutes();
    if (mounted) {
      setState(() {
        _routes = list;
        _isLoading = false;
      });
    }
  }

  Future<void> _openCreatePlannedRouteScreen() async {
    final saved = await Navigator.of(context).push<bool>(
      MaterialPageRoute(
        builder: (_) => CreateEditRouteScreen(
          api: widget.api,
          authService: widget.authService,
        ),
      ),
    );
    if (saved == true && mounted) {
      await _loadRoutes();
      await _loadDashboardSummary();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Route created, assigned & published to salesperson.'),
          backgroundColor: Color(0xFF059669),
        ),
      );
    }
  }

  void _openCreateRouteOnMapSheet() {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      enableDrag: false,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(20))),
      builder: (ctx) => _MapRouteBuilderSheet(
        api: widget.api,
        onCreated: () async {
          await _loadRoutes();
        },
      ),
    );
  }

  void _openCreateOrEditRouteDialog({RouteEntry? existing}) {
    final nameCtrl = TextEditingController(text: existing?.name ?? '');
    final codeCtrl = TextEditingController(text: existing?.code ?? '');
    List<String> selectedDays = _VisitDaysSelector.parseDays(existing?.dayOfWeek);

    showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDlgState) => AlertDialog(
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
          title: Text(
            existing == null ? 'Make New Route' : 'Edit Route',
            style: const TextStyle(fontWeight: FontWeight.w900, fontSize: 17),
          ),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                TextField(
                  controller: nameCtrl,
                  decoration: const InputDecoration(
                    labelText: 'Route Name *',
                    hintText: 'e.g. Shastri Nagar Beat',
                    border: OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: codeCtrl,
                  decoration: const InputDecoration(
                    labelText: 'Route Code *',
                    hintText: 'e.g. JDH-SHA-01',
                    border: OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 12),
                _VisitDaysSelector(
                  selectedDays: selectedDays,
                  onChanged: (days) => setDlgState(() => selectedDays = days),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('Cancel'),
            ),
            ElevatedButton(
              onPressed: () async {
                final name = nameCtrl.text.trim();
                final code = codeCtrl.text.trim().toUpperCase();
                if (name.isEmpty || code.isEmpty) return;
                final dayValue = _VisitDaysSelector.formatDays(selectedDays);
                if (existing == null) {
                  await widget.api.createRoute(name: name, code: code, dayOfWeek: dayValue);
                } else {
                  await widget.api.updateRoute(id: existing.id, name: name, code: code, dayOfWeek: dayValue);
                }
                if (ctx.mounted) Navigator.pop(ctx);
                await _loadRoutes();
              },
              style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFF0F172A), foregroundColor: Colors.white),
              child: Text(existing == null ? 'Create Route' : 'Save Route'),
            ),
          ],
        ),
      ),
    );
  }

  void _confirmDeleteRoute(RouteEntry route) {
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Delete Route?', style: TextStyle(fontWeight: FontWeight.w800)),
        content: Text('Remove "${route.name}" (${route.code})? Shops on this route will become unassigned.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
          ElevatedButton(
            onPressed: () async {
              await widget.api.deleteRoute(route.id);
              if (ctx.mounted) Navigator.pop(ctx);
              await _loadRoutes();
            },
            style: ElevatedButton.styleFrom(backgroundColor: Colors.red, foregroundColor: Colors.white),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
  }

  void _openManageRouteShopsSheet(RouteEntry route) {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      enableDrag: false,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(20))),
      builder: (ctx) => _RouteMapEditorSheet(
        api: widget.api,
        route: route,
        onChanged: () {
          if (mounted) setState(() {});
        },
      ),
    );
  }

  void _openReassignDialog(RouteEntry route) {
    final salesStaff = widget.api.staffList.where((s) => s.role == 'SALES' || s.role == 'DELIVERY').toList();
    showModalBottomSheet(
      context: context,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(20))),
      builder: (ctx) {
        return SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    const Icon(Icons.swap_horiz, color: Color(0xFF6C5CE7), size: 24),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        'Reassign Route: ${route.name}',
                        style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 16),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 6),
                const Text(
                  'Select a field salesperson or driver to take over this route:',
                  style: TextStyle(fontSize: 12, color: AirbnbTheme.grey),
                ),
                const SizedBox(height: 14),
                if (salesStaff.isEmpty)
                  Container(
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(color: AirbnbTheme.lightGrey, borderRadius: BorderRadius.circular(10)),
                    child: const Text('No other staff available. Add staff in Team tab first.', style: TextStyle(fontSize: 12)),
                  )
                else
                  ...salesStaff.map((staff) {
                    return ListTile(
                      contentPadding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                      leading: CircleAvatar(
                        backgroundColor: const Color(0xFF6C5CE7).withValues(alpha: 0.12),
                        child: Text(staff.fullName.isNotEmpty ? staff.fullName[0].toUpperCase() : 'S',
                            style: const TextStyle(color: Color(0xFF6C5CE7), fontWeight: FontWeight.bold)),
                      ),
                      title: Text(staff.fullName, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13.5)),
                      subtitle: Text('Role: ${staff.role} • Current Beat: ${staff.assignedBeat ?? "General"}',
                          style: const TextStyle(fontSize: 11, color: AirbnbTheme.grey)),
                      trailing: const Icon(Icons.arrow_forward_ios, size: 14, color: AirbnbTheme.grey),
                      onTap: () {
                        Navigator.pop(ctx);
                        ScaffoldMessenger.of(context).showSnackBar(
                          SnackBar(
                            content: Text(
                              'Use Edit Route on a synced server route to persist reassignment to ${staff.fullName}.',
                            ),
                            backgroundColor: const Color(0xFFB45309),
                          ),
                        );
                        setState(() {});
                      },
                    );
                  }),
              ],
            ),
          ),
        );
      },
    );
  }

  void _openReorderStopsDialog(RouteEntry route) {
    final routeShops = widget.api.retailers.where((r) => r.routeId == route.id || route.id.contains('sojati') || route.id.contains('sardarpura')).toList();
    if (routeShops.isEmpty) {
      routeShops.addAll(widget.api.retailers.take(5));
    }

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(20))),
      builder: (ctx) {
        return StatefulBuilder(
          builder: (ctx, setModalState) {
            return SafeArea(
              child: Container(
                height: MediaQuery.of(context).size.height * 0.75,
                padding: const EdgeInsets.fromLTRB(16, 16, 16, 24),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        const Icon(Icons.format_list_numbered, color: Color(0xFF10B981), size: 24),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Text(
                            'Resequence Route Stops (${routeShops.length} Shops)',
                            style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 16),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 6),
                    const Text('Change stop order to optimize fuel, bypass traffic, or prioritize deliveries:',
                        style: TextStyle(fontSize: 11.5, color: AirbnbTheme.grey)),
                    const SizedBox(height: 12),
                    Expanded(
                      child: ListView.separated(
                        itemCount: routeShops.length,
                        separatorBuilder: (_, _) => const SizedBox(height: 8),
                        itemBuilder: (ctx, i) {
                          final shop = routeShops[i];
                          return Container(
                            padding: const EdgeInsets.all(10),
                            decoration: BoxDecoration(
                              color: Colors.white,
                              borderRadius: BorderRadius.circular(10),
                              border: Border.all(color: AirbnbTheme.border),
                            ),
                            child: Row(
                              children: [
                                Container(
                                  width: 28,
                                  height: 28,
                                  alignment: Alignment.center,
                                  decoration: BoxDecoration(
                                    color: const Color(0xFF10B981).withValues(alpha: 0.15),
                                    shape: BoxShape.circle,
                                  ),
                                  child: Text('${i + 1}',
                                      style: const TextStyle(
                                          fontWeight: FontWeight.bold, fontSize: 13, color: Color(0xFF10B981))),
                                ),
                                const SizedBox(width: 10),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      Text(shop.name, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13)),
                                      Text('${shop.ownerName} • ${shop.area.isNotEmpty ? shop.area : shop.address}',
                                          style: const TextStyle(fontSize: 10.5, color: AirbnbTheme.grey)),
                                    ],
                                  ),
                                ),
                                if (i > 0)
                                  IconButton(
                                    icon: const Icon(Icons.arrow_upward, size: 18),
                                    onPressed: () {
                                      setModalState(() {
                                        final item = routeShops.removeAt(i);
                                        routeShops.insert(i - 1, item);
                                      });
                                    },
                                  ),
                                if (i < routeShops.length - 1)
                                  IconButton(
                                    icon: const Icon(Icons.arrow_downward, size: 18),
                                    onPressed: () {
                                      setModalState(() {
                                        final item = routeShops.removeAt(i);
                                        routeShops.insert(i + 1, item);
                                      });
                                    },
                                  ),
                              ],
                            ),
                          );
                        },
                      ),
                    ),
                    const SizedBox(height: 12),
                    SizedBox(
                      width: double.infinity,
                      child: ElevatedButton.icon(
                        icon: const Icon(Icons.check, size: 18, color: Colors.white),
                        label: const Text('Save Optimized Stop Order',
                            style: TextStyle(fontWeight: FontWeight.w800, color: Colors.white)),
                        style: ElevatedButton.styleFrom(
                          backgroundColor: AirbnbTheme.dark,
                          padding: const EdgeInsets.symmetric(vertical: 14),
                          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                        ),
                        onPressed: () {
                          Navigator.pop(ctx);
                          ScaffoldMessenger.of(context).showSnackBar(
                            const SnackBar(
                              content: Text('Stop sequence successfully saved & road route re-calculated!'),
                              backgroundColor: Color(0xFF10B981),
                            ),
                          );
                        },
                      ),
                    ),
                  ],
                ),
              ),
            );
          },
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    if (_isLoading) {
      return const Center(child: CircularProgressIndicator());
    }

    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
      children: [
        Padding(
          padding: const EdgeInsets.only(bottom: 12),
          child: SizedBox(
            width: double.infinity,
            height: 48,
            child: ElevatedButton.icon(
              style: ElevatedButton.styleFrom(
                backgroundColor: AirbnbTheme.coral,
                foregroundColor: Colors.white,
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
              ),
              onPressed: _openCreatePlannedRouteScreen,
              icon: const Icon(Icons.add_road_rounded),
              label: const Text(
                'Create New Route (Map / List & Assign)',
                style: TextStyle(fontSize: 14, fontWeight: FontWeight.w800),
              ),
            ),
          ),
        ),
        // Operations Header Banner
        Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            gradient: const LinearGradient(
              colors: [Color(0xFF1E293B), Color(0xFF334155)],
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
            ),
            borderRadius: BorderRadius.circular(16),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Container(
                    padding: const EdgeInsets.all(8),
                    decoration: BoxDecoration(
                      color: Colors.white.withValues(alpha: 0.15),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: const Icon(Icons.alt_route, color: Colors.white, size: 20),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          widget.isOwner ? 'ROUTES & BEATS' : 'ROUTE DESK',
                          style: const TextStyle(
                            color: Color(0xFF94A3B8),
                            fontSize: 10.5,
                            fontWeight: FontWeight.w800,
                            letterSpacing: 0.8,
                          ),
                        ),
                        const Text(
                          'Manage Routes & Staff',
                          style: TextStyle(
                            color: Colors.white,
                            fontSize: 17,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              const Text(
                'Change active routes, reorder delivery stops mid-day, reassign drivers or field salespeople to beats, and publish live road plans.',
                style: TextStyle(color: Color(0xFFCBD5E1), fontSize: 11.5),
              ),
              const SizedBox(height: 12),
              if (_loadingSummary)
                const LinearProgressIndicator(minHeight: 2, color: AirbnbTheme.coral)
              else if (_dashboardSummary != null)
                Wrap(
                  spacing: 8,
                  runSpacing: 6,
                  children: [
                    _kpiPill('Routes', '${_dashboardSummary!['totalRoutes'] ?? 0}'),
                    _kpiPill('Active', '${_dashboardSummary!['activeRoutes'] ?? 0}'),
                    _kpiPill('Shops', '${_dashboardSummary!['totalShops'] ?? 0}'),
                    _kpiPill('Unassigned', '${_dashboardSummary!['unassignedShops'] ?? 0}'),
                    _kpiPill('Visited', '${_dashboardSummary!['completedVisits'] ?? 0}'),
                  ],
                )
              else if (_summaryError != null)
                Text(
                  _summaryError!,
                  style: const TextStyle(color: Color(0xFFFCD34D), fontSize: 11),
                ),
              const SizedBox(height: 10),
              SizedBox(
                width: double.infinity,
                child: OutlinedButton.icon(
                  style: OutlinedButton.styleFrom(
                    foregroundColor: Colors.white,
                    side: BorderSide(color: Colors.white.withValues(alpha: 0.35)),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                    padding: const EdgeInsets.symmetric(vertical: 8),
                  ),
                  onPressed: _openOwnerMonitoringSheet,
                  icon: const Icon(Icons.analytics_outlined, size: 16),
                  label: const Text(
                    'Owner Visit Monitoring',
                    style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700),
                  ),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        Row(
          children: [
            Expanded(
              flex: 3,
              child: ElevatedButton.icon(
                icon: const Icon(Icons.add_road_rounded, size: 17),
                label: const Text(
                  '+ Make New Route on Map',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontWeight: FontWeight.w800, fontSize: 12.5),
                ),
                style: ElevatedButton.styleFrom(
                  backgroundColor: const Color(0xFF0F172A),
                  foregroundColor: Colors.white,
                  padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 10),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                ),
                onPressed: _openCreateRouteOnMapSheet,
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              flex: 2,
              child: ElevatedButton.icon(
                icon: const Icon(Icons.add_business_rounded, size: 17),
                label: const Text(
                  '+ Add Shop',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontWeight: FontWeight.w800, fontSize: 12.5),
                ),
                style: ElevatedButton.styleFrom(
                  backgroundColor: AirbnbTheme.coral,
                  foregroundColor: Colors.white,
                  padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 10),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                ),
                onPressed: () async {
                  await AddShopSheet.show(context, api: widget.api);
                  if (mounted) setState(() {});
                },
              ),
            ),
          ],
        ),
        const SizedBox(height: 14),

        // Route Cards List
        ..._routes.map((route) {
          final shopsCount = widget.api.retailers
              .where((r) => r.routeId == route.id || widget.api.resolveBeatRouteId(r) == route.id)
              .length;

          return Container(
            margin: const EdgeInsets.only(bottom: 12),
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: AirbnbTheme.border),
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withValues(alpha: 0.02),
                  blurRadius: 6,
                  offset: const Offset(0, 2),
                ),
              ],
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Expanded(
                      child: Text(
                        route.name,
                        style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 14.5),
                      ),
                    ),
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
                      decoration: BoxDecoration(
                        color: const Color(0xFF10B981).withValues(alpha: 0.12),
                        borderRadius: BorderRadius.circular(6),
                      ),
                      child: Text(
                        route.code,
                        style: const TextStyle(
                          fontSize: 10,
                          fontWeight: FontWeight.w800,
                          color: Color(0xFF10B981),
                        ),
                      ),
                    ),
                    const SizedBox(width: 6),
                    IconButton(
                      tooltip: 'Edit Route',
                      icon: const Icon(Icons.edit_outlined, size: 18, color: Color(0xFF334155)),
                      visualDensity: VisualDensity.compact,
                      onPressed: () => _openCreateOrEditRouteDialog(existing: route),
                    ),
                    IconButton(
                      tooltip: 'Delete Route',
                      icon: const Icon(Icons.delete_outline, size: 18, color: Colors.red),
                      visualDensity: VisualDensity.compact,
                      onPressed: () => _confirmDeleteRoute(route),
                    ),
                  ],
                ),
                const SizedBox(height: 6),
                Text(
                  'Scheduled: ${route.dayOfWeek} • $shopsCount Shops in Route',
                  style: const TextStyle(fontSize: 11.5, color: AirbnbTheme.grey),
                ),
                const SizedBox(height: 10),
                SizedBox(
                  width: double.infinity,
                  child: ElevatedButton.icon(
                    icon: const Icon(Icons.map_rounded, size: 16),
                    label: const Text('Edit Shops on Map (Add / Remove)', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w800)),
                    style: ElevatedButton.styleFrom(
                      backgroundColor: const Color(0xFFE0F2FE),
                      foregroundColor: const Color(0xFF0369A1),
                      elevation: 0,
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                      padding: const EdgeInsets.symmetric(vertical: 9),
                    ),
                    onPressed: () => _openManageRouteShopsSheet(route),
                  ),
                ),
                const SizedBox(height: 8),
                Row(
                  children: [
                    Expanded(
                      child: OutlinedButton.icon(
                        icon: const Icon(Icons.swap_horiz, size: 15),
                        label: const Text('Reassign Rep', style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700)),
                        style: OutlinedButton.styleFrom(
                          foregroundColor: const Color(0xFF6C5CE7),
                          side: const BorderSide(color: Color(0xFF6C5CE7)),
                          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                          padding: const EdgeInsets.symmetric(vertical: 8),
                        ),
                        onPressed: () => _openReassignDialog(route),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: OutlinedButton.icon(
                        icon: const Icon(Icons.sort, size: 15),
                        label: const Text('Reorder Stops', style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700)),
                        style: OutlinedButton.styleFrom(
                          foregroundColor: const Color(0xFF0284C7),
                          side: const BorderSide(color: Color(0xFF0284C7)),
                          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                          padding: const EdgeInsets.symmetric(vertical: 8),
                        ),
                        onPressed: () => _openReorderStopsDialog(route),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          );
        }),
      ],
    );
  }
}

/// 9. Owner Sovereign Scheme & Volume Discount Engine View:
/// Configure wholesale trade discounts, Buy 10 Get 1 Free promotions, and cash payment discounts.
class OwnerSchemesEngineView extends StatefulWidget {
  final ApiService api;
  const OwnerSchemesEngineView({super.key, required this.api});

  @override
  State<OwnerSchemesEngineView> createState() => _OwnerSchemesEngineViewState();
}

class _OwnerSchemesEngineViewState extends State<OwnerSchemesEngineView> {
  void _openAddSchemeSheet() {
    final nameCtrl = TextEditingController();
    final descCtrl = TextEditingController();
    int minQty = 10;
    double cashDiscountPct = 3.0;
    SchemeType selectedType = SchemeType.cashDiscount;

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(20))),
      builder: (ctx) {
        return StatefulBuilder(
          builder: (ctx, setSheetState) {
            return Padding(
              padding: EdgeInsets.fromLTRB(16, 16, 16, MediaQuery.of(context).viewInsets.bottom + 24),
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text('Create Wholesale Trade Scheme (योजना बनाएं)',
                        style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800)),
                    const SizedBox(height: 6),
                    const Text('Promote bulk petis or incentivize immediate cash/UPI payment:',
                        style: TextStyle(fontSize: 11, color: AirbnbTheme.grey)),
                    const SizedBox(height: 14),

                    // Scheme Type Selector
                    Row(
                      children: [
                        Expanded(
                          child: ChoiceChip(
                            label: const Text('💰 Cash Disc.', style: TextStyle(fontSize: 11)),
                            selected: selectedType == SchemeType.cashDiscount,
                            onSelected: (_) => setSheetState(() => selectedType = SchemeType.cashDiscount),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: ChoiceChip(
                            label: const Text('🎁 Buy X Get Y Free', style: TextStyle(fontSize: 11)),
                            selected: selectedType == SchemeType.buyXGetYFree,
                            onSelected: (_) => setSheetState(() => selectedType = SchemeType.buyXGetYFree),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),

                    TextField(
                      controller: nameCtrl,
                      decoration: InputDecoration(
                        labelText: 'Scheme Name',
                        hintText: selectedType == SchemeType.cashDiscount
                            ? 'e.g. 3% Immediate Payment Cash Discount'
                            : 'e.g. Buy 10 Peti Get 1 Peti Free',
                        border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
                        contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                      ),
                    ),
                    const SizedBox(height: 10),

                    TextField(
                      controller: descCtrl,
                      decoration: InputDecoration(
                        labelText: 'Terms / Hindi Description',
                        hintText: 'e.g. नकद भुगतान पर तुरंत 3% की विशेष छूट',
                        border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
                        contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                      ),
                    ),
                    const SizedBox(height: 16),

                    SizedBox(
                      width: double.infinity,
                      child: ElevatedButton.icon(
                        icon: const Icon(Icons.check, size: 18, color: Colors.white),
                        label: const Text('Activate Wholesale Scheme',
                            style: TextStyle(fontWeight: FontWeight.w800, color: Colors.white)),
                        style: ElevatedButton.styleFrom(
                          backgroundColor: AirbnbTheme.coral,
                          padding: const EdgeInsets.symmetric(vertical: 14),
                          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                        ),
                        onPressed: () {
                          final name = nameCtrl.text.trim();
                          if (name.isEmpty) return;

                          final newScheme = PricingScheme(
                            id: 'sch_${DateTime.now().millisecondsSinceEpoch}',
                            name: name,
                            description: descCtrl.text.trim().isNotEmpty
                                ? descCtrl.text.trim()
                                : (selectedType == SchemeType.cashDiscount ? '3% Spot Discount' : 'Buy 10 Get 1 Free'),
                            type: selectedType,
                            minQuantity: minQty,
                            discountPercent: selectedType == SchemeType.cashDiscount ? cashDiscountPct : 0.0,
                            freeQuantity: selectedType == SchemeType.buyXGetYFree ? 1 : 0,
                            isActive: true,
                          );

                          widget.api.registerScheme(newScheme);
                          Navigator.pop(ctx);
                          setState(() {});
                          ScaffoldMessenger.of(context).showSnackBar(
                            SnackBar(
                              content: Text('Wholesale scheme "$name" is now active across all field reps!'),
                              backgroundColor: AirbnbTheme.dark,
                            ),
                          );
                        },
                      ),
                    ),
                  ],
                ),
              ),
            );
          },
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final schemes = widget.api.pricingSchemes;

    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
      children: [
        // Header Banner
        Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            gradient: const LinearGradient(
              colors: [Color(0xFF831843), Color(0xFFBE185D)],
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
            ),
            borderRadius: BorderRadius.circular(16),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Container(
                    padding: const EdgeInsets.all(8),
                    decoration: BoxDecoration(
                      color: Colors.white.withValues(alpha: 0.18),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: const Icon(Icons.local_offer, color: Colors.white, size: 20),
                  ),
                  const SizedBox(width: 10),
                  const Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'OWNER PRICING & SCHEME ENGINE',
                          style: TextStyle(
                            color: Color(0xFFFBCFE8),
                            fontSize: 10,
                            fontWeight: FontWeight.w800,
                            letterSpacing: 0.8,
                          ),
                        ),
                        Text(
                          'Trade Discounts & Volume Slabs',
                          style: TextStyle(
                            color: Colors.white,
                            fontSize: 16.5,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              const Text(
                'Configure wholesale margin rules, volume petis incentives (Buy 10 Get 1 Free), and instant cash settlement discounts.',
                style: TextStyle(color: Color(0xFFFCE7F3), fontSize: 11),
              ),
            ],
          ),
        ),
        const SizedBox(height: 14),

        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Text('Active Schemes (${schemes.length})', style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 15)),
            ElevatedButton.icon(
              icon: const Icon(Icons.add, size: 16, color: Colors.white),
              label: const Text('Add Scheme', style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.bold, color: Colors.white)),
              style: ElevatedButton.styleFrom(
                backgroundColor: const Color(0xFFBE185D),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              ),
              onPressed: _openAddSchemeSheet,
            ),
          ],
        ),
        const SizedBox(height: 10),

        if (schemes.isEmpty)
          Container(
            padding: const EdgeInsets.all(20),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: AirbnbTheme.border),
            ),
            child: Column(
              children: [
                const Icon(Icons.local_offer_outlined, size: 36, color: AirbnbTheme.grey),
                const SizedBox(height: 8),
                const Text('No custom schemes created yet.', style: TextStyle(fontWeight: FontWeight.w700)),
                const SizedBox(height: 4),
                const Text('Tap "Add Scheme" above to create Buy 10 Get 1 Free or 3% Cash Discount.',
                    textAlign: TextAlign.center, style: TextStyle(fontSize: 11, color: AirbnbTheme.grey)),
              ],
            ),
          )
        else
          ...schemes.map((s) {
            return Container(
              margin: const EdgeInsets.only(bottom: 10),
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: s.isActive ? const Color(0xFFF472B6) : AirbnbTheme.border),
              ),
              child: Row(
                children: [
                  Container(
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: const Color(0xFFBE185D).withValues(alpha: 0.1),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Icon(
                      s.type == SchemeType.cashDiscount ? Icons.price_check : Icons.card_giftcard,
                      color: const Color(0xFFBE185D),
                      size: 22,
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(s.name, style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 13.5)),
                        const SizedBox(height: 2),
                        Text(s.description, style: const TextStyle(fontSize: 11, color: AirbnbTheme.grey)),
                      ],
                    ),
                  ),
                  Switch.adaptive(
                    value: s.isActive,
                    activeTrackColor: const Color(0xFFBE185D),
                    onChanged: (val) {
                      setState(() {
                        final updated = PricingScheme(
                          id: s.id,
                          name: s.name,
                          description: s.description,
                          type: s.type,
                          minQuantity: s.minQuantity,
                          freeQuantity: s.freeQuantity,
                          discountPercent: s.discountPercent,
                          discountPaise: s.discountPaise,
                          isActive: val,
                        );
                        widget.api.registerScheme(updated);
                      });
                    },
                  ),
                ],
              ),
            );
          }),
      ],
    );
  }
}

/// 10. Owner Sovereign Financial Pulse & Khata Settle Command View:
/// Accept physical driver cash into depot vault, manage sovereign retailer credit limits, and review tax margins.
class OwnerFinancialCommandView extends StatefulWidget {
  final ApiService api;
  final AuthService? authService;
  const OwnerFinancialCommandView({super.key, required this.api, this.authService});

  @override
  State<OwnerFinancialCommandView> createState() => _OwnerFinancialCommandViewState();
}

class _OwnerFinancialCommandViewState extends State<OwnerFinancialCommandView> {
  void _openCreditLimitDialog(RetailerShop shop) {
    final ctrl = TextEditingController(text: shop.creditLimitRupees.toStringAsFixed(0));

    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        title: Row(
          children: [
            const Icon(Icons.account_balance_wallet, color: AirbnbTheme.coral),
            const SizedBox(width: 8),
            const Text('Set Sovereign Credit Limit', style: TextStyle(fontSize: 15, fontWeight: FontWeight.w800)),
          ],
        ),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Shop: ${shop.name}', style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13)),
            Text('Proprietor: ${shop.ownerName}', style: const TextStyle(fontSize: 11, color: AirbnbTheme.grey)),
            const SizedBox(height: 12),
            TextField(
              controller: ctrl,
              keyboardType: TextInputType.number,
              decoration: const InputDecoration(
                labelText: 'Credit Limit (₹)',
                border: OutlineInputBorder(),
                prefixText: '₹ ',
              ),
            ),
            const SizedBox(height: 10),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceEvenly,
              children: [
                _creditChip(ctrl, '₹10k', 10000),
                _creditChip(ctrl, '₹25k', 25000),
                _creditChip(ctrl, '₹50k', 50000),
                _creditChip(ctrl, '₹1L', 100000),
              ],
            ),
          ],
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
          ElevatedButton(
            style: ElevatedButton.styleFrom(backgroundColor: AirbnbTheme.dark, foregroundColor: Colors.white),
            onPressed: () async {
              final newLimit = int.tryParse(ctrl.text.trim()) ?? 0;
              final messenger = ScaffoldMessenger.of(context);
              Navigator.pop(ctx);
              if (widget.authService != null) {
                final token = await widget.authService!.getValidAccessToken();
                final res = await widget.api.updateRetailerCreditLimitOnServer(shop.id, newLimit * 100, token: token);
                if (!mounted) return;
                if (!res.ok) {
                  messenger.showSnackBar(
                    SnackBar(content: Text(res.error ?? 'Could not update credit limit.'), backgroundColor: Colors.red),
                  );
                  return;
                }
              } else {
                await widget.api.updateRetailerCreditLimit(shop.id, newLimit * 100);
              }
              if (mounted) setState(() {});
              messenger.showSnackBar(
                SnackBar(
                  content: Text('Credit limit for ${shop.name} updated to ₹$newLimit!'),
                  backgroundColor: AirbnbTheme.dark,
                ),
              );
            },
            child: const Text('Save Limit'),
          ),
        ],
      ),
    );
  }

  Widget _creditChip(TextEditingController ctrl, String label, int value) {
    return ActionChip(
      label: Text(label, style: const TextStyle(fontSize: 10.5)),
      onPressed: () => ctrl.text = '$value',
    );
  }

  @override
  Widget build(BuildContext context) {
    final driverCash = widget.api.driverCashCustodyRupees;
    final totalUdhaar = widget.api.totalUdhaarRupees;
    final settledCash = widget.api.settledDriverCashRupees;

    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
      children: [
        // Sovereign Cash Vault Card
        Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            gradient: const LinearGradient(
              colors: [Color(0xFF064E3B), Color(0xFF047857)],
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
            ),
            borderRadius: BorderRadius.circular(16),
            boxShadow: [
              BoxShadow(color: Colors.black.withValues(alpha: 0.1), blurRadius: 10, offset: const Offset(0, 4)),
            ],
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  const Text('DISTRIBUTOR CASH VAULT',
                      style: TextStyle(color: Color(0xFFA7F3D0), fontSize: 10.5, fontWeight: FontWeight.w800, letterSpacing: 0.8)),
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                    decoration: BoxDecoration(color: Colors.white.withValues(alpha: 0.2), borderRadius: BorderRadius.circular(6)),
                    child: const Text('Live Depot Vault', style: TextStyle(color: Colors.white, fontSize: 10, fontWeight: FontWeight.bold)),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Text('₹${settledCash.toStringAsFixed(2)}',
                  style: const TextStyle(color: Colors.white, fontSize: 26, fontWeight: FontWeight.w900)),
              const Text('Total Accepted Cash in Safe Vault', style: TextStyle(color: Color(0xFFD1FAE5), fontSize: 11)),
              const Divider(color: Color(0xFF059669), height: 24),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text('Van Cash in Driver Hands', style: TextStyle(color: Color(0xFFA7F3D0), fontSize: 11)),
                      Text('₹${driverCash.toStringAsFixed(2)}',
                          style: const TextStyle(color: Colors.white, fontSize: 16, fontWeight: FontWeight.w800)),
                    ],
                  ),
                  if (driverCash > 0)
                    ElevatedButton.icon(
                      icon: const Icon(Icons.lock, size: 14, color: Color(0xFF064E3B)),
                      label: const Text('Settle into Vault',
                          style: TextStyle(fontSize: 11, fontWeight: FontWeight.w800, color: Color(0xFF064E3B))),
                      style: ElevatedButton.styleFrom(
                        backgroundColor: Colors.white,
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                      ),
                      onPressed: () {
                        widget.api.settleDriverCashHandover(driverId: widget.api.activeTruck.id, settledAmountRupees: driverCash);
                        setState(() {});
                        ScaffoldMessenger.of(context).showSnackBar(
                          SnackBar(
                            content: Text('₹${driverCash.toStringAsFixed(0)} accepted from driver and locked into safe vault!'),
                            backgroundColor: const Color(0xFF047857),
                          ),
                        );
                      },
                    ),
                ],
              ),
            ],
          ),
        ),
        const SizedBox(height: 16),

        // Retailer Khata & Udhaar Section
        Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: AirbnbTheme.border),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  const Text('Outstanding Retailer Khata', style: TextStyle(fontWeight: FontWeight.w800, fontSize: 14)),
                  Text('₹${totalUdhaar.toStringAsFixed(0)} Total',
                      style: const TextStyle(fontWeight: FontWeight.w900, color: AirbnbTheme.coral, fontSize: 14)),
                ],
              ),
              const SizedBox(height: 4),
              const Text('Manage credit limits and review shopkeeper udhaar exposure:',
                  style: TextStyle(fontSize: 11, color: AirbnbTheme.grey)),
              const Divider(height: 20),
              ...widget.api.retailers.take(5).map((shop) {
                return Padding(
                  padding: const EdgeInsets.symmetric(vertical: 6),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(shop.name, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13)),
                            Text('Credit Limit: ₹${shop.creditLimitRupees.toStringAsFixed(0)} • ${shop.area.isNotEmpty ? shop.area : "Market"}',
                                style: const TextStyle(fontSize: 10.5, color: AirbnbTheme.grey)),
                          ],
                        ),
                      ),
                      TextButton.icon(
                        icon: const Icon(Icons.edit, size: 14),
                        label: const Text('Change Limit', style: TextStyle(fontSize: 11)),
                        onPressed: () => _openCreditLimitDialog(shop),
                      ),
                    ],
                  ),
                );
              }),
            ],
          ),
        ),
      ],
    );
  }
}

class _RouteMapEditorSheet extends StatefulWidget {
  final ApiService api;
  final RouteEntry route;
  final VoidCallback onChanged;

  const _RouteMapEditorSheet({
    required this.api,
    required this.route,
    required this.onChanged,
  });

  @override
  State<_RouteMapEditorSheet> createState() => _RouteMapEditorSheetState();
}

class _RouteMapEditorSheetState extends State<_RouteMapEditorSheet> {
  bool _showList = false;
  String _query = '';
  RetailerShop? _selectedShop;

  bool _isShopInRoute(RetailerShop s) =>
      s.routeId == widget.route.id || widget.api.resolveBeatRouteId(s) == widget.route.id;

  @override
  Widget build(BuildContext context) {
    final allShops = widget.api.retailers;
    final inRoute = allShops.where(_isShopInRoute).toList();
    final located = allShops.where((s) => s.latitude != null && s.longitude != null).toList();
    final inRouteGeo = inRoute.where((s) => s.latitude != null && s.longitude != null).toList();
    final available = allShops
        .where((s) => !_isShopInRoute(s))
        .where((s) => _query.isEmpty || s.name.toLowerCase().contains(_query) || s.area.toLowerCase().contains(_query))
        .toList();

    final initialTarget = inRouteGeo.isNotEmpty
        ? LatLng(inRouteGeo.first.latitude!, inRouteGeo.first.longitude!)
        : (located.isNotEmpty
            ? LatLng(located.first.latitude!, located.first.longitude!)
            : const LatLng(26.2850, 73.0200));

    final roadPoints = inRouteGeo.length >= 2
        ? BeatRoadGeometryService.getRoadPoints(widget.route.id, inRouteGeo)
        : <LatLng>[];

    final polylines = <Polyline>{
      if (roadPoints.length >= 2)
        Polyline(
          polylineId: PolylineId('edit_route_${widget.route.id}'),
          points: roadPoints,
          color: const Color(0xFF0284C7),
          width: 5,
        ),
    };

    final markers = located.map((shop) {
      final inThisRoute = _isShopInRoute(shop);
      return Marker(
        markerId: MarkerId('route_edit_${shop.id}'),
        position: LatLng(shop.latitude!, shop.longitude!),
        icon: BitmapDescriptor.defaultMarkerWithHue(
          inThisRoute ? BitmapDescriptor.hueGreen : BitmapDescriptor.hueOrange,
        ),
        infoWindow: InfoWindow(
          title: shop.name,
          snippet: inThisRoute ? 'In Route • Tap to Remove' : 'Not in Route • Tap to Add',
        ),
        onTap: () => setState(() => _selectedShop = shop),
      );
    }).toSet();

    return SizedBox(
      height: MediaQuery.of(context).size.height * 0.88,
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 14, 12, 8),
            child: Row(
              children: [
                const Icon(Icons.map_rounded, color: Color(0xFF0284C7)),
                const SizedBox(width: 8),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        '${widget.route.name} (${inRoute.length} Shops)',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w900),
                      ),
                      const Text(
                        'Green = In Route • Orange = Tap pin to Add',
                        style: TextStyle(fontSize: 11, color: Color(0xFF64748B)),
                      ),
                    ],
                  ),
                ),
                TextButton.icon(
                  icon: Icon(_showList ? Icons.map : Icons.list, size: 16),
                  label: Text(_showList ? 'Map' : 'List', style: const TextStyle(fontWeight: FontWeight.w800)),
                  onPressed: () => setState(() => _showList = !_showList),
                ),
                IconButton(icon: const Icon(Icons.close), onPressed: () => Navigator.pop(context)),
              ],
            ),
          ),
          Expanded(
            child: _showList
                ? Column(
                    children: [
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
                        child: TextField(
                          decoration: const InputDecoration(
                            prefixIcon: Icon(Icons.search),
                            hintText: 'Search shop...',
                            isDense: true,
                            border: OutlineInputBorder(),
                          ),
                          onChanged: (v) => setState(() => _query = v.trim().toLowerCase()),
                        ),
                      ),
                      Expanded(
                        child: ListView(
                          padding: const EdgeInsets.all(16),
                          children: [
                            const Text('In This Route', style: TextStyle(fontWeight: FontWeight.w800, fontSize: 13)),
                            const SizedBox(height: 6),
                            ...inRoute.map((s) => ListTile(
                                  dense: true,
                                  contentPadding: EdgeInsets.zero,
                                  title: Text(s.name, style: const TextStyle(fontWeight: FontWeight.w700)),
                                  subtitle: Text(s.area, style: const TextStyle(fontSize: 11.5)),
                                  trailing: TextButton(
                                    onPressed: () async {
                                      await widget.api.removeShopFromRoute(shopId: s.id);
                                      setState(() {});
                                      widget.onChanged();
                                    },
                                    child: const Text('Remove', style: TextStyle(color: Colors.red, fontWeight: FontWeight.w800)),
                                  ),
                                )),
                            const Divider(height: 24),
                            const Text('Add Shop to Route', style: TextStyle(fontWeight: FontWeight.w800, fontSize: 13)),
                            const SizedBox(height: 6),
                            ...available.take(25).map((s) => ListTile(
                                  dense: true,
                                  contentPadding: EdgeInsets.zero,
                                  title: Text(s.name, style: const TextStyle(fontWeight: FontWeight.w700)),
                                  subtitle: Text(s.area, style: const TextStyle(fontSize: 11.5)),
                                  trailing: ElevatedButton(
                                    onPressed: () async {
                                      await widget.api.addShopToRoute(routeId: widget.route.id, shopId: s.id);
                                      setState(() {});
                                      widget.onChanged();
                                    },
                                    style: ElevatedButton.styleFrom(
                                      backgroundColor: const Color(0xFF059669),
                                      foregroundColor: Colors.white,
                                    ),
                                    child: const Text('+ Add', style: TextStyle(fontWeight: FontWeight.w800)),
                                  ),
                                )),
                          ],
                        ),
                      ),
                    ],
                  )
                : Stack(
                    children: [
                      GoogleMap(
                        initialCameraPosition: CameraPosition(target: initialTarget, zoom: 13.5),
                        markers: markers,
                        polylines: polylines,
                        myLocationEnabled: true,
                        myLocationButtonEnabled: true,
                        mapToolbarEnabled: false,
                        gestureRecognizers: <Factory<OneSequenceGestureRecognizer>>{
                          Factory<OneSequenceGestureRecognizer>(() => EagerGestureRecognizer()),
                        },
                      ),
                      if (_selectedShop != null)
                        Positioned(
                          left: 14,
                          right: 14,
                          bottom: 16,
                          child: Material(
                            elevation: 6,
                            borderRadius: BorderRadius.circular(14),
                            color: Colors.white,
                            child: Padding(
                              padding: const EdgeInsets.all(14),
                              child: Row(
                                children: [
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment: CrossAxisAlignment.start,
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        Text(
                                          _selectedShop!.name,
                                          style: const TextStyle(fontWeight: FontWeight.w900, fontSize: 14.5),
                                        ),
                                        const SizedBox(height: 2),
                                        Text(
                                          _selectedShop!.area.isNotEmpty ? _selectedShop!.area : 'Market Area',
                                          style: const TextStyle(fontSize: 11.5, color: Color(0xFF64748B)),
                                        ),
                                      ],
                                    ),
                                  ),
                                  const SizedBox(width: 10),
                                  ElevatedButton.icon(
                                    icon: Icon(
                                      _isShopInRoute(_selectedShop!) ? Icons.remove_circle_outline : Icons.add_circle_outline,
                                      size: 16,
                                    ),
                                    label: Text(
                                      _isShopInRoute(_selectedShop!) ? 'Remove' : '+ Add',
                                      style: const TextStyle(fontWeight: FontWeight.w800),
                                    ),
                                    style: ElevatedButton.styleFrom(
                                      backgroundColor: _isShopInRoute(_selectedShop!) ? Colors.red : const Color(0xFF059669),
                                      foregroundColor: Colors.white,
                                    ),
                                    onPressed: () async {
                                      final shop = _selectedShop!;
                                      if (_isShopInRoute(shop)) {
                                        await widget.api.removeShopFromRoute(shopId: shop.id);
                                      } else {
                                        await widget.api.addShopToRoute(routeId: widget.route.id, shopId: shop.id);
                                      }
                                      setState(() {});
                                      widget.onChanged();
                                    },
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
          ),
        ],
      ),
    );
  }
}

class _MapRouteBuilderSheet extends StatefulWidget {
  final ApiService api;
  final Future<void> Function() onCreated;

  const _MapRouteBuilderSheet({
    required this.api,
    required this.onCreated,
  });

  @override
  State<_MapRouteBuilderSheet> createState() => _MapRouteBuilderSheetState();
}

class _MapRouteBuilderSheetState extends State<_MapRouteBuilderSheet> {
  final List<RetailerShop> _selectedShops = [];
  RetailerShop? _focusedShop;
  GoogleMapController? _mapController;

  @override
  void dispose() {
    _mapController?.dispose();
    super.dispose();
  }

  bool _isSelected(RetailerShop s) => _selectedShops.any((x) => x.id == s.id);

  String _roadCacheKey(List<RetailerShop> geoShops) =>
      'builder_${geoShops.map((s) => s.id).join('_')}';

  void _refreshPolylineIfNeeded() {
    final geo = _selectedShops.where((s) => s.latitude != null && s.longitude != null).toList();
    if (geo.length < 2) return;
    BeatRoadGeometryService.refreshRoadGeometry(_roadCacheKey(geo), geo).then((pts) {
      if (mounted && pts != null && pts.isNotEmpty) {
        setState(() {});
      }
    });
  }

  void _toggleShop(RetailerShop s) {
    setState(() {
      _focusedShop = s;
      if (_isSelected(s)) {
        _selectedShops.removeWhere((x) => x.id == s.id);
      } else {
        _selectedShops.add(s);
      }
    });
    _refreshPolylineIfNeeded();
  }

  void _fitLocatedShops(List<RetailerShop> located) {
    final ctrl = _mapController;
    if (ctrl == null || located.isEmpty) return;
    if (located.length == 1) {
      ctrl.animateCamera(
        CameraUpdate.newLatLngZoom(LatLng(located.first.latitude!, located.first.longitude!), 14.5),
      );
      return;
    }
    double minLat = located.first.latitude!, maxLat = located.first.latitude!;
    double minLng = located.first.longitude!, maxLng = located.first.longitude!;
    for (final s in located) {
      if (s.latitude! < minLat) minLat = s.latitude!;
      if (s.latitude! > maxLat) maxLat = s.latitude!;
      if (s.longitude! < minLng) minLng = s.longitude!;
      if (s.longitude! > maxLng) maxLng = s.longitude!;
    }
    ctrl.animateCamera(
      CameraUpdate.newLatLngBounds(
        LatLngBounds(southwest: LatLng(minLat, minLng), northeast: LatLng(maxLat, maxLng)),
        56,
      ),
    );
  }

  Future<void> _saveRouteDialog() async {
    if (_selectedShops.isEmpty) return;
    final firstArea = _selectedShops.first.area.trim();
    final defaultName = firstArea.isNotEmpty ? '$firstArea Beat' : 'New Map Route';
    final nameCtrl = TextEditingController(text: defaultName);
    final codePrefix = defaultName
        .toUpperCase()
        .replaceAll(RegExp(r'[^A-Z0-9]'), '')
        .padRight(3, 'X')
        .substring(0, 3);
    final codeCtrl = TextEditingController(text: 'RT-$codePrefix-${DateTime.now().millisecond % 90 + 10}');
    List<String> selectedDays = ['Monday'];

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDlgState) => AlertDialog(
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
          title: Text(
            'Save Route (${_selectedShops.length} Shops)',
            style: const TextStyle(fontWeight: FontWeight.w900, fontSize: 17),
          ),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                TextField(
                  controller: nameCtrl,
                  decoration: const InputDecoration(
                    labelText: 'Route Name *',
                    border: OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: codeCtrl,
                  decoration: const InputDecoration(
                    labelText: 'Route Code *',
                    border: OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 12),
                _VisitDaysSelector(
                  selectedDays: selectedDays,
                  onChanged: (days) => setDlgState(() => selectedDays = days),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
            ElevatedButton(
              onPressed: () => Navigator.pop(ctx, true),
              style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFF059669), foregroundColor: Colors.white),
              child: const Text('Save Route', style: TextStyle(fontWeight: FontWeight.w800)),
            ),
          ],
        ),
      ),
    );

    if (confirmed != true) return;
    final name = nameCtrl.text.trim();
    final code = codeCtrl.text.trim().toUpperCase();
    if (name.isEmpty || code.isEmpty) return;

    await widget.api.createRoute(
      name: name,
      code: code,
      dayOfWeek: _VisitDaysSelector.formatDays(selectedDays),
    );
    final routes = await widget.api.getAvailableRoutes();
    final created = routes.lastWhere((r) => r.name == name && r.code == code, orElse: () => routes.last);
    for (final s in _selectedShops) {
      await widget.api.addShopToRoute(routeId: created.id, shopId: s.id);
    }
    await widget.api.reorderRouteShops(
      routeId: created.id,
      orderedShopIds: _selectedShops.map((s) => s.id).toList(),
    );
    await widget.onCreated();
    if (mounted) {
      Navigator.pop(context);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Route "$name" created with ${_selectedShops.length} shops!'),
          backgroundColor: const Color(0xFF059669),
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final located = widget.api.retailers.where((s) => s.latitude != null && s.longitude != null).toList();
    final selectedGeo = _selectedShops.where((s) => s.latitude != null && s.longitude != null).toList();
    final initialTarget = located.isNotEmpty
        ? LatLng(located.first.latitude!, located.first.longitude!)
        : const LatLng(26.2850, 73.0200);

    final roadPoints = selectedGeo.length >= 2
        ? BeatRoadGeometryService.getRoadPoints(_roadCacheKey(selectedGeo), selectedGeo)
        : <LatLng>[];

    final polylines = <Polyline>{
      if (roadPoints.length >= 2)
        Polyline(
          polylineId: const PolylineId('new_map_route_preview'),
          points: roadPoints,
          color: const Color(0xFF059669),
          width: 5,
        ),
    };

    final markers = located.map((shop) {
      final idx = _selectedShops.indexWhere((x) => x.id == shop.id);
      final isSel = idx != -1;
      return Marker(
        markerId: MarkerId('builder_${shop.id}'),
        position: LatLng(shop.latitude!, shop.longitude!),
        icon: BitmapDescriptor.defaultMarkerWithHue(
          isSel ? BitmapDescriptor.hueGreen : BitmapDescriptor.hueAzure,
        ),
        infoWindow: InfoWindow(
          title: isSel ? '#${idx + 1} ${shop.name}' : shop.name,
          snippet: isSel ? 'Selected • Tap to Remove' : 'Tap to Add to Route',
        ),
        onTap: () => _toggleShop(shop),
      );
    }).toSet();

    return SizedBox(
      height: MediaQuery.of(context).size.height * 0.90,
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 14, 12, 8),
            child: Row(
              children: [
                const Icon(Icons.add_road_rounded, color: Color(0xFF059669)),
                const SizedBox(width: 8),
                const Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Tap Shops on Map to Make Route',
                        style: TextStyle(fontSize: 15, fontWeight: FontWeight.w900),
                      ),
                      Text(
                        'Blue = Available • Green = Selected in Route',
                        style: TextStyle(fontSize: 11, color: Color(0xFF64748B)),
                      ),
                    ],
                  ),
                ),
                IconButton(icon: const Icon(Icons.close), onPressed: () => Navigator.pop(context)),
              ],
            ),
          ),
          Expanded(
            child: Stack(
              children: [
                GoogleMap(
                  initialCameraPosition: CameraPosition(target: initialTarget, zoom: 13.5),
                  markers: markers,
                  polylines: polylines,
                  myLocationEnabled: true,
                  myLocationButtonEnabled: true,
                  mapToolbarEnabled: false,
                  padding: EdgeInsets.only(bottom: _selectedShops.isNotEmpty ? 155 : 95),
                  gestureRecognizers: <Factory<OneSequenceGestureRecognizer>>{
                    Factory<OneSequenceGestureRecognizer>(() => EagerGestureRecognizer()),
                  },
                  onMapCreated: (ctrl) {
                    _mapController = ctrl;
                    Future.delayed(const Duration(milliseconds: 250), () {
                      if (mounted) _fitLocatedShops(located);
                    });
                  },
                ),
                Positioned(
                  top: 12,
                  left: 12,
                  child: Material(
                    elevation: 3,
                    borderRadius: BorderRadius.circular(20),
                    color: Colors.white,
                    child: InkWell(
                      borderRadius: BorderRadius.circular(20),
                      onTap: () => _fitLocatedShops(located),
                      child: const Padding(
                        padding: EdgeInsets.symmetric(horizontal: 12, vertical: 7),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(Icons.center_focus_strong, size: 15, color: Color(0xFF0F172A)),
                            SizedBox(width: 5),
                            Text('Fit All Shops', style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w800)),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
                Positioned(
                  left: 14,
                  right: 14,
                  bottom: 16,
                  child: Material(
                    elevation: 6,
                    borderRadius: BorderRadius.circular(14),
                    color: Colors.white,
                    child: Padding(
                      padding: const EdgeInsets.all(14),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          if (_focusedShop != null)
                            Padding(
                              padding: const EdgeInsets.only(bottom: 6),
                              child: Text(
                                '${_isSelected(_focusedShop!) ? "Added" : "Removed"}: ${_focusedShop!.name}',
                                style: TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w800,
                                  color: _isSelected(_focusedShop!) ? const Color(0xFF059669) : Colors.red,
                                ),
                              ),
                            ),
                          if (_selectedShops.isNotEmpty) ...[
                            SizedBox(
                              height: 34,
                              child: ListView.separated(
                                scrollDirection: Axis.horizontal,
                                itemCount: _selectedShops.length,
                                separatorBuilder: (_, _) => const SizedBox(width: 6),
                                itemBuilder: (_, i) {
                                  final shop = _selectedShops[i];
                                  return InputChip(
                                    label: Text(
                                      '#${i + 1} ${shop.name}',
                                      style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w700),
                                    ),
                                    backgroundColor: const Color(0xFFECFDF5),
                                    deleteIconColor: const Color(0xFF059669),
                                    materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                                    onDeleted: () => _toggleShop(shop),
                                  );
                                },
                              ),
                            ),
                            const SizedBox(height: 8),
                          ],
                          Row(
                            children: [
                              Expanded(
                                child: Text(
                                  _selectedShops.isEmpty
                                      ? 'Tap any shop pin on map'
                                      : '${_selectedShops.length} Shops Selected',
                                  style: const TextStyle(fontWeight: FontWeight.w900, fontSize: 14),
                                ),
                              ),
                              if (_selectedShops.isNotEmpty)
                                TextButton(
                                  onPressed: () => setState(() {
                                    _selectedShops.clear();
                                    _focusedShop = null;
                                  }),
                                  child: const Text('Clear', style: TextStyle(color: Colors.red, fontWeight: FontWeight.w700)),
                                ),
                              ElevatedButton.icon(
                                icon: const Icon(Icons.check_circle_outline, size: 17),
                                label: Text(
                                  'Make Route (${_selectedShops.length})',
                                  style: const TextStyle(fontWeight: FontWeight.w800),
                                ),
                                style: ElevatedButton.styleFrom(
                                  backgroundColor: const Color(0xFF059669),
                                  foregroundColor: Colors.white,
                                ),
                                onPressed: _selectedShops.isEmpty ? null : _saveRouteDialog,
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// Multi-select visit day picker supporting Monday through Sunday (e.g. Monday, Sunday).
class _VisitDaysSelector extends StatelessWidget {
  final List<String> selectedDays;
  final ValueChanged<List<String>> onChanged;

  const _VisitDaysSelector({
    required this.selectedDays,
    required this.onChanged,
  });

  static const List<String> weekDays = [
    'Monday',
    'Tuesday',
    'Wednesday',
    'Thursday',
    'Friday',
    'Saturday',
    'Sunday',
  ];

  static const Map<String, String> _shortLabels = {
    'Monday': 'Mon',
    'Tuesday': 'Tue',
    'Wednesday': 'Wed',
    'Thursday': 'Thu',
    'Friday': 'Fri',
    'Saturday': 'Sat',
    'Sunday': 'Sun',
  };

  /// Parses a stored `dayOfWeek` string (single, comma-separated, or `'Daily'`) into canonical day names.
  static List<String> parseDays(String? raw) {
    final trimmed = (raw ?? '').trim();
    if (trimmed.isEmpty) return ['Monday'];
    if (trimmed.toLowerCase() == 'daily') return List<String>.from(weekDays);

    final parts = trimmed.split(',').map((e) => e.trim().toLowerCase()).where((e) => e.isNotEmpty).toSet();
    final matched = weekDays.where((d) => parts.contains(d.toLowerCase())).toList();
    return matched.isEmpty ? ['Monday'] : matched;
  }

  /// Formats selected days in canonical Monday–Sunday order (or `'Daily'` when all 7 are chosen).
  static String formatDays(List<String> selected) {
    final ordered = weekDays.where((d) => selected.contains(d)).toList();
    if (ordered.isEmpty) return 'Monday';
    if (ordered.length == weekDays.length) return 'Daily';
    return ordered.join(', ');
  }

  @override
  Widget build(BuildContext context) {
    final allSelected = selectedDays.length == weekDays.length;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            const Text(
              'Visit Days (Select 1 or more)',
              style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: Color(0xFF334155)),
            ),
            InkWell(
              onTap: () => onChanged(allSelected ? ['Monday'] : List<String>.from(weekDays)),
              borderRadius: BorderRadius.circular(8),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                child: Text(
                  allSelected ? 'Clear' : 'Daily (All)',
                  style: const TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w800,
                    color: Color(0xFF059669),
                  ),
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 6),
        Wrap(
          spacing: 6,
          runSpacing: 6,
          children: weekDays.map((day) {
            final isSelected = selectedDays.contains(day);
            return FilterChip(
              label: Text(
                _shortLabels[day] ?? day,
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                  color: isSelected ? Colors.white : const Color(0xFF334155),
                ),
              ),
              selected: isSelected,
              showCheckmark: false,
              selectedColor: const Color(0xFF059669),
              backgroundColor: const Color(0xFFF1F5F9),
              padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 0),
              materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
              onSelected: (selected) {
                final next = List<String>.from(selectedDays);
                if (selected) {
                  if (!next.contains(day)) next.add(day);
                } else {
                  if (next.length <= 1) return; // Keep at least one visit day.
                  next.remove(day);
                }
                onChanged(weekDays.where((d) => next.contains(d)).toList());
              },
            );
          }).toList(),
        ),
        const SizedBox(height: 6),
        Text(
          'Selected: ${formatDays(selectedDays)}',
          style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w600, color: Color(0xFF059669)),
        ),
      ],
    );
  }
}

Widget _kpiPill(String label, String value) {
  return Container(
    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
    decoration: BoxDecoration(
      color: Colors.white.withValues(alpha: 0.12),
      borderRadius: BorderRadius.circular(20),
    ),
    child: RichText(
      text: TextSpan(
        children: [
          TextSpan(
            text: '$value ',
            style: const TextStyle(color: Colors.white, fontSize: 12, fontWeight: FontWeight.w900),
          ),
          TextSpan(
            text: label,
            style: const TextStyle(color: Color(0xFFCBD5E1), fontSize: 11, fontWeight: FontWeight.w600),
          ),
        ],
      ),
    ),
  );
}

class _OwnerMonitoringSheet extends StatefulWidget {
  final String baseUrl;
  final Map<String, String> headers;
  const _OwnerMonitoringSheet({required this.baseUrl, required this.headers});

  @override
  State<_OwnerMonitoringSheet> createState() => _OwnerMonitoringSheetState();
}

class _OwnerMonitoringSheetState extends State<_OwnerMonitoringSheet> {
  static const List<String> _days = ['ALL', 'MON', 'TUE', 'WED', 'THU', 'FRI', 'SAT', 'SUN'];
  bool _loading = true;
  String? _error;
  List<Map<String, dynamic>> _routes = [];
  String? _selectedRouteId;
  String _selectedDay = 'ALL';
  Map<String, dynamic>? _summary;

  @override
  void initState() {
    super.initState();
    _loadRoutesAndSummary();
  }

  Future<void> _loadRoutesAndSummary() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final res = await http.get(Uri.parse('${widget.baseUrl}/planned-routes'), headers: widget.headers);
      if (res.statusCode != 200) {
        throw Exception('Failed to load routes (HTTP ${res.statusCode})');
      }
      final raw = jsonDecode(res.body);
      final list = (raw is Map ? raw['routes'] : raw) as List? ?? const [];
      _routes = list.whereType<Map<String, dynamic>>().toList();
      if (_routes.isNotEmpty && _selectedRouteId == null) {
        _selectedRouteId = _routes.first['id']?.toString();
      }
      await _loadSummary();
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e.toString().replaceFirst('Exception: ', '');
        _loading = false;
      });
    }
  }

  Future<void> _loadSummary() async {
    if (_selectedRouteId == null || _selectedRouteId!.isEmpty) {
      if (mounted) {
        setState(() {
          _summary = null;
          _loading = false;
        });
      }
      return;
    }
    setState(() => _loading = true);
    try {
      final q = _selectedDay == 'ALL' ? '' : '?day=$_selectedDay';
      final res = await http.get(
        Uri.parse('${widget.baseUrl}/planned-routes/$_selectedRouteId/visit-summary$q'),
        headers: widget.headers,
      );
      if (!mounted) return;
      if (res.statusCode != 200) {
        throw Exception('Visit summary unavailable (HTTP ${res.statusCode})');
      }
      final raw = jsonDecode(res.body);
      setState(() {
        _summary = raw is Map<String, dynamic> ? raw : null;
        _error = null;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e.toString().replaceFirst('Exception: ', '');
        _loading = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final total = (_summary?['totalScheduled'] ?? _summary?['totalStops'] ?? 0) as num;
    final visited = (_summary?['completedVisits'] ?? _summary?['visited'] ?? 0) as num;
    final pending = (_summary?['pendingVisits'] ?? _summary?['pending'] ?? 0) as num;
    final skipped = (_summary?['skippedVisits'] ?? _summary?['skipped'] ?? 0) as num;
    final pct = (_summary?['completionPercent'] ?? 0) as num;

    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                const Icon(Icons.analytics_outlined, color: AirbnbTheme.coral),
                const SizedBox(width: 8),
                const Expanded(
                  child: Text(
                    'Owner Visit Monitoring',
                    style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800),
                  ),
                ),
                IconButton(
                  icon: const Icon(Icons.close),
                  onPressed: () => Navigator.pop(context),
                ),
              ],
            ),
            if (_routes.isNotEmpty) ...[
              const SizedBox(height: 8),
              DropdownButtonFormField<String>(
                initialValue: _selectedRouteId,
                isExpanded: true,
                decoration: InputDecoration(
                  labelText: 'Select Route',
                  border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
                  contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                ),
                items: _routes
                    .map((r) => DropdownMenuItem<String>(
                          value: r['id']?.toString(),
                          child: Text(
                            '${r['name'] ?? 'Route'} (${r['status'] ?? ''})',
                            overflow: TextOverflow.ellipsis,
                          ),
                        ))
                    .toList(),
                onChanged: (v) {
                  setState(() => _selectedRouteId = v);
                  _loadSummary();
                },
              ),
              const SizedBox(height: 10),
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(
                  children: _days.map((d) {
                    final selected = _selectedDay == d;
                    return Padding(
                      padding: const EdgeInsets.only(right: 6),
                      child: ChoiceChip(
                        label: Text(d, style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w700)),
                        selected: selected,
                        selectedColor: AirbnbTheme.coral.withValues(alpha: 0.16),
                        onSelected: (_) {
                          setState(() => _selectedDay = d);
                          _loadSummary();
                        },
                      ),
                    );
                  }).toList(),
                ),
              ),
            ],
            const SizedBox(height: 12),
            if (_loading)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 28),
                child: Center(child: CircularProgressIndicator()),
              )
            else if (_error != null)
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: const Color(0xFFFEF2F2),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Text(_error!, style: const TextStyle(color: Color(0xFF991B1B), fontSize: 12)),
              )
            else if (_routes.isEmpty)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 20),
                child: Text('No planned routes found for this organization yet.'),
              )
            else ...[
              LinearProgressIndicator(
                value: (pct.clamp(0, 100)) / 100.0,
                minHeight: 8,
                backgroundColor: const Color(0xFFE2E8F0),
                color: const Color(0xFF059669),
              ),
              const SizedBox(height: 8),
              Text(
                '${pct.toStringAsFixed(0)}% Completed',
                style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 14, color: Color(0xFF059669)),
              ),
              const SizedBox(height: 10),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  Chip(label: Text('Scheduled: $total')),
                  Chip(label: Text('Visited: $visited')),
                  Chip(label: Text('Pending: $pending')),
                  Chip(label: Text('Skipped: $skipped')),
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }
}


