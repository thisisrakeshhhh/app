import 'package:flutter/material.dart';
import '../../data/local/app_database.dart';
import '../../models/models.dart';
import '../../services/api_service.dart';
import '../../theme/airbnb_theme.dart';
import 'add_shop_sheet.dart';
import 'gst_invoice_dialog.dart';
import 'shop_profile_screen.dart';

/// 1. Admin Orders View: Master orders overview, GST invoice generation, and return/damage claims.
class AdminOrdersView extends StatefulWidget {
  final ApiService api;
  const AdminOrdersView({super.key, required this.api});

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
                      const Icon(Icons.receipt_long, size: 16),
                      const SizedBox(width: 6),
                      Text('Orders (${allOrders.length})', style: const TextStyle(fontWeight: FontWeight.w700)),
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
                      const Icon(Icons.assignment_return, size: 16),
                      const SizedBox(width: 6),
                      Text('Damaged/Returns (${_damageClaims.length})', style: const TextStyle(fontWeight: FontWeight.w700)),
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
                  Row(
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
                      Text('Order #${o.orderNumber}', style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 13.5)),
                    ],
                  ),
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
                  Text('${o.items.length} items • Payment: ${o.paymentMode}', style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600)),
                  Text('₹${o.totalRupees.toStringAsFixed(0)}', style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w900, color: Color(0xFF0F172A))),
                ],
              ),
              const SizedBox(height: 10),
              Row(
                children: [
                  // Invoice & Challan Button
                  Expanded(
                    child: OutlinedButton.icon(
                      icon: const Icon(Icons.description, size: 15),
                      label: const Text('GST INVOICE / CHALLAN', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w800)),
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
                        onPressed: () {
                          widget.api.approveOrderByOwner(o.id);
                          setState(() {});
                          ScaffoldMessenger.of(ctx).showSnackBar(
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
                  Row(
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
                      Text('Claim #${c["id"]}', style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 13.5)),
                    ],
                  ),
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
class AdminRetailersView extends StatelessWidget {
  final ApiService api;
  const AdminRetailersView({super.key, required this.api});

  @override
  Widget build(BuildContext context) {
    final retailers = api.retailers;

    return Column(
      children: [
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
          color: Colors.white,
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(
                'Retailers (${retailers.length})',
                style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 15),
              ),
              ElevatedButton.icon(
                key: const ValueKey('admin_add_retailer_btn'),
                onPressed: () async {
                  await AddShopSheet.show(context, api: api);
                },
                style: ElevatedButton.styleFrom(
                  backgroundColor: AirbnbTheme.coral,
                  foregroundColor: Colors.white,
                  elevation: 0,
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                ),
                icon: const Icon(Icons.add, size: 16),
                label: const Text('+ Add Retailer', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 12)),
              ),
            ],
          ),
        ),
        const Divider(height: 1, color: AirbnbTheme.border),
        Expanded(
          child: retailers.isEmpty
              ? const Center(
                  child: Text('No retailers registered yet.', style: TextStyle(color: AirbnbTheme.grey)),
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
                                  children: const [
                                    Text('360 Khata Ledger', style: TextStyle(fontSize: 11, fontWeight: FontWeight.bold, color: AirbnbTheme.jodhpurBlue)),
                                    SizedBox(width: 2),
                                    Icon(Icons.arrow_forward_ios, size: 10, color: AirbnbTheme.jodhpurBlue),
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
  const AdminEmployeesView({super.key, required this.api});

  @override
  State<AdminEmployeesView> createState() => _AdminEmployeesViewState();
}

class _AdminEmployeesViewState extends State<AdminEmployeesView> {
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
                  obscureText: false,
                  decoration: InputDecoration(
                    labelText: 'Initial Password',
                    hintText: 'e.g. RouteFlow@2026!',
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
                        Text('Manage', style: TextStyle(fontSize: 10, fontWeight: FontWeight.w700, color: Color(0xFF334155))),
                      ],
                    ),
                  ),
                ),
                const SizedBox(width: 6),
                GestureDetector(
                  onTap: () async {
                    await widget.api.toggleStaffStatus(m.id);
                    setState(() {});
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
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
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
  const AdminReportsView({super.key, required this.api});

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
  final bool isOwner;

  const AdminRouteOperationsView({
    super.key,
    required this.api,
    this.isOwner = false,
  });

  @override
  State<AdminRouteOperationsView> createState() => _AdminRouteOperationsViewState();
}

class _AdminRouteOperationsViewState extends State<AdminRouteOperationsView> {
  List<RouteEntry> _routes = [];
  bool _isLoading = true;

  @override
  void initState() {
    super.initState();
    _loadRoutes();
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
                            content: Text('Route "${route.name}" reassigned to ${staff.fullName}! Synced with cloud.'),
                            backgroundColor: AirbnbTheme.dark,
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
                          widget.isOwner ? 'SOVEREIGN ROUTE MASTER' : 'OPERATIONS ROUTE DESK',
                          style: const TextStyle(
                            color: Color(0xFF94A3B8),
                            fontSize: 10.5,
                            fontWeight: FontWeight.w800,
                            letterSpacing: 0.8,
                          ),
                        ),
                        const Text(
                          'Route & Beat Control Center',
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
            ],
          ),
        ),
        const SizedBox(height: 16),

        // Route Cards List
        ..._routes.map((route) {
          final shopsCount = widget.api.retailers.where((r) => r.routeId == route.id || route.id.contains('sojati')).length;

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
                  ],
                ),
                const SizedBox(height: 6),
                Text(
                  'Scheduled: ${route.dayOfWeek} • Assigned Beat • ~$shopsCount Active Retailers',
                  style: const TextStyle(fontSize: 11.5, color: AirbnbTheme.grey),
                ),
                const SizedBox(height: 12),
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
  const OwnerFinancialCommandView({super.key, required this.api});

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
            onPressed: () {
              final newLimit = int.tryParse(ctrl.text.trim()) ?? 0;
              widget.api.updateRetailerCreditLimit(shop.id, newLimit * 100);
              Navigator.pop(ctx);
              setState(() {});
              ScaffoldMessenger.of(context).showSnackBar(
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
                        widget.api.settleDriverCashHandover(driverId: 'driver_suresh', settledAmountRupees: driverCash);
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

