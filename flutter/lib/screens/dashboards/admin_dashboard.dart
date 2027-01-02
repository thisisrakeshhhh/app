import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../../services/api_service.dart';
import '../../services/sync_worker.dart';
import '../../theme/airbnb_theme.dart';
import '../views/add_shop_sheet.dart';
import '../views/admin_fleet_map_view.dart';
import '../views/sync_status_view.dart';
import '../../widgets/live_team_dispatch_card.dart';

/// Distributor Admin Landing Dashboard.
/// Displays executive financial overview, CBIC GST breakdown, driver cash vs retailer udhaar,
/// godown inventory totals, and management navigation shortcuts.
class AdminDashboard extends StatelessWidget {
  final ApiService api;
  final Function(int targetTab) onNavigateTab;
  final SyncWorker? syncWorker;
  final bool isAdminOnly;
  final bool phase1ShopsRoutesOnly;
  final Future<String?> Function()? tokenProvider;

  const AdminDashboard({
    super.key,
    required this.api,
    required this.onNavigateTab,
    this.syncWorker,
    this.isAdminOnly = false,
    this.phase1ShopsRoutesOnly = false,
    this.tokenProvider,
  });

  @override
  Widget build(BuildContext context) {
    final totalDeliveredSales = api.totalDeliveredSalesRupees;
    final totalGst = api.totalGstCollectedRupees;
    final cgst = totalGst / 2;
    final sgst = totalGst / 2;
    final driverCash = api.driverCashCustodyRupees;
    final totalUdhaar = api.totalUdhaarRupees;
    final godownBoxes = api.totalGodownBoxes;
    final carBoxes = api.totalCarBoxes;
    final totalOrders = api.orders.length;
    final totalRetailers = api.retailers.length;

    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (kDebugMode && api.retailers.isEmpty && api.products.isEmpty)
            Container(
              margin: const EdgeInsets.only(bottom: 16),
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                color: const Color(0xFFEFF6FF),
                borderRadius: BorderRadius.circular(16),
                border: Border.all(color: const Color(0xFFBFDBFE)),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: const [
                      Icon(Icons.storefront, color: Color(0xFF1E40AF)),
                      SizedBox(width: 8),
                      Text(
                        'Fresh Installation — Database Empty',
                        style: TextStyle(fontWeight: FontWeight.bold, color: Color(0xFF1E40AF), fontSize: 14),
                      ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  const Text(
                    'No products or retailers loaded yet. Start adding shops and inward stock from the server.',
                    style: TextStyle(fontSize: 12, color: Color(0xFF1E293B)),
                  ),
                  if (kDebugMode) ...[
                    const SizedBox(height: 12),
                    ElevatedButton.icon(
                      onPressed: () => api.loadDemoData(),
                      icon: const Icon(Icons.download, size: 18),
                      label: const Text('Load Demo Shops & Products'),
                      style: ElevatedButton.styleFrom(
                        backgroundColor: const Color(0xFF1E40AF),
                        foregroundColor: Colors.white,
                      ),
                    ),
                  ],
                ],
              ),
            ),

          // 1. EXECUTIVE / OPERATIONS BANNER
          Container(
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              gradient: LinearGradient(
                colors: isAdminOnly
                    ? [const Color(0xFF1E293B), const Color(0xFF334155)]
                    : [const Color(0xFF3B1E54), const Color(0xFF5B1A8A)],
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
              ),
              borderRadius: BorderRadius.circular(18),
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withValues(alpha: 0.12),
                  blurRadius: 10,
                  offset: const Offset(0, 4),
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
                              color: Colors.white.withValues(alpha: 0.2),
                              borderRadius: BorderRadius.circular(8),
                            ),
                            child: Icon(
                              isAdminOnly ? Icons.alt_route : Icons.admin_panel_settings_rounded,
                              color: Colors.white,
                              size: 16,
                            ),
                          ),
                          const SizedBox(width: 8),
                          Flexible(
                            child: Text(
                              isAdminOnly
                                  ? 'OPERATIONS & DISPATCH DESK'
                                  : 'OWNER COMMAND CENTER',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                color: Color(0xFFD6C0B3),
                                fontSize: 10.5,
                                fontWeight: FontWeight.w800,
                                letterSpacing: 0.8,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 8),
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                      decoration: BoxDecoration(
                        color: Colors.white.withValues(alpha: 0.18),
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: Text(
                        isAdminOnly ? 'Dispatcher' : 'Sovereign',
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 10.5,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                Text(
                  isAdminOnly ? 'Daily Field & Dispatch Logistics' : 'Jodhpur Central Depot',
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 20,
                    fontWeight: FontWeight.w800,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  isAdminOnly
                      ? 'Assign staff roles & routes (max 2), approve orders, track delivery'
                      : 'Full Business Control • Cash, Schemes, Staff & Live Tracking',
                  style: const TextStyle(
                    color: Color(0xFFEAD8C0),
                    fontSize: 12,
                    fontWeight: FontWeight.w500,
                  ),
                ),
              ],
            ),
          ),

          const SizedBox(height: 14),

          // ROLE-SPECIFIC QUICK OPERATIONS ACTION BAR
          if (isAdminOnly) ...[
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                children: [
                  _buildQuickActionChip(
                    icon: Icons.alt_route,
                    color: const Color(0xFF0284C7),
                    label: 'Change / Reorder Route',
                    onTap: () => onNavigateTab(1),
                  ),
                  if (!phase1ShopsRoutesOnly) ...[
                    const SizedBox(width: 8),
                    _buildQuickActionChip(
                      icon: Icons.check_circle_outline,
                      color: const Color(0xFF10B981),
                      label: 'Approve Orders',
                      onTap: () => onNavigateTab(2),
                    ),
                    const SizedBox(width: 8),
                    _buildQuickActionChip(
                      icon: Icons.local_shipping_outlined,
                      color: const Color(0xFF6C5CE7),
                      label: 'Assign Delivery Van',
                      onTap: () => onNavigateTab(2),
                    ),
                  ],
                  if (!phase1ShopsRoutesOnly) ...[
                    const SizedBox(width: 8),
                    _buildQuickActionChip(
                      icon: Icons.people_outline,
                      color: AirbnbTheme.coral,
                      label: 'Staff & Shifts',
                      onTap: () => onNavigateTab(5),
                    ),
                  ],
                  const SizedBox(width: 8),
                  _buildQuickActionChip(
                    icon: Icons.add_road,
                    color: const Color(0xFF059669),
                    label: '+ Add Vehicle',
                    onTap: () => _showAddVehicleDialog(context),
                  ),
                ],
              ),
            ),
          ] else ...[
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                children: [
                  if (!phase1ShopsRoutesOnly) ...[
                    _buildQuickActionChip(
                      icon: Icons.account_balance_wallet,
                      color: const Color(0xFF059669),
                      label: 'Cash Vault',
                      onTap: () => onNavigateTab(4),
                    ),
                    const SizedBox(width: 8),
                    _buildQuickActionChip(
                      icon: Icons.local_offer,
                      color: const Color(0xFFBE185D),
                      label: 'Offers & Schemes',
                      onTap: () => onNavigateTab(3),
                    ),
                    const SizedBox(width: 8),
                  ],
                  _buildQuickActionChip(
                    icon: Icons.alt_route,
                    color: const Color(0xFF0284C7),
                    label: 'Manage Routes',
                    onTap: () => onNavigateTab(1),
                  ),
                  if (!phase1ShopsRoutesOnly) ...[
                    const SizedBox(width: 8),
                    _buildQuickActionChip(
                      icon: Icons.credit_score,
                      color: const Color(0xFFD97706),
                      label: 'Sovereign Credit Limits',
                      onTap: () => onNavigateTab(4),
                    ),
                  ],
                  const SizedBox(width: 8),
                  _buildQuickActionChip(
                    icon: Icons.local_shipping_rounded,
                    color: const Color(0xFF2563EB),
                    label: '+ Add Vehicle',
                    onTap: () => _showAddVehicleDialog(context),
                  ),
                ],
              ),
            ),
          ],

          if (tokenProvider != null) ...[
            const SizedBox(height: 16),
            LiveTeamDispatchCard(
              baseUrl: api.cloudflareUrl,
              tokenProvider: tokenProvider!,
            ),
          ],

          const SizedBox(height: 16),

          // 2. LIVE FLEET & DISPATCH RADAR MAP (Interactive Google Maps for Admin & Owner)
          AdminFleetMapView(
            api: api,
            isOwner: !isAdminOnly,
            height: 320,
            phase1ShopsRoutesOnly: phase1ShopsRoutesOnly,
          ),

          const SizedBox(height: 16),

          // 3. FINANCIAL OVERVIEW: DELIVERED TURNOVER & GST (OWNER ONLY)
          if (!isAdminOnly && !phase1ShopsRoutesOnly) ...[
          Container(
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(16),
              border: Border.all(color: AirbnbTheme.border),
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withValues(alpha: 0.02),
                  blurRadius: 8,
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
                    const Expanded(
                      child: Text(
                        'Delivered Sales Turnover (Delivered Orders)',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(fontSize: 12, color: AirbnbTheme.grey, fontWeight: FontWeight.w600),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                      decoration: BoxDecoration(
                        color: const Color(0xFFFFF3CD),
                        borderRadius: BorderRadius.circular(6),
                      ),
                      child: const Text(
                        'ESTIMATE ONLY',
                        style: TextStyle(fontSize: 9.5, fontWeight: FontWeight.w800, color: Color(0xFF856404)),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 6),
                Text(
                  '₹${totalDeliveredSales.toStringAsFixed(2)}',
                  style: const TextStyle(
                    fontSize: 24,
                    fontWeight: FontWeight.w900,
                    color: AirbnbTheme.dark,
                  ),
                ),
                const Divider(height: 20),
                Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Text('CGST (Est.)', maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 11, color: AirbnbTheme.grey)),
                          const SizedBox(height: 2),
                          Text('₹${cgst.toStringAsFixed(2)}', style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: AirbnbTheme.dark)),
                        ],
                      ),
                    ),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.center,
                        children: [
                          const Text('SGST (Est.)', maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 11, color: AirbnbTheme.grey)),
                          const SizedBox(height: 2),
                          Text('₹${sgst.toStringAsFixed(2)}', style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: AirbnbTheme.dark)),
                        ],
                      ),
                    ),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.end,
                        children: [
                          const Text('Total GST', maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 11, color: AirbnbTheme.grey)),
                          const SizedBox(height: 2),
                          Text('₹${totalGst.toStringAsFixed(2)}', style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w800, color: Color(0xFF6C5CE7))),
                        ],
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                const Text(
                  '* Note: Illustrative estimate assuming standard rate. Product-level HSN tax brackets and interstate IGST are not computed in this client preview.',
                  style: TextStyle(fontSize: 9.5, color: AirbnbTheme.grey, fontStyle: FontStyle.italic),
                ),
              ],
            ),
          ),

          const SizedBox(height: 12),

          // 3. CASH CUSTODY VS RETAILER UDHAAR
          Row(
            children: [
              Expanded(
                child: _buildMetricCard(
                  title: 'Cash With Drivers',
                  value: '₹${driverCash.toStringAsFixed(0)}',
                  subtitle: 'Held by delivery driver',
                  color: AirbnbTheme.success,
                  icon: Icons.payments,
                  onTap: () => onNavigateTab(5),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: _buildMetricCard(
                  title: 'Retailer Udhaar',
                  value: '₹${totalUdhaar.toStringAsFixed(0)}',
                  subtitle: '$totalRetailers Khata Accounts',
                  color: AirbnbTheme.coral,
                  icon: Icons.receipt_long,
                  onTap: () => onNavigateTab(3),
                ),
              ),
            ],
          ),
          ],

          const SizedBox(height: 12),

          // 4. INVENTORY ALLOCATION CARD
          Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: AirbnbTheme.cardBg,
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: AirbnbTheme.border),
            ),
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    children: [
                      const Text(
                        'Central Godown Stock',
                        textAlign: TextAlign.center,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(fontSize: 11, color: AirbnbTheme.grey),
                      ),
                      const SizedBox(height: 4),
                      Text('$godownBoxes Petis', style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800, color: AirbnbTheme.dark)),
                      const SizedBox(height: 2),
                      const Text(
                        'Basni Industrial Area',
                        textAlign: TextAlign.center,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(fontSize: 10, color: AirbnbTheme.grey),
                      ),
                    ],
                  ),
                ),
                Container(width: 1, height: 36, color: AirbnbTheme.border, margin: const EdgeInsets.symmetric(horizontal: 8)),
                Expanded(
                  child: Column(
                    children: [
                      Text(
                        'Active Van Stock (${api.carNumber})',
                        textAlign: TextAlign.center,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontSize: 11, color: AirbnbTheme.grey),
                      ),
                      const SizedBox(height: 4),
                      Text('$carBoxes Petis', style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800, color: AirbnbTheme.jodhpurBlue)),
                      const SizedBox(height: 2),
                      const Text(
                        'Field Delivery Stock',
                        textAlign: TextAlign.center,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(fontSize: 10, color: AirbnbTheme.grey),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),

          const SizedBox(height: 16),

          // 4.1 OWNER APPROVALS INBOX (local-only in current milestone; hidden in Phase 1)
          if (!phase1ShopsRoutesOnly)
            Container(
              key: const ValueKey('owner_approvals_inbox'),
            margin: const EdgeInsets.only(bottom: 16),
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
                  children: [
                    const Icon(Icons.verified_user_outlined, color: Color(0xFF6C5CE7), size: 20),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        'Approvals Inbox (${api.pendingShopApprovals.length})',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 14),
                      ),
                    ),
                    if (api.pendingShopApprovals.isNotEmpty) ...[
                      const SizedBox(width: 6),
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                        decoration: BoxDecoration(color: Colors.amber.shade100, borderRadius: BorderRadius.circular(6)),
                        child: Text(
                          'Action Required',
                          style: TextStyle(fontSize: 10, fontWeight: FontWeight.bold, color: Colors.amber.shade900),
                        ),
                      ),
                    ],
                  ],
                ),
                const SizedBox(height: 10),
                if (api.pendingShopApprovals.isEmpty)
                  const Text('All shops, credit limits, and discounts are approved.', style: TextStyle(fontSize: 12, color: AirbnbTheme.grey))
                else
                  ...api.pendingShopApprovals.map((shop) => Container(
                    margin: const EdgeInsets.only(bottom: 8),
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: AirbnbTheme.lightGrey,
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(shop.name, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13)),
                              Text('${shop.ownerName} • ${shop.area} • Class: ${shop.classType}', style: const TextStyle(fontSize: 11, color: AirbnbTheme.grey)),
                            ],
                          ),
                        ),
                        ElevatedButton(
                          onPressed: () => api.approveNewShop(
                            retailerId: shop.id,
                            approvedClass: 'B',
                            approvedCreditLimitPaise: 2000000,
                          ),
                          style: ElevatedButton.styleFrom(
                            backgroundColor: AirbnbTheme.coral,
                            foregroundColor: Colors.white,
                            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                            minimumSize: const Size(60, 28),
                          ),
                          child: const Text('Approve', style: TextStyle(fontSize: 11, fontWeight: FontWeight.bold)),
                        ),
                      ],
                    ),
                  )),
              ],
            ),
          ),

          // 4.2 FIELD SALESPERSON PERFORMANCE CARDS
          Container(
            key: const ValueKey('owner_salesperson_cards'),
            margin: const EdgeInsets.only(bottom: 16),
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
                  'Salesperson Live Beat Performance',
                  style: TextStyle(fontWeight: FontWeight.w800, fontSize: 14),
                ),
                const SizedBox(height: 10),
                ...api.getSalespersonPerformances().map((sp) => Container(
                  margin: const EdgeInsets.only(bottom: 8),
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: AirbnbTheme.lightGrey,
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Row(
                    children: [
                      const CircleAvatar(
                        radius: 16,
                        backgroundColor: Color(0xFFE0E7FF),
                        child: Icon(Icons.person, size: 18, color: Color(0xFF3730A3)),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(sp.name, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13)),
                            Text(sp.beat, style: const TextStyle(fontSize: 10.5, color: AirbnbTheme.grey), maxLines: 1, overflow: TextOverflow.ellipsis),
                          ],
                        ),
                      ),
                      Column(
                        crossAxisAlignment: CrossAxisAlignment.end,
                        children: [
                          Text('₹${sp.totalOrderValueRupees.toStringAsFixed(0)}', style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 13, color: AirbnbTheme.coral)),
                          Text('${sp.visitedShops}/${sp.totalShops} shops', style: const TextStyle(fontSize: 10, color: AirbnbTheme.grey)),
                        ],
                      ),
                    ],
                  ),
                )),
              ],
            ),
          ),

          // 4.3 INACTIVE SHOPS ALERT (>15 Days No Order)
          Container(
            key: const ValueKey('owner_inactive_shops_alert'),
            margin: const EdgeInsets.only(bottom: 16),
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
                  children: [
                    const Icon(Icons.phone_missed, color: Colors.orange, size: 18),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        'Inactive Shops (${api.getInactiveShops(daysThreshold: 15).length})',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 14),
                      ),
                    ),
                    const SizedBox(width: 6),
                    Text(
                      'No order > 15 days',
                      style: TextStyle(fontSize: 10.5, color: Colors.grey.shade600),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                ...api.getInactiveShops(daysThreshold: 15).take(3).map((s) => Container(
                  margin: const EdgeInsets.only(bottom: 6),
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                  decoration: BoxDecoration(
                    color: Colors.orange.shade50.withValues(alpha: 0.5),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Expanded(
                        child: Text('${s.name} (${s.ownerName})', style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600)),
                      ),
                      IconButton(
                        padding: EdgeInsets.zero,
                        constraints: const BoxConstraints(minWidth: 36, minHeight: 36),
                        icon: const Icon(Icons.call, size: 18, color: Colors.green),
                        onPressed: () async {
                          final raw = s.phone.trim();
                          if (raw.isEmpty) {
                            ScaffoldMessenger.of(context).showSnackBar(
                              const SnackBar(content: Text('No phone number saved for this shop')),
                            );
                            return;
                          }
                          await Clipboard.setData(ClipboardData(text: raw));
                          if (context.mounted) {
                            ScaffoldMessenger.of(context).showSnackBar(
                              SnackBar(content: Text('Copied phone number: $raw')),
                            );
                          }
                        },
                        tooltip: 'Copy Phone Number',
                      ),
                    ],
                  ),
                )),
              ],
            ),
          ),

          // 5. QUICK ADMIN NAVIGATION SHORTCUTS
          Row(
            children: [
              const Expanded(
                child: Text(
                  'Distributor Management',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w800,
                    color: AirbnbTheme.dark,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              ElevatedButton.icon(
                key: const ValueKey('admin_home_add_shop_btn'),
                onPressed: () => AddShopSheet.show(context, api: api),
                icon: const Icon(Icons.add_business_rounded, size: 15),
                label: const Text('+ Add Shop', style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w800)),
                style: ElevatedButton.styleFrom(
                  backgroundColor: AirbnbTheme.coral,
                  foregroundColor: Colors.white,
                  elevation: 0,
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              if (!phase1ShopsRoutesOnly) ...[
                Expanded(
                  child: _buildActionBtn(
                    icon: Icons.shopping_bag_outlined,
                    label: 'Orders ($totalOrders)',
                    color: AirbnbTheme.coral,
                    onTap: () => onNavigateTab(2),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: _buildActionBtn(
                    icon: Icons.inventory_2_outlined,
                    label: 'Products (${api.products.length})',
                    color: AirbnbTheme.jodhpurBlue,
                    onTap: () => onNavigateTab(isAdminOnly ? 3 : 7),
                  ),
                ),
                const SizedBox(width: 8),
              ],
              Expanded(
                child: _buildActionBtn(
                  icon: Icons.store_outlined,
                  label: 'Retailers ($totalRetailers)',
                  color: const Color(0xFF6C5CE7),
                  onTap: () => onNavigateTab(isAdminOnly ? 4 : 5),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: _buildActionBtn(
                  icon: (isAdminOnly || phase1ShopsRoutesOnly) ? Icons.alt_route_rounded : Icons.assessment_outlined,
                  label: (isAdminOnly || phase1ShopsRoutesOnly) ? 'Routes' : 'GST Reports',
                  color: AirbnbTheme.success,
                  onTap: () => onNavigateTab((isAdminOnly || phase1ShopsRoutesOnly) ? 1 : 8),
                ),
              ),
            ],
          ),

          const SizedBox(height: 20),

          // 6. CLOUDFLARE EDGE & AUDIT BANNER (Tap to view Honest Sync Status Screen)
          InkWell(
            onTap: () {
              Navigator.push(
                context,
                MaterialPageRoute(
                  builder: (_) => SyncStatusView(api: api, syncWorker: syncWorker),
                ),
              );
            },
            borderRadius: BorderRadius.circular(14),
            child: Container(
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: const Color(0xFFF8FAFC),
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: const Color(0xFFE2E8F0)),
              ),
              child: Row(
                children: [
                  Container(
                    padding: const EdgeInsets.all(8),
                    decoration: BoxDecoration(
                      color: const Color(0xFFFFF3E0),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: const Icon(Icons.cloud_done, color: Color(0xFFF57C00), size: 22),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: const [
                        Text(
                          'RouteFlow Office Cloud & Sync',
                          style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: AirbnbTheme.dark),
                        ),
                        SizedBox(height: 2),
                        Text(
                          'Saved Offline • Tap to sync with server',
                          style: TextStyle(fontSize: 11, color: AirbnbTheme.grey),
                        ),
                      ],
                    ),
                  ),
                  const Icon(Icons.arrow_forward_ios, size: 14, color: AirbnbTheme.grey),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildMetricCard({
    required String title,
    required String value,
    required String subtitle,
    required Color color,
    required IconData icon,
    required VoidCallback onTap,
  }) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(16),
      child: Container(
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: AirbnbTheme.border),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 11, color: AirbnbTheme.grey, fontWeight: FontWeight.w600),
                  ),
                ),
                const SizedBox(width: 6),
                Icon(icon, color: color, size: 16),
              ],
            ),
            const SizedBox(height: 8),
            Text(value, style: TextStyle(fontSize: 18, fontWeight: FontWeight.w900, color: color)),
            const SizedBox(height: 2),
            Text(subtitle, style: const TextStyle(fontSize: 10.5, color: AirbnbTheme.grey)),
          ],
        ),
      ),
    );
  }

  Widget _buildActionBtn({
    required IconData icon,
    required String label,
    required Color color,
    required VoidCallback onTap,
  }) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(12),
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 12),
        decoration: BoxDecoration(
          color: color.withValues(alpha: 0.08),
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: color.withValues(alpha: 0.2)),
        ),
        child: Column(
          children: [
            Icon(icon, color: color, size: 20),
            const SizedBox(height: 4),
            Text(
              label,
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 10, fontWeight: FontWeight.w700, color: color),
            ),
          ],
        ),
      ),
    );
  }

  void _showAddVehicleDialog(BuildContext context) {
    final numCtrl = TextEditingController();
    final modelCtrl = TextEditingController();
    final driverCtrl = TextEditingController();
    final phoneCtrl = TextEditingController();
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Add New Delivery Vehicle', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800)),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                controller: numCtrl,
                textCapitalization: TextCapitalization.characters,
                decoration: const InputDecoration(
                  labelText: 'Vehicle / Car No. *',
                  hintText: 'e.g. RJ-19-GC-5510',
                  border: OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: modelCtrl,
                decoration: const InputDecoration(
                  labelText: 'Car / Vehicle Name *',
                  hintText: 'e.g. Tata Ace Gold / Bolero Pickup',
                  border: OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: driverCtrl,
                decoration: const InputDecoration(
                  labelText: 'Driver Name *',
                  hintText: 'e.g. Suresh Yadav',
                  border: OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: phoneCtrl,
                keyboardType: TextInputType.phone,
                decoration: const InputDecoration(
                  labelText: 'Driver Phone',
                  hintText: '+91 98290 XXXXX',
                  border: OutlineInputBorder(),
                ),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
          ElevatedButton(
            onPressed: () {
              if (numCtrl.text.trim().isEmpty || modelCtrl.text.trim().isEmpty) return;
              api.addDeliveryTruck(
                vehicleNumber: numCtrl.text.trim(),
                vehicleModel: modelCtrl.text.trim(),
                driverName: driverCtrl.text.trim(),
                driverPhone: phoneCtrl.text.trim(),
              );
              Navigator.pop(ctx);
              ScaffoldMessenger.of(context).showSnackBar(
                SnackBar(
                  content: Text('Vehicle ${numCtrl.text.trim().toUpperCase()} added to fleet!'),
                  backgroundColor: const Color(0xFF059669),
                ),
              );
            },
            style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFF059669), foregroundColor: Colors.white),
            child: const Text('Add Vehicle'),
          ),
        ],
      ),
    );
  }

  Widget _buildQuickActionChip({
    required IconData icon,
    required Color color,
    required String label,
    required VoidCallback onTap,
  }) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(10),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        decoration: BoxDecoration(
          color: color.withValues(alpha: 0.1),
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: color.withValues(alpha: 0.3)),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 16, color: color),
            const SizedBox(width: 6),
            Text(
              label,
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w700,
                color: color,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
