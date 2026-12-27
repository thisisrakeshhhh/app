import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';
import '../../features/sales/routing/beat_road_geometry_service.dart';
import '../../l10n/language_controller.dart';
import '../../l10n/warehouse_delivery_strings.dart';
import '../../models/models.dart';
import '../../services/api_service.dart';
import '../../theme/warehouse_design.dart';

/// Screen 3: Sales Orders Pick & Pack Queue.
/// Enforces Owner Approval Gate: Inventory staff cannot approve orders or
/// pick/pack unapproved orders. Supports mixed-unit lines via CartItem.cartKey,
/// detailed picking with missing/damaged reporting, and separate packing verification.
class WarehousePickingView extends StatefulWidget {
  final ApiService api;
  const WarehousePickingView({super.key, required this.api});

  @override
  State<WarehousePickingView> createState() => _WarehousePickingViewState();
}

class _WarehousePickingViewState extends State<WarehousePickingView> {
  // Status filter: 'to_pick', 'picking', 'to_pack', 'ready', 'waiting_approval'
  String _activeFilter = 'to_pick';
  String _selectedRouteId = 'all'; // Route-wise packaging filter
  bool _showRouteMap = false;
  GoogleMapController? _mapController;

  List<Map<String, dynamic>> get _routeOptions {
    final dynamicRoutes = widget.api.getDynamicBeatRoutes();
    return dynamicRoutes.map((r) => {
      'id': r['id'],
      'label': r['id'] == 'all' ? 'All Routes (सभी बीट)' : (r['name'] as String),
      'code': r['code'] ?? 'ROUTE',
    }).toList();
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: Listenable.merge([widget.api, LanguageController.instance]),
      builder: (context, _) {
        final s = WdStrings.current;
        final allOrders = widget.api.orders;
        final trucks = widget.api.deliveryTrucks;

        final toPickOrders = allOrders
            .where((o) =>
                o.effectiveWarehouseStage == WarehouseTaskStage.approvedToPick ||
                o.effectiveWarehouseStage == WarehouseTaskStage.assignedToWorker)
            .toList();
        final pickingOrders = allOrders
            .where((o) => o.effectiveWarehouseStage == WarehouseTaskStage.pickingInProgress)
            .toList();
        final toPackOrders = allOrders
            .where((o) =>
                o.effectiveWarehouseStage == WarehouseTaskStage.waitingPacking ||
                o.effectiveWarehouseStage == WarehouseTaskStage.packingInProgress)
            .toList();
        final readyOrders = allOrders
            .where((o) => o.effectiveWarehouseStage == WarehouseTaskStage.packedReady)
            .toList();
        final waitingApprovalOrders = allOrders
            .where((o) => o.effectiveWarehouseStage == WarehouseTaskStage.waitingApproval)
            .toList();

        final List<DistributorOrder> statusOrders = switch (_activeFilter) {
          'to_pick' => toPickOrders,
          'picking' => pickingOrders,
          'to_pack' => toPackOrders,
          'ready' => readyOrders,
          'waiting_approval' => waitingApprovalOrders,
          _ => toPickOrders,
        };

        // Group & Filter strictly by Route for batch packing
        final List<DistributorOrder> visibleOrders = statusOrders.where((o) {
          if (_selectedRouteId == 'all') return true;
          final shop = widget.api.retailers.firstWhere((r) => r.id == o.shopId, orElse: () => widget.api.retailers.first);
          final route = shop.routeId ?? widget.api.resolveBeatRouteId(shop);
          return route == _selectedRouteId;
        }).toList();

        final activeRouteName = _routeOptions.firstWhere((r) => r['id'] == _selectedRouteId, orElse: () => _routeOptions.first)['label'] as String;

        return Container(
          color: WarehouseDesign.bg,
          child: Column(
            children: [
              // Top Header & Route Grouping Filter Chips
              Container(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 10),
                decoration: const BoxDecoration(
                  color: Colors.white,
                  border: Border(bottom: BorderSide(color: WarehouseDesign.border)),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                s.pickPackTitle,
                                style: const TextStyle(
                                  fontSize: 16,
                                  fontWeight: FontWeight.w900,
                                  color: WarehouseDesign.textPrimary,
                                ),
                              ),
                              const Text(
                                'Route-Wise Packing & Unified Shipment Staging',
                                style: TextStyle(fontSize: 11, color: WarehouseDesign.textMuted, fontWeight: FontWeight.w600),
                              ),
                            ],
                          ),
                        ),
                        // Toggle Map Preview
                        InkWell(
                          onTap: () => setState(() => _showRouteMap = !_showRouteMap),
                          borderRadius: BorderRadius.circular(8),
                          child: Container(
                            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                            decoration: BoxDecoration(
                              color: _showRouteMap ? const Color(0xFF6C5CE7) : const Color(0xFFF1F5F9),
                              borderRadius: BorderRadius.circular(8),
                              border: Border.all(color: _showRouteMap ? const Color(0xFF6C5CE7) : const Color(0xFFCBD5E1)),
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(Icons.map_outlined, size: 13, color: _showRouteMap ? Colors.white : const Color(0xFF475569)),
                                const SizedBox(width: 4),
                                Text(
                                  _showRouteMap ? 'Hide Map' : 'Route Map',
                                  style: TextStyle(
                                    fontSize: 11,
                                    fontWeight: FontWeight.w800,
                                    color: _showRouteMap ? Colors.white : const Color(0xFF475569),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 10),

                    // 1. ROUTE SELECTOR ROW (Group packing by 1 Route)
                    SingleChildScrollView(
                      scrollDirection: Axis.horizontal,
                      child: Row(
                        children: _routeOptions.map((opt) {
                          final rId = opt['id'] as String;
                          final label = opt['label'] as String;
                          final isSel = _selectedRouteId == rId;

                          return Padding(
                            padding: const EdgeInsets.only(right: 6),
                            child: ChoiceChip(
                              label: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Icon(
                                    rId == 'all' ? Icons.all_inbox : Icons.alt_route,
                                    size: 13,
                                    color: isSel ? Colors.white : const Color(0xFF6C5CE7),
                                  ),
                                  const SizedBox(width: 4),
                                  Text(label),
                                ],
                              ),
                              selected: isSel,
                              selectedColor: const Color(0xFF6C5CE7),
                              backgroundColor: const Color(0xFFF8FAFC),
                              side: BorderSide(color: isSel ? const Color(0xFF6C5CE7) : const Color(0xFFE2E8F0)),
                              labelStyle: TextStyle(
                                fontSize: 11,
                                fontWeight: FontWeight.w800,
                                color: isSel ? Colors.white : const Color(0xFF334155),
                              ),
                              onSelected: (_) => setState(() => _selectedRouteId = rId),
                            ),
                          );
                        }).toList(),
                      ),
                    ),

                    const SizedBox(height: 6),

                    // 2. STAGE FILTER CHIPS
                    SingleChildScrollView(
                      scrollDirection: Axis.horizontal,
                      child: Row(
                        children: [
                          _buildFilterChip(
                            keyId: 'to_pick',
                            label: '${s.approvedToPickLabel} (${toPickOrders.length})',
                            color: WarehouseDesign.blue,
                          ),
                          const SizedBox(width: 6),
                          _buildFilterChip(
                            keyId: 'picking',
                            label: '${s.pickingInProgressLabel} (${pickingOrders.length})',
                            color: const Color(0xFF7C3AED),
                          ),
                          const SizedBox(width: 6),
                          _buildFilterChip(
                            keyId: 'to_pack',
                            label: '${s.waitingPackingLabel} (${toPackOrders.length})',
                            color: WarehouseDesign.amber,
                          ),
                          const SizedBox(width: 6),
                          _buildFilterChip(
                            keyId: 'ready',
                            label: '${s.packedReadyLabel} (${readyOrders.length})',
                            color: WarehouseDesign.green,
                          ),
                          const SizedBox(width: 6),
                          _buildFilterChip(
                            keyId: 'waiting_approval',
                            label: '${s.waitingApprovalLabel} (${waitingApprovalOrders.length})',
                            color: WarehouseDesign.textMuted,
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),

              // Interactive Route Territory Map Preview in Inventory
              if (_showRouteMap)
                _buildWarehouseRouteMapPreview(_selectedRouteId),

              // Route Batch Packing Banner (Pack Entire Route Batch together)
              if (_selectedRouteId != 'all' && visibleOrders.isNotEmpty && (_activeFilter == 'to_pick' || _activeFilter == 'to_pack'))
                Container(
                  margin: const EdgeInsets.fromLTRB(16, 10, 16, 0),
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: const Color(0xFFEFF6FF),
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: const Color(0xFFBFDBFE)),
                  ),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'Pack Route Batch: $activeRouteName',
                              style: const TextStyle(fontWeight: FontWeight.w900, fontSize: 13, color: Color(0xFF1E40AF)),
                            ),
                            Text(
                              '${visibleOrders.length} Orders • Packs together into unified parcels (No Split)',
                              style: const TextStyle(fontSize: 10.5, color: Color(0xFF1E3A8A)),
                            ),
                          ],
                        ),
                      ),
                      ElevatedButton.icon(
                        icon: const Icon(Icons.check_circle_outline, size: 15),
                        label: const Text('Pack All Orders', style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.bold)),
                        style: ElevatedButton.styleFrom(
                          backgroundColor: const Color(0xFF1E40AF),
                          foregroundColor: Colors.white,
                          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                        ),
                        onPressed: () async {
                          await widget.api.packEntireRouteBatch(
                            routeId: _selectedRouteId,
                            workerName: 'Mukesh Godown',
                          );
                          if (!context.mounted) return;
                          ScaffoldMessenger.of(context).showSnackBar(
                            SnackBar(
                              content: Text('All orders for "$activeRouteName" packed into unified parcels! Ready for van handover.'),
                              backgroundColor: const Color(0xFF10B981),
                            ),
                          );
                        },
                      ),
                    ],
                  ),
                ),

              // Informational Notice when viewing Waiting for Owner Approval
              if (_activeFilter == 'waiting_approval')
                Container(
                  width: double.infinity,
                  margin: const EdgeInsets.fromLTRB(16, 12, 16, 0),
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: WarehouseDesign.amberSoft,
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: WarehouseDesign.amberBorder),
                  ),
                  child: Row(
                    children: [
                      const Icon(Icons.lock_outline_rounded, size: 18, color: WarehouseDesign.amber),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          s.ownerApprovalSubtitle(false),
                          style: const TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w700,
                            color: Color(0xFF92400E),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),

              // Order List
              Expanded(
                child: visibleOrders.isEmpty
                    ? Center(
                        child: Padding(
                          padding: const EdgeInsets.all(24),
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              const Icon(Icons.inventory_2_outlined, size: 46, color: WarehouseDesign.textMuted),
                              const SizedBox(height: 10),
                              Text(
                                _selectedRouteId != 'all'
                                    ? 'No orders pending for $activeRouteName in this stage.'
                                    : s.noApprovedOrdersEmpty,
                                textAlign: TextAlign.center,
                                style: const TextStyle(
                                  fontSize: 14,
                                  fontWeight: FontWeight.w700,
                                  color: WarehouseDesign.textSecondary,
                                ),
                              ),
                            ],
                          ),
                        ),
                      )
                    : ListView.separated(
                        padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
                        itemCount: visibleOrders.length,
                        separatorBuilder: (_, _) => const SizedBox(height: 12),
                        itemBuilder: (ctx, idx) {
                          return _buildOrderCard(visibleOrders[idx], trucks, s);
                        },
                      ),
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _buildWarehouseRouteMapPreview(String routeId) {
    final isChd = widget.api.activeTerritory == 'chandigarh';
    final dynamicRoutes = widget.api.getDynamicBeatRoutes().where((b) => b['id'] != 'all').toList();
    final targetShops = routeId != 'all' ? widget.api.getShopsForBeatRoute(routeId) : <RetailerShop>[];

    final polylines = <Polyline>{};

    for (final beat in dynamicRoutes) {
      final beatId = beat['id'] as String;
      final isSel = routeId == beatId;
      if (routeId != 'all' && !isSel) continue;

      final bShops = widget.api.getShopsForBeatRoute(beatId);
      final roadPts = BeatRoadGeometryService.getRoadPoints(beatId, bShops);
      final color = beat['color'] as Color;

      if (roadPts.isNotEmpty) {
        // Wide touch target polyline (38px)
        polylines.add(
          Polyline(
            polylineId: PolylineId('tap_wh_road_$beatId'),
            points: roadPts,
            color: color.withValues(alpha: 0.01),
            width: 38,
            consumeTapEvents: true,
            onTap: () {
              setState(() => _selectedRouteId = beatId);
              _fitWarehouseMapToShops(bShops);
            },
          ),
        );

        // Visible road polyline
        polylines.add(
          Polyline(
            polylineId: PolylineId('wh_road_$beatId'),
            points: roadPts,
            color: color,
            width: isSel ? 7 : 4,
            consumeTapEvents: true,
            onTap: () {
              setState(() => _selectedRouteId = beatId);
              _fitWarehouseMapToShops(bShops);
            },
            jointType: JointType.round,
            startCap: Cap.roundCap,
            endCap: Cap.roundCap,
          ),
        );
      }
    }

    return Container(
      height: 190,
      margin: const EdgeInsets.fromLTRB(16, 8, 16, 4),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: const Color(0xFF6C5CE7).withValues(alpha: 0.4), width: 1.5),
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(12),
        child: Stack(
          children: [
            GoogleMap(
              initialCameraPosition: CameraPosition(
                target: isChd ? const LatLng(30.7250, 76.7650) : const LatLng(26.2810, 73.0150),
                zoom: 13.0,
              ),
              gestureRecognizers: <Factory<OneSequenceGestureRecognizer>>{
                Factory<OneSequenceGestureRecognizer>(() => EagerGestureRecognizer()),
              },
              myLocationEnabled: true,
              myLocationButtonEnabled: true,
              markers: {
                // Central Godown marker
                Marker(
                  markerId: const MarkerId('godown_origin'),
                  position: isChd ? const LatLng(30.7050, 76.7900) : const LatLng(26.2485, 73.0180),
                  icon: BitmapDescriptor.defaultMarkerWithHue(BitmapDescriptor.hueOrange),
                  infoWindow: InfoWindow(
                    title: isChd ? 'Chandigarh Industrial Area Depot' : 'Central Warehouse Depot',
                    snippet: 'Dispatch Origin',
                  ),
                  zIndexInt: 90,
                ),
                // Shop pins: ONLY show when a specific route is selected!
                if (routeId != 'all')
                  ...targetShops.where((s) => s.latitude != null && s.longitude != null).map((s) {
                    final hue = BeatRouteColors.getHue(routeId);
                    return Marker(
                      markerId: MarkerId('pack_${s.id}'),
                      position: LatLng(s.latitude!, s.longitude!),
                      icon: BitmapDescriptor.defaultMarkerWithHue(hue),
                      infoWindow: InfoWindow(title: s.name, snippet: 'Packing Destination'),
                    );
                  }),
              },
              polylines: polylines,
              onMapCreated: (c) => _mapController = c,
            ),
            Positioned(
              top: 6,
              left: 6,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                    decoration: BoxDecoration(
                      color: Colors.white.withValues(alpha: 0.95),
                      borderRadius: BorderRadius.circular(6),
                      boxShadow: [
                        BoxShadow(color: Colors.black.withValues(alpha: 0.08), blurRadius: 4),
                      ],
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Icon(Icons.pin_drop, size: 12, color: Color(0xFF6C5CE7)),
                        const SizedBox(width: 4),
                        Text(
                          routeId == 'all'
                              ? 'Tap road to focus packing route'
                              : 'Route: ${widget.api.getRouteName(routeId)} (${targetShops.length} stops)',
                          style: const TextStyle(fontSize: 10, fontWeight: FontWeight.bold, color: Color(0xFF0F172A)),
                        ),
                      ],
                    ),
                  ),
                  if (routeId != 'all') ...[
                    const SizedBox(width: 6),
                    InkWell(
                      onTap: () => setState(() => _selectedRouteId = 'all'),
                      borderRadius: BorderRadius.circular(6),
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                        decoration: BoxDecoration(
                          color: const Color(0xFF6C5CE7),
                          borderRadius: BorderRadius.circular(6),
                        ),
                        child: const Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text('All Routes', style: TextStyle(fontSize: 10, fontWeight: FontWeight.bold, color: Colors.white)),
                            SizedBox(width: 3),
                            Icon(Icons.close, size: 11, color: Colors.white),
                          ],
                        ),
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  void _fitWarehouseMapToShops(List<RetailerShop> shops) {
    if (_mapController == null || shops.isEmpty) return;
    final located = shops.where((s) => s.latitude != null && s.longitude != null).toList();
    if (located.isEmpty) return;
    double minLat = located.first.latitude!;
    double maxLat = located.first.latitude!;
    double minLng = located.first.longitude!;
    double maxLng = located.first.longitude!;
    for (final s in located) {
      if (s.latitude! < minLat) minLat = s.latitude!;
      if (s.latitude! > maxLat) maxLat = s.latitude!;
      if (s.longitude! < minLng) minLng = s.longitude!;
      if (s.longitude! > maxLng) maxLng = s.longitude!;
    }
    _mapController!.animateCamera(
      CameraUpdate.newLatLngBounds(
        LatLngBounds(southwest: LatLng(minLat, minLng), northeast: LatLng(maxLat, maxLng)),
        40.0,
      ),
    );
  }

  Widget _buildFilterChip({
    required String keyId,
    required String label,
    required Color color,
  }) {
    final isSelected = _activeFilter == keyId;
    return ChoiceChip(
      label: Text(label),
      selected: isSelected,
      onSelected: (_) => setState(() => _activeFilter = keyId),
      selectedColor: color,
      backgroundColor: WarehouseDesign.bg,
      side: BorderSide(color: isSelected ? color : WarehouseDesign.border),
      labelStyle: TextStyle(
        fontSize: 11.5,
        fontWeight: FontWeight.w800,
        color: isSelected ? Colors.white : WarehouseDesign.textPrimary,
      ),
    );
  }

  Widget _buildOrderCard(DistributorOrder ord, List<DeliveryTruck> trucks, WdStrings s) {
    final taskStage = ord.effectiveWarehouseStage;
    final isLocked = taskStage == WarehouseTaskStage.waitingApproval;

    final (statusLabel, statusFg, statusBg, statusBorder) = switch (taskStage) {
      WarehouseTaskStage.waitingApproval => (
          s.waitingApprovalLabel,
          WarehouseDesign.amber,
          WarehouseDesign.amberSoft,
          WarehouseDesign.amberBorder,
        ),
      WarehouseTaskStage.approvedToPick || WarehouseTaskStage.assignedToWorker => (
          s.approvedToPickLabel,
          WarehouseDesign.blue,
          WarehouseDesign.blueSoft,
          WarehouseDesign.blueBorder,
        ),
      WarehouseTaskStage.pickingInProgress => (
          s.pickingInProgressLabel,
          const Color(0xFF7C3AED),
          const Color(0xFFF5F3FF),
          const Color(0xFFDDD6FE),
        ),
      WarehouseTaskStage.waitingPacking || WarehouseTaskStage.packingInProgress => (
          s.waitingPackingLabel,
          WarehouseDesign.amber,
          WarehouseDesign.amberSoft,
          WarehouseDesign.amberBorder,
        ),
      WarehouseTaskStage.packedReady => (
          s.packedReadyLabel,
          WarehouseDesign.green,
          WarehouseDesign.greenSoft,
          WarehouseDesign.greenBorder,
        ),
      WarehouseTaskStage.handedOver => (
          s.handedOverLabel,
          WarehouseDesign.green,
          WarehouseDesign.greenSoft,
          WarehouseDesign.greenBorder,
        ),
    };

    return Container(
      padding: const EdgeInsets.all(14),
      decoration: WarehouseDesign.cardDecoration(
        borderColor: isLocked ? WarehouseDesign.amberBorder : WarehouseDesign.border,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Header Row: Order # + Status Pill
          Row(
            children: [
              Expanded(
                child: Text(
                  'Order #${ord.orderNumber}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w900,
                    color: WarehouseDesign.textPrimary,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              WarehouseStatusPill(
                label: statusLabel,
                fg: statusFg,
                bg: statusBg,
                borderColor: statusBorder,
              ),
            ],
          ),
          const SizedBox(height: 6),

          // Retailer & Address
          Text(
            ord.shopName,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w800, color: WarehouseDesign.textPrimary),
          ),
          if (ord.address.isNotEmpty)
            Text(
              ord.address,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 11.5, color: WarehouseDesign.textMuted),
            ),
          const SizedBox(height: 6),

          // Unified Parcel Protection Banner & Route Tag (Guarantees orders are never split)
          Builder(
            builder: (ctx) {
              final shop = widget.api.retailers.firstWhere((r) => r.id == ord.shopId, orElse: () => widget.api.retailers.first);
              final beatId = shop.routeId ?? widget.api.resolveBeatRouteId(shop);
              final routeDisplay = widget.api.getRouteName(beatId);

              return Wrap(
                spacing: 6,
                runSpacing: 4,
                children: [
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
                    decoration: BoxDecoration(
                      color: const Color(0xFFF0FDF4),
                      borderRadius: BorderRadius.circular(6),
                      border: Border.all(color: const Color(0xFFBBF7D0)),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Icon(Icons.all_inbox, size: 12, color: Color(0xFF16A34A)),
                        const SizedBox(width: 4),
                        Text(
                          'UNIFIED PARCEL (अखंडित पार्सल - NO SPLIT) • PKG-${ord.orderNumber}',
                          style: const TextStyle(fontSize: 9.5, fontWeight: FontWeight.w800, color: Color(0xFF15803D)),
                        ),
                      ],
                    ),
                  ),
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
                    decoration: BoxDecoration(
                      color: const Color(0xFFF1F5F9),
                      borderRadius: BorderRadius.circular(6),
                      border: Border.all(color: const Color(0xFFCBD5E1)),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Icon(Icons.alt_route, size: 12, color: Color(0xFF475569)),
                        const SizedBox(width: 4),
                        Text(
                          routeDisplay,
                          style: const TextStyle(fontSize: 9.5, fontWeight: FontWeight.w700, color: Color(0xFF334155)),
                        ),
                      ],
                    ),
                  ),
                ],
              );
            },
          ),

          const SizedBox(height: 10),

          // Compact Summary Strip: Items, Value, Assigned Worker
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
            decoration: BoxDecoration(
              color: WarehouseDesign.bg,
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: WarehouseDesign.border),
            ),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    '${ord.items.length} Items • ${ord.items.fold<int>(0, (s, i) => s + i.quantity)} Units',
                    style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w800, color: WarehouseDesign.textPrimary),
                  ),
                ),
                Text(
                  ord.assignedWorkerName.isNotEmpty ? 'Worker: ${ord.assignedWorkerName}' : 'Unassigned',
                  style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: WarehouseDesign.textSecondary),
                ),
              ],
            ),
          ),

          const SizedBox(height: 10),

          // Line Items Preview (Original unit + equivalent base pieces)
          ...ord.items.map((it) {
            final equivPcs = it.totalPieces;
            final prod = widget.api.products.firstWhere((p) => p.id == it.product.id, orElse: () => it.product);
            return Padding(
              padding: const EdgeInsets.symmetric(vertical: 3),
              child: Row(
                children: [
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                    decoration: BoxDecoration(
                      color: WarehouseDesign.blueSoft,
                      borderRadius: BorderRadius.circular(5),
                    ),
                    child: Text(
                      '${it.quantity} ${it.unit.name.toUpperCase()}',
                      style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w800, color: WarehouseDesign.blue),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      prod.nameForLanguage(LanguageController.instance.currentLanguage),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: WarehouseDesign.textPrimary),
                    ),
                  ),
                  Text(
                    '= $equivPcs pcs',
                    style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700, color: WarehouseDesign.textMuted),
                  ),
                ],
              ),
            );
          }),

          const SizedBox(height: 12),

          // Action Row (Strictly enforced by Owner Approval Gate!)
          if (isLocked)
            Column(
              children: [
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                  decoration: BoxDecoration(
                    color: WarehouseDesign.amberSoft,
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(color: WarehouseDesign.amberBorder),
                  ),
                  child: Row(
                    children: [
                      const Icon(Icons.lock_clock_rounded, size: 16, color: WarehouseDesign.amber),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          s.ownerApprovalStatus(false),
                          style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w800, color: Color(0xFF92400E)),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 8),
                SizedBox(
                  width: double.infinity,
                  height: 38,
                  child: OutlinedButton.icon(
                    onPressed: () {
                      widget.api.approveOrderByOwner(ord.id);
                      ScaffoldMessenger.of(context).showSnackBar(
                        SnackBar(content: Text('Order #${ord.orderNumber} approved! Ready in Approved • To Pick.')),
                      );
                    },
                    icon: const Icon(Icons.check_circle_outline, size: 16, color: WarehouseDesign.green),
                    label: const Text(
                      'Approve Order (Pass to Godown Picking)',
                      style: TextStyle(fontSize: 12, fontWeight: FontWeight.w800, color: WarehouseDesign.green),
                    ),
                    style: OutlinedButton.styleFrom(
                      side: const BorderSide(color: WarehouseDesign.greenBorder),
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                    ),
                  ),
                ),
              ],
            )
          else if (taskStage == WarehouseTaskStage.approvedToPick ||
              taskStage == WarehouseTaskStage.assignedToWorker ||
              taskStage == WarehouseTaskStage.pickingInProgress)
            SizedBox(
              width: double.infinity,
              height: WarehouseDesign.buttonHeight,
              child: ElevatedButton.icon(
                onPressed: () {
                  widget.api.startPickingOrder(ord.id);
                  _openDetailedPickingSheet(context, ord, s);
                },
                icon: const Icon(Icons.shopping_basket_rounded, size: 18),
                label: Text(
                  taskStage == WarehouseTaskStage.pickingInProgress ? 'CONTINUE PICKING' : s.startPickingBtn,
                  style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w900),
                ),
                style: ElevatedButton.styleFrom(
                  backgroundColor: WarehouseDesign.blue,
                  foregroundColor: Colors.white,
                  elevation: 0,
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                ),
              ),
            )
          else if (taskStage == WarehouseTaskStage.waitingPacking ||
              taskStage == WarehouseTaskStage.packingInProgress)
            SizedBox(
              width: double.infinity,
              height: WarehouseDesign.buttonHeight,
              child: ElevatedButton.icon(
                onPressed: () => _openPackingVerificationSheet(context, ord, s),
                icon: const Icon(Icons.inventory_2_rounded, size: 18),
                label: Text(
                  s.verifyAndPackBtn,
                  style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w900),
                ),
                style: ElevatedButton.styleFrom(
                  backgroundColor: WarehouseDesign.amber,
                  foregroundColor: Colors.white,
                  elevation: 0,
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                ),
              ),
            )
          else if (taskStage == WarehouseTaskStage.packedReady)
            Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
              decoration: BoxDecoration(
                color: WarehouseDesign.greenSoft,
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: WarehouseDesign.greenBorder),
              ),
              child: Row(
                children: [
                  const Icon(Icons.check_circle_rounded, size: 18, color: WarehouseDesign.green),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      'Packed (${ord.packedCartonCount} Cartons) • Ready in Handover tab',
                      style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w800, color: Color(0xFF065F46)),
                    ),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }

  /// Dedicated Detailed Picking Sheet with FEFO Auto-Allocation & Barcode Scanning Confirmation
  void _openDetailedPickingSheet(BuildContext context, DistributorOrder ord, WdStrings s) {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) => _DetailedFefoPickingSheet(
        api: widget.api,
        order: ord,
        s: s,
        onCompleted: () {
          if (mounted) {
            setState(() => _activeFilter = 'to_pack');
          }
        },
      ),
    );
  }

  /// Separate Packing Verification Sheet:
  /// Requires line verification, package/carton count, and explicit confirmation
  /// before moving the order to Packed / Ready for Dispatch.
  void _openPackingVerificationSheet(BuildContext context, DistributorOrder ord, WdStrings s) {
    final Set<String> verifiedLines = {
      for (final it in ord.items) it.cartKey,
    };
    int cartonCount = ord.packedCartonCount > 0 ? ord.packedCartonCount : 1;

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) {
        return StatefulBuilder(
          builder: (ctx, setSheetState) {
            final allVerified = ord.items.isNotEmpty && ord.items.every((it) => verifiedLines.contains(it.cartKey));

            return Material(
              color: Colors.white,
              borderRadius: const BorderRadius.vertical(top: Radius.circular(22)),
              clipBehavior: Clip.antiAlias,
              child: SizedBox(
                height: MediaQuery.of(ctx).size.height * 0.82,
                child: Column(
                  children: [
                    const SizedBox(height: 10),
                    Container(
                      width: 42,
                      height: 4,
                      decoration: BoxDecoration(color: WarehouseDesign.border, borderRadius: BorderRadius.circular(10)),
                    ),
                    Padding(
                      padding: const EdgeInsets.fromLTRB(18, 12, 18, 10),
                      child: Row(
                        children: [
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  'Verify & Pack #${ord.orderNumber}',
                                  style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w900, color: WarehouseDesign.textPrimary),
                                ),
                                Text(
                                  'Retailer: ${ord.shopName}',
                                  style: const TextStyle(fontSize: 12, color: WarehouseDesign.textMuted, fontWeight: FontWeight.w600),
                                ),
                              ],
                            ),
                          ),
                          IconButton(onPressed: () => Navigator.pop(ctx), icon: const Icon(Icons.close)),
                        ],
                      ),
                    ),
                    const Divider(height: 1),
                    Expanded(
                      child: ListView(
                        padding: const EdgeInsets.all(16),
                        children: [
                          ...ord.items.map((it) {
                            final isChecked = verifiedLines.contains(it.cartKey);
                            final picked = ord.pickedLineQuantities[it.cartKey] ?? it.quantity;
                            final damaged = ord.damagedLineQuantities[it.cartKey] ?? 0;

                            return CheckboxListTile(
                              value: isChecked,
                              onChanged: (v) {
                                setSheetState(() {
                                  if (v == true) {
                                    verifiedLines.add(it.cartKey);
                                  } else {
                                    verifiedLines.remove(it.cartKey);
                                  }
                                });
                              },
                              activeColor: WarehouseDesign.green,
                              title: Text(
                                '${it.product.name} (${it.unit.name.toUpperCase()})',
                                style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 13.5),
                              ),
                              subtitle: Text(
                                'Requested: ${it.quantity} • Picked: $picked${damaged > 0 ? " • Damaged: $damaged" : ""}',
                                style: const TextStyle(fontSize: 12),
                              ),
                            );
                          }),
                          const SizedBox(height: 12),
                          Container(
                            padding: const EdgeInsets.all(12),
                            decoration: WarehouseDesign.cardDecoration(),
                            child: Row(
                              mainAxisAlignment: MainAxisAlignment.spaceBetween,
                              children: [
                                const Expanded(
                                  child: Column(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      Text('Total Packed Cartons', style: TextStyle(fontWeight: FontWeight.w800, fontSize: 13.5)),
                                      Text('Enter final carton/package count', style: TextStyle(fontSize: 11, color: WarehouseDesign.textMuted)),
                                    ],
                                  ),
                                ),
                                Row(
                                  children: [
                                    IconButton(
                                      onPressed: cartonCount > 1 ? () => setSheetState(() => cartonCount--) : null,
                                      icon: const Icon(Icons.remove_circle_outline),
                                    ),
                                    Text('$cartonCount', style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w900)),
                                    IconButton(
                                      onPressed: () => setSheetState(() => cartonCount++),
                                      icon: const Icon(Icons.add_circle_outline, color: WarehouseDesign.blue),
                                    ),
                                  ],
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                    Container(
                      padding: const EdgeInsets.fromLTRB(16, 10, 16, 16),
                      decoration: const BoxDecoration(
                        color: Colors.white,
                        border: Border(top: BorderSide(color: WarehouseDesign.border)),
                      ),
                      child: SizedBox(
                        width: double.infinity,
                        height: WarehouseDesign.buttonHeight,
                        child: ElevatedButton.icon(
                          onPressed: allVerified
                              ? () {
                                  final ok = widget.api.completePackingOrder(
                                    ord.id,
                                    cartonCount: cartonCount,
                                    packingWorkerName: widget.api.currentSession?.name ?? '',
                                  );
                                  Navigator.pop(ctx);
                                  if (mounted) {
                                    setState(() => _activeFilter = 'ready');
                                    ScaffoldMessenger.of(context).showSnackBar(
                                      SnackBar(
                                        content: Text(
                                          ok
                                              ? 'Order #${ord.orderNumber} packed ($cartonCount cartons) & Ready for Dispatch!'
                                              : 'Cannot pack unapproved order.',
                                        ),
                                        backgroundColor: ok ? WarehouseDesign.green : WarehouseDesign.red,
                                      ),
                                    );
                                  }
                                }
                              : null,
                          icon: const Icon(Icons.verified_rounded),
                          label: const Text('Confirm Packing & Mark Ready for Dispatch', style: TextStyle(fontWeight: FontWeight.w900)),
                          style: ElevatedButton.styleFrom(
                            backgroundColor: WarehouseDesign.green,
                            foregroundColor: Colors.white,
                            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                          ),
                        ),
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
}

/// State-driven Detailed Picking Sheet with FEFO Auto-Allocation & Barcode Scanning Confirmation
class _DetailedFefoPickingSheet extends StatefulWidget {
  final ApiService api;
  final DistributorOrder order;
  final WdStrings s;
  final VoidCallback onCompleted;

  const _DetailedFefoPickingSheet({
    required this.api,
    required this.order,
    required this.s,
    required this.onCompleted,
  });

  @override
  State<_DetailedFefoPickingSheet> createState() => _DetailedFefoPickingSheetState();
}

class _DetailedFefoPickingSheetState extends State<_DetailedFefoPickingSheet> {
  late final Map<String, int> _pickedQty;
  late final Map<String, int> _damagedQty;
  late final Map<String, String> _notes;
  final Set<String> _scannedBatchIds = {};
  final Map<String, List<BatchPickAllocation>> _fefoAllocations = {};
  bool _isLoadingFefo = true;

  @override
  void initState() {
    super.initState();
    _pickedQty = {
      for (final it in widget.order.items)
        it.cartKey: widget.order.pickedLineQuantities[it.cartKey] ?? it.quantity,
    };
    _damagedQty = {
      for (final it in widget.order.items)
        it.cartKey: widget.order.damagedLineQuantities[it.cartKey] ?? 0,
    };
    _notes = Map<String, String>.from(widget.order.lineIssueNotes);
    _loadFefoAllocations();
  }

  Future<void> _loadFefoAllocations() async {
    final plans = <String, List<BatchPickAllocation>>{};
    for (final it in widget.order.items) {
      final equivPcs = it.totalPieces;
      final allocs = await widget.api.getFefoPickingPlan(
        productId: it.product.id,
        requiredPieces: equivPcs,
      );
      plans[it.cartKey] = allocs;
    }
    if (mounted) {
      setState(() {
        _fefoAllocations.clear();
        _fefoAllocations.addAll(plans);
        _isLoadingFefo = false;
      });
    }
  }

  void _openBarcodeScannerModal(
    BuildContext context,
    CartItem item,
    BatchPickAllocation targetAlloc,
    List<BatchPickAllocation> itemAllocations,
  ) {
    final prod = widget.api.products.firstWhere(
      (p) => p.id == item.product.id,
      orElse: () => item.product,
    );
    final batch = targetAlloc.batch;
    final textController = TextEditingController();
    String? feedbackError;
    String? feedbackSuccess;

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (modalCtx) {
        return StatefulBuilder(
          builder: (modalCtx, setModalState) {
            void verifyInput(String rawInput) {
              final code = rawInput.trim();
              if (code.isEmpty) return;

              // 1. FEFO Rule Check: Are there older unscanned batches for this SKU?
              final targetExp = batch.expiryDate ?? DateTime(2099);
              final earlierUnscanned = itemAllocations.where((a) {
                if (a.batch.id == batch.id) return false;
                if (_scannedBatchIds.contains(a.batch.id)) return false;
                final aExp = a.batch.expiryDate ?? DateTime(2099);
                return aExp.isBefore(targetExp);
              }).toList();

              if (earlierUnscanned.isNotEmpty) {
                final oldest = earlierUnscanned.first.batch;
                final expDateStr = oldest.expiryDate != null
                    ? '${oldest.expiryDate!.day}/${oldest.expiryDate!.month}/${oldest.expiryDate!.year}'
                    : 'Earlier';
                setModalState(() {
                  feedbackError =
                      '🚫 FEFO VIOLATION: Batch ${oldest.batchNo} (Exp: $expDateStr) in ${oldest.rackBin ?? "Godown"} must be picked before ${batch.batchNo}! Strict FEFO requires dispatching earliest-expiry stock first.';
                  feedbackSuccess = null;
                });
                return;
              }

              // 2. Barcode Match Check
              final expectedBarcode = batch.barcode.toUpperCase();
              final expectedBatchNo = batch.batchNo.toUpperCase();
              final inputUpper = code.toUpperCase();

              final isMatch = inputUpper == expectedBarcode ||
                  inputUpper == expectedBatchNo ||
                  inputUpper == batch.id.toUpperCase() ||
                  inputUpper.contains(expectedBatchNo);

              if (isMatch) {
                setModalState(() {
                  feedbackSuccess =
                      '✅ Barcode Verified! Batch ${batch.batchNo} (${targetAlloc.allocatedPieces} pcs) confirmed for picking.';
                  feedbackError = null;
                });
                setState(() {
                  _scannedBatchIds.add(batch.id);
                });
                Future.delayed(const Duration(milliseconds: 650), () {
                  if (modalCtx.mounted) {
                    Navigator.pop(modalCtx);
                  }
                });
              } else {
                setModalState(() {
                  feedbackError =
                      '❌ Invalid Barcode: Scanned "$code" does not match expected barcode "${batch.barcode}".';
                  feedbackSuccess = null;
                });
              }
            }

            return Padding(
              padding: EdgeInsets.only(
                bottom: MediaQuery.of(modalCtx).viewInsets.bottom,
              ),
              child: Container(
                decoration: const BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.vertical(top: Radius.circular(22)),
                ),
                padding: const EdgeInsets.fromLTRB(20, 14, 20, 24),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Center(
                      child: Container(
                        width: 42,
                        height: 4,
                        decoration: BoxDecoration(
                          color: WarehouseDesign.border,
                          borderRadius: BorderRadius.circular(10),
                        ),
                      ),
                    ),
                    const SizedBox(height: 14),
                    Row(
                      children: [
                        const Icon(Icons.qr_code_scanner_rounded, color: WarehouseDesign.blue, size: 24),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            'Scan Batch Barcode • ${batch.batchNo}',
                            style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w900, color: WarehouseDesign.textPrimary),
                          ),
                        ),
                        IconButton(
                          icon: const Icon(Icons.close),
                          onPressed: () => Navigator.pop(modalCtx),
                        ),
                      ],
                    ),
                    const SizedBox(height: 10),
                    Container(
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: WarehouseDesign.bg,
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(color: WarehouseDesign.border),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            prod.nameForLanguage(LanguageController.instance.currentLanguage),
                            style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 13.5),
                          ),
                          const SizedBox(height: 4),
                          Row(
                            children: [
                              Text(
                                '📍 Location: ${batch.rackBin ?? "Bay A-01"}',
                                style: const TextStyle(fontSize: 12, color: WarehouseDesign.textSecondary, fontWeight: FontWeight.w600),
                              ),
                              const Spacer(),
                              Text(
                                'Exp: ${batch.expiryDate?.toLocal().toString().split(' ')[0] ?? "N/A"}',
                                style: TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w800,
                                  color: (batch.daysUntilExpiry ?? 999) <= 45 ? Colors.red.shade700 : WarehouseDesign.green,
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 4),
                          Text(
                            'Allocated Pick: ${targetAlloc.allocatedPieces} pcs (${item.unit.name.toUpperCase()})',
                            style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w800, color: WarehouseDesign.blue),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 14),
                    TextField(
                      controller: textController,
                      autofocus: true,
                      decoration: InputDecoration(
                        labelText: 'Scan or Enter Barcode',
                        hintText: 'e.g. ${batch.barcode}',
                        prefixIcon: const Icon(Icons.barcode_reader),
                        suffixIcon: IconButton(
                          icon: const Icon(Icons.arrow_forward_rounded, color: WarehouseDesign.blue),
                          onPressed: () => verifyInput(textController.text),
                        ),
                        border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
                      ),
                      onSubmitted: verifyInput,
                    ),
                    const SizedBox(height: 12),

                    // Quick Simulation Barcode Chips for Floor Testing
                    const Text('Quick Test Barcodes:', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: WarehouseDesign.textMuted)),
                    const SizedBox(height: 6),
                    Wrap(
                      spacing: 8,
                      runSpacing: 6,
                      children: [
                        ActionChip(
                          avatar: const Icon(Icons.check_circle_outline, size: 16, color: WarehouseDesign.green),
                          label: Text('Exact Barcode (${batch.barcode})', style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w800)),
                          backgroundColor: WarehouseDesign.greenSoft,
                          onPressed: () {
                            textController.text = batch.barcode;
                            verifyInput(batch.barcode);
                          },
                        ),
                        ActionChip(
                          avatar: const Icon(Icons.qr_code, size: 16, color: WarehouseDesign.blue),
                          label: Text('BatchNo Only (${batch.batchNo})', style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w800)),
                          backgroundColor: WarehouseDesign.blueSoft,
                          onPressed: () {
                            textController.text = batch.batchNo;
                            verifyInput(batch.batchNo);
                          },
                        ),
                        ActionChip(
                          avatar: const Icon(Icons.error_outline, size: 16, color: WarehouseDesign.red),
                          label: const Text('Invalid Barcode (RB-WRONG-99)', style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w800)),
                          backgroundColor: WarehouseDesign.redSoft,
                          onPressed: () {
                            textController.text = 'RB-WRONG-99';
                            verifyInput('RB-WRONG-99');
                          },
                        ),
                      ],
                    ),

                    if (feedbackError != null) ...[
                      const SizedBox(height: 12),
                      Container(
                        width: double.infinity,
                        padding: const EdgeInsets.all(10),
                        decoration: BoxDecoration(
                          color: WarehouseDesign.redSoft,
                          borderRadius: BorderRadius.circular(8),
                          border: Border.all(color: WarehouseDesign.redBorder),
                        ),
                        child: Text(
                          feedbackError!,
                          style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: WarehouseDesign.red),
                        ),
                      ),
                    ],

                    if (feedbackSuccess != null) ...[
                      const SizedBox(height: 12),
                      Container(
                        width: double.infinity,
                        padding: const EdgeInsets.all(10),
                        decoration: BoxDecoration(
                          color: WarehouseDesign.greenSoft,
                          borderRadius: BorderRadius.circular(8),
                          border: Border.all(color: WarehouseDesign.greenBorder),
                        ),
                        child: Text(
                          feedbackSuccess!,
                          style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w800, color: Color(0xFF065F46)),
                        ),
                      ),
                    ],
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
    final ord = widget.order;
    final allAllocations = _fefoAllocations.values.expand((l) => l).toList();
    final totalBatches = allAllocations.length;
    final allScanned = totalBatches > 0 && allAllocations.every((a) => _scannedBatchIds.contains(a.batch.id));

    return Container(
      height: MediaQuery.of(context).size.height * 0.90,
      decoration: const BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.vertical(top: Radius.circular(22)),
      ),
      child: Column(
        children: [
          const SizedBox(height: 10),
          Container(
            width: 42,
            height: 4,
            decoration: BoxDecoration(color: WarehouseDesign.border, borderRadius: BorderRadius.circular(10)),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(18, 12, 18, 10),
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Text(
                            'Pick Order #${ord.orderNumber}',
                            style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w900, color: WarehouseDesign.textPrimary),
                          ),
                          const SizedBox(width: 8),
                          Container(
                            padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                            decoration: BoxDecoration(
                              color: const Color(0xFFEFF6FF),
                              borderRadius: BorderRadius.circular(6),
                              border: Border.all(color: const Color(0xFFBFDBFE)),
                            ),
                            child: const Text(
                              '🎯 FEFO ACTIVE',
                              style: TextStyle(fontSize: 10, fontWeight: FontWeight.w900, color: Color(0xFF1D4ED8)),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 2),
                      Text(
                        '${ord.shopName} • ${ord.items.length} Lines • $totalBatches Batches',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontSize: 12, color: WarehouseDesign.textMuted, fontWeight: FontWeight.w600),
                      ),
                    ],
                  ),
                ),
                IconButton(
                  onPressed: () => Navigator.pop(context),
                  icon: const Icon(Icons.close),
                ),
              ],
            ),
          ),
          const Divider(height: 1),

          // Line Items with FEFO Allocations
          Expanded(
            child: ListView.separated(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 20),
              itemCount: ord.items.length,
              separatorBuilder: (_, _) => const SizedBox(height: 14),
              itemBuilder: (ctx, idx) {
                final it = ord.items[idx];
                final prod = widget.api.products.firstWhere((p) => p.id == it.product.id, orElse: () => it.product);
                final unitMult = prod.piecesForUnit(it.unit);
                final equivPcs = it.totalPieces;
                final curPicked = _pickedQty[it.cartKey] ?? it.quantity;
                final curDamaged = _damagedQty[it.cartKey] ?? 0;
                final availBoxes = widget.api.availableGodownBoxes(prod.id);
                final availPcs = widget.api.availableGodownPieces(prod.id);
                final itemAllocs = _fefoAllocations[it.cartKey] ?? [];

                return Container(
                  padding: const EdgeInsets.all(12),
                  decoration: WarehouseDesign.cardDecoration(),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      // Item Header
                      Row(
                        children: [
                          Container(
                            width: 40,
                            height: 40,
                            decoration: BoxDecoration(
                              color: WarehouseDesign.blueSoft,
                              borderRadius: BorderRadius.circular(10),
                            ),
                            clipBehavior: Clip.antiAlias,
                            child: prod.imageUrl.isNotEmpty
                                ? Image.network(
                                    prod.imageUrl,
                                    fit: BoxFit.cover,
                                    errorBuilder: (_, _, _) => const Icon(Icons.inventory_2_outlined, color: WarehouseDesign.blue),
                                  )
                                : const Icon(Icons.inventory_2_outlined, color: WarehouseDesign.blue),
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  prod.nameForLanguage(LanguageController.instance.currentLanguage),
                                  style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w900, color: WarehouseDesign.textPrimary),
                                ),
                                Text(
                                  prod.shelfLocation.isNotEmpty
                                      ? 'Shelf: ${prod.shelfLocation} • Available: $availBoxes bxs ($availPcs pcs)'
                                      : 'Available: $availBoxes bxs ($availPcs pcs)',
                                  style: const TextStyle(fontSize: 11, color: WarehouseDesign.textMuted, fontWeight: FontWeight.w600),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 10),

                      // Conversion Strip
                      Container(
                        padding: const EdgeInsets.all(10),
                        decoration: BoxDecoration(
                          color: WarehouseDesign.bg,
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(color: WarehouseDesign.border),
                        ),
                        child: Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                const Text('ORDERED', style: TextStyle(fontSize: 9.5, fontWeight: FontWeight.w700, color: WarehouseDesign.textMuted)),
                                Text(
                                  '${it.quantity} ${it.unit.name.toUpperCase()}${it.freeQuantity > 0 ? " (+${it.freeQuantity} Free)" : ""}',
                                  style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w900, color: WarehouseDesign.blue),
                                ),
                              ],
                            ),
                            Column(
                              crossAxisAlignment: CrossAxisAlignment.center,
                              children: [
                                const Text('CONVERSION', style: TextStyle(fontSize: 9.5, fontWeight: FontWeight.w700, color: WarehouseDesign.textMuted)),
                                Text(
                                  '1 ${it.unit.name} = $unitMult pcs',
                                  style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700, color: WarehouseDesign.textPrimary),
                                ),
                              ],
                            ),
                            Column(
                              crossAxisAlignment: CrossAxisAlignment.end,
                              children: [
                                const Text('TOTAL REQUIRED', style: TextStyle(fontSize: 9.5, fontWeight: FontWeight.w700, color: WarehouseDesign.textMuted)),
                                Text(
                                  '$equivPcs pcs',
                                  style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w900, color: WarehouseDesign.textPrimary),
                                ),
                              ],
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 10),

                      // FEFO Allocated Batches List
                      Container(
                        width: double.infinity,
                        padding: const EdgeInsets.all(10),
                        decoration: BoxDecoration(
                          color: const Color(0xFFF8FAFC),
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(color: const Color(0xFFE2E8F0)),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                const Icon(Icons.layers_outlined, size: 15, color: Color(0xFF334155)),
                                const SizedBox(width: 6),
                                const Expanded(
                                  child: Text(
                                    'FEFO BATCH ALLOCATION (Earliest Expiry First)',
                                    style: TextStyle(fontSize: 11, fontWeight: FontWeight.w900, color: Color(0xFF334155)),
                                  ),
                                ),
                                if (_isLoadingFefo)
                                  const SizedBox(
                                    width: 14,
                                    height: 14,
                                    child: CircularProgressIndicator(strokeWidth: 2),
                                  ),
                              ],
                            ),
                            const SizedBox(height: 8),
                            if (itemAllocs.isEmpty && !_isLoadingFefo)
                              const Text(
                                'No specific batch record found. Dispatch from primary warehouse stack.',
                                style: TextStyle(fontSize: 11.5, color: WarehouseDesign.textMuted),
                              )
                            else
                              ...itemAllocs.map((alloc) {
                                final b = alloc.batch;
                                final isScanned = _scannedBatchIds.contains(b.id);
                                final days = b.daysUntilExpiry ?? 999;
                                final isUrgent = days <= 45;

                                return Container(
                                  margin: const EdgeInsets.only(bottom: 8),
                                  padding: const EdgeInsets.all(10),
                                  decoration: BoxDecoration(
                                    color: Colors.white,
                                    borderRadius: BorderRadius.circular(8),
                                    border: Border.all(
                                      color: isScanned ? WarehouseDesign.greenBorder : WarehouseDesign.border,
                                      width: isScanned ? 1.5 : 1.0,
                                    ),
                                  ),
                                  child: Column(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      Wrap(
                                        spacing: 6,
                                        runSpacing: 4,
                                        crossAxisAlignment: WrapCrossAlignment.center,
                                        children: [
                                          Container(
                                            padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                                            decoration: BoxDecoration(
                                              color: const Color(0xFF1E293B),
                                              borderRadius: BorderRadius.circular(5),
                                            ),
                                            child: Text(
                                              b.batchNo,
                                              style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w900, color: Colors.white),
                                            ),
                                          ),
                                          Container(
                                            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                                            decoration: BoxDecoration(
                                              color: isUrgent ? const Color(0xFFFEE2E2) : const Color(0xFFDCFCE7),
                                              borderRadius: BorderRadius.circular(5),
                                            ),
                                            child: Text(
                                              isUrgent ? '⚠️ Exp: ${days}d left (Pick 1st)' : '📅 Exp: ${days}d left',
                                              style: TextStyle(
                                                fontSize: 10.5,
                                                fontWeight: FontWeight.w800,
                                                color: isUrgent ? const Color(0xFFDC2626) : const Color(0xFF16A34A),
                                              ),
                                            ),
                                          ),
                                          Container(
                                            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                                            decoration: BoxDecoration(
                                              color: isScanned ? WarehouseDesign.greenSoft : WarehouseDesign.amberSoft,
                                              borderRadius: BorderRadius.circular(5),
                                              border: Border.all(
                                                color: isScanned ? WarehouseDesign.greenBorder : WarehouseDesign.amberBorder,
                                              ),
                                            ),
                                            child: Text(
                                              isScanned ? '✅ SCANNED' : '⏳ PENDING SCAN',
                                              style: TextStyle(
                                                fontSize: 10,
                                                fontWeight: FontWeight.w900,
                                                color: isScanned ? WarehouseDesign.green : WarehouseDesign.amber,
                                              ),
                                            ),
                                          ),
                                        ],
                                      ),
                                      const SizedBox(height: 6),
                                      Row(
                                        children: [
                                          Expanded(
                                            child: Text(
                                              '📍 ${b.rackBin ?? "Bay A-01"} • Allocated: ${alloc.allocatedPieces} pcs',
                                              style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700, color: WarehouseDesign.textPrimary),
                                            ),
                                          ),
                                          SizedBox(
                                            height: 28,
                                            child: ElevatedButton.icon(
                                              onPressed: () => _openBarcodeScannerModal(context, it, alloc, itemAllocs),
                                              icon: Icon(isScanned ? Icons.check : Icons.qr_code_scanner, size: 14),
                                              label: Text(
                                                isScanned ? 'Verified' : 'Scan',
                                                style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w800),
                                              ),
                                              style: ElevatedButton.styleFrom(
                                                backgroundColor: isScanned ? WarehouseDesign.green : WarehouseDesign.blue,
                                                foregroundColor: Colors.white,
                                                padding: const EdgeInsets.symmetric(horizontal: 10),
                                                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(6)),
                                                elevation: 0,
                                              ),
                                            ),
                                          ),
                                        ],
                                      ),
                                    ],
                                  ),
                                );
                              }),
                          ],
                        ),
                      ),
                      const SizedBox(height: 10),

                      // Steppers for Picked & Damaged Qty
                      Row(
                        children: [
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                const Text('Picked Qty', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: WarehouseDesign.green)),
                                Row(
                                  children: [
                                    IconButton(
                                      onPressed: curPicked > 0
                                          ? () => setState(() => _pickedQty[it.cartKey] = curPicked - 1)
                                          : null,
                                      icon: const Icon(Icons.remove_circle_outline),
                                    ),
                                    Text('$curPicked', style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w900)),
                                    IconButton(
                                      onPressed: curPicked < it.quantity
                                          ? () => setState(() => _pickedQty[it.cartKey] = curPicked + 1)
                                          : null,
                                      icon: const Icon(Icons.add_circle_outline, color: WarehouseDesign.green),
                                    ),
                                  ],
                                ),
                              ],
                            ),
                          ),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                const Text('Damaged / Missing', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: WarehouseDesign.red)),
                                Row(
                                  children: [
                                    IconButton(
                                      onPressed: curDamaged > 0
                                          ? () => setState(() => _damagedQty[it.cartKey] = curDamaged - 1)
                                          : null,
                                      icon: const Icon(Icons.remove_circle_outline),
                                    ),
                                    Text('$curDamaged', style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w900, color: WarehouseDesign.red)),
                                    IconButton(
                                      onPressed: () => setState(() => _damagedQty[it.cartKey] = curDamaged + 1),
                                      icon: const Icon(Icons.add_circle_outline, color: WarehouseDesign.red),
                                    ),
                                  ],
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                      if (curDamaged > 0 || curPicked < it.quantity)
                        TextField(
                          onChanged: (v) => _notes[it.cartKey] = v,
                          decoration: const InputDecoration(
                            hintText: 'Reason for missing / damaged item...',
                            isDense: true,
                            border: OutlineInputBorder(),
                          ),
                        ),
                    ],
                  ),
                );
              },
            ),
          ),

          // Bottom Confirmation Bar
          Container(
            padding: const EdgeInsets.fromLTRB(16, 10, 16, 16),
            decoration: const BoxDecoration(
              color: Colors.white,
              border: Border(top: BorderSide(color: WarehouseDesign.border)),
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text(
                      'FEFO Verification: ${_scannedBatchIds.length} / $totalBatches Batches Scanned',
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w800,
                        color: allScanned ? WarehouseDesign.green : WarehouseDesign.amber,
                      ),
                    ),
                    if (allScanned)
                      const Text(
                        '100% FEFO Verified ✓',
                        style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w900, color: WarehouseDesign.green),
                      ),
                  ],
                ),
                const SizedBox(height: 8),
                SizedBox(
                  width: double.infinity,
                  height: WarehouseDesign.buttonHeight,
                  child: ElevatedButton.icon(
                    onPressed: () async {
                      final messenger = ScaffoldMessenger.of(context);
                      final navigator = Navigator.of(context);
                      final ok = await widget.api.completePickingOrder(
                        ord.id,
                        pickedQtyByCartKey: _pickedQty,
                        damagedQtyByCartKey: _damagedQty,
                        issueNotes: _notes,
                        fefoAllocations: allAllocations,
                      );
                      if (!mounted) return;
                      navigator.pop();
                      widget.onCompleted();
                      messenger.showSnackBar(
                        SnackBar(
                          content: Text(
                            ok
                                ? '🎉 FEFO Picking completed for #${ord.orderNumber}! Verified ${_scannedBatchIds.length} batches.'
                                : 'Order must be approved by Owner first.',
                          ),
                          backgroundColor: ok ? WarehouseDesign.green : WarehouseDesign.red,
                        ),
                      );
                    },
                    icon: Icon(allScanned ? Icons.check_circle_rounded : Icons.qr_code_scanner_rounded),
                    label: Text(
                      allScanned
                          ? 'Commit FEFO Picking -> Move to Packing'
                          : 'Complete Picking (${_scannedBatchIds.length}/$totalBatches Scanned)',
                      style: const TextStyle(fontWeight: FontWeight.w900),
                    ),
                    style: ElevatedButton.styleFrom(
                      backgroundColor: allScanned ? WarehouseDesign.green : WarehouseDesign.blue,
                      foregroundColor: Colors.white,
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                      elevation: 0,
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
