import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import '../domain/auth/auth_models.dart';
import '../domain/auth/role_routing.dart';
import '../models/models.dart';
import '../services/api_service.dart';
import '../services/auth_service.dart';
import '../services/live_location_service.dart';
import '../services/sync_worker.dart';
import '../theme/airbnb_theme.dart';
import 'dashboards/admin_dashboard.dart';
import 'dashboards/delivery_dashboard.dart';
import 'dashboards/role_blocked_view.dart';
import 'dashboards/sales_dashboard.dart';
import 'dashboards/warehouse_dashboard.dart';
import 'organization_select_view.dart';
import '../features/sales/routing/device_location_helper.dart';
import '../features/sales/screens/sales_earn_view.dart';
import '../features/sales/screens/sales_more_view.dart';
import '../features/sales/screens/sales_shell.dart';
import '../features/sales/widgets/sales_language_picker.dart';
import '../l10n/app_strings.dart';
import 'views/admin_subviews.dart';
import 'views/planned_routes_map_view.dart';
import 'views/role_manager_view.dart';
import 'views/van_day_screen.dart';
import 'views/delivery_subviews.dart';
import 'views/sales_subviews.dart';
import 'views/warehouse_subviews.dart';

/// Server-Authoritative Role-Based Shell.
/// Inspects the authenticated user session, resolves the canonical role,
/// mounts the role-specific landing dashboard, and renders role-specific navigation tabs.
/// Fails closed (mounts RoleBlockedView) for unknown or unsupported roles.
class RoleShell extends StatefulWidget {
  final ApiService api;
  final AuthService? authService;
  final SyncWorker? syncWorker;
  final bool? salesV2Enabled;
  final bool? phase1ShopsRoutesOnly;

  const RoleShell({
    super.key,
    required this.api,
    this.authService,
    this.syncWorker,
    this.salesV2Enabled,
    this.phase1ShopsRoutesOnly,
  });

  static const bool envPhase1ShopsRoutesOnly = bool.fromEnvironment(
    'PHASE1_SHOPS_ROUTES_ONLY',
    defaultValue: false,
  );

  @override
  State<RoleShell> createState() => _RoleShellState();
}

class _RoleShellState extends State<RoleShell> {
  int _currentTabIndex = 0;
  CanonicalRole? _lastRole;
  final Map<String, Widget> _cachedTabs = {};

  bool get isSalesV2 => widget.salesV2Enabled ?? widget.api.salesV2Enabled;
  bool get phase1Mode =>
      widget.phase1ShopsRoutesOnly ?? RoleShell.envPhase1ShopsRoutesOnly;

  @override
  void initState() {
    super.initState();
    _syncRole();
    _syncLiveLocationTracking();
    widget.syncWorker?.addListener(_onSyncStateChanged);
  }

  @override
  void dispose() {
    widget.syncWorker?.removeListener(_onSyncStateChanged);
    LiveLocationService.instance.stopTracking();
    super.dispose();
  }

  void _syncLiveLocationTracking() {
    final auth = widget.authService;
    if (auth == null || !auth.isAuthenticated) {
      LiveLocationService.instance.stopTracking();
      return;
    }
    LiveLocationService.instance.startTracking(
      baseUrl: widget.api.cloudflareUrl,
      tokenProvider: () => auth.getValidAccessToken(),
      userId: auth.session?.userId,
      role: auth.currentRole,
    );
    // Ask for GPS at most once per session for field roles (never asks if already ON).
    if (LiveLocationService.isTrackedRole(auth.currentRole)) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) {
          DeviceLocationHelper.promptOnceIfNeeded(context);
        }
      });
    }
  }

  void _onSyncStateChanged() {
    if (mounted) setState(() {});
  }

  @override
  void didUpdateWidget(covariant RoleShell oldWidget) {
    super.didUpdateWidget(oldWidget);
    _syncRole();
  }

  void _syncRole() {
    final roleStr = widget.authService?.session?.activeRole;
    final canonicalRole = CanonicalRole.fromString(roleStr);

    if (canonicalRole != _lastRole) {
      _lastRole = canonicalRole;
      _currentTabIndex = 0; // Reset to landing dashboard on role change
      _cachedTabs.clear();
    }

    // Synchronize legacy AppRole in ApiService for backward compatibility
    if (canonicalRole == CanonicalRole.warehouse) {
      widget.api.switchRole(AppRole.inventory);
    } else if (canonicalRole == CanonicalRole.delivery) {
      widget.api.switchRole(AppRole.logistics);
    } else if (canonicalRole == CanonicalRole.sales) {
      widget.api.switchRole(AppRole.sales);
    }
  }

  void _showAccountantSheet() {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) {
        return Container(
          decoration: const BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
          ),
          padding: const EdgeInsets.fromLTRB(20, 14, 20, 30),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Center(
                child: Container(
                  width: 44,
                  height: 5,
                  decoration: BoxDecoration(
                    color: AirbnbTheme.border,
                    borderRadius: BorderRadius.circular(10),
                  ),
                ),
              ),
              const SizedBox(height: 18),
              Row(
                children: [
                  Container(
                    padding: const EdgeInsets.all(8),
                    decoration: BoxDecoration(
                      color: const Color(0xFF6C5CE7).withValues(alpha: 0.12),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: const Icon(Icons.account_balance, color: Color(0xFF6C5CE7), size: 22),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: const [
                        Text(
                          'Accountant & GST Summary',
                          style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800, color: AirbnbTheme.dark),
                        ),
                        Text(
                          'Provisional Ledger & Tax Invoices',
                          style: TextStyle(fontSize: 11, color: AirbnbTheme.grey),
                        ),
                      ],
                    ),
                  ),
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                    decoration: BoxDecoration(
                      color: const Color(0xFFFFF3CD),
                      borderRadius: BorderRadius.circular(6),
                    ),
                    child: const Text('ESTIMATE', style: TextStyle(fontSize: 10, fontWeight: FontWeight.w700, color: Color(0xFF856404))),
                  ),
                ],
              ),
              const SizedBox(height: 20),

              // GST Breakdown Card
              Container(
                padding: const EdgeInsets.all(16),
                decoration: BoxDecoration(
                  color: AirbnbTheme.cardBg,
                  borderRadius: BorderRadius.circular(16),
                  border: Border.all(color: AirbnbTheme.border),
                ),
                child: Column(
                  children: [
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        const Text('Delivered Sales Turnover', style: TextStyle(fontSize: 13, color: AirbnbTheme.grey)),
                        Text('₹${widget.api.totalDeliveredSalesRupees.toStringAsFixed(2)}', style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w800, color: AirbnbTheme.dark)),
                      ],
                    ),
                    const Divider(height: 20),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        const Text('Central GST (CGST @ 6-9%)', style: TextStyle(fontSize: 12, color: AirbnbTheme.dark)),
                        Text('₹${(widget.api.totalGstCollectedRupees / 2).toStringAsFixed(2)}', style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: AirbnbTheme.dark)),
                      ],
                    ),
                    const SizedBox(height: 6),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        const Text('State GST (SGST @ 6-9%)', style: TextStyle(fontSize: 12, color: AirbnbTheme.dark)),
                        Text('₹${(widget.api.totalGstCollectedRupees / 2).toStringAsFixed(2)}', style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: AirbnbTheme.dark)),
                      ],
                    ),
                    const SizedBox(height: 6),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        const Text('Total GST Collected', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: Color(0xFF6C5CE7))),
                        Text('₹${widget.api.totalGstCollectedRupees.toStringAsFixed(2)}', style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w800, color: Color(0xFF6C5CE7))),
                      ],
                    ),
                  ],
                ),
              ),

              const SizedBox(height: 14),

              // Cash vs Udhaar Metrics
              Row(
                children: [
                  Expanded(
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
                          const Text('Van Cash Custody', style: TextStyle(fontSize: 11, color: AirbnbTheme.grey)),
                          const SizedBox(height: 4),
                          Text('₹${widget.api.driverCashCustodyRupees.toStringAsFixed(0)}', style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w800, color: AirbnbTheme.success)),
                          const SizedBox(height: 2),
                          const Text('Held by Driver', style: TextStyle(fontSize: 10, color: AirbnbTheme.grey)),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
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
                          const Text('Retailer Udhaar', style: TextStyle(fontSize: 11, color: AirbnbTheme.grey)),
                          const SizedBox(height: 4),
                          Text('₹${widget.api.totalUdhaarRupees.toStringAsFixed(0)}', style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w800, color: AirbnbTheme.coral)),
                          const SizedBox(height: 2),
                          const Text('Outstanding Khata', style: TextStyle(fontSize: 10, color: AirbnbTheme.grey)),
                        ],
                      ),
                    ),
                  ),
                ],
              ),

              const SizedBox(height: 18),
              SizedBox(
                width: double.infinity,
                child: ElevatedButton.icon(
                  onPressed: () => Navigator.pop(ctx),
                  icon: const Icon(Icons.check, size: 18),
                  label: const Text('Back to Operations'),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: AirbnbTheme.dark,
                    foregroundColor: Colors.white,
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                    padding: const EdgeInsets.symmetric(vertical: 14),
                  ),
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  void _showRoleSwitchSheet() {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(20))),
      builder: (ctx) {
        return SafeArea(
          child: ConstrainedBox(
            constraints: BoxConstraints(maxHeight: MediaQuery.of(ctx).size.height * 0.85),
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                Center(
                  child: Container(
                    width: 36,
                    height: 4,
                    decoration: BoxDecoration(color: AirbnbTheme.border, borderRadius: BorderRadius.circular(2)),
                  ),
                ),
                const SizedBox(height: 12),
                const Text('Switch Active Role (भूमिका बदलें)', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800)),
                const SizedBox(height: 4),
                const Text('Instantly test how inventory & orders appear across roles:', style: TextStyle(fontSize: 11, color: AirbnbTheme.grey)),
                const SizedBox(height: 14),
                _buildRoleSwitchTile(
                  icon: Icons.warehouse_rounded,
                  color: AirbnbTheme.jodhpurBlue,
                  title: 'Warehouse & Godown Inventory',
                  subtitle: 'Manual Inward, SKU CRUD, Godown & Truck Stock',
                  roleString: 'WAREHOUSE',
                ),
                _buildRoleSwitchTile(
                  icon: Icons.point_of_sale_rounded,
                  color: AirbnbTheme.coral,
                  title: 'Sales Person (Field Beat)',
                  subtitle: 'Retailer visits, order booking, real-time Godown stock',
                  roleString: 'SALES',
                ),
                _buildRoleSwitchTile(
                  icon: Icons.local_shipping_rounded,
                  color: AirbnbTheme.success,
                  title: 'Delivery Logistics & Van',
                  subtitle: 'Trip dispatch, deliveries, and payment collection',
                  roleString: 'DELIVERY',
                ),
                _buildRoleSwitchTile(
                  icon: Icons.alt_route_rounded,
                  color: const Color(0xFF0284C7),
                  title: 'Distributor Admin (Operations Desk)',
                  subtitle: 'Dynamic Route Control, Reassign Reps, Dispatch Desk',
                  roleString: 'ADMIN',
                ),
                _buildRoleSwitchTile(
                  icon: Icons.alt_route_rounded,
                  color: const Color(0xFF0EA5E9),
                  title: 'Route Manager',
                  subtitle: 'Dedicated route CRUD, stop ordering & staff assignment only',
                  roleString: 'ROUTE_MANAGER',
                ),
                _buildRoleSwitchTile(
                  icon: Icons.shield_rounded,
                  color: const Color(0xFF6C5CE7),
                  title: 'Distributor Owner (Malik / Sovereign)',
                  subtitle: 'Cash Vault Settlement, Wholesale Schemes, Khata & Credit Limits',
                  roleString: 'OWNER',
                ),
                InkWell(
                  borderRadius: BorderRadius.circular(12),
                  onTap: () {
                    Navigator.pop(ctx);
                    Navigator.of(context).push(
                      MaterialPageRoute(
                        builder: (_) => RoleManagerView(
                          api: widget.api,
                          authService: widget.authService,
                        ),
                      ),
                    );
                  },
                  child: Container(
                    margin: const EdgeInsets.only(top: 6),
                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                    decoration: BoxDecoration(
                      color: const Color(0xFF0284C7).withValues(alpha: 0.08),
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: const Color(0xFF0284C7).withValues(alpha: 0.35)),
                    ),
                    child: Row(
                      children: [
                        Container(
                          width: 36,
                          height: 36,
                          decoration: BoxDecoration(
                            color: const Color(0xFF0284C7),
                            borderRadius: BorderRadius.circular(10),
                          ),
                          child: const Icon(Icons.badge_outlined, color: Colors.white, size: 20),
                        ),
                        const SizedBox(width: 12),
                        const Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                'Role Manager (CRUD)',
                                style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: Color(0xFF0F172A)),
                              ),
                              Text(
                                'View, create, edit, and delete organization roles',
                                style: TextStyle(fontSize: 11, color: Color(0xFF475569)),
                              ),
                            ],
                          ),
                        ),
                        const Icon(Icons.chevron_right_rounded, color: Color(0xFF0284C7)),
                      ],
                    ),
                  ),
                ),
                const Divider(height: 20),
                // Operating Territory Switcher
                Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: const Color(0xFFF1F5F9),
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: const Color(0xFFE2E8F0)),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          const Icon(Icons.location_city_rounded, size: 16, color: Color(0xFF0284C7)),
                          const SizedBox(width: 6),
                          const Text(
                            'OPERATING TERRITORY',
                            style: TextStyle(fontSize: 10, fontWeight: FontWeight.w900, color: Color(0xFF475569), letterSpacing: 0.5),
                          ),
                          const Spacer(),
                          Text(
                            widget.api.activeTerritoryShortName,
                            style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w800, color: Color(0xFF0284C7)),
                          ),
                        ],
                      ),
                      const SizedBox(height: 8),
                      Row(
                        children: [
                          Expanded(
                            child: OutlinedButton(
                              style: OutlinedButton.styleFrom(
                                padding: const EdgeInsets.symmetric(vertical: 8),
                                backgroundColor: widget.api.activeTerritory == 'all' ? const Color(0xFF0284C7) : Colors.white,
                                foregroundColor: widget.api.activeTerritory == 'all' ? Colors.white : const Color(0xFF334155),
                                side: BorderSide(
                                  color: widget.api.activeTerritory == 'all' ? const Color(0xFF0284C7) : const Color(0xFFCBD5E1),
                                ),
                                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                              ),
                              onPressed: () {
                                widget.api.setActiveTerritory('all', userExplicit: true);
                                Navigator.pop(ctx);
                                setState(() {});
                              },
                              child: const Text('🌐 All Areas', style: TextStyle(fontSize: 10.5, fontWeight: FontWeight.w700)),
                            ),
                          ),
                          const SizedBox(width: 6),
                          Expanded(
                            child: OutlinedButton(
                              style: OutlinedButton.styleFrom(
                                padding: const EdgeInsets.symmetric(vertical: 8),
                                backgroundColor: widget.api.activeTerritory == 'chandigarh' ? const Color(0xFF0284C7) : Colors.white,
                                foregroundColor: widget.api.activeTerritory == 'chandigarh' ? Colors.white : const Color(0xFF334155),
                                side: BorderSide(
                                  color: widget.api.activeTerritory == 'chandigarh' ? const Color(0xFF0284C7) : const Color(0xFFCBD5E1),
                                ),
                                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                              ),
                              onPressed: () {
                                widget.api.setActiveTerritory('chandigarh', userExplicit: true);
                                Navigator.pop(ctx);
                                setState(() {});
                              },
                              child: const Text('📍 Chandigarh', style: TextStyle(fontSize: 10.5, fontWeight: FontWeight.w700)),
                            ),
                          ),
                          const SizedBox(width: 6),
                          Expanded(
                            child: OutlinedButton(
                              style: OutlinedButton.styleFrom(
                                padding: const EdgeInsets.symmetric(vertical: 8),
                                backgroundColor: widget.api.activeTerritory == 'jodhpur' ? const Color(0xFF0284C7) : Colors.white,
                                foregroundColor: widget.api.activeTerritory == 'jodhpur' ? Colors.white : const Color(0xFF334155),
                                side: BorderSide(
                                  color: widget.api.activeTerritory == 'jodhpur' ? const Color(0xFF0284C7) : const Color(0xFFCBD5E1),
                                ),
                                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                              ),
                              onPressed: () {
                                widget.api.setActiveTerritory('jodhpur', userExplicit: true);
                                Navigator.pop(ctx);
                                setState(() {});
                              },
                              child: const Text('📍 Jodhpur', style: TextStyle(fontSize: 10.5, fontWeight: FontWeight.w700)),
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
                const Divider(height: 20),
                ListTile(
                  contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 2),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                  tileColor: AirbnbTheme.coral.withValues(alpha: 0.08),
                  leading: Container(
                    padding: const EdgeInsets.all(8),
                    decoration: BoxDecoration(
                      color: AirbnbTheme.coral.withValues(alpha: 0.15),
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: const Icon(Icons.logout, color: AirbnbTheme.coral, size: 20),
                  ),
                  title: const Text('Sign Out (लॉग आउट करें)', style: TextStyle(fontWeight: FontWeight.w800, color: AirbnbTheme.coral)),
                  subtitle: const Text('Return to login screen', style: TextStyle(fontSize: 11, color: Color(0xFF64748B))),
                  onTap: () async {
                    Navigator.pop(ctx);
                    if (widget.authService != null) {
                      await widget.authService!.logout();
                    }
                  },
                ),
              ],
            ),
          ),
        ),
      );
    },
    );
  }

  Widget _buildRoleSwitchTile({
    required IconData icon,
    required Color color,
    required String title,
    required String subtitle,
    required String roleString,
  }) {
    final isCurrent = widget.authService?.session?.activeRole == roleString;
    return ListTile(
      leading: Container(
        padding: const EdgeInsets.all(8),
        decoration: BoxDecoration(color: color.withValues(alpha: 0.12), borderRadius: BorderRadius.circular(10)),
        child: Icon(icon, color: color, size: 22),
      ),
      title: Text(title, style: TextStyle(fontWeight: isCurrent ? FontWeight.w800 : FontWeight.w600, fontSize: 13.5)),
      subtitle: Text(subtitle, style: const TextStyle(fontSize: 11, color: AirbnbTheme.grey)),
      trailing: isCurrent ? Icon(Icons.check_circle, color: color, size: 20) : null,
      onTap: () {
        if (!kDebugMode) return;
        Navigator.pop(context);
        widget.authService?.switchRoleForDemo(roleString);
        setState(() {
          _lastRole = CanonicalRole.fromString(roleString);
          _currentTabIndex = 0;
        });
      },
    );
  }

  void _showCloudflareInfo() async {
    final pendingCount = (await widget.api.db.outboxDao.getPendingQueue()).length;
    final failedCount = (await widget.api.db.outboxDao.getFailedMutations()).length;
    final worker = widget.syncWorker;
    final lastSync = worker?.lastSuccessfulSyncTime;
    final lastSyncText = lastSync != null
        ? '${lastSync.hour.toString().padLeft(2, '0')}:${lastSync.minute.toString().padLeft(2, '0')}:${lastSync.second.toString().padLeft(2, '0')}'
        : 'Never (Local Mode)';

    final urlController = TextEditingController(text: widget.api.cloudflareUrl);

    if (!mounted) return;

    showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) => AlertDialog(
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
          title: Row(
            children: [
              Icon(
                lastSync != null ? Icons.cloud_done : Icons.cloud_off,
                color: lastSync != null ? const Color(0xFF2E7D32) : const Color(0xFFF57C00),
              ),
              const SizedBox(width: 10),
              const Text('RouteFlow Cloud Sync', style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700)),
            ],
          ),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text('Backend: Central Office Cloudflare Worker', style: TextStyle(fontWeight: FontWeight.w600, fontSize: 13)),
              const SizedBox(height: 6),
              Text('Server URL: ${widget.api.cloudflareUrl}', style: const TextStyle(fontSize: 11, color: AirbnbTheme.grey)),
              const SizedBox(height: 10),

              // Real Sync Status Box
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: AirbnbTheme.lightGrey,
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: AirbnbTheme.border),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('Status: ${worker?.isSyncing == true ? "Syncing in progress..." : (lastSync != null ? "Online & Synced" : "Offline / Unsynchronized")}',
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w700,
                          color: worker?.isSyncing == true
                              ? Colors.blue
                              : (lastSync != null ? Colors.green.shade800 : Colors.orange.shade800),
                        )),
                    const SizedBox(height: 4),
                    Text('Last Successful Sync: $lastSyncText', style: const TextStyle(fontSize: 11, color: AirbnbTheme.grey)),
                    const SizedBox(height: 4),
                    Text('Pending Outbox: $pendingCount mutations', style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w600)),
                    if (failedCount > 0) ...[
                      const SizedBox(height: 2),
                      Text('Needs Attention: $failedCount mutations', style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: Colors.red)),
                    ],
                    if (worker?.lastError != null) ...[
                      const SizedBox(height: 4),
                      Text('Last Network Note: ${worker!.lastError}', style: const TextStyle(fontSize: 10, color: Colors.red)),
                    ],
                  ],
                ),
              ),

              if (kDebugMode) ...[
                const SizedBox(height: 12),
                const Text('Debug Config: Server Base URL', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700)),
                const SizedBox(height: 4),
                TextField(
                  controller: urlController,
                  style: const TextStyle(fontSize: 12),
                  decoration: const InputDecoration(
                    hintText: 'e.g. http://127.0.0.1:8787',
                    isDense: true,
                    contentPadding: EdgeInsets.symmetric(horizontal: 8, vertical: 8),
                    border: OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 4),
                Row(
                  children: [
                    TextButton(
                      onPressed: () {
                        widget.api.setDebugBaseUrl(urlController.text.trim());
                        setDialogState(() {});
                        setState(() {});
                      },
                      child: const Text('Apply Base URL', style: TextStyle(fontSize: 11)),
                    ),
                    const Spacer(),
                    TextButton(
                      onPressed: () {
                        urlController.text = 'http://127.0.0.1:8787';
                        widget.api.setDebugBaseUrl('http://127.0.0.1:8787');
                        setDialogState(() {});
                        setState(() {});
                      },
                      child: const Text('Localhost (USB Reverse)', style: TextStyle(fontSize: 11)),
                    ),
                  ],
                ),
              ],
            ],
          ),
          actions: [
            if (worker != null)
              ElevatedButton.icon(
                icon: const Icon(Icons.sync, size: 14),
                label: const Text('Sync Now (सिंक करें)'),
                style: ElevatedButton.styleFrom(
                  backgroundColor: AirbnbTheme.dark,
                  foregroundColor: Colors.white,
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                ),
                onPressed: () async {
                  Navigator.pop(ctx);
                  final res = await worker.processPendingOutbox();
                  if (mounted) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(
                        content: Text(res.success
                            ? 'Sync completed! Processed ${res.syncedCount} mutations.'
                            : 'Sync attempt: ${res.errorMessage ?? "Offline"}'),
                        backgroundColor: res.success ? AirbnbTheme.dark : Colors.orange.shade800,
                      ),
                    );
                    setState(() {});
                  }
                },
              ),
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('Close', style: TextStyle(fontWeight: FontWeight.w700, color: AirbnbTheme.grey)),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final authService = widget.authService;
    if (authService != null &&
        (authService.state.status == AuthStatus.loggingOut ||
            !authService.isAuthenticated)) {
      return const Scaffold(
        backgroundColor: Colors.white,
        body: Center(child: CircularProgressIndicator()),
      );
    }

    final roleStr = authService?.session?.activeRole;
    final canonicalRole = CanonicalRole.fromString(roleStr);

    // 1. FAIL-CLOSED BARRIER FOR UNKNOWN OR UNSUPPORTED ROLES
    if (canonicalRole == null) {
      return RoleBlockedView(
        attemptedRole: roleStr,
        authService: widget.authService,
      );
    }

    final roleColor = switch (canonicalRole) {
      CanonicalRole.owner => const Color(0xFFD97706),
      CanonicalRole.sales => AirbnbTheme.coral,
      CanonicalRole.warehouse => AirbnbTheme.jodhpurBlue,
      CanonicalRole.delivery => AirbnbTheme.success,
      CanonicalRole.admin => const Color(0xFF6C5CE7),
      CanonicalRole.routeManager => const Color(0xFF0EA5E9),
    };

    final userName = widget.authService?.session?.name ?? canonicalRole.displayName;

    return PopScope(
      canPop: _currentTabIndex == 0,
      onPopInvokedWithResult: (didPop, result) {
        if (didPop) return;
        if (_currentTabIndex != 0) {
          setState(() {
            _currentTabIndex = 0;
          });
        }
      },
      child: Scaffold(
        backgroundColor: const Color(0xFFF8FAFC),
        drawer: _buildRoleDrawer(canonicalRole, roleColor, userName),
      appBar: AppBar(
        titleSpacing: 0,
        toolbarHeight: 56,
        elevation: 0,
        backgroundColor: Colors.white,
        surfaceTintColor: Colors.transparent,
        iconTheme: const IconThemeData(color: Color(0xFF0F172A)),
        bottom: PreferredSize(
          preferredSize: const Size.fromHeight(1),
          child: Container(color: const Color(0xFFE2E8F0), height: 1),
        ),
        title: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: kDebugMode ? _showRoleSwitchSheet : null,
          child: Padding(
            padding: const EdgeInsets.only(right: 10),
            child: FittedBox(
              fit: BoxFit.scaleDown,
              alignment: Alignment.centerLeft,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  ClipRRect(
                    borderRadius: BorderRadius.circular(8),
                    child: Image.asset(
                      'assets/images/van_logo.png',
                      width: 26,
                      height: 26,
                      fit: BoxFit.cover,
                      errorBuilder: (_, _, _) => Container(
                        padding: const EdgeInsets.all(6),
                        decoration: BoxDecoration(
                          color: AirbnbTheme.coral.withValues(alpha: 0.12),
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: const Icon(Icons.local_shipping_rounded, size: 17, color: AirbnbTheme.coral),
                      ),
                    ),
                  ),
                  const SizedBox(width: 6),
                  const Text(
                    'ROUTIDROW',
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 13.5,
                      fontWeight: FontWeight.w900,
                      letterSpacing: -0.5,
                      color: Color(0xFF0F172A),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
        actions: [
          // 1. Connection / Sync status
          Builder(
            builder: (ctx) {
              final worker = widget.syncWorker;
              final isSyncing = worker?.isSyncing ?? false;
              final lastSync = worker?.lastSuccessfulSyncTime;

              final String label;
              final Color bgColor;
              final Color borderColor;
              final Color textColor;
              final IconData icon;

              if (isSyncing) {
                label = 'Sync';
                bgColor = const Color(0xFFE3F2FD);
                borderColor = const Color(0xFF90CAF9);
                textColor = const Color(0xFF1976D2);
                icon = Icons.sync;
              } else if (lastSync != null) {
                label = 'Live';
                bgColor = const Color(0xFFE8F5E9);
                borderColor = const Color(0xFFA5D6A7);
                textColor = const Color(0xFF2E7D32);
                icon = Icons.cloud_done;
              } else {
                label = 'Off';
                bgColor = const Color(0xFFF1F5F9);
                borderColor = const Color(0xFFCBD5E1);
                textColor = const Color(0xFF64748B);
                icon = Icons.cloud_off;
              }

              return GestureDetector(
                onTap: _showCloudflareInfo,
                child: Container(
                  margin: const EdgeInsets.symmetric(vertical: 14),
                  padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
                  decoration: BoxDecoration(
                    color: bgColor,
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(color: borderColor, width: 0.8),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(icon, size: 12, color: textColor),
                      const SizedBox(width: 4),
                      Text(label, style: TextStyle(fontSize: 10.5, fontWeight: FontWeight.w700, color: textColor)),
                    ],
                  ),
                ),
              );
            },
          ),

          const SizedBox(width: 4),

          // 2. Language switcher
          const SalesLanguageSwitchAction(),

          // 3. Logout button
          Padding(
            padding: const EdgeInsets.only(left: 2, right: 8),
            child: Center(
              child: Tooltip(
                message: 'Sign Out',
                child: Material(
                  color: AirbnbTheme.coral.withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(8),
                  child: InkWell(
                    borderRadius: BorderRadius.circular(8),
                    onTap: () async {
                      if (widget.authService != null) {
                        await widget.authService!.logout();
                      }
                    },
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(8),
                        border: Border.all(color: AirbnbTheme.coral.withValues(alpha: 0.35)),
                      ),
                      child: const Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(Icons.logout, size: 15, color: AirbnbTheme.coral),
                          SizedBox(width: 4),
                          Text('Exit', style: TextStyle(color: AirbnbTheme.coral, fontSize: 11.5, fontWeight: FontWeight.w800)),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
      body: _buildCachedRoleBody(canonicalRole),
      bottomNavigationBar: null,
    ),
  );
}

  int _tabCountForRole(CanonicalRole role) => switch (role) {
        CanonicalRole.sales => isSalesV2 ? 1 : 5,
        CanonicalRole.warehouse => 4,
        CanonicalRole.delivery => 5,
        CanonicalRole.admin => 7,
        CanonicalRole.routeManager => 3,
        CanonicalRole.owner => 10,
      };

  /// Lazily builds and preserves tab widgets (including GoogleMap views)
  /// so switching tabs is instantaneous with zero map reload lag.
  Widget _buildCachedRoleBody(CanonicalRole role) {
    if (role == CanonicalRole.sales && isSalesV2) {
      return SalesShell(
        api: widget.api,
        authService: widget.authService,
        syncWorker: widget.syncWorker,
        phase1ShopsRoutesOnly: phase1Mode,
      );
    }
    final count = _tabCountForRole(role);
    final safeIdx = _currentTabIndex.clamp(0, count - 1);
    final activeKey = '${role.key}_${phase1Mode}_$safeIdx';
    _cachedTabs[activeKey] ??= _buildRoleViewForIndex(role, safeIdx);

    return IndexedStack(
      index: safeIdx,
      children: List.generate(count, (i) {
        final key = '${role.key}_${phase1Mode}_$i';
        return _cachedTabs[key] ?? const SizedBox.shrink();
      }),
    );
  }

  bool _isAllowedTabInPhase1(CanonicalRole role, int tabIndex) => switch (role) {
        CanonicalRole.sales => const {0, 2, 4}.contains(tabIndex),
        CanonicalRole.warehouse => tabIndex == 0,
        CanonicalRole.delivery => const {0, 1, 2}.contains(tabIndex),
        CanonicalRole.admin => const {0, 1, 4, 6}.contains(tabIndex),
        CanonicalRole.routeManager => const {0, 1, 2}.contains(tabIndex),
        CanonicalRole.owner => const {0, 1, 5, 9}.contains(tabIndex),
      };

  /// Builds the active view depending on the selected role and tab index.
  Widget _buildRoleViewForIndex(CanonicalRole role, int tabIndex) {
    final safeTabIndex =
        (phase1Mode && !_isAllowedTabInPhase1(role, tabIndex)) ? 0 : tabIndex;
    switch (role) {
      case CanonicalRole.sales:
        return switch (safeTabIndex) {
          0 => SalesDashboard(
              api: widget.api,
              onNavigateTab: (t) => setState(() => _currentTabIndex = t),
              phase1ShopsRoutesOnly: phase1Mode,
            ),
          1 => SalesOrderBookingView(
              api: widget.api,
              onNavigateTab: (t) => setState(() => _currentTabIndex = t),
            ),
          2 => SalesRetailersView(
              api: widget.api,
              onNavigateTab: (t) => setState(() => _currentTabIndex = t),
            ),
          3 => SalesProductsView(api: widget.api),
          4 => SalesVisitsView(api: widget.api, authService: widget.authService),
          _ => SalesDashboard(
              api: widget.api,
              onNavigateTab: (t) => setState(() => _currentTabIndex = t),
            ),
        };

      case CanonicalRole.warehouse:
        return switch (safeTabIndex) {
          0 => WarehouseDashboard(
              api: widget.api,
              onNavigateTab: (t) => setState(() => _currentTabIndex = t),
              phase1ShopsRoutesOnly: phase1Mode,
            ),
          1 => WarehouseStockView(api: widget.api, authService: widget.authService),
          2 => WarehousePickingView(api: widget.api),
          3 => WarehouseLoadingView(api: widget.api),
          _ => WarehouseDashboard(
              api: widget.api,
              onNavigateTab: (t) => setState(() => _currentTabIndex = t),
              phase1ShopsRoutesOnly: phase1Mode,
            ),
        };

      case CanonicalRole.delivery:
        return switch (safeTabIndex) {
          0 => DeliveryDashboard(
              api: widget.api,
              onNavigateTab: (t) => setState(() => _currentTabIndex = t),
              phase1ShopsRoutesOnly: phase1Mode,
            ),
          1 => DeliveryTripsView(api: widget.api),
          2 => DeliveryStopsView(api: widget.api),
          3 => DeliveryCollectionsView(api: widget.api),
          4 => DeliveryHandoverView(api: widget.api, authService: widget.authService),
          _ => DeliveryDashboard(
              api: widget.api,
              onNavigateTab: (t) => setState(() => _currentTabIndex = t),
              phase1ShopsRoutesOnly: phase1Mode,
            ),
        };

      case CanonicalRole.admin:
        return switch (safeTabIndex) {
          0 => AdminDashboard(
              api: widget.api,
              onNavigateTab: (t) => setState(() => _currentTabIndex = t),
              syncWorker: widget.syncWorker,
              isAdminOnly: true,
              phase1ShopsRoutesOnly: phase1Mode,
              tokenProvider: widget.authService == null ? null : () => widget.authService!.getValidAccessToken(),
            ),
          1 => AdminRouteOperationsView(api: widget.api, authService: widget.authService, isOwner: false),
          2 => AdminOrdersView(api: widget.api, authService: widget.authService),
          3 => AdminProductsView(api: widget.api),
          4 => AdminRetailersView(api: widget.api, authService: widget.authService),
          5 => AdminEmployeesView(api: widget.api),
          6 => PlannedRoutesMapView(api: widget.api, authService: widget.authService),
          _ => AdminDashboard(
              api: widget.api,
              onNavigateTab: (t) => setState(() => _currentTabIndex = t),
              syncWorker: widget.syncWorker,
              isAdminOnly: true,
              phase1ShopsRoutesOnly: phase1Mode,
            ),
        };

      case CanonicalRole.routeManager:
        return switch (safeTabIndex) {
          0 => AdminRouteOperationsView(api: widget.api, authService: widget.authService, isOwner: false),
          1 => AdminRetailersView(api: widget.api, canDeleteShops: false),
          2 => PlannedRoutesMapView(api: widget.api, authService: widget.authService),
          _ => AdminRouteOperationsView(api: widget.api, authService: widget.authService, isOwner: false),
        };

      case CanonicalRole.owner:
        return switch (safeTabIndex) {
          0 => AdminDashboard(
              api: widget.api,
              onNavigateTab: (t) => setState(() => _currentTabIndex = t),
              syncWorker: widget.syncWorker,
              isAdminOnly: false,
              phase1ShopsRoutesOnly: phase1Mode,
              tokenProvider: widget.authService == null ? null : () => widget.authService!.getValidAccessToken(),
            ),
          1 => AdminRouteOperationsView(api: widget.api, authService: widget.authService, isOwner: true),
          2 => AdminOrdersView(api: widget.api, authService: widget.authService),
          3 => OwnerSchemesEngineView(api: widget.api),
          4 => OwnerFinancialCommandView(api: widget.api, authService: widget.authService),
          5 => AdminRetailersView(api: widget.api, authService: widget.authService),
          6 => AdminEmployeesView(api: widget.api, authService: widget.authService),
          7 => AdminInventoryView(api: widget.api),
          8 => AdminReportsView(api: widget.api, authService: widget.authService),
          9 => PlannedRoutesMapView(api: widget.api, authService: widget.authService),
          _ => AdminDashboard(
              api: widget.api,
              onNavigateTab: (t) => setState(() => _currentTabIndex = t),
              syncWorker: widget.syncWorker,
              isAdminOnly: false,
              phase1ShopsRoutesOnly: phase1Mode,
            ),
        };
    }
  }

  /// Builds the role-specific bottom navigation bar.
  Widget _buildRoleNavigationBar(CanonicalRole role, Color roleColor) {
    final strings = AppStrings.of(context);
    final navItems = switch (role) {
      CanonicalRole.sales => [
          _RoleNavItem(label: strings.t('nav_home'), icon: Icons.home, unselectedIcon: Icons.home_outlined),
          _RoleNavItem(label: strings.t('nav_new_order'), icon: Icons.add_shopping_cart, unselectedIcon: Icons.add_shopping_cart_outlined),
          _RoleNavItem(label: strings.t('nav_retailers'), icon: Icons.store, unselectedIcon: Icons.store_outlined),
          _RoleNavItem(label: strings.t('nav_products'), icon: Icons.menu_book, unselectedIcon: Icons.menu_book_outlined),
          _RoleNavItem(label: strings.t('nav_my_visits'), icon: Icons.timer, unselectedIcon: Icons.timer_outlined),
        ],
      CanonicalRole.warehouse => const [
          _RoleNavItem(label: 'Home', icon: Icons.home, unselectedIcon: Icons.home_outlined),
          _RoleNavItem(label: 'Godown Stock', icon: Icons.inventory_2, unselectedIcon: Icons.inventory_2_outlined),
          _RoleNavItem(label: 'Pick & Pack', icon: Icons.checklist, unselectedIcon: Icons.checklist_outlined),
          _RoleNavItem(label: 'Handover to Driver', icon: Icons.local_shipping, unselectedIcon: Icons.local_shipping_outlined),
        ],
      CanonicalRole.delivery => const [
          _RoleNavItem(label: 'Home', icon: Icons.home, unselectedIcon: Icons.home_outlined),
          _RoleNavItem(label: 'My Trips', icon: Icons.map, unselectedIcon: Icons.map_outlined),
          _RoleNavItem(label: 'Stops', icon: Icons.pin_drop, unselectedIcon: Icons.pin_drop_outlined),
          _RoleNavItem(label: 'Collections', icon: Icons.payments, unselectedIcon: Icons.payments_outlined),
          _RoleNavItem(label: 'Handover', icon: Icons.assignment_turned_in, unselectedIcon: Icons.assignment_turned_in_outlined),
        ],
      CanonicalRole.admin => phase1Mode
          ? const [
              _RoleNavItem(label: 'Overview', icon: Icons.dashboard, unselectedIcon: Icons.dashboard_outlined),
              _RoleNavItem(label: 'Route Control', icon: Icons.alt_route, unselectedIcon: Icons.alt_route_outlined),
              _RoleNavItem(label: 'Retailers', icon: Icons.store, unselectedIcon: Icons.store_outlined),
            ]
          : const [
              _RoleNavItem(label: 'Overview', icon: Icons.dashboard, unselectedIcon: Icons.dashboard_outlined),
              _RoleNavItem(label: 'Route Control', icon: Icons.alt_route, unselectedIcon: Icons.alt_route_outlined),
              _RoleNavItem(label: 'Orders', icon: Icons.receipt_long, unselectedIcon: Icons.receipt_long_outlined),
              _RoleNavItem(label: 'Stock', icon: Icons.inventory_2, unselectedIcon: Icons.inventory_2_outlined),
              _RoleNavItem(label: 'Retailers', icon: Icons.store, unselectedIcon: Icons.store_outlined),
              _RoleNavItem(label: 'Team', icon: Icons.people, unselectedIcon: Icons.people_outline),
            ],
      CanonicalRole.routeManager => const [
          _RoleNavItem(label: 'Routes', icon: Icons.alt_route, unselectedIcon: Icons.alt_route_outlined),
          _RoleNavItem(label: 'Shops', icon: Icons.store, unselectedIcon: Icons.store_outlined),
        ],
      CanonicalRole.owner => phase1Mode
          ? const [
              _RoleNavItem(label: 'Command', icon: Icons.admin_panel_settings, unselectedIcon: Icons.admin_panel_settings_outlined),
              _RoleNavItem(label: 'Routes', icon: Icons.alt_route, unselectedIcon: Icons.alt_route_outlined),
              _RoleNavItem(label: 'Retailers', icon: Icons.store, unselectedIcon: Icons.store_outlined),
            ]
          : const [
              _RoleNavItem(label: 'Command', icon: Icons.admin_panel_settings, unselectedIcon: Icons.admin_panel_settings_outlined),
              _RoleNavItem(label: 'Routes', icon: Icons.alt_route, unselectedIcon: Icons.alt_route_outlined),
              _RoleNavItem(label: 'Orders', icon: Icons.receipt_long, unselectedIcon: Icons.receipt_long_outlined),
              _RoleNavItem(label: 'Schemes', icon: Icons.local_offer, unselectedIcon: Icons.local_offer_outlined),
              _RoleNavItem(label: 'Vault & Khata', icon: Icons.account_balance_wallet, unselectedIcon: Icons.account_balance_wallet_outlined),
              _RoleNavItem(label: 'Retailers', icon: Icons.store, unselectedIcon: Icons.store_outlined),
              _RoleNavItem(label: 'Staff', icon: Icons.badge, unselectedIcon: Icons.badge_outlined),
              _RoleNavItem(label: 'Stock', icon: Icons.warehouse, unselectedIcon: Icons.warehouse_outlined),
              _RoleNavItem(label: 'Reports', icon: Icons.assessment, unselectedIcon: Icons.assessment_outlined),
            ],
    };

    return Container(
      decoration: BoxDecoration(
        color: Colors.white,
        border: Border(top: BorderSide(color: AirbnbTheme.border, width: 0.8)),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.04),
            offset: const Offset(0, -3),
            blurRadius: 10,
          ),
        ],
      ),
      child: SafeArea(
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 6),
          child: (role == CanonicalRole.admin || role == CanonicalRole.owner)
              ? SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: Row(
                    children: navItems.asMap().entries.map((entry) {
                      return _buildNavItem(entry.key, entry.value, roleColor);
                    }).toList(),
                  ),
                )
              : Row(
                  mainAxisAlignment: MainAxisAlignment.spaceAround,
                  children: navItems.asMap().entries.map((entry) {
                    return _buildNavItem(entry.key, entry.value, roleColor);
                  }).toList(),
                ),
        ),
      ),
    );
  }

  Widget _buildNavItem(int index, _RoleNavItem item, Color roleColor) {
    final isSelected = _currentTabIndex == index;
    final color = isSelected ? roleColor : const Color(0xFF64748B);

    return InkWell(
      onTap: () => setState(() => _currentTabIndex = index),
      borderRadius: BorderRadius.circular(16),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 200),
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
        decoration: BoxDecoration(
          color: isSelected ? roleColor.withValues(alpha: 0.1) : Colors.transparent,
          borderRadius: BorderRadius.circular(14),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(isSelected ? item.icon : item.unselectedIcon, color: color, size: 21),
            const SizedBox(height: 3),
            Text(
              item.label,
              style: TextStyle(
                fontSize: 10.5,
                fontWeight: isSelected ? FontWeight.w800 : FontWeight.w600,
                color: color,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildRoleDrawer(CanonicalRole role, Color roleColor, String userName) {
    final allItems = switch (role) {
      CanonicalRole.sales => const [
          _DrawerFeatureItem(0, 'Today & Route Map', 'See your beat & next shop', Icons.home_rounded),
          _DrawerFeatureItem(1, 'New Order', 'Book order for a shop', Icons.add_shopping_cart_rounded),
          _DrawerFeatureItem(2, 'My Shops', 'Check-in, call & shop list', Icons.storefront_rounded),
          _DrawerFeatureItem(3, 'Products & Prices', 'See items, rates & stock', Icons.menu_book_rounded),
          _DrawerFeatureItem(4, 'My Visits', 'Today\'s visited shops', Icons.timer_rounded),
          _DrawerFeatureItem(5, 'Earn & Target', 'Today\'s sales & incentives', Icons.monetization_on_rounded),
          _DrawerFeatureItem(6, 'More & History', 'Past orders & settings', Icons.more_horiz_rounded),
          _DrawerFeatureItem(7, 'Van Day • वैन दिन', 'Load, bill, udhaar & settle', Icons.local_shipping_rounded),
        ],
      CanonicalRole.warehouse => const [
          _DrawerFeatureItem(0, 'Godown Home', 'Stock & pending work summary', Icons.home_rounded),
          _DrawerFeatureItem(1, 'Godown Stock', 'Add, edit & restock items', Icons.inventory_2_rounded),
          _DrawerFeatureItem(2, 'Pick & Pack', 'Pack approved orders', Icons.checklist_rounded),
          _DrawerFeatureItem(3, 'Load Van (Handover)', 'Give boxes to driver', Icons.local_shipping_rounded),
        ],
      CanonicalRole.delivery => const [
          _DrawerFeatureItem(0, 'Delivery Home', 'Van, cash & today\'s stops', Icons.home_rounded),
          _DrawerFeatureItem(1, 'My Trips', 'Assigned delivery trips', Icons.route_rounded),
          _DrawerFeatureItem(2, 'Delivery Stops', 'Deliver orders & check OTP', Icons.pin_drop_rounded),
          _DrawerFeatureItem(3, 'Cash Collected', 'COD & UPI payments', Icons.payments_rounded),
          _DrawerFeatureItem(4, 'Deposit Cash', 'Give cash at depot', Icons.account_balance_wallet_rounded),
        ],
      CanonicalRole.admin => const [
          _DrawerFeatureItem(0, 'Home', 'Overview & live team map', Icons.home_rounded),
          _DrawerFeatureItem(1, 'Manage Routes', 'Routes & staff beats', Icons.alt_route_rounded),
          _DrawerFeatureItem(2, 'Orders & Bills', 'Approve & view invoices', Icons.receipt_long_rounded),
          _DrawerFeatureItem(3, 'Products', 'Items & prices', Icons.inventory_rounded),
          _DrawerFeatureItem(4, 'Shops', 'All retailers & Khata', Icons.store_rounded),
          _DrawerFeatureItem(5, 'Staff & Roles', 'Change staff role & routes', Icons.badge_rounded),
          _DrawerFeatureItem(6, 'Route Map', 'Real saved routes & shop pins', Icons.map_rounded),
        ],
      CanonicalRole.routeManager => const [
          _DrawerFeatureItem(0, 'Routes', 'Create, edit, order & assign routes', Icons.alt_route_rounded),
          _DrawerFeatureItem(1, 'Shops', 'View shops for route stops', Icons.store_rounded),
          _DrawerFeatureItem(2, 'Route Map', 'Real saved routes & shop pins', Icons.map_rounded),
        ],
      CanonicalRole.owner => const [
          _DrawerFeatureItem(0, 'Home', 'Full business overview', Icons.home_rounded),
          _DrawerFeatureItem(1, 'Manage Routes', 'Routes & staff beats', Icons.alt_route_rounded),
          _DrawerFeatureItem(2, 'Orders & Bills', 'Approve orders & GST bills', Icons.receipt_long_rounded),
          _DrawerFeatureItem(3, 'Offers & Schemes', 'Discounts & free items', Icons.local_offer_rounded),
          _DrawerFeatureItem(4, 'Cash & Khata', 'Safe vault & shop dues', Icons.account_balance_wallet_rounded),
          _DrawerFeatureItem(5, 'Shops', 'All retailers', Icons.store_rounded),
          _DrawerFeatureItem(6, 'Staff & Roles', 'Change role & beats', Icons.badge_rounded),
          _DrawerFeatureItem(7, 'Godown Stock', 'Inventory & expiry', Icons.inventory_2_rounded),
          _DrawerFeatureItem(8, 'Reports & GST', 'Profit & GST summary', Icons.bar_chart_rounded),
          _DrawerFeatureItem(9, 'Route Map', 'Real saved routes & shop pins', Icons.map_rounded),
        ],
    };
    final items = phase1Mode
        ? switch (role) {
            CanonicalRole.sales => allItems.where((i) => const {0, 2, 4}.contains(i.tabIndex)).toList(),
            CanonicalRole.warehouse => allItems.where((i) => i.tabIndex == 0).toList(),
            CanonicalRole.delivery => allItems.where((i) => const {0, 1, 2}.contains(i.tabIndex)).toList(),
            CanonicalRole.admin => allItems.where((i) => const {0, 1, 4, 6}.contains(i.tabIndex)).toList(),
            CanonicalRole.owner => allItems.where((i) => const {0, 1, 5, 9}.contains(i.tabIndex)).toList(),
            CanonicalRole.routeManager => allItems,
          }
        : allItems;

    return Drawer(
      backgroundColor: Colors.white,
      child: SafeArea(
        child: Column(
          children: [
            Container(
              width: double.infinity,
              padding: const EdgeInsets.fromLTRB(18, 18, 18, 16),
              decoration: BoxDecoration(
                color: roleColor.withValues(alpha: 0.08),
                border: Border(bottom: BorderSide(color: roleColor.withValues(alpha: 0.2))),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      CircleAvatar(
                        radius: 20,
                        backgroundColor: roleColor,
                        child: Text(
                          userName.isNotEmpty ? userName[0].toUpperCase() : 'R',
                          style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w900, fontSize: 16),
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              userName,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w900, color: Color(0xFF0F172A)),
                            ),
                            const SizedBox(height: 2),
                            Container(
                              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                              decoration: BoxDecoration(
                                color: roleColor,
                                borderRadius: BorderRadius.circular(6),
                              ),
                              child: Text(
                                role.displayName,
                                style: const TextStyle(color: Colors.white, fontSize: 10.5, fontWeight: FontWeight.w800),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
            Expanded(
              child: ListView.separated(
                padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 10),
                itemCount: items.length,
                separatorBuilder: (_, __) => const SizedBox(height: 2),
                itemBuilder: (ctx, i) {
                  final item = items[i];
                  final isSelected = _currentTabIndex == item.tabIndex;
                  return ListTile(
                    dense: true,
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                    selected: isSelected,
                    selectedTileColor: roleColor.withValues(alpha: 0.10),
                    leading: Container(
                      padding: const EdgeInsets.all(8),
                      decoration: BoxDecoration(
                        color: isSelected ? roleColor : const Color(0xFFF1F5F9),
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: Icon(
                        item.icon,
                        size: 20,
                        color: isSelected ? Colors.white : const Color(0xFF334155),
                      ),
                    ),
                    title: Text(
                      item.title,
                      style: TextStyle(
                        fontSize: 13.5,
                        fontWeight: FontWeight.w800,
                        color: isSelected ? roleColor : const Color(0xFF0F172A),
                      ),
                    ),
                    subtitle: Text(
                      item.subtitle,
                      style: const TextStyle(fontSize: 11, color: Color(0xFF64748B)),
                    ),
                    onTap: () {
                      Navigator.pop(ctx);
                      widget.syncWorker?.syncNow();
                      if (item.title == 'Van Day • वैन दिन') {
                        Navigator.of(context).push(
                          MaterialPageRoute(
                            builder: (_) => VanDayScreen(
                              api: widget.api,
                              authService: widget.authService,
                            ),
                          ),
                        );
                        return;
                      }
                      if (item.title == 'Add / Manage Routes') {
                        Navigator.of(context).push(
                          MaterialPageRoute(
                            builder: (_) => Scaffold(
                              appBar: AppBar(
                                title: const Text('Add / Manage Routes'),
                                backgroundColor: Colors.white,
                                foregroundColor: AirbnbTheme.dark,
                                elevation: 0,
                              ),
                              body: AdminRouteOperationsView(
                                api: widget.api,
                                isOwner: false,
                              ),
                            ),
                          ),
                        );
                        return;
                      }
                      if (role == CanonicalRole.sales && isSalesV2 && item.tabIndex != 0) {
                        final page = switch (item.tabIndex) {
                          1 => SalesOrderBookingView(
                              api: widget.api,
                              onNavigateTab: (_) => Navigator.of(context).pop(),
                            ),
                          2 => SalesRetailersView(
                              api: widget.api,
                              onNavigateTab: (_) => Navigator.of(context).pop(),
                            ),
                          3 => SalesProductsView(api: widget.api),
                          4 => SalesVisitsView(api: widget.api, authService: widget.authService),
                          5 => SalesEarnView(api: widget.api),
                          6 => SalesMoreView(
                              api: widget.api,
                              authService: widget.authService,
                              syncWorker: widget.syncWorker,
                            ),
                          _ => null,
                        };
                        if (page != null) {
                          setState(() => _currentTabIndex = item.tabIndex);
                          Navigator.of(context)
                              .push(
                                MaterialPageRoute(
                                  builder: (_) => Scaffold(
                                    appBar: AppBar(
                                      title: Text(item.title),
                                      backgroundColor: Colors.white,
                                      foregroundColor: AirbnbTheme.dark,
                                      elevation: 0,
                                    ),
                                    body: page,
                                  ),
                                ),
                              )
                              .then((_) {
                            if (mounted) {
                              setState(() => _currentTabIndex = 0);
                            }
                          });
                        }
                        return;
                      }
                      setState(() => _currentTabIndex = item.tabIndex);
                    },
                  );
                },
              ),
            ),
            const Divider(height: 1),
            ListTile(
              leading: const Icon(Icons.logout_rounded, color: AirbnbTheme.coral),
              title: const Text('Exit (Sign Out)', style: TextStyle(fontWeight: FontWeight.w800, color: AirbnbTheme.coral)),
              onTap: () async {
                Navigator.pop(context);
                if (widget.authService != null) {
                  await widget.authService!.logout();
                }
              },
            ),
          ],
        ),
      ),
    );
  }
}

class _DrawerFeatureItem {
  final int tabIndex;
  final String title;
  final String subtitle;
  final IconData icon;

  const _DrawerFeatureItem(this.tabIndex, this.title, this.subtitle, this.icon);
}

class _RoleNavItem {
  final String label;
  final IconData icon;
  final IconData unselectedIcon;

  const _RoleNavItem({
    required this.label,
    required this.icon,
    required this.unselectedIcon,
  });
}
