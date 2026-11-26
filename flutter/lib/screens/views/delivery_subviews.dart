import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';
import '../../features/sales/routing/beat_road_geometry_service.dart';
import '../../l10n/warehouse_delivery_strings.dart';
import '../../models/models.dart';
import '../../services/api_service.dart';
import '../../theme/airbnb_theme.dart';
import 'van_settlement_dialog.dart';

/// 1. Delivery Trips View: Multi-Route Manifest, Live Driving Map, and Unique Parcel Tracking.
class DeliveryTripsView extends StatefulWidget {
  final ApiService api;
  const DeliveryTripsView({super.key, required this.api});

  @override
  State<DeliveryTripsView> createState() => _DeliveryTripsViewState();
}

class _DeliveryTripsViewState extends State<DeliveryTripsView> {
  String _selectedRouteFilter = 'all';
  bool _showMap = true;
  GoogleMapController? _mapController;
  final TextEditingController _otpCtrl = TextEditingController();

  @override
  void dispose() {
    _otpCtrl.dispose();
    super.dispose();
  }

  void _showOtpDialog(DeliveryStop stop) {
    _otpCtrl.clear();
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        title: Row(
          children: const [
            Icon(Icons.verified_user, color: Color(0xFF10B981)),
            SizedBox(width: 8),
            Expanded(
              child: Text(
                'Delivery OTP Verification',
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 15.5, fontWeight: FontWeight.w800),
              ),
            ),
          ],
        ),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Shop: ${stop.shopName}', style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13)),
            const SizedBox(height: 2),
            Text('Tracking: ${stop.displayParcelId}', style: const TextStyle(fontSize: 11, color: Color(0xFF6C5CE7), fontWeight: FontWeight.bold)),
            const SizedBox(height: 4),
            Text('COD to Collect: ₹${stop.codAmountRupees.toStringAsFixed(0)}',
                style: const TextStyle(fontSize: 12, color: AirbnbTheme.coral, fontWeight: FontWeight.w700)),
            const SizedBox(height: 12),
            Container(
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: const Color(0xFFFFF8E1),
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: const Color(0xFFFFECB3)),
              ),
              child: Row(
                children: [
                  const Icon(Icons.info_outline, size: 16, color: Color(0xFFF57F17)),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text('Enter OTP provided by retailer:\n(Demo Code: ${stop.serverOtp})',
                        style: const TextStyle(fontSize: 11, color: Color(0xFFF57F17), fontWeight: FontWeight.w600)),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 14),
            TextField(
              controller: _otpCtrl,
              keyboardType: TextInputType.number,
              maxLength: 6,
              autofocus: true,
              style: const TextStyle(fontSize: 22, letterSpacing: 8, fontWeight: FontWeight.w800),
              textAlign: TextAlign.center,
              decoration: InputDecoration(
                hintText: '• • • • • •',
                counterText: '',
                border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
              ),
            ),
          ],
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
          ElevatedButton(
            onPressed: () {
              final entered = _otpCtrl.text.trim();
              final ok = widget.api.confirmDeliveryWithOtp(stop.id, entered);
              if (ok) {
                Navigator.pop(ctx);
                setState(() {});
                ScaffoldMessenger.of(context).showSnackBar(
                  SnackBar(
                    content: Text('Delivery confirmed & ₹${stop.codAmountRupees.toStringAsFixed(0)} cash recorded for ${stop.shopName}!'),
                    backgroundColor: const Color(0xFF10B981),
                  ),
                );
              } else {
                ScaffoldMessenger.of(context).showSnackBar(
                  const SnackBar(content: Text('Invalid OTP! Please enter correct 6-digit code.'), backgroundColor: Colors.red),
                );
              }
            },
            style: ElevatedButton.styleFrom(
              backgroundColor: const Color(0xFF10B981),
              foregroundColor: Colors.white,
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
            ),
            child: const Text('Confirm Delivery'),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final allStops = widget.api.deliveryStops;
    final filteredStops = allStops.where((s) {
      if (_selectedRouteFilter == 'all') return true;
      return s.routeId == _selectedRouteFilter;
    }).toList();

    // Extract distinct routes carried on this van
    final distinctRoutes = <String, String>{};
    for (final s in allStops) {
      if (s.routeId != null) {
        distinctRoutes[s.routeId!] = s.routeName ?? 'Route Beat';
      }
    }

    final totalStops = allStops.length;
    final deliveredStops = allStops.where((s) => s.isDelivered).length;
    final totalCodPaise = allStops.fold(0, (sum, s) => sum + s.codAmountPaise);

    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // 1. ACTIVE MULTI-ROUTE VEHICLE DISPATCH BANNER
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
                            child: const Icon(Icons.local_shipping, color: Colors.white, size: 16),
                          ),
                          const SizedBox(width: 8),
                          const Flexible(
                            child: Text(
                              'MULTI-ROUTE CONSOLIDATED DISPATCH',
                              overflow: TextOverflow.ellipsis,
                              maxLines: 1,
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
                      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
                      decoration: BoxDecoration(
                        color: Colors.white.withValues(alpha: 0.2),
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: Text(
                        '$deliveredStops / $totalStops Delivered',
                        style: const TextStyle(color: Colors.white, fontSize: 10, fontWeight: FontWeight.bold),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                Text('Vehicle: ${widget.api.carNumber}', style: const TextStyle(color: Colors.white, fontSize: 18, fontWeight: FontWeight.w800)),
                const SizedBox(height: 2),
                Text(
                  'Carrying ${distinctRoutes.length} Routes Simultaneously • ₹${(totalCodPaise / 100).toStringAsFixed(0)} Total COD',
                  style: const TextStyle(color: Color(0xFFD1FAE5), fontSize: 11.5),
                ),
              ],
            ),
          ),

          const SizedBox(height: 12),

          // 2. MULTI-ROUTE FILTER CHIPS
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Expanded(
                child: SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: Row(
                    children: [
                      _buildRouteFilterChip('all', 'All Routes on Van ($totalStops)'),
                      ...distinctRoutes.entries.map((entry) {
                        final rId = entry.key;
                        final rName = entry.value;
                        final count = allStops.where((s) => s.routeId == rId).length;
                        return Padding(
                          padding: const EdgeInsets.only(left: 6),
                          child: _buildRouteFilterChip(rId, '$rName ($count)'),
                        );
                      }),
                    ],
                  ),
                ),
              ),
              const SizedBox(width: 8),
              // Map toggle
              IconButton(
                padding: EdgeInsets.zero,
                constraints: const BoxConstraints(),
                icon: Icon(_showMap ? Icons.map : Icons.map_outlined, color: const Color(0xFF047857), size: 22),
                tooltip: 'Toggle Driving Map',
                onPressed: () => setState(() => _showMap = !_showMap),
              ),
            ],
          ),

          const SizedBox(height: 12),

          // 3. INTERACTIVE MULTI-ROUTE DELIVERY MAP
          if (_showMap) ...[
            _buildDeliveryRoadMap(filteredStops),
            const SizedBox(height: 14),
          ],

          // 4. STOP-BY-STOP MANIFEST WITH UNIQUE TRACKING & UNIFIED SHIPMENT ASSURANCE
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              const Expanded(
                child: Text(
                  'Trip Delivery Stops & Parcels',
                  style: TextStyle(fontSize: 15, fontWeight: FontWeight.w900),
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              const SizedBox(width: 8),
              Text(
                'Showing ${filteredStops.length} stops',
                style: const TextStyle(fontSize: 11, color: AirbnbTheme.grey, fontWeight: FontWeight.w600),
              ),
            ],
          ),
          const SizedBox(height: 10),

          ...filteredStops.asMap().entries.map((entry) {
            final idx = entry.key;
            final s = entry.value;

            return Container(
              margin: const EdgeInsets.only(bottom: 12),
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(14),
                border: Border.all(
                  color: s.isDelivered ? const Color(0xFF10B981) : const Color(0xFFE2E8F0),
                  width: s.isDelivered ? 1.5 : 1.0,
                ),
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
                  // Row 1: Stop #, Shop Name, Status Pill
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      CircleAvatar(
                        radius: 13,
                        backgroundColor: s.isDelivered ? const Color(0xFF10B981) : const Color(0xFF047857),
                        child: Text('${idx + 1}', style: const TextStyle(color: Colors.white, fontSize: 11, fontWeight: FontWeight.w800)),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(s.shopName, style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 14)),
                            Text('${s.ownerName} • ${s.phone}', style: const TextStyle(fontSize: 11, color: AirbnbTheme.grey)),
                          ],
                        ),
                      ),
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                        decoration: BoxDecoration(
                          color: s.isDelivered ? const Color(0xFFDCFCE7) : const Color(0xFFFEF3C7),
                          borderRadius: BorderRadius.circular(6),
                        ),
                        child: Text(
                          s.isDelivered ? 'DELIVERED' : 'PENDING',
                          style: TextStyle(
                            fontSize: 9.5,
                            fontWeight: FontWeight.w800,
                            color: s.isDelivered ? const Color(0xFF15803D) : const Color(0xFFB45309),
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),

                  // Row 2: Unique Tracking & Route Origin Badges
                  Wrap(
                    spacing: 6,
                    runSpacing: 4,
                    children: [
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
                        decoration: BoxDecoration(
                          color: const Color(0xFFEFF6FF),
                          borderRadius: BorderRadius.circular(6),
                          border: Border.all(color: const Color(0xFFBFDBFE)),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            const Icon(Icons.qr_code, size: 12, color: Color(0xFF1D4ED8)),
                            const SizedBox(width: 3),
                            Text(
                              'PARCEL: ${s.displayParcelId}',
                              style: const TextStyle(fontSize: 9.5, fontWeight: FontWeight.w800, color: Color(0xFF1D4ED8)),
                            ),
                          ],
                        ),
                      ),
                      if (s.routeName != null)
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
                          decoration: BoxDecoration(
                            color: const Color(0xFFF5F3FF),
                            borderRadius: BorderRadius.circular(6),
                            border: Border.all(color: const Color(0xFFDDD6FE)),
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              const Icon(Icons.alt_route, size: 12, color: Color(0xFF6D28D9)),
                              const SizedBox(width: 3),
                              Text(
                                s.routeName!,
                                style: const TextStyle(fontSize: 9.5, fontWeight: FontWeight.w700, color: Color(0xFF6D28D9)),
                              ),
                            ],
                          ),
                        ),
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
                            const SizedBox(width: 3),
                            Text(
                              'UNIFIED (NO SPLIT) • ${s.totalBoxes} Petis',
                              style: const TextStyle(fontSize: 9.5, fontWeight: FontWeight.w800, color: Color(0xFF15803D)),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),

                  const SizedBox(height: 8),

                  // Row 3: Address & Landmark
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(8),
                    decoration: BoxDecoration(
                      color: const Color(0xFFF8FAFC),
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Icon(Icons.place, size: 14, color: AirbnbTheme.coral),
                        const SizedBox(width: 6),
                        Expanded(
                          child: Text(
                            s.address,
                            style: const TextStyle(fontSize: 11, color: Color(0xFF334155), fontWeight: FontWeight.w600),
                          ),
                        ),
                      ],
                    ),
                  ),

                  const SizedBox(height: 10),

                  // Row 4: COD Amount & Action
                  Wrap(
                    alignment: WrapAlignment.spaceBetween,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Text('Cash on Delivery (COD)', style: TextStyle(fontSize: 10, color: AirbnbTheme.grey, fontWeight: FontWeight.w600)),
                          Text(
                            '₹${s.codAmountRupees.toStringAsFixed(0)}',
                            style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w900, color: AirbnbTheme.coral),
                          ),
                        ],
                      ),
                      if (!s.isDelivered)
                        ElevatedButton.icon(
                          icon: const Icon(Icons.check, size: 15),
                          label: const Text('Deliver & Verify OTP', style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w800)),
                          style: ElevatedButton.styleFrom(
                            backgroundColor: const Color(0xFF047857),
                            foregroundColor: Colors.white,
                            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                          ),
                          onPressed: () => _showOtpDialog(s),
                        )
                      else
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                          decoration: BoxDecoration(
                            color: const Color(0xFFDCFCE7),
                            borderRadius: BorderRadius.circular(8),
                          ),
                          child: const Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(Icons.check_circle, size: 14, color: Color(0xFF16A34A)),
                              SizedBox(width: 4),
                              Text('Cash Collected', style: TextStyle(fontSize: 11, fontWeight: FontWeight.bold, color: Color(0xFF15803D))),
                            ],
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
    );
  }

  Widget _buildRouteFilterChip(String key, String label) {
    final isSel = _selectedRouteFilter == key;
    return InkWell(
      onTap: () => setState(() => _selectedRouteFilter = key),
      borderRadius: BorderRadius.circular(8),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
        decoration: BoxDecoration(
          color: isSel ? const Color(0xFF047857) : const Color(0xFFF1F5F9),
          borderRadius: BorderRadius.circular(8),
          border: Border.all(color: isSel ? const Color(0xFF047857) : const Color(0xFFCBD5E1)),
        ),
        child: Text(
          label,
          style: TextStyle(
            fontSize: 11,
            fontWeight: FontWeight.w700,
            color: isSel ? Colors.white : const Color(0xFF334155),
          ),
        ),
      ),
    );
  }

  Widget _buildDeliveryRoadMap(List<DeliveryStop> stops) {
    final isChd = widget.api.activeTerritory == 'chandigarh';
    final vanLatLng = isChd ? const LatLng(30.7280, 76.7640) : const LatLng(26.2845, 73.0162);
    final godownLatLng = isChd ? const LatLng(30.7050, 76.7900) : const LatLng(26.2485, 73.0180);

    final markers = <Marker>{
      // Delivery Van Pin
      Marker(
        markerId: const MarkerId('delivery_van_current'),
        position: vanLatLng,
        icon: BitmapDescriptor.defaultMarkerWithHue(BitmapDescriptor.hueGreen),
        infoWindow: InfoWindow(
          title: isChd ? 'My Delivery Van (CH-01-GA-1234)' : 'My Delivery Van (RJ-19-GA-1234)',
          snippet: 'En Route to Next Drop',
        ),
        zIndexInt: 100,
      ),
      // Central Godown Depot
      Marker(
        markerId: const MarkerId('godown_depot_origin'),
        position: godownLatLng,
        icon: BitmapDescriptor.defaultMarkerWithHue(BitmapDescriptor.hueOrange),
        infoWindow: InfoWindow(
          title: isChd ? 'Chandigarh Industrial Area Depot' : 'Central FMCG Godown',
          snippet: 'Dispatch Origin Yard',
        ),
        zIndexInt: 90,
      ),
    };

    final routeIds = stops.map((s) => s.routeId).whereType<String>().toSet();
    final polylines = <Polyline>{};

    // Stop Destination Markers: ONLY visible when a specific route is selected!
    // In overview mode, map is clean with road lines only (no location pin icons: purple, blue, red etc.).
    if (_selectedRouteFilter != 'all') {
      final activeStops = stops.where((s) => s.routeId == _selectedRouteFilter).toList();
      for (int i = 0; i < activeStops.length; i++) {
        final s = activeStops[i];
        if (s.latitude != null && s.longitude != null) {
          final hue = BeatRouteColors.getHue(_selectedRouteFilter);

          markers.add(
            Marker(
              markerId: MarkerId(s.id),
              position: LatLng(s.latitude!, s.longitude!),
              icon: BitmapDescriptor.defaultMarkerWithHue(hue),
              alpha: s.isDelivered ? 0.6 : 1.0,
              infoWindow: InfoWindow(
                title: 'Stop ${i + 1}: ${s.shopName}',
                snippet: '${s.displayParcelId} • COD: ₹${s.codAmountRupees.toStringAsFixed(0)}',
              ),
            ),
          );
        }
      }
    }

    for (final rId in routeIds) {
      final isSel = _selectedRouteFilter == rId;
      if (_selectedRouteFilter != 'all' && !isSel) continue;

      final routeStops = stops.where((s) => s.routeId == rId && s.latitude != null && s.longitude != null).toList();
      final color = BeatRouteColors.getColor(rId);
      final roadPts = BeatRoadGeometryService.getRoadPoints(
        rId,
        routeStops.map((s) => RetailerShop(
          id: s.id,
          name: s.shopName,
          ownerName: '',
          phone: '',
          address: '',
          area: '',
          creditLimitPaise: 0,
          outstandingPaise: 0,
          latitude: s.latitude,
          longitude: s.longitude,
        )).toList(),
      );
      if (roadPts.isNotEmpty) {
        // Wide touch target polyline (38px)
        polylines.add(
          Polyline(
            polylineId: PolylineId('tap_del_road_$rId'),
            points: roadPts,
            color: color.withValues(alpha: 0.01),
            width: 38,
            consumeTapEvents: true,
            onTap: () {
              setState(() => _selectedRouteFilter = rId);
              _fitDeliveryMapToStops(routeStops);
            },
          ),
        );

        // Visible road polyline
        polylines.add(
          Polyline(
            polylineId: PolylineId('del_multi_road_$rId'),
            points: roadPts,
            color: color.withValues(alpha: 0.95),
            width: isSel ? 7 : 4,
            consumeTapEvents: true,
            onTap: () {
              setState(() => _selectedRouteFilter = rId);
              _fitDeliveryMapToStops(routeStops);
            },
            jointType: JointType.round,
            startCap: Cap.roundCap,
            endCap: Cap.roundCap,
          ),
        );
      }
    }

    return Container(
      height: 220,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: const Color(0xFF047857).withValues(alpha: 0.4), width: 1.5),
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(14),
        child: Stack(
          children: [
            GoogleMap(
              initialCameraPosition: CameraPosition(
                target: isChd ? const LatLng(30.7250, 76.7650) : const LatLng(26.2880, 73.0200),
                zoom: 12.8,
              ),
              gestureRecognizers: <Factory<OneSequenceGestureRecognizer>>{
                Factory<OneSequenceGestureRecognizer>(() => EagerGestureRecognizer()),
              },
              myLocationEnabled: false,
              myLocationButtonEnabled: false,
              markers: markers,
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
                        const Icon(Icons.directions_car, size: 12, color: Color(0xFF047857)),
                        const SizedBox(width: 4),
                        Text(
                          _selectedRouteFilter == 'all'
                              ? 'Tap road to focus delivery stops'
                              : 'Route: ${widget.api.getRouteName(_selectedRouteFilter)}',
                          style: const TextStyle(fontSize: 10, fontWeight: FontWeight.bold, color: Color(0xFF0F172A)),
                        ),
                      ],
                    ),
                  ),
                  if (_selectedRouteFilter != 'all') ...[
                    const SizedBox(width: 6),
                    InkWell(
                      onTap: () => setState(() => _selectedRouteFilter = 'all'),
                      borderRadius: BorderRadius.circular(6),
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                        decoration: BoxDecoration(
                          color: const Color(0xFF047857),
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

  void _fitDeliveryMapToStops(List<DeliveryStop> routeStops) {
    if (_mapController == null || routeStops.isEmpty) return;
    final located = routeStops.where((s) => s.latitude != null && s.longitude != null).toList();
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
}

/// 2. Delivery Stops View: Stop-by-stop queue with OTP verification.
class DeliveryStopsView extends StatefulWidget {
  final ApiService api;
  const DeliveryStopsView({super.key, required this.api});

  @override
  State<DeliveryStopsView> createState() => _DeliveryStopsViewState();
}

class _DeliveryStopsViewState extends State<DeliveryStopsView> {
  final TextEditingController _otpCtrl = TextEditingController();

  @override
  void dispose() {
    _otpCtrl.dispose();
    super.dispose();
  }

  void _showOtpDialog(DeliveryStop stop) {
    _otpCtrl.clear();
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        title: Row(
          children: const [
            Icon(Icons.science_outlined, color: Color(0xFFF57F17)),
            SizedBox(width: 8),
            Expanded(
              child: Text(
                'OTP Verification (Demo)',
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 15.5, fontWeight: FontWeight.w800),
              ),
            ),
          ],
        ),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Delivering to: ${stop.shopName}', style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13)),
            const SizedBox(height: 4),
            Text('COD Amount: ₹${stop.codAmountRupees.toStringAsFixed(0)}',
                style: const TextStyle(fontSize: 12, color: AirbnbTheme.coral, fontWeight: FontWeight.w700)),
            const SizedBox(height: 12),
            Container(
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: const Color(0xFFFFF8E1),
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: const Color(0xFFFFECB3)),
              ),
              child: Row(
                children: [
                  const Icon(Icons.info_outline, size: 16, color: Color(0xFFF57F17)),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text('[DEMO / TEST ONLY] Offline Demo Code: ${stop.serverOtp}\n(Backend SMS delivery gateway is not connected in this client pilot)',
                        style: const TextStyle(fontSize: 10.5, color: Color(0xFFF57F17), fontWeight: FontWeight.w600)),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 14),
            TextField(
              controller: _otpCtrl,
              keyboardType: TextInputType.number,
              maxLength: 6,
              autofocus: true,
              style: const TextStyle(fontSize: 22, letterSpacing: 8, fontWeight: FontWeight.w800),
              textAlign: TextAlign.center,
              decoration: InputDecoration(
                hintText: '• • • • • •',
                counterText: '',
                border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
              ),
            ),
          ],
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
          ElevatedButton(
            onPressed: () {
              final entered = _otpCtrl.text.trim();
              final ok = widget.api.confirmDeliveryWithOtp(stop.id, entered);
              if (ok) {
                Navigator.pop(ctx);
                setState(() {});
                ScaffoldMessenger.of(context).showSnackBar(
                  SnackBar(
                    content: Text('[DEMO TEST] Local delivery recorded for ${stop.shopName}. Not verified by backend SMS gateway.'),
                    backgroundColor: AirbnbTheme.dark,
                  ),
                );
              } else {
                ScaffoldMessenger.of(context).showSnackBar(
                  const SnackBar(content: Text('Invalid Demo OTP! Please enter the demo code shown above.'), backgroundColor: Colors.red),
                );
              }
            },
            style: ElevatedButton.styleFrom(
              backgroundColor: AirbnbTheme.dark,
              foregroundColor: Colors.white,
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
            ),
            child: const Text('Verify Demo Code'),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final stops = widget.api.deliveryStops;
    final s = WdStrings.current;

    return ListView.separated(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
      itemCount: stops.length,
      separatorBuilder: (_, _) => const SizedBox(height: 12),
      itemBuilder: (ctx, idx) {
        final stop = stops[idx];

        return Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(16),
            border: Border.all(
              color: stop.isDelivered ? const Color(0xFF10B981) : const Color(0xFFCBD5E1),
              width: stop.isDelivered ? 1.5 : 1,
            ),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: 0.04),
                blurRadius: 8,
                offset: const Offset(0, 2),
              ),
            ],
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // 1. SHOP NAME & STATUS BADGE
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          stop.shopName,
                          style: const TextStyle(fontWeight: FontWeight.w900, fontSize: 16, color: Color(0xFF0F172A)),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          stop.area,
                          style: const TextStyle(fontSize: 12, color: Color(0xFF64748B), fontWeight: FontWeight.w600),
                        ),
                      ],
                    ),
                  ),
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                    decoration: BoxDecoration(
                      color: stop.isDelivered ? const Color(0xFFDCFCE7) : const Color(0xFFFEF3C7),
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(color: stop.isDelivered ? const Color(0xFF86EFAC) : const Color(0xFFFDE68A)),
                    ),
                    child: Text(
                      stop.isDelivered ? s.deliveredBadge : s.deliveryPendingBadge,
                      style: TextStyle(
                        fontSize: 10.5,
                        fontWeight: FontWeight.w800,
                        color: stop.isDelivered ? const Color(0xFF15803D) : const Color(0xFFB45309),
                      ),
                    ),
                  ),
                ],
              ),

              const SizedBox(height: 8),

              // Unique Parcel ID & Route Origin & Unified Package (No Split)
              Wrap(
                spacing: 6,
                runSpacing: 4,
                children: [
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
                    decoration: BoxDecoration(
                      color: const Color(0xFFEFF6FF),
                      borderRadius: BorderRadius.circular(6),
                      border: Border.all(color: const Color(0xFFBFDBFE)),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Icon(Icons.qr_code, size: 12, color: Color(0xFF1D4ED8)),
                        const SizedBox(width: 3),
                        Text(
                          'PARCEL: ${stop.displayParcelId}',
                          style: const TextStyle(fontSize: 9.5, fontWeight: FontWeight.w800, color: Color(0xFF1D4ED8)),
                        ),
                      ],
                    ),
                  ),
                  if (stop.routeName != null)
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
                      decoration: BoxDecoration(
                        color: const Color(0xFFF5F3FF),
                        borderRadius: BorderRadius.circular(6),
                        border: Border.all(color: const Color(0xFFDDD6FE)),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const Icon(Icons.alt_route, size: 12, color: Color(0xFF6D28D9)),
                          const SizedBox(width: 3),
                          Text(
                            stop.routeName!,
                            style: const TextStyle(fontSize: 9.5, fontWeight: FontWeight.w700, color: Color(0xFF6D28D9)),
                          ),
                        ],
                      ),
                    ),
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
                        const SizedBox(width: 3),
                        Text(
                          'UNIFIED (NO SPLIT) • ${stop.totalBoxes} Petis',
                          style: const TextStyle(fontSize: 9.5, fontWeight: FontWeight.w800, color: Color(0xFF15803D)),
                        ),
                      ],
                    ),
                  ),
                ],
              ),

              const SizedBox(height: 10),

              // 2. FULL ADDRESS BOX (High Visibility for delivery person)
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: const Color(0xFFF8FAFC),
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: const Color(0xFFE2E8F0)),
                ),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Icon(Icons.location_on, color: AirbnbTheme.coral, size: 20),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            s.deliveryAddressLabel,
                            style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w800, color: Color(0xFF475569)),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            stop.address,
                            style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: Color(0xFF0F172A), height: 1.3),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),

              const SizedBox(height: 10),

              // 3. OWNER CONTACT & PHONE
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                decoration: BoxDecoration(
                  color: const Color(0xFFF1F5F9),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Row(
                  children: [
                    const Icon(Icons.person, size: 16, color: Color(0xFF64748B)),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Text(
                        '${s.shopkeeperLabel} ${stop.ownerName}',
                        style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: Color(0xFF334155)),
                      ),
                    ),
                    InkWell(
                      onTap: () {
                        ScaffoldMessenger.of(context).showSnackBar(
                          SnackBar(content: Text('Calling ${stop.phone}... (${stop.ownerName})')),
                        );
                      },
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                        decoration: BoxDecoration(
                          color: const Color(0xFF059669),
                          borderRadius: BorderRadius.circular(6),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            const Icon(Icons.phone, size: 12, color: Colors.white),
                            const SizedBox(width: 4),
                            Text(
                              stop.phone,
                              style: const TextStyle(color: Colors.white, fontSize: 11, fontWeight: FontWeight.w800),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
              ),

              const SizedBox(height: 10),

              // 4. ITEMS & COD CASH INFO
              Row(
                children: [
                  Expanded(
                    child: Container(
                      padding: const EdgeInsets.all(10),
                      decoration: BoxDecoration(
                        color: const Color(0xFFEFF6FF),
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(color: const Color(0xFFBFDBFE)),
                      ),
                      child: Row(
                        children: [
                          const Icon(Icons.inventory_2, size: 18, color: Color(0xFF2563EB)),
                          const SizedBox(width: 6),
                          Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(s.itemsBoxesLabel, style: const TextStyle(fontSize: 10, color: Color(0xFF1E40AF))),
                              Text(
                                '${stop.itemCount} ${s.boxesUnit}',
                                style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w900, color: Color(0xFF1E3A8A)),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Container(
                      padding: const EdgeInsets.all(10),
                      decoration: BoxDecoration(
                        color: stop.codAmountPaise > 0 ? const Color(0xFFFEF2F2) : const Color(0xFFF0FDF4),
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(
                          color: stop.codAmountPaise > 0 ? const Color(0xFFFECACA) : const Color(0xFFBBF7D0),
                        ),
                      ),
                      child: Row(
                        children: [
                          Icon(
                            stop.codAmountPaise > 0 ? Icons.payments : Icons.check_circle,
                            size: 18,
                            color: stop.codAmountPaise > 0 ? AirbnbTheme.coral : const Color(0xFF16A34A),
                          ),
                          const SizedBox(width: 6),
                          Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                stop.codAmountPaise > 0 ? s.codToCollectLabel : s.alreadyPaidLabel,
                                style: TextStyle(
                                  fontSize: 10,
                                  color: stop.codAmountPaise > 0 ? const Color(0xFF991B1B) : const Color(0xFF166534),
                                ),
                              ),
                              Text(
                                '₹${stop.codAmountRupees.toStringAsFixed(0)}',
                                style: TextStyle(
                                  fontSize: 13,
                                  fontWeight: FontWeight.w900,
                                  color: stop.codAmountPaise > 0 ? AirbnbTheme.coral : const Color(0xFF15803D),
                                ),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
              ),

              const SizedBox(height: 14),

              // 5. ONE-TAP DELIVERY BUTTON
              if (!stop.isDelivered)
                Row(
                  children: [
                    Expanded(
                      flex: 4,
                      child: ElevatedButton.icon(
                        onPressed: () {
                          widget.api.markDeliveryComplete(stop.id);
                          setState(() {});
                          ScaffoldMessenger.of(context).showSnackBar(
                            SnackBar(
                              backgroundColor: const Color(0xFF059669),
                              content: Text('✅ ${stop.shopName} (${s.deliveredBadge})'),
                            ),
                          );
                        },
                        icon: const Icon(Icons.check_circle, size: 20),
                        label: Text(
                          s.markDeliveredBtn,
                          style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w900),
                        ),
                        style: ElevatedButton.styleFrom(
                          backgroundColor: const Color(0xFF059669),
                          foregroundColor: Colors.white,
                          padding: const EdgeInsets.symmetric(vertical: 12),
                          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                          elevation: 1,
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    OutlinedButton(
                      onPressed: () => _showOtpDialog(stop),
                      style: OutlinedButton.styleFrom(
                        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 12),
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                        side: const BorderSide(color: Color(0xFFCBD5E1)),
                      ),
                      child: const Text('OTP', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: Color(0xFF475569))),
                    ),
                  ],
                )
              else
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.symmetric(vertical: 10),
                  decoration: BoxDecoration(
                    color: const Color(0xFFF0FDF4),
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(color: const Color(0xFF86EFAC)),
                  ),
                  child: Center(
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        const Icon(Icons.check_circle, color: Color(0xFF16A34A), size: 18),
                        const SizedBox(width: 8),
                        Text(
                          s.deliveredConfirmedText,
                          style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 13, color: Color(0xFF15803D)),
                        ),
                      ],
                    ),
                  ),
                ),
            ],
          ),
        );
      },
    );
  }
}

/// 3. Delivery Collections View: Cash collected & outstanding udhaar.
class DeliveryCollectionsView extends StatelessWidget {
  final ApiService api;
  const DeliveryCollectionsView({super.key, required this.api});

  @override
  Widget build(BuildContext context) {
    final stops = api.deliveryStops;
    final deliveredStops = stops.where((s) => s.isDelivered).toList();

    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              color: AirbnbTheme.dark,
              borderRadius: BorderRadius.circular(16),
            ),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text('Total Van Cash in Custody', style: TextStyle(color: Color(0xFFB2BEC3), fontSize: 11)),
                    const SizedBox(height: 4),
                    Text(
                      '₹${api.driverCashCustodyRupees.toStringAsFixed(0)}',
                      style: const TextStyle(color: AirbnbTheme.success, fontSize: 24, fontWeight: FontWeight.w900),
                    ),
                  ],
                ),
                const Icon(Icons.payments, color: AirbnbTheme.success, size: 36),
              ],
            ),
          ),
          const SizedBox(height: 18),
          const Text('Collection Receipts Today', style: TextStyle(fontSize: 15, fontWeight: FontWeight.w800)),
          const SizedBox(height: 10),
          if (deliveredStops.isEmpty)
            Container(
              padding: const EdgeInsets.all(20),
              decoration: BoxDecoration(color: AirbnbTheme.cardBg, borderRadius: BorderRadius.circular(12), border: Border.all(color: AirbnbTheme.border)),
              child: const Center(child: Text('No cash collections recorded yet. Complete OTP deliveries to collect cash.', style: TextStyle(fontSize: 11.5, color: AirbnbTheme.grey))),
            )
          else
            ...deliveredStops.map((s) => Container(
                  margin: const EdgeInsets.only(bottom: 8),
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(12), border: Border.all(color: AirbnbTheme.border)),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(s.shopName, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13)),
                          Text('Cash on Delivery (OTP Verified)', style: const TextStyle(fontSize: 11, color: AirbnbTheme.grey)),
                        ],
                      ),
                      Text('+₹${s.codAmountRupees.toStringAsFixed(0)}', style: const TextStyle(fontWeight: FontWeight.w900, fontSize: 15, color: AirbnbTheme.success)),
                    ],
                  ),
                )),
        ],
      ),
    );
  }
}

/// 4. Delivery Handover View: End-of-day van stock return & cash deposit.
class DeliveryHandoverView extends StatefulWidget {
  final ApiService api;
  const DeliveryHandoverView({super.key, required this.api});

  @override
  State<DeliveryHandoverView> createState() => _DeliveryHandoverViewState();
}

class _DeliveryHandoverViewState extends State<DeliveryHandoverView> {
  final Map<int, int> _counts = {
    500: 0,
    200: 0,
    100: 0,
    50: 0,
    20: 0,
    10: 0,
  };
  int _coins = 0;
  final TextEditingController _coinsCtrl = TextEditingController(text: '0');
  final TextEditingController _inchargeCtrl = TextEditingController(text: 'Om Prakash (Depot Incharge)');
  final TextEditingController _notesCtrl = TextEditingController();
  bool _initializedDenominations = false;

  @override
  void initState() {
    super.initState();
    _autoPopulateMatchingDenominations();
  }

  @override
  void dispose() {
    _coinsCtrl.dispose();
    _inchargeCtrl.dispose();
    _notesCtrl.dispose();
    super.dispose();
  }

  void _autoPopulateMatchingDenominations() {
    if (_initializedDenominations) return;
    int rem = widget.api.unsettledDriverCashRupees.round();
    if (rem <= 0) return;

    final n500 = rem ~/ 500;
    rem %= 500;
    final n200 = rem ~/ 200;
    rem %= 200;
    final n100 = rem ~/ 100;
    rem %= 100;
    final n50 = rem ~/ 50;
    rem %= 50;
    final n20 = rem ~/ 20;
    rem %= 20;
    final n10 = rem ~/ 10;
    rem %= 10;

    _counts[500] = n500;
    _counts[200] = n200;
    _counts[100] = n100;
    _counts[50] = n50;
    _counts[20] = n20;
    _counts[10] = n10;
    _coins = rem;
    _coinsCtrl.text = rem.toString();
    _initializedDenominations = true;
  }

  double get _physicalCashTotal {
    double total = 0.0;
    _counts.forEach((note, count) {
      total += note * count;
    });
    total += _coins;
    return total;
  }

  void _submitHandover() {
    final expected = widget.api.unsettledDriverCashRupees;
    final settled = _physicalCashTotal;
    if (settled <= 0 && expected > 0) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Please count and enter physical notes before submitting handover!'), backgroundColor: Colors.red),
      );
      return;
    }

    final incharge = _inchargeCtrl.text.trim().isEmpty ? 'Depot Cashier' : _inchargeCtrl.text.trim();
    final notes = _notesCtrl.text.trim();

    final voucher = widget.api.recordVanSettlement(
      tripId: 'TRIP-JOD-04',
      driverId: 'drv_ramesh_01',
      driverName: 'Ramesh Choudhary',
      carNumber: widget.api.carNumber,
      settledAmountRupees: settled,
      expectedAmountRupees: expected,
      denominations: _counts,
      coinsRupees: _coins,
      inchargeName: incharge,
      notes: notes,
    );

    setState(() {});

    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text('Van Cash ₹${settled.toStringAsFixed(0)} deposited into Safe Vault! (Voucher #${voucher.voucherId})'),
        backgroundColor: const Color(0xFF047857),
      ),
    );

    VanSettlementClearanceDialog.show(context, voucher);
  }

  @override
  Widget build(BuildContext context) {
    final totalExpected = widget.api.unsettledDriverCashRupees;
    final physicalTotal = _physicalCashTotal;
    final diff = physicalTotal - totalExpected;
    final isExact = diff.abs() < 0.01;
    final isShort = diff < -0.01;
    final history = widget.api.vanSettlements;

    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 32),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // 1. ACTIVE VAN STATUS HERO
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
                    Row(
                      children: [
                        Container(
                          padding: const EdgeInsets.all(6),
                          decoration: BoxDecoration(color: Colors.white.withValues(alpha: 0.2), borderRadius: BorderRadius.circular(8)),
                          child: const Icon(Icons.account_balance_wallet, color: Colors.white, size: 20),
                        ),
                        const SizedBox(width: 8),
                        const Text(
                          'DAY-END VAN CASH CLOSURE',
                          style: TextStyle(color: Color(0xFFA7F3D0), fontSize: 11, fontWeight: FontWeight.w800, letterSpacing: 0.8),
                        ),
                      ],
                    ),
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                      decoration: BoxDecoration(color: Colors.white.withValues(alpha: 0.2), borderRadius: BorderRadius.circular(6)),
                      child: Text(widget.api.carNumber, style: const TextStyle(color: Colors.white, fontSize: 11, fontWeight: FontWeight.bold)),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                Text(
                  '₹${totalExpected.toStringAsFixed(2)}',
                  style: const TextStyle(color: Colors.white, fontSize: 26, fontWeight: FontWeight.w900),
                ),
                const Text('Active Van Cash Custody (Expected COD Collected)', style: TextStyle(color: Color(0xFFD1FAE5), fontSize: 11)),
                const Divider(color: Color(0xFF059669), height: 20),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text('Driver: Ramesh Choudhary', style: const TextStyle(color: Colors.white70, fontSize: 11.5)),
                    Text('Van Stock: ${widget.api.totalCarBoxes} Petis', style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 11.5)),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(height: 18),

          // 2. DENOMINATIONS CASH DRAWER COUNTER
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              const Text('Cash Denominations (रोकड़ की गिनती)', style: TextStyle(fontSize: 15, fontWeight: FontWeight.w800)),
              TextButton.icon(
                icon: const Icon(Icons.auto_fix_high, size: 14),
                label: const Text('Auto-Tally', style: TextStyle(fontSize: 11)),
                onPressed: () {
                  setState(() {
                    _initializedDenominations = false;
                    _autoPopulateMatchingDenominations();
                  });
                },
              ),
            ],
          ),
          const SizedBox(height: 8),

          Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(16),
              border: Border.all(color: AirbnbTheme.border),
            ),
            child: Column(
              children: [
                ...[500, 200, 100, 50, 20, 10].map((note) {
                  final count = _counts[note] ?? 0;
                  final total = note * count;

                  return Padding(
                    padding: const EdgeInsets.symmetric(vertical: 4),
                    child: Row(
                      children: [
                        Container(
                          width: 60,
                          padding: const EdgeInsets.symmetric(vertical: 6),
                          decoration: BoxDecoration(
                            color: const Color(0xFFF1F5F9),
                            borderRadius: BorderRadius.circular(6),
                            border: Border.all(color: Colors.grey.shade300),
                          ),
                          child: Center(
                            child: Text(
                              '₹$note',
                              style: const TextStyle(fontWeight: FontWeight.w900, fontSize: 13, color: Color(0xFF0F172A)),
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        IconButton(
                          icon: const Icon(Icons.remove_circle_outline, size: 22, color: Colors.grey),
                          onPressed: count > 0 ? () => setState(() => _counts[note] = count - 1) : null,
                        ),
                        Container(
                          width: 44,
                          padding: const EdgeInsets.symmetric(vertical: 4),
                          decoration: BoxDecoration(
                            border: Border.all(color: Colors.grey.shade300),
                            borderRadius: BorderRadius.circular(6),
                          ),
                          child: Center(
                            child: Text(
                              '$count',
                              style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13),
                            ),
                          ),
                        ),
                        IconButton(
                          icon: const Icon(Icons.add_circle_outline, size: 22, color: Color(0xFF047857)),
                          onPressed: () => setState(() => _counts[note] = count + 1),
                        ),
                        const Spacer(),
                        Text(
                          '₹$total',
                          style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 13, color: Color(0xFF065F46)),
                        ),
                      ],
                    ),
                  );
                }),
                const Divider(height: 16),
                // Coins Row
                Row(
                  children: [
                    const Text('Coins / Change (सिक्के):', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600)),
                    const Spacer(),
                    SizedBox(
                      width: 90,
                      height: 36,
                      child: TextField(
                        controller: _coinsCtrl,
                        keyboardType: TextInputType.number,
                        textAlign: TextAlign.right,
                        style: const TextStyle(fontSize: 12, fontWeight: FontWeight.bold),
                        decoration: InputDecoration(
                          prefixText: '₹ ',
                          contentPadding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
                          border: OutlineInputBorder(borderRadius: BorderRadius.circular(8)),
                        ),
                        onChanged: (val) {
                          setState(() {
                            _coins = int.tryParse(val.trim()) ?? 0;
                          });
                        },
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(height: 14),

          // 3. RECONCILIATION DIFFERENCE STRIP
          Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: isExact ? const Color(0xFFECFDF5) : (isShort ? const Color(0xFFFEF2F2) : const Color(0xFFEFF6FF)),
              borderRadius: BorderRadius.circular(14),
              border: Border.all(
                color: isExact ? const Color(0xFF10B981) : (isShort ? const Color(0xFFEF4444) : const Color(0xFF3B82F6)),
              ),
            ),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text('Counted Cash Total', style: TextStyle(fontSize: 11, color: Colors.grey)),
                    Text(
                      '₹${physicalTotal.toStringAsFixed(2)}',
                      style: TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.w900,
                        color: isExact ? const Color(0xFF065F46) : (isShort ? const Color(0xFF991B1B) : const Color(0xFF1E40AF)),
                      ),
                    ),
                  ],
                ),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                  decoration: BoxDecoration(
                    color: isExact ? const Color(0xFF059669) : (isShort ? const Color(0xFFDC2626) : const Color(0xFF2563EB)),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Text(
                    isExact ? 'EXACT MATCH (पूर्ण मिलान)' : (isShort ? 'SHORT: -₹${diff.abs().toStringAsFixed(0)}' : 'EXCESS: +₹${diff.toStringAsFixed(0)}'),
                    style: const TextStyle(color: Colors.white, fontSize: 11, fontWeight: FontWeight.w800),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 16),

          // 4. DEPOT CASHIER & REMARKS
          Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: AirbnbTheme.border),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text('Receiving Depot Incharge (रोकड़ पाने वाले):', style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.bold)),
                const SizedBox(height: 6),
                TextField(
                  controller: _inchargeCtrl,
                  decoration: InputDecoration(
                    prefixIcon: const Icon(Icons.person_pin, size: 18),
                    contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
                    border: OutlineInputBorder(borderRadius: BorderRadius.circular(8)),
                  ),
                ),
                const SizedBox(height: 12),
                const Text('Trip Handover Remarks (टिप्पणी):', style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.bold)),
                const SizedBox(height: 6),
                TextField(
                  controller: _notesCtrl,
                  decoration: InputDecoration(
                    hintText: 'e.g. Evening beat completed, all physical cash counted & verified',
                    hintStyle: const TextStyle(fontSize: 11, color: Colors.grey),
                    contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
                    border: OutlineInputBorder(borderRadius: BorderRadius.circular(8)),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 18),

          // 5. SUBMIT HANDOVER BUTTON
          SizedBox(
            width: double.infinity,
            child: ElevatedButton.icon(
              icon: const Icon(Icons.lock_clock, size: 20),
              label: const Text('SUBMIT HANDOVER & LOCK IN VAULT (रोकड़ जमा करें)',
                  style: TextStyle(fontWeight: FontWeight.w900, fontSize: 13)),
              style: ElevatedButton.styleFrom(
                backgroundColor: const Color(0xFF047857),
                foregroundColor: Colors.white,
                padding: const EdgeInsets.symmetric(vertical: 16),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                elevation: 3,
              ),
              onPressed: _submitHandover,
            ),
          ),
          const SizedBox(height: 24),

          // 6. SETTLEMENT VOUCHER HISTORY
          const Text('Handover Voucher History (पिछली रसीदें)', style: TextStyle(fontSize: 15, fontWeight: FontWeight.w800)),
          const SizedBox(height: 10),

          if (history.isEmpty)
            Container(
              padding: const EdgeInsets.all(20),
              decoration: BoxDecoration(color: AirbnbTheme.cardBg, borderRadius: BorderRadius.circular(12), border: Border.all(color: AirbnbTheme.border)),
              child: const Center(
                child: Text('No previous settlements recorded yet.', style: TextStyle(fontSize: 11.5, color: AirbnbTheme.grey)),
              ),
            )
          else
            ...history.map((h) {
              return Container(
                margin: const EdgeInsets.only(bottom: 10),
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: AirbnbTheme.border),
                ),
                child: Row(
                  children: [
                    CircleAvatar(
                      backgroundColor: const Color(0xFFECFDF5),
                      child: const Icon(Icons.check, color: Color(0xFF047857), size: 18),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text('Voucher #${h.voucherId}', style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 13)),
                          Text('₹${h.settledAmountRupees.toStringAsFixed(0)} • Received by ${h.inchargeName}',
                              style: const TextStyle(fontSize: 11, color: AirbnbTheme.grey)),
                        ],
                      ),
                    ),
                    TextButton(
                      onPressed: () => VanSettlementClearanceDialog.show(context, h),
                      child: const Text('View Slip', style: TextStyle(fontSize: 11, fontWeight: FontWeight.bold, color: Color(0xFF047857))),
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
