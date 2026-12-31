import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';
import '../../features/sales/routing/beat_road_geometry_service.dart';
import '../../features/sales/widgets/sales_map_markers.dart';
import '../../models/models.dart';
import '../../services/api_service.dart';
import '../../theme/airbnb_theme.dart';

/// Interactive Live Operations & Fleet Tracking Google Map
/// for Distributor Owner Command Center & Admin Operations Desk.
class AdminFleetMapView extends StatefulWidget {
  final ApiService api;
  final bool isOwner;
  final double height;
  final bool phase1ShopsRoutesOnly;

  const AdminFleetMapView({
    super.key,
    required this.api,
    this.isOwner = false,
    this.height = 360,
    this.phase1ShopsRoutesOnly = false,
  });

  @override
  State<AdminFleetMapView> createState() => _AdminFleetMapViewState();
}

class _AdminFleetMapViewState extends State<AdminFleetMapView> {
  GoogleMapController? _mapController;
  MapType _mapType = MapType.normal;
  String _fleetFilter = 'ALL'; // 'ALL', 'SALES', 'DELIVERY'
  bool _showRoutePaths = true;
  FleetStaffLocation? _selectedStaff;
  String _selectedRouteId = 'all';

  final SalesMapMarkerCache _markerCache = SalesMapMarkerCache();
  BitmapDescriptor? _depotMarker;
  BitmapDescriptor? _salesLiveMarker;
  BitmapDescriptor? _salesOverMarker;
  BitmapDescriptor? _vanLiveMarker;
  BitmapDescriptor? _vanOverMarker;
  Timer? _liveTimer;

  @override
  void initState() {
    super.initState();
    _initFancyMarkers();
    widget.api.addListener(_onApiChanged);
    _liveTimer = Timer.periodic(const Duration(seconds: 3), (_) {
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    _liveTimer?.cancel();
    widget.api.removeListener(_onApiChanged);
    _mapController?.dispose();
    super.dispose();
  }

  void _onApiChanged() {
    if (!mounted) return;
    setState(() {
      if (_selectedStaff != null) {
        final match = widget.api.liveFleetStaff.where((s) => s.id == _selectedStaff!.id);
        if (match.isNotEmpty) _selectedStaff = match.first;
      }
    });
  }

  Future<void> _initFancyMarkers() async {
    final depot = await _markerCache.getFancyDepotMarker();
    final salesLive = await _markerCache.getFancySalesMarker(isRouteOver: false);
    final salesOver = await _markerCache.getFancySalesMarker(isRouteOver: true);
    final vanLive = await _markerCache.getFancyVanMarker(isDropsOver: false);
    final vanOver = await _markerCache.getFancyVanMarker(isDropsOver: true);
    if (!mounted) return;
    setState(() {
      _depotMarker = depot;
      _salesLiveMarker = salesLive;
      _salesOverMarker = salesOver;
      _vanLiveMarker = vanLive;
      _vanOverMarker = vanOver;
    });
  }

  void _selectRoute(String routeId) {
    setState(() {
      _selectedRouteId = routeId;
    });
    if (routeId != 'all') {
      final beatShops = widget.api.assignedRouteShops.where((s) => widget.api.resolveBeatRouteId(s) == routeId && s.latitude != null && s.longitude != null).toList();
      if (beatShops.isNotEmpty && _mapController != null) {
        double minLat = beatShops.first.latitude!;
        double maxLat = beatShops.first.latitude!;
        double minLng = beatShops.first.longitude!;
        double maxLng = beatShops.first.longitude!;
        for (final s in beatShops) {
          if (s.latitude! < minLat) minLat = s.latitude!;
          if (s.latitude! > maxLat) maxLat = s.latitude!;
          if (s.longitude! < minLng) minLng = s.longitude!;
          if (s.longitude! > maxLng) maxLng = s.longitude!;
        }
        _mapController!.animateCamera(
          CameraUpdate.newLatLngBounds(
            LatLngBounds(southwest: LatLng(minLat, minLng), northeast: LatLng(maxLat, maxLng)),
            45.0,
          ),
        );
      }
    }
  }

  // Central Depot coordinates dynamic by active territory
  LatLng get _centralGodownLatLng => widget.api.activeTerritory == 'chandigarh'
      ? const LatLng(30.7050, 76.7900)
      : const LatLng(26.2485, 73.0180);

  LatLng get _defaultCenter => widget.api.activeTerritory == 'chandigarh'
      ? const LatLng(30.7250, 76.7650)
      : const LatLng(26.2850, 73.0200);

  @override
  Widget build(BuildContext context) {
    final allStaff = widget.api.liveFleetStaff;
    final filteredStaff = allStaff.where((s) {
      if (_fleetFilter == 'SALES') return s.role == 'SALES';
      if (_fleetFilter == 'DELIVERY') return s.role == 'DELIVERY';
      return true;
    }).toList();

    final salesCount = allStaff.where((s) => s.role == 'SALES').length;
    final deliveryCount = allStaff.where((s) => s.role == 'DELIVERY').length;

    return Container(
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: AirbnbTheme.border),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.04),
            blurRadius: 10,
            offset: const Offset(0, 3),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Header Bar with Real-time Status
          Padding(
            padding: const EdgeInsets.fromLTRB(14, 12, 14, 10),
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
                              color: const Color(0xFF6C5CE7).withValues(alpha: 0.12),
                              borderRadius: BorderRadius.circular(8),
                            ),
                            child: const Icon(Icons.radar, color: Color(0xFF6C5CE7), size: 18),
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  widget.isOwner ? 'LIVE TEAM MAP' : 'LIVE TEAM TRACKING',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    fontSize: 10,
                                    fontWeight: FontWeight.w800,
                                    color: Color(0xFF64748B),
                                    letterSpacing: 0.8,
                                  ),
                                ),
                                const Text(
                                  'Tap any person to view visits & assign routes',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    fontSize: 12.5,
                                    fontWeight: FontWeight.w800,
                                    color: Color(0xFF0F172A),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                      decoration: BoxDecoration(
                        color: const Color(0xFFDCFCE7),
                        borderRadius: BorderRadius.circular(8),
                        border: Border.all(color: const Color(0xFF86EFAC)),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Container(
                            width: 6,
                            height: 6,
                            decoration: const BoxDecoration(
                              color: Color(0xFF16A34A),
                              shape: BoxShape.circle,
                            ),
                          ),
                          const SizedBox(width: 4),
                          const Text(
                            'LIVE GPS',
                            style: TextStyle(
                              fontSize: 9.5,
                              fontWeight: FontWeight.w800,
                              color: Color(0xFF15803D),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 10),

                // Filter Chips
                SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: Row(
                    children: [
                      _buildFilterChip('ALL', 'All Fleet (${allStaff.length})', const Color(0xFF0F172A)),
                      const SizedBox(width: 6),
                      _buildFilterChip('SALES', '🚶 Sales Reps ($salesCount)', const Color(0xFF2563EB)),
                      const SizedBox(width: 6),
                      _buildFilterChip('DELIVERY', '🚚 Vans ($deliveryCount)', const Color(0xFF059669)),
                      const SizedBox(width: 6),
                      InkWell(
                        onTap: () => setState(() => _showRoutePaths = !_showRoutePaths),
                        borderRadius: BorderRadius.circular(8),
                        child: Container(
                          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                          decoration: BoxDecoration(
                            color: _showRoutePaths ? const Color(0xFF7C3AED).withValues(alpha: 0.12) : const Color(0xFFF1F5F9),
                            borderRadius: BorderRadius.circular(8),
                            border: Border.all(
                              color: _showRoutePaths ? const Color(0xFF7C3AED) : const Color(0xFFE2E8F0),
                            ),
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(
                                Icons.alt_route,
                                size: 12,
                                color: _showRoutePaths ? const Color(0xFF7C3AED) : const Color(0xFF64748B),
                              ),
                              const SizedBox(width: 4),
                              Text(
                                'Routes Layer',
                                style: TextStyle(
                                  fontSize: 11,
                                  fontWeight: FontWeight.w700,
                                  color: _showRoutePaths ? const Color(0xFF7C3AED) : const Color(0xFF64748B),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                      if (_selectedRouteId != 'all') ...[
                        const SizedBox(width: 6),
                        InkWell(
                          onTap: () => _selectRoute('all'),
                          borderRadius: BorderRadius.circular(8),
                          child: Container(
                            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                            decoration: BoxDecoration(
                              color: BeatRouteColors.getColor(_selectedRouteId),
                              borderRadius: BorderRadius.circular(8),
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Text(
                                  widget.api.getRouteName(_selectedRouteId),
                                  style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: Colors.white),
                                ),
                                const SizedBox(width: 4),
                                const Icon(Icons.close, size: 12, color: Colors.white),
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

          // Google Map Container
          SizedBox(
            height: widget.height,
            child: ClipRRect(
              borderRadius: const BorderRadius.only(
                bottomLeft: Radius.circular(16),
                bottomRight: Radius.circular(16),
              ),
              child: Stack(
                children: [
                  // Stylized Operational Radar Canvas Backdrop (always ensures crisp road grid & pins)
                  CustomPaint(
                    size: Size(double.infinity, widget.height),
                    painter: _AdminRadarBackdropPainter(
                      staff: filteredStaff,
                      depotPos: _centralGodownLatLng,
                    ),
                  ),

                  GoogleMap(
                    initialCameraPosition: CameraPosition(
                      target: _defaultCenter,
                      zoom: 12.8,
                    ),
                    mapType: _mapType,
                    myLocationEnabled: true,
                    myLocationButtonEnabled: true,
                    zoomControlsEnabled: false,
                    compassEnabled: true,
                    gestureRecognizers: <Factory<OneSequenceGestureRecognizer>>{
                      Factory<OneSequenceGestureRecognizer>(() => EagerGestureRecognizer()),
                    },
                    markers: _buildMapMarkers(filteredStaff),
                    polylines: _showRoutePaths ? _buildRoutePolylines() : {},
                    onMapCreated: (ctrl) {
                      _mapController = ctrl;
                      Future.delayed(const Duration(milliseconds: 350), () {
                        if (mounted) _fitFleetBounds(filteredStaff);
                      });
                    },
                    onTap: (_) => setState(() => _selectedStaff = null),
                  ),

                  // Map Controls (Satellite Toggle & Recenter)
                  Positioned(
                    top: 10,
                    right: 10,
                    child: Column(
                      children: [
                        FloatingActionButton.small(
                          heroTag: 'admin_map_layer_${widget.isOwner}',
                          backgroundColor: Colors.white,
                          onPressed: () {
                            setState(() {
                              _mapType = _mapType == MapType.normal ? MapType.hybrid : MapType.normal;
                            });
                          },
                          child: Icon(
                            _mapType == MapType.normal ? Icons.satellite_alt : Icons.map,
                            size: 18,
                            color: const Color(0xFF0F172A),
                          ),
                        ),
                        const SizedBox(height: 6),
                        FloatingActionButton.small(
                          heroTag: 'admin_map_recenter_${widget.isOwner}',
                          backgroundColor: Colors.white,
                          onPressed: () {
                            _mapController?.animateCamera(
                              CameraUpdate.newCameraPosition(
                                CameraPosition(
                                  target: _defaultCenter,
                                  zoom: 12.8,
                                ),
                              ),
                            );
                          },
                          child: const Icon(
                            Icons.my_location,
                            size: 18,
                            color: Color(0xFF2563EB),
                          ),
                        ),
                      ],
                    ),
                  ),

                  // Map Legend Pill
                  Positioned(
                    top: 10,
                    left: 10,
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                      decoration: BoxDecoration(
                        color: Colors.white.withValues(alpha: 0.92),
                        borderRadius: BorderRadius.circular(8),
                        border: Border.all(color: const Color(0xFFE2E8F0)),
                        boxShadow: [
                          BoxShadow(color: Colors.black.withValues(alpha: 0.08), blurRadius: 4),
                        ],
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: const [
                          Icon(Icons.person_pin_circle, size: 14, color: Color(0xFF2563EB)),
                          SizedBox(width: 2),
                          Text('Sales', style: TextStyle(fontSize: 10, fontWeight: FontWeight.bold, color: Color(0xFF2563EB))),
                          SizedBox(width: 8),
                          Icon(Icons.local_shipping, size: 14, color: Color(0xFF059669)),
                          SizedBox(width: 2),
                          Text('Van', style: TextStyle(fontSize: 10, fontWeight: FontWeight.bold, color: Color(0xFF059669))),
                          SizedBox(width: 8),
                          Icon(Icons.warehouse, size: 14, color: Color(0xFFD97706)),
                          SizedBox(width: 2),
                          Text('Depot', style: TextStyle(fontSize: 10, fontWeight: FontWeight.bold, color: Color(0xFFD97706))),
                        ],
                      ),
                    ),
                  ),

                  // Selected Staff Member Floating Info Card
                  if (_selectedStaff != null)
                    Positioned(
                      left: 10,
                      right: 10,
                      bottom: 10,
                      child: _buildStaffDetailCard(_selectedStaff!),
                    ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildFilterChip(String key, String label, Color color) {
    final isSelected = _fleetFilter == key;
    return InkWell(
      onTap: () => setState(() => _fleetFilter = key),
      borderRadius: BorderRadius.circular(8),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
        decoration: BoxDecoration(
          color: isSelected ? color : const Color(0xFFF1F5F9),
          borderRadius: BorderRadius.circular(8),
          border: Border.all(
            color: isSelected ? color : const Color(0xFFCBD5E1),
          ),
        ),
        child: Text(
          label,
          style: TextStyle(
            fontSize: 11,
            fontWeight: FontWeight.w700,
            color: isSelected ? Colors.white : const Color(0xFF334155),
          ),
        ),
      ),
    );
  }

  Set<Marker> _buildMapMarkers(List<FleetStaffLocation> staff) {
    final markers = <Marker>{};

    // 1. Central Godown Depot Marker (Fancy Custom Logo)
    markers.add(
      Marker(
        markerId: const MarkerId('depot_central'),
        position: _centralGodownLatLng,
        icon: _depotMarker ?? BitmapDescriptor.defaultMarkerWithHue(BitmapDescriptor.hueOrange),
        anchor: const Offset(0.5, 0.7),
        infoWindow: const InfoWindow(
          title: 'Central Warehouse & Depot',
          snippet: 'Basni Phase II • Main Dispatch Yard',
        ),
        zIndexInt: 95,
      ),
    );

    // 2. Staff Pins (Fancy Sales & Van Logos) with Time Taken & Route Over status
    for (final s in staff) {
      final isSales = s.role == 'SALES';
      final isRouteOver = s.totalTasks > 0 && s.completedTasks >= s.totalTasks;
      final dur = s.travelDurationMinutes >= 60
          ? '${s.travelDurationMinutes ~/ 60}h ${s.travelDurationMinutes % 60}m'
          : '${s.travelDurationMinutes}m';
      final customIcon = isSales
          ? (isRouteOver ? _salesOverMarker : _salesLiveMarker)
          : (isRouteOver ? _vanOverMarker : _vanLiveMarker);

      markers.add(
        Marker(
          markerId: MarkerId(s.id),
          position: LatLng(s.latitude, s.longitude),
          icon: customIcon ??
              BitmapDescriptor.defaultMarkerWithHue(
                isSales ? BitmapDescriptor.hueAzure : BitmapDescriptor.hueGreen,
              ),
          anchor: const Offset(0.5, 0.7),
          infoWindow: InfoWindow(
            title: isSales
                ? '🚶 ${s.name} • ${isRouteOver ? "Route Over ✅" : "In Route"}'
                : '🚚 ${s.name} (Van) • ${isRouteOver ? "Drops Over ✅" : "Live"}',
            snippet: isSales
                ? '${s.completedTasks}/${s.totalTasks} Shops • Time: $dur • ${s.vehicleOrBeat}'
                : '${s.vehicleOrBeat} • Time Taken: $dur • ${s.completedTasks}/${s.totalTasks} Drops',
          ),
          zIndexInt: 100,
          onTap: () {
            setState(() => _selectedStaff = s);
            _mapController?.animateCamera(
              CameraUpdate.newLatLng(LatLng(s.latitude, s.longitude)),
            );
          },
        ),
      );
    }

    // 3. Shop Destination Markers (ALL shops with GPS in overview, or selected route's shops)
    final allShops = widget.api.retailers.where((s) => s.latitude != null && s.longitude != null).toList();
    final visibleShops = _selectedRouteId == 'all'
        ? allShops
        : allShops.where((s) => widget.api.resolveBeatRouteId(s) == _selectedRouteId).toList();
    for (final shop in visibleShops) {
      final shopBeatId = widget.api.resolveBeatRouteId(shop);
      final hue = BeatRouteColors.getHue(shopBeatId);

      markers.add(
        Marker(
          markerId: MarkerId('admin_shop_${shop.id}'),
          position: LatLng(shop.latitude!, shop.longitude!),
          icon: BitmapDescriptor.defaultMarkerWithHue(hue),
          alpha: shop.visitedToday ? 0.65 : 1.0,
          infoWindow: InfoWindow(
            title: '🏬 ${shop.name}',
            snippet: '${shop.area.isNotEmpty ? shop.area : "No area"} • ${shop.visitedToday ? "Visited" : "Pending"}',
          ),
          zIndexInt: 60,
        ),
      );
    }

    return markers;
  }

  Set<Polyline> _buildRoutePolylines() {
    final polylines = <Polyline>{};

    final beatDefs = widget.api.getDynamicBeatRoutes(forCurrentRoleOnly: false).where((b) => b['id'] != 'all').toList();

    for (final def in beatDefs) {
      final beatId = def['id'] as String;
      final isSelected = _selectedRouteId == beatId;
      if (_selectedRouteId != 'all' && !isSelected) continue;

      final color = BeatRouteColors.getColor(beatId);
      final beatShops = widget.api.assignedRouteShops.where((s) => widget.api.resolveBeatRouteId(s) == beatId).toList();
      final roadPoints = BeatRoadGeometryService.getRoadPoints(beatId, beatShops);

      if (roadPoints.isNotEmpty) {
        // Wide touch target polyline (38px)
        polylines.add(
          Polyline(
            polylineId: PolylineId('tap_fleet_road_$beatId'),
            points: roadPoints,
            color: color.withValues(alpha: 0.01),
            width: 38,
            consumeTapEvents: true,
            onTap: () => _selectRoute(beatId),
          ),
        );

        // Main Beat Road Polyline
        polylines.add(
          Polyline(
            polylineId: PolylineId('fleet_road_$beatId'),
            points: roadPoints,
            color: color.withValues(alpha: 0.95),
            width: isSelected ? 7 : 4,
            consumeTapEvents: true,
            onTap: () => _selectRoute(beatId),
            jointType: JointType.round,
            startCap: Cap.roundCap,
            endCap: Cap.roundCap,
          ),
        );

        // Depot Feeder Corridor from Central Godown
        polylines.add(
          Polyline(
            polylineId: PolylineId('depot_feeder_$beatId'),
            points: [_centralGodownLatLng, roadPoints.first],
            color: color.withValues(alpha: 0.45),
            width: 2,
            patterns: [PatternItem.dash(12), PatternItem.gap(8)],
          ),
        );
      }
    }

    return polylines;
  }

  void _fitFleetBounds(List<FleetStaffLocation> staff) {
    if (_mapController == null) return;
    try {
      double minLat = _centralGodownLatLng.latitude;
      double maxLat = _centralGodownLatLng.latitude;
      double minLng = _centralGodownLatLng.longitude;
      double maxLng = _centralGodownLatLng.longitude;

      for (final s in staff) {
        if (s.latitude < minLat) minLat = s.latitude;
        if (s.latitude > maxLat) maxLat = s.latitude;
        if (s.longitude < minLng) minLng = s.longitude;
        if (s.longitude > maxLng) maxLng = s.longitude;
      }

      // Add a slight padding buffer
      final bounds = LatLngBounds(
        southwest: LatLng(minLat - 0.015, minLng - 0.015),
        northeast: LatLng(maxLat + 0.015, maxLng + 0.015),
      );

      _mapController?.animateCamera(CameraUpdate.newLatLngBounds(bounds, 32));
    } catch (_) {
      // Fallback to center on default city
      _mapController?.animateCamera(
        CameraUpdate.newLatLngZoom(_defaultCenter, 12.8),
      );
    }
  }

  Widget _buildStaffDetailCard(FleetStaffLocation staff) {
    final isSales = staff.role == 'SALES';
    final roleColor = isSales ? const Color(0xFF2563EB) : const Color(0xFF059669);

    final statusBg = switch (staff.status) {
      'IN_VISIT' => const Color(0xFFEFF6FF),
      'DELIVERING' => const Color(0xFFECFDF5),
      'MOVING' => const Color(0xFFFEF3C7),
      _ => const Color(0xFFF1F5F9),
    };

    final statusFg = switch (staff.status) {
      'IN_VISIT' => const Color(0xFF1D4ED8),
      'DELIVERING' => const Color(0xFF047857),
      'MOVING' => const Color(0xFFB45309),
      _ => const Color(0xFF475569),
    };

    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: roleColor.withValues(alpha: 0.4), width: 1.5),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.15),
            blurRadius: 10,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Expanded(
                child: Row(
                  children: [
                    CircleAvatar(
                      radius: 16,
                      backgroundColor: roleColor.withValues(alpha: 0.15),
                      child: Icon(
                        isSales ? Icons.person : Icons.local_shipping,
                        color: roleColor,
                        size: 18,
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            staff.name,
                            style: const TextStyle(fontWeight: FontWeight.w900, fontSize: 14),
                          ),
                          Text(
                            staff.vehicleOrBeat,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(fontSize: 10.5, color: Color(0xFF64748B), fontWeight: FontWeight.w600),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
              IconButton(
                padding: EdgeInsets.zero,
                constraints: const BoxConstraints(),
                icon: const Icon(Icons.close, size: 18, color: Color(0xFF94A3B8)),
                onPressed: () => setState(() => _selectedStaff = null),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
            decoration: BoxDecoration(
              color: statusBg,
              borderRadius: BorderRadius.circular(6),
            ),
            child: Row(
              children: [
                Icon(
                  staff.status == 'MOVING' ? Icons.navigation : Icons.place,
                  size: 12,
                  color: statusFg,
                ),
                const SizedBox(width: 4),
                Expanded(
                  child: Text(
                    '${staff.status}: ${staff.currentTarget} • ${staff.totalTasks > 0 && staff.completedTasks >= staff.totalTasks ? "Route Over ✅" : "Active"}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 11, fontWeight: FontWeight.w800, color: statusFg),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Text(
                          isSales ? 'Visits Completed' : 'Drops Completed',
                          style: const TextStyle(fontSize: 10, color: Color(0xFF64748B), fontWeight: FontWeight.w600),
                        ),
                        Text(
                          '${staff.completedTasks} / ${staff.totalTasks}',
                          style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w900, color: Color(0xFF0F172A)),
                        ),
                      ],
                    ),
                    const SizedBox(height: 3),
                    ClipRRect(
                      borderRadius: BorderRadius.circular(4),
                      child: LinearProgressIndicator(
                        value: staff.totalTasks > 0 ? (staff.completedTasks / staff.totalTasks) : 0,
                        minHeight: 6,
                        backgroundColor: const Color(0xFFE2E8F0),
                        valueColor: AlwaysStoppedAnimation<Color>(roleColor),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 12),
              Column(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Icon(Icons.battery_charging_full, size: 12, color: Color(0xFF10B981)),
                      const SizedBox(width: 2),
                      Text('${staff.batteryPct}%', style: const TextStyle(fontSize: 10, fontWeight: FontWeight.bold)),
                    ],
                  ),
                  if (staff.speedKmh > 0)
                    Text('${staff.speedKmh.toStringAsFixed(0)} km/h', style: const TextStyle(fontSize: 10, color: Color(0xFF64748B)))
                  else
                    const Text('Stationary', style: TextStyle(fontSize: 10, color: Color(0xFF64748B))),
                ],
              ),
            ],
          ),
          const SizedBox(height: 8),
          // Live Telemetry: Distance & Shift Duration
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
            decoration: BoxDecoration(
              color: const Color(0xFFF8FAFC),
              borderRadius: BorderRadius.circular(8),
              border: Border.all(color: const Color(0xFFE2E8F0)),
            ),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceAround,
              children: [
                Row(
                  children: [
                    const Icon(Icons.directions_walk_rounded, size: 13, color: Color(0xFF2563EB)),
                    const SizedBox(width: 4),
                    Text(
                      '${staff.distanceTravelledKm.toStringAsFixed(1)} km',
                      style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w800, color: Color(0xFF0F172A)),
                    ),
                  ],
                ),
                Container(height: 12, width: 1, color: const Color(0xFFCBD5E1)),
                Row(
                  children: [
                    const Icon(Icons.timer_outlined, size: 13, color: Color(0xFF059669)),
                    const SizedBox(width: 4),
                    Text(
                      '${staff.travelDurationMinutes ~/ 60}h ${staff.travelDurationMinutes % 60}m',
                      style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w800, color: Color(0xFF0F172A)),
                    ),
                  ],
                ),
                Container(height: 12, width: 1, color: const Color(0xFFCBD5E1)),
                Row(
                  children: [
                    const Icon(Icons.history_rounded, size: 13, color: Color(0xFF7C3AED)),
                    const SizedBox(width: 4),
                    InkWell(
                      onTap: () => _openVisitAuditSheet(staff),
                      child: Text(
                        '${staff.visitAuditLogs.length} Visits (Audit)',
                        style: const TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w800,
                          color: Color(0xFF7C3AED),
                          decoration: TextDecoration.underline,
                        ),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(height: 8),
          // Admin & Owner Controls: Role & Route Allocation
          Row(
            children: [
              if (!widget.phase1ShopsRoutesOnly) ...[
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: () => _openChangeRoleDialog(staff),
                    icon: const Icon(Icons.badge_outlined, size: 13),
                    label: Text('Role: ${staff.role}', style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w700)),
                    style: OutlinedButton.styleFrom(
                      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
                      side: const BorderSide(color: Color(0xFFCBD5E1)),
                      foregroundColor: const Color(0xFF334155),
                    ),
                  ),
                ),
                const SizedBox(width: 8),
              ],
              if (isSales)
                Expanded(
                  child: ElevatedButton.icon(
                    onPressed: () => _openAssignRoutesDialog(staff),
                    icon: const Icon(Icons.alt_route_rounded, size: 13),
                    label: Text(
                      'Routes (${staff.assignedRouteIds.length}/2)',
                      style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w700),
                    ),
                    style: ElevatedButton.styleFrom(
                      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
                      backgroundColor: const Color(0xFF2563EB),
                      foregroundColor: Colors.white,
                      elevation: 0,
                    ),
                  ),
                )
              else
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: () => _openVisitAuditSheet(staff),
                    icon: const Icon(Icons.receipt_long_rounded, size: 13),
                    label: const Text('View Timeline', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700)),
                    style: OutlinedButton.styleFrom(
                      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
                      side: const BorderSide(color: Color(0xFFCBD5E1)),
                      foregroundColor: const Color(0xFF334155),
                    ),
                  ),
                ),
            ],
          ),
        ],
      ),
    );
  }

  void _openAssignRoutesDialog(FleetStaffLocation staff) {
    final allRoutes = widget.api.getDynamicBeatRoutes(forCurrentRoleOnly: false)
        .where((r) => r['id'] != 'all')
        .toList();
    List<String> selected = List<String>.from(staff.assignedRouteIds);

    showDialog(
      context: context,
      builder: (ctx) {
        return StatefulBuilder(
          builder: (context, setDialogState) {
            return AlertDialog(
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
              title: Row(
                children: [
                  const Icon(Icons.alt_route_rounded, color: Color(0xFF2563EB)),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text('Assign Routes: ${staff.name}', style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w800)),
                        const Text('Admin / Owner Authority • Max 2 Routes', style: TextStyle(fontSize: 11, color: Color(0xFF64748B))),
                      ],
                    ),
                  ),
                ],
              ),
              content: SizedBox(
                width: double.maxFinite,
                child: ListView(
                  shrinkWrap: true,
                  children: allRoutes.map((r) {
                    final rId = r['id'] as String;
                    final isChecked = selected.contains(rId);
                    final color = r['color'] as Color;
                    return CheckboxListTile(
                      dense: true,
                      activeColor: color,
                      title: Text(r['name'] as String, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13)),
                      subtitle: Text('${r['code']} • ${r['count']} shops', style: const TextStyle(fontSize: 11)),
                      value: isChecked,
                      onChanged: (val) {
                        setDialogState(() {
                          if (val == true) {
                            if (selected.length < 2) {
                              selected.add(rId);
                            } else {
                              ScaffoldMessenger.of(context).showSnackBar(
                                const SnackBar(
                                  content: Text('Limit Reached: A salesperson can be assigned at most 2 routes.'),
                                  backgroundColor: Colors.orange,
                                  duration: Duration(seconds: 2),
                                ),
                              );
                            }
                          } else {
                            selected.remove(rId);
                          }
                        });
                      },
                    );
                  }).toList(),
                ),
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(ctx),
                  child: const Text('Cancel'),
                ),
                ElevatedButton(
                  onPressed: selected.isEmpty
                      ? null
                      : () {
                          final callerRole = widget.isOwner ? 'OWNER' : 'ADMIN';
                          widget.api.assignSalespersonRoutes(
                            staffId: staff.id,
                            routeIds: selected,
                            callerRole: callerRole,
                          );
                          Navigator.pop(ctx);
                          setState(() {
                            _selectedStaff = widget.api.liveFleetStaff.cast<FleetStaffLocation?>().firstWhere(
                              (s) => s?.id == staff.id,
                              orElse: () => null,
                            );
                          });
                          ScaffoldMessenger.of(context).showSnackBar(
                            SnackBar(
                              content: Text('✓ Routes assigned to ${staff.name} (${selected.length} beats)'),
                              backgroundColor: const Color(0xFF0F172A),
                            ),
                          );
                        },
                  style: ElevatedButton.styleFrom(
                    backgroundColor: const Color(0xFF2563EB),
                    foregroundColor: Colors.white,
                  ),
                  child: const Text('Save Allocation'),
                ),
              ],
            );
          },
        );
      },
    );
  }

  void _openChangeRoleDialog(FleetStaffLocation staff) {
    String selectedRole = staff.role;
    const roles = ['SALES', 'WAREHOUSE', 'DELIVERY', 'ADMIN', 'OWNER'];

    showDialog(
      context: context,
      builder: (ctx) {
        return StatefulBuilder(
          builder: (context, setDialogState) {
            return AlertDialog(
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
              title: Row(
                children: [
                  const Icon(Icons.manage_accounts_rounded, color: Color(0xFF0F172A)),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text('Change Role: ${staff.name}', style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w800)),
                        const Text('Admin / Owner Authority Only', style: TextStyle(fontSize: 11, color: Color(0xFF64748B))),
                      ],
                    ),
                  ),
                ],
              ),
              content: Column(
                mainAxisSize: MainAxisSize.min,
                children: roles.map((r) {
                  return RadioListTile<String>(
                    dense: true,
                    title: Text(r, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13)),
                    value: r,
                    groupValue: selectedRole,
                    onChanged: (val) {
                      if (val != null) {
                        setDialogState(() => selectedRole = val);
                      }
                    },
                  );
                }).toList(),
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(ctx),
                  child: const Text('Cancel'),
                ),
                ElevatedButton(
                  onPressed: () {
                    final callerRole = widget.isOwner ? 'OWNER' : 'ADMIN';
                    widget.api.assignStaffRole(
                      staffId: staff.id,
                      newRole: selectedRole,
                      callerRole: callerRole,
                    );
                    Navigator.pop(ctx);
                    setState(() {
                      _selectedStaff = widget.api.liveFleetStaff.cast<FleetStaffLocation?>().firstWhere(
                        (s) => s?.id == staff.id,
                        orElse: () => null,
                      );
                    });
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(
                        content: Text('✓ ${staff.name} role updated to $selectedRole'),
                        backgroundColor: const Color(0xFF0F172A),
                      ),
                    );
                  },
                  style: ElevatedButton.styleFrom(
                    backgroundColor: const Color(0xFF0F172A),
                    foregroundColor: Colors.white,
                  ),
                  child: const Text('Confirm Role'),
                ),
              ],
            );
          },
        );
      },
    );
  }

  String _formatDurationSeconds(int totalSeconds) {
    final secs = totalSeconds < 0 ? 0 : totalSeconds;
    final h = secs ~/ 3600;
    final m = (secs % 3600) ~/ 60;
    final s = secs % 60;
    if (h > 0) return '${h}h ${m}m';
    if (m > 0) return '${m}m ${s}s';
    return '${s}s';
  }

  void _openVisitAuditSheet(FleetStaffLocation staff) {
    Timer? sheetTicker;
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(20))),
      builder: (ctx) {
        return StatefulBuilder(
          builder: (context, setSheetState) {
            sheetTicker ??= Timer.periodic(const Duration(seconds: 1), (_) {
              if (context.mounted) setSheetState(() {});
            });
            return ListenableBuilder(
              listenable: widget.api,
              builder: (context, _) {
                final liveStaff = widget.api.liveFleetStaff.firstWhere(
                  (s) => s.id == staff.id,
                  orElse: () => staff,
                );
                final logs = <RetailerVisitLog>[
                  ...liveStaff.visitAuditLogs,
                  ...widget.api.visitLogs.where(
                    (v) =>
                        v.salesmanName.toLowerCase() == liveStaff.name.toLowerCase() &&
                        !liveStaff.visitAuditLogs.any((e) => e.id == v.id),
                  ),
                ];
                final now = DateTime.now();
                final totalShopSecs = logs.fold<int>(0, (sum, l) {
                  final end = l.checkOutTime ?? now;
                  return sum + end.difference(l.checkInTime).inSeconds.clamp(0, 86400);
                });
                final routeOver = liveStaff.totalTasks > 0 && liveStaff.completedTasks >= liveStaff.totalTasks;
                final routeDur = liveStaff.travelDurationMinutes >= 60
                    ? '${liveStaff.travelDurationMinutes ~/ 60}h ${liveStaff.travelDurationMinutes % 60}m'
                    : '${liveStaff.travelDurationMinutes}m';

                return DraggableScrollableSheet(
                  initialChildSize: 0.65,
                  maxChildSize: 0.88,
                  minChildSize: 0.4,
                  expand: false,
                  builder: (context, scrollController) {
                    return Container(
                      padding: const EdgeInsets.all(16),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Center(
                            child: Container(
                              width: 40,
                              height: 4,
                              decoration: BoxDecoration(color: Colors.grey.shade300, borderRadius: BorderRadius.circular(2)),
                            ),
                          ),
                          const SizedBox(height: 12),
                          Row(
                            children: [
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      '${liveStaff.name} • Live Shop & Route History',
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: const TextStyle(fontSize: 15.5, fontWeight: FontWeight.w800),
                                    ),
                                    Text(
                                      '${liveStaff.vehicleOrBeat} • ${liveStaff.distanceTravelledKm.toStringAsFixed(1)} km',
                                      style: const TextStyle(fontSize: 11.5, color: Color(0xFF64748B)),
                                    ),
                                  ],
                                ),
                              ),
                              const SizedBox(width: 8),
                              Container(
                                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                                decoration: BoxDecoration(
                                  color: routeOver ? const Color(0xFFDCFCE7) : const Color(0xFFEFF6FF),
                                  borderRadius: BorderRadius.circular(6),
                                  border: Border.all(color: routeOver ? const Color(0xFF86EFAC) : const Color(0xFFBFDBFE)),
                                ),
                                child: Text(
                                  routeOver ? 'Route Over ✅' : 'Live • ${logs.length} Shops',
                                  style: TextStyle(
                                    fontSize: 11,
                                    fontWeight: FontWeight.w800,
                                    color: routeOver ? const Color(0xFF15803D) : const Color(0xFF1D4ED8),
                                  ),
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 10),
                          Container(
                            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                            decoration: BoxDecoration(
                              color: const Color(0xFFF8FAFC),
                              borderRadius: BorderRadius.circular(10),
                              border: Border.all(color: const Color(0xFFE2E8F0)),
                            ),
                            child: Row(
                              children: [
                                Expanded(
                                  child: Column(
                                    children: [
                                      const Text('In Route Time', style: TextStyle(fontSize: 10, color: Color(0xFF64748B), fontWeight: FontWeight.w600)),
                                      const SizedBox(height: 2),
                                      Text(routeDur, style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w900, color: Color(0xFF0F172A))),
                                    ],
                                  ),
                                ),
                                Container(height: 24, width: 1, color: const Color(0xFFCBD5E1)),
                                Expanded(
                                  child: Column(
                                    children: [
                                      const Text('Total Shop Time', style: TextStyle(fontSize: 10, color: Color(0xFF64748B), fontWeight: FontWeight.w600)),
                                      const SizedBox(height: 2),
                                      Text(_formatDurationSeconds(totalShopSecs), style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w900, color: Color(0xFF2563EB))),
                                    ],
                                  ),
                                ),
                                Container(height: 24, width: 1, color: const Color(0xFFCBD5E1)),
                                Expanded(
                                  child: Column(
                                    children: [
                                      const Text('Stops Done', style: TextStyle(fontSize: 10, color: Color(0xFF64748B), fontWeight: FontWeight.w600)),
                                      const SizedBox(height: 2),
                                      Text('${liveStaff.completedTasks}/${liveStaff.totalTasks}', style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w900, color: Color(0xFF059669))),
                                    ],
                                  ),
                                ),
                              ],
                            ),
                          ),
                          const Divider(height: 20),
                          if (logs.isEmpty)
                            const Expanded(
                              child: Center(
                                child: Text('No store visits recorded for this shift yet.', style: TextStyle(color: Color(0xFF94A3B8))),
                              ),
                            )
                          else
                            Expanded(
                              child: ListView.builder(
                                controller: scrollController,
                                itemCount: logs.length,
                                itemBuilder: (ctx, idx) {
                                  final log = logs[idx];
                                  final timeStr = '${log.checkInTime.hour.toString().padLeft(2, '0')}:${log.checkInTime.minute.toString().padLeft(2, '0')}';
                                  final checkOutStr = log.checkOutTime != null
                                      ? '${log.checkOutTime!.hour.toString().padLeft(2, '0')}:${log.checkOutTime!.minute.toString().padLeft(2, '0')}'
                                      : 'Active Now';
                                  final spentSecs = (log.checkOutTime ?? now).difference(log.checkInTime).inSeconds.clamp(0, 86400);
                                  final spentLabel = _formatDurationSeconds(spentSecs);

                                  return Container(
                                    margin: const EdgeInsets.only(bottom: 10),
                                    padding: const EdgeInsets.all(12),
                                    decoration: BoxDecoration(
                                      color: const Color(0xFFF8FAFC),
                                      borderRadius: BorderRadius.circular(10),
                                      border: Border.all(color: log.checkOutTime == null ? const Color(0xFF93C5FD) : const Color(0xFFE2E8F0)),
                                    ),
                                    child: Column(
                                      crossAxisAlignment: CrossAxisAlignment.start,
                                      children: [
                                        Row(
                                          children: [
                                            Expanded(
                                              child: Text(log.shopName, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 13.5)),
                                            ),
                                            const SizedBox(width: 6),
                                            Container(
                                              padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                                              decoration: BoxDecoration(
                                                color: log.checkOutTime == null ? const Color(0xFFDBEAFE) : const Color(0xFFEDE9FE),
                                                borderRadius: BorderRadius.circular(5),
                                              ),
                                              child: Text(
                                                '⏱️ $spentLabel',
                                                style: TextStyle(
                                                  fontSize: 10.5,
                                                  fontWeight: FontWeight.w900,
                                                  color: log.checkOutTime == null ? const Color(0xFF1D4ED8) : const Color(0xFF6D28D9),
                                                ),
                                              ),
                                            ),
                                            const SizedBox(width: 6),
                                            Container(
                                              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                                              decoration: BoxDecoration(
                                                color: log.orderPlaced ? const Color(0xFFDCFCE7) : const Color(0xFFF1F5F9),
                                                borderRadius: BorderRadius.circular(4),
                                              ),
                                              child: Text(
                                                log.orderPlaced ? '₹${(log.orderAmountPaise / 100).toStringAsFixed(0)}' : 'No Order',
                                                style: TextStyle(
                                                  fontSize: 10.5,
                                                  fontWeight: FontWeight.w800,
                                                  color: log.orderPlaced ? const Color(0xFF15803D) : const Color(0xFF64748B),
                                                ),
                                              ),
                                            ),
                                          ],
                                        ),
                                        const SizedBox(height: 5),
                                        Row(
                                          children: [
                                            const Icon(Icons.access_time_rounded, size: 12, color: Color(0xFF64748B)),
                                            const SizedBox(width: 4),
                                            Expanded(
                                              child: Text(
                                                'In: $timeStr • Out: $checkOutStr • ${log.routeName ?? "Route"}',
                                                maxLines: 1,
                                                overflow: TextOverflow.ellipsis,
                                                style: const TextStyle(fontSize: 11, color: Color(0xFF64748B), fontWeight: FontWeight.w600),
                                              ),
                                            ),
                                            if (log.inGeofence) ...[
                                              const SizedBox(width: 6),
                                              const Icon(Icons.verified, size: 12, color: Color(0xFF16A34A)),
                                              const SizedBox(width: 2),
                                              const Text('Geofenced', style: TextStyle(fontSize: 10, color: Color(0xFF16A34A), fontWeight: FontWeight.bold)),
                                            ],
                                          ],
                                        ),
                                      ],
                                    ),
                                  );
                                },
                              ),
                            ),
                        ],
                      ),
                    );
                  },
                );
              },
            );
          },
        );
      },
    ).whenComplete(() => sheetTicker?.cancel());
  }
}

/// Stylized Operational Radar Canvas Backdrop
/// Guarantees that the Admin & Owner Fleet Radar renders crisp road corridors,
/// landmarks, and fleet pins instantly even if Google Maps SDK is establishing connections.
class _AdminRadarBackdropPainter extends CustomPainter {
  final List<FleetStaffLocation> staff;
  final LatLng depotPos;

  _AdminRadarBackdropPainter({
    required this.staff,
    required this.depotPos,
  });

  @override
  void paint(Canvas canvas, Size size) {
    // 1. Map Canvas Background
    final bgPaint = Paint()..color = const Color(0xFFF8FAFC);
    canvas.drawRect(Rect.fromLTWH(0, 0, size.width, size.height), bgPaint);

    // 2. City Heritage & Park Regions
    final parkPaint = Paint()..color = const Color(0xFFDCFCE7).withValues(alpha: 0.6);
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromLTWH(size.width * 0.52, size.height * 0.08, size.width * 0.35, size.height * 0.22),
        const Radius.circular(16),
      ),
      parkPaint,
    );
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromLTWH(size.width * 0.08, size.height * 0.45, size.width * 0.30, size.height * 0.20),
        const Radius.circular(14),
      ),
      parkPaint,
    );

    // 3. Grid Streets
    final streetPaint = Paint()
      ..color = const Color(0xFFE2E8F0)
      ..strokeWidth = 2.5;

    for (double y = 30; y < size.height; y += 50) {
      canvas.drawLine(Offset(0, y), Offset(size.width, y), streetPaint);
    }
    for (double x = 40; x < size.width; x += 65) {
      canvas.drawLine(Offset(x, 0), Offset(x, size.height), streetPaint);
    }

    // 4. Main Arterial Roads (Jodhpur Highway Corridors)
    final highwayPaint = Paint()
      ..color = const Color(0xFFCBD5E1)
      ..strokeWidth = 8.0
      ..strokeCap = StrokeCap.round;

    final road1 = Path()
      ..moveTo(0, size.height * 0.70)
      ..cubicTo(size.width * 0.35, size.height * 0.60, size.width * 0.60, size.height * 0.35, size.width, size.height * 0.20);
    canvas.drawPath(road1, highwayPaint);

    final road2 = Path()
      ..moveTo(size.width * 0.30, 0)
      ..lineTo(size.width * 0.40, size.height);
    canvas.drawPath(road2, highwayPaint);

    // 5. Central Godown Depot Marker (Basni Dispatch Hub)
    final depotOffset = Offset(size.width * 0.25, size.height * 0.75);
    final pulsePaint = Paint()
      ..color = const Color(0xFFD97706).withValues(alpha: 0.2)
      ..style = PaintingStyle.fill;
    canvas.drawCircle(depotOffset, 24, pulsePaint);

    final depotCore = Paint()..color = const Color(0xFFD97706);
    final borderPaint = Paint()
      ..color = Colors.white
      ..strokeWidth = 2.5
      ..style = PaintingStyle.stroke;
    canvas.drawCircle(depotOffset, 12, depotCore);
    canvas.drawCircle(depotOffset, 12, borderPaint);

    // 6. Draw Staff Pins on Canvas
    for (int i = 0; i < staff.length; i++) {
      final s = staff[i];
      final isSales = s.role == 'SALES';
      // Deterministic layout offsets around city corridors
      final staffOffset = Offset(
        size.width * (0.20 + ((i * 0.22) % 0.65)),
        size.height * (0.25 + ((i * 0.18) % 0.55)),
      );

      final staffColor = isSales ? const Color(0xFF2563EB) : const Color(0xFF059669);
      final staffPaint = Paint()..color = staffColor;

      // Outer radar glow
      final glowPaint = Paint()
        ..color = staffColor.withValues(alpha: 0.22)
        ..style = PaintingStyle.fill;
      canvas.drawCircle(staffOffset, 18, glowPaint);

      // Core pin
      canvas.drawCircle(staffOffset, 10, staffPaint);
      canvas.drawCircle(staffOffset, 10, borderPaint);
    }
  }

  @override
  bool shouldRepaint(covariant _AdminRadarBackdropPainter oldDelegate) => true;
}
