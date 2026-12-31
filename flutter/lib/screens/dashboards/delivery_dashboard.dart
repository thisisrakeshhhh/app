import 'package:flutter/material.dart';
import '../../l10n/warehouse_delivery_strings.dart';
import '../../services/api_service.dart';
import '../../theme/airbnb_theme.dart';

/// Van Logistics & Delivery Landing Dashboard.
/// Displays active vehicle assignment, delivery stops progress, driver cash custody,
/// quick action buttons to OTP verification, stop queues, and handover.
class DeliveryDashboard extends StatelessWidget {
  final ApiService api;
  final Function(int targetTab) onNavigateTab;
  final VoidCallback? onPromptOtp;
  final bool phase1ShopsRoutesOnly;

  const DeliveryDashboard({
    super.key,
    required this.api,
    required this.onNavigateTab,
    this.onPromptOtp,
    this.phase1ShopsRoutesOnly = false,
  });

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: api,
      builder: (context, _) {
        final stops = api.deliveryStops;
        final totalStops = stops.length;
        final completedStops = stops.where((s) => s.isDelivered).length;
        final pendingStops = totalStops - completedStops;
        final carBoxes = api.totalCarBoxes;
        final cashCustody = api.driverCashCustodyRupees;
        final carNumber = api.carNumber;

        return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // 1. ACTIVE VEHICLE BANNER
          Container(
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              gradient: const LinearGradient(
                colors: [Color(0xFF064E3B), Color(0xFF047857)],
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
                            child: const Icon(
                              Icons.local_shipping_rounded,
                              color: Colors.white,
                              size: 16,
                            ),
                          ),
                          const SizedBox(width: 8),
                          const Flexible(
                            child: Text(
                              'ASSIGNED DELIVERY VEHICLE',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                color: Color(0xFFA7F3D0),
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
                        color: api.isDeliveryTripStarted
                            ? const Color(0xFF10B981)
                            : Colors.white.withValues(alpha: 0.2),
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: Text(
                        api.isDeliveryTripStarted ? 'En Route' : 'Ready to Start',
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
                  () {
                    final car = carNumber.trim();
                    final model = api.activeTruck.vehicleModel.trim();
                    if (car.isEmpty && model.isEmpty) return 'No vehicle assigned';
                    if (car.isEmpty) return model;
                    if (model.isEmpty) return car;
                    return '$car • $model';
                  }(),
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 19,
                    fontWeight: FontWeight.w900,
                    letterSpacing: 0.4,
                  ),
                ),
                const SizedBox(height: 4),
                Builder(
                  builder: (_) {
                    final driver = api.activeTruck.driverName.trim().isNotEmpty
                        ? api.activeTruck.driverName.trim()
                        : (api.currentSession?.name.trim() ?? '');
                    if (driver.isEmpty || driver == 'Field Salesperson') {
                      return const SizedBox.shrink();
                    }
                    return Text(
                      'Driver: $driver',
                      style: const TextStyle(
                        color: Color(0xFFA7F3D0),
                        fontSize: 12.5,
                        fontWeight: FontWeight.w700,
                      ),
                    );
                  },
                ),
                const SizedBox(height: 4),
                Builder(
                  builder: (_) {
                    final activeAreas = stops
                        .map((s) => s.area.trim())
                        .where((a) => a.isNotEmpty)
                        .toSet()
                        .take(3)
                        .join(', ');
                    return Text(
                      activeAreas.isNotEmpty
                          ? 'Delivering: $activeAreas'
                          : 'All assigned delivery stops',
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        color: Color(0xFFD1FAE5),
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                      ),
                    );
                  },
                ),
                const SizedBox(height: 12),
                // Vehicle Selector & Trip Start / Mishap Controls
                Row(
                  children: [
                    if (!api.isDeliveryTripStarted) ...[
                      Expanded(
                        child: OutlinedButton.icon(
                          onPressed: () => _showVehicleSelectorSheet(context),
                          icon: const Icon(Icons.directions_car, size: 15),
                          label: const Text('Select Car', overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700)),
                          style: OutlinedButton.styleFrom(
                            foregroundColor: Colors.white,
                            side: BorderSide(color: Colors.white.withValues(alpha: 0.5)),
                            padding: const EdgeInsets.symmetric(vertical: 8),
                            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: ElevatedButton.icon(
                          onPressed: () {
                            api.confirmAndStartDeliveryTrip();
                            ScaffoldMessenger.of(context).showSnackBar(
                              SnackBar(
                                content: Text('Trip started with ${api.activeTruck.vehicleNumber} (${api.activeTruck.vehicleModel})'),
                                backgroundColor: const Color(0xFF059669),
                              ),
                            );
                          },
                          icon: const Icon(Icons.play_arrow_rounded, size: 17),
                          label: const Text('Start Trip', overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w800)),
                          style: ElevatedButton.styleFrom(
                            backgroundColor: Colors.white,
                            foregroundColor: const Color(0xFF064E3B),
                            elevation: 0,
                            padding: const EdgeInsets.symmetric(vertical: 8),
                            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                          ),
                        ),
                      ),
                    ] else ...[
                      Expanded(
                        child: OutlinedButton.icon(
                          onPressed: () => _showIncidentDialog(context),
                          icon: const Icon(Icons.warning_amber_rounded, size: 16, color: Color(0xFFFDE68A)),
                          label: const Text('Report Crash / Mishap', overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700)),
                          style: OutlinedButton.styleFrom(
                            foregroundColor: const Color(0xFFFEF3C7),
                            side: const BorderSide(color: Color(0xFFFCD34D)),
                            padding: const EdgeInsets.symmetric(vertical: 8),
                            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
              ],
            ),
          ),

          const SizedBox(height: 16),

          // 2. LIVE DELIVERY KPI CARDS
          Row(
            children: [
              if (!phase1ShopsRoutesOnly) ...[
                Expanded(
                  child: _buildKpiCard(
                    title: 'Cash Collected',
                    value: '₹${cashCustody.toStringAsFixed(0)}',
                    subtitle: 'With driver • Deposit at depot',
                    icon: Icons.payments_outlined,
                    color: AirbnbTheme.success,
                    onTap: () => onNavigateTab(3),
                  ),
                ),
                const SizedBox(width: 12),
              ],
              Expanded(
                child: _buildKpiCard(
                  title: 'Deliveries Made',
                  value: '$completedStops / $totalStops',
                  subtitle: '$pendingStops shops remaining',
                  icon: Icons.route_outlined,
                  color: AirbnbTheme.jodhpurBlue,
                  onTap: () => onNavigateTab(2),
                ),
              ),
            ],
          ),

          if (!phase1ShopsRoutesOnly) ...[
          const SizedBox(height: 12),

          // 3. VAN STOCK & PROGRESS CARD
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
                  children: [
                    const Icon(Icons.inventory, size: 16, color: AirbnbTheme.grey),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Text(
                        'Van Stock on Board: $carBoxes Petis',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w700,
                          color: AirbnbTheme.dark,
                        ),
                      ),
                    ),
                    const SizedBox(width: 6),
                    Text(
                      '$pendingStops Drops Pending',
                      style: const TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w700,
                        color: AirbnbTheme.coral,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                ClipRRect(
                  borderRadius: BorderRadius.circular(6),
                  child: LinearProgressIndicator(
                    value: totalStops > 0 ? (completedStops / totalStops) : 0,
                    minHeight: 8,
                    backgroundColor: AirbnbTheme.lightGrey,
                    valueColor: const AlwaysStoppedAnimation<Color>(AirbnbTheme.success),
                  ),
                ),
              ],
            ),
          ),
          ],

          const SizedBox(height: 20),

          // 4. QUICK ACTIONS HEADER & GRID
          const Text(
            'Van Driver Actions',
            style: TextStyle(
              fontSize: 15,
              fontWeight: FontWeight.w800,
              color: AirbnbTheme.dark,
            ),
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              Expanded(
                child: _buildActionBtn(
                  icon: Icons.map_outlined,
                  label: 'My Trips',
                  color: AirbnbTheme.jodhpurBlue,
                  onTap: () => onNavigateTab(1),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: _buildActionBtn(
                  icon: Icons.pin_drop_outlined,
                  label: 'Delivery Stops',
                  color: AirbnbTheme.coral,
                  onTap: () => onNavigateTab(2),
                ),
              ),
              if (!phase1ShopsRoutesOnly) ...[
                const SizedBox(width: 8),
                Expanded(
                  child: _buildActionBtn(
                    icon: Icons.account_balance_wallet_outlined,
                    label: 'Collections',
                    color: AirbnbTheme.success,
                    onTap: () => onNavigateTab(3),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: _buildActionBtn(
                    icon: Icons.assignment_turned_in_outlined,
                    label: 'Handover',
                    color: const Color(0xFF6C5CE7),
                    onTap: () => onNavigateTab(4),
                  ),
                ),
              ],
            ],
          ),

          const SizedBox(height: 22),

          // 5. DELIVERY STOPS QUEUE PREVIEW
          Row(
            children: [
              const Expanded(
                child: Text(
                  'Today\'s Delivery Stops',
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
              GestureDetector(
                onTap: () => onNavigateTab(2),
                child: const Text(
                  'Manage Stops →',
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                    color: AirbnbTheme.success,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),

          if (stops.isEmpty)
            Container(
              padding: const EdgeInsets.all(20),
              decoration: BoxDecoration(
                color: AirbnbTheme.cardBg,
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: AirbnbTheme.border),
              ),
              child: const Center(
                child: Text('No delivery stops assigned for this vehicle.', style: TextStyle(color: AirbnbTheme.grey)),
              ),
            )
          else
            ListView.separated(
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              itemCount: stops.length,
              separatorBuilder: (_, _) => const SizedBox(height: 8),
              itemBuilder: (ctx, idx) {
                final stop = stops[idx];
                return InkWell(
                  onTap: () => _showStopDetailSheet(context, stop),
                  borderRadius: BorderRadius.circular(12),
                  child: Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(
                      color: stop.isDelivered ? AirbnbTheme.success.withValues(alpha: 0.3) : AirbnbTheme.border,
                    ),
                  ),
                  child: Row(
                    children: [
                      Container(
                        padding: const EdgeInsets.all(8),
                        decoration: BoxDecoration(
                          color: stop.isDelivered
                              ? AirbnbTheme.success.withValues(alpha: 0.1)
                              : AirbnbTheme.coral.withValues(alpha: 0.1),
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: Icon(
                          stop.isDelivered ? Icons.check_circle : Icons.local_shipping,
                          color: stop.isDelivered ? AirbnbTheme.success : AirbnbTheme.coral,
                          size: 18,
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              stop.shopName,
                              style: const TextStyle(
                                fontWeight: FontWeight.w700,
                                fontSize: 13,
                                color: AirbnbTheme.dark,
                              ),
                            ),
                            const SizedBox(height: 2),
                            Text(
                              'COD: ₹${stop.codAmountRupees.toStringAsFixed(0)} • ${stop.itemCount} items',
                              style: const TextStyle(fontSize: 11, color: AirbnbTheme.grey),
                            ),
                          ],
                        ),
                      ),
                      ElevatedButton(
                        onPressed: () {
                          if (!stop.isDelivered) {
                            api.markDeliveryComplete(stop.id);
                            ScaffoldMessenger.of(context).showSnackBar(
                              SnackBar(
                                backgroundColor: const Color(0xFF059669),
                                content: Text('✅ ${stop.shopName} (${WdStrings.current.deliveredBadge})'),
                              ),
                            );
                          }
                        },
                        style: ElevatedButton.styleFrom(
                          backgroundColor: stop.isDelivered ? AirbnbTheme.lightGrey : const Color(0xFF059669),
                          foregroundColor: Colors.white,
                          elevation: 0,
                          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                        ),
                        child: Text(
                          stop.isDelivered ? 'Delivered ✓' : '✓ Delivered',
                          style: TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w700,
                            color: stop.isDelivered ? AirbnbTheme.success : Colors.white,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                );
              },
            ),
        ],
      ),
    );
      },
    );
  }

  void _showVehicleSelectorSheet(BuildContext context) {
    final trucks = api.deliveryTrucks;
    showModalBottomSheet(
      context: context,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(20))),
      builder: (ctx) => Padding(
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text('Select Delivery Vehicle', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800)),
            const SizedBox(height: 12),
            ...trucks.map((t) {
              final isSel = t.id == api.activeTruck.id;
              return ListTile(
                leading: Icon(Icons.local_shipping, color: isSel ? const Color(0xFF059669) : AirbnbTheme.grey),
                title: Text('${t.vehicleNumber} • ${t.vehicleModel}', style: const TextStyle(fontWeight: FontWeight.w700)),
                subtitle: Text('Driver: ${t.driverName}'),
                trailing: isSel ? const Icon(Icons.check_circle, color: Color(0xFF059669)) : null,
                onTap: () {
                  api.selectTruck(t.id);
                  Navigator.pop(ctx);
                },
              );
            }),
          ],
        ),
      ),
    );
  }

  void _showIncidentDialog(BuildContext context) {
    String selectedType = 'Vehicle Breakdown';
    final notesCtrl = TextEditingController();
    showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setS) => AlertDialog(
          title: const Text('Report Crash / Mishap', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800)),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              DropdownButtonFormField<String>(
                initialValue: selectedType,
                decoration: const InputDecoration(labelText: 'Incident Type', border: OutlineInputBorder()),
                items: const [
                  DropdownMenuItem(value: 'Vehicle Breakdown', child: Text('Vehicle Breakdown')),
                  DropdownMenuItem(value: 'Minor Accident / Crash', child: Text('Minor Accident / Crash')),
                  DropdownMenuItem(value: 'Road Block / Delay', child: Text('Road Block / Delay')),
                  DropdownMenuItem(value: 'Goods Damaged in Transit', child: Text('Goods Damaged in Transit')),
                ],
                onChanged: (v) => setS(() => selectedType = v ?? selectedType),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: notesCtrl,
                maxLines: 3,
                decoration: const InputDecoration(
                  labelText: 'Details / Location',
                  hintText: 'Describe what happened...',
                  border: OutlineInputBorder(),
                ),
              ),
            ],
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
            ElevatedButton(
              onPressed: () {
                api.reportDeliveryIncident(type: selectedType, notes: notesCtrl.text.trim());
                Navigator.pop(ctx);
                ScaffoldMessenger.of(context).showSnackBar(
                  SnackBar(
                    content: Text('Incident reported to Control Room: $selectedType'),
                    backgroundColor: const Color(0xFFDC2626),
                  ),
                );
              },
              style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFFDC2626), foregroundColor: Colors.white),
              child: const Text('Submit Report'),
            ),
          ],
        ),
      ),
    );
  }

  void _showStopDetailSheet(BuildContext context, dynamic stop) {
    final matchingOrders = api.orders.where((o) => o.shopName == stop.shopName).toList();
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(20))),
      builder: (ctx) => Padding(
        padding: const EdgeInsets.fromLTRB(18, 16, 18, 24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(stop.shopName, style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w900)),
            const SizedBox(height: 4),
            Text('${stop.area} • ${stop.address}', style: const TextStyle(fontSize: 12, color: AirbnbTheme.grey)),
            const Divider(height: 20),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                const Text('Order Price (COD)', style: TextStyle(fontWeight: FontWeight.w700)),
                Text('₹${stop.codAmountRupees.toStringAsFixed(0)}', style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w900, color: Color(0xFF059669))),
              ],
            ),
            const SizedBox(height: 8),
            Text('Items to Deliver (${stop.itemCount} items):', style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 12.5)),
            const SizedBox(height: 6),
            if (matchingOrders.isNotEmpty)
              ...matchingOrders.first.items.map((item) => Padding(
                    padding: const EdgeInsets.only(bottom: 4),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Expanded(child: Text('• ${item.product.name} (${item.quantity} ${item.unit.name})', style: const TextStyle(fontSize: 12))),
                        Text('₹${item.totalRupees.toStringAsFixed(0)}', style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700)),
                      ],
                    ),
                  ))
            else
              Text('• ${stop.itemCount} packed cartons ready for drop', style: const TextStyle(fontSize: 12, color: AirbnbTheme.grey)),
            const SizedBox(height: 16),
            if (!stop.isDelivered)
              SizedBox(
                width: double.infinity,
                child: ElevatedButton.icon(
                  onPressed: () {
                    api.markDeliveryComplete(stop.id);
                    Navigator.pop(ctx);
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(
                        backgroundColor: const Color(0xFF059669),
                        content: Text('✅ ${stop.shopName} delivered & ₹${stop.codAmountRupees.toStringAsFixed(0)} collected!'),
                      ),
                    );
                  },
                  icon: const Icon(Icons.check_circle_outline),
                  label: const Text('Complete Delivery (Skip OTP)', style: TextStyle(fontWeight: FontWeight.w800)),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: const Color(0xFF059669),
                    foregroundColor: Colors.white,
                    padding: const EdgeInsets.symmetric(vertical: 12),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                  ),
                ),
              )
            else
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(color: const Color(0xFFDCFCE7), borderRadius: BorderRadius.circular(10)),
                child: Text(
                  '✓ Delivered • Cash Collected: ₹${stop.codAmountRupees.toStringAsFixed(0)}',
                  textAlign: TextAlign.center,
                  style: const TextStyle(color: Color(0xFF15803D), fontWeight: FontWeight.w800),
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _buildKpiCard({
    required String title,
    required String value,
    required String subtitle,
    required IconData icon,
    required Color color,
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
                Icon(icon, color: color, size: 18),
              ],
            ),
            const SizedBox(height: 8),
            Text(
              value,
              style: TextStyle(fontSize: 20, fontWeight: FontWeight.w900, color: color),
            ),
            const SizedBox(height: 2),
            Text(
              subtitle,
              style: const TextStyle(fontSize: 10.5, color: AirbnbTheme.grey),
            ),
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
}
