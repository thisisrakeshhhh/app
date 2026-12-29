import 'dart:convert';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';
import 'package:http/http.dart' as http;

import '../../models/models.dart';
import '../../services/api_service.dart';
import '../../services/auth_service.dart';
import '../../theme/airbnb_theme.dart';
import 'map_pin_picker_dialog.dart';

/// Displays REAL saved routes (`planned_routes`) from the server with:
/// - Route filter & date filter
/// - Numbered shop pins (`1`, `2`, `3`, ...) and straight stop-order polyline
/// - Zero hardcoded or demo route geometry
/// - List of shops without GPS with "Set location" (Owner / Admin / Route Manager)
class PlannedRoutesMapView extends StatefulWidget {
  final ApiService api;
  final AuthService? authService;
  final http.Client? client;

  const PlannedRoutesMapView({
    super.key,
    required this.api,
    this.authService,
    this.client,
  });

  @override
  State<PlannedRoutesMapView> createState() => _PlannedRoutesMapViewState();
}

class _PlannedRouteSummary {
  final String id;
  final String name;
  final String routeDate;
  final String status;
  final String? salespersonId;
  final List<_PlannedStopItem> stops;

  const _PlannedRouteSummary({
    required this.id,
    required this.name,
    required this.routeDate,
    required this.status,
    this.salespersonId,
    required this.stops,
  });
}

class _PlannedStopItem {
  final String retailerId;
  final int sequence;

  const _PlannedStopItem({required this.retailerId, required this.sequence});
}

class _PlannedRoutesMapViewState extends State<PlannedRoutesMapView> {
  static const _routeColors = <Color>[
    Color(0xFF1D4ED8), // Blue
    Color(0xFFBE123C), // Crimson
    Color(0xFF047857), // Emerald
    Color(0xFF7C3AED), // Violet
    Color(0xFFC2410C), // Orange
    Color(0xFF0F766E), // Teal
  ];

  bool _loading = false;
  String? _error;
  List<_PlannedRouteSummary> _routes = const [];
  String _selectedRouteId = 'ALL';
  DateTime? _selectedDate;
  GoogleMapController? _mapController;
  final Map<String, BitmapDescriptor> _pinCache = {};

  @override
  void initState() {
    super.initState();
    _loadRoutes();
  }

  String _formatDate(DateTime d) {
    final y = d.year.toString().padLeft(4, '0');
    final m = d.month.toString().padLeft(2, '0');
    final day = d.day.toString().padLeft(2, '0');
    return '$y-$m-$day';
  }

  Future<String?> _getToken() async {
    try {
      return await widget.authService?.getValidAccessToken();
    } catch (_) {
      return null;
    }
  }

  Future<void> _loadRoutes() async {
    setState(() {
      _loading = true;
      _error = null;
    });

    final token = await _getToken();
    if (token == null || token.isEmpty) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = 'Please sign in to view saved routes on the map.';
      });
      return;
    }

    final own = widget.client == null ? http.Client() : null;
    final client = widget.client ?? own!;
    try {
      final dateQuery = _selectedDate != null ? '?date=${_formatDate(_selectedDate!)}' : '';
      final listRes = await client
          .get(
            Uri.parse('${widget.api.cloudflareUrl}/planned-routes$dateQuery'),
            headers: {'Authorization': 'Bearer $token'},
          )
          .timeout(const Duration(seconds: 20));

      if (listRes.statusCode != 200) {
        if (!mounted) return;
        setState(() {
          _loading = false;
          _error = 'Could not load routes (HTTP ${listRes.statusCode}).';
        });
        return;
      }

      final decoded = jsonDecode(listRes.body);
      final rawRoutes = (decoded is Map && decoded['routes'] is List)
          ? (decoded['routes'] as List)
          : const [];

      final summaries = <_PlannedRouteSummary>[];
      for (final raw in rawRoutes.whereType<Map>()) {
        final id = (raw['id'] ?? '').toString();
        if (id.isEmpty) continue;
        final status = (raw['status'] ?? 'DRAFT').toString();
        if (status == 'CANCELLED') continue;

        final detailRes = await client
            .get(
              Uri.parse('${widget.api.cloudflareUrl}/planned-routes/$id'),
              headers: {'Authorization': 'Bearer $token'},
            )
            .timeout(const Duration(seconds: 15));

        final stops = <_PlannedStopItem>[];
        if (detailRes.statusCode == 200) {
          final d = jsonDecode(detailRes.body);
          final rawStops = (d is Map && d['stops'] is List) ? (d['stops'] as List) : const [];
          for (final s in rawStops.whereType<Map>()) {
            final rid = (s['retailer_id'] ?? s['retailerId'] ?? '').toString();
            final seq = (s['stop_sequence'] ?? s['stopSequence'] as num? ?? 0);
            if (rid.isNotEmpty) {
              stops.add(_PlannedStopItem(
                retailerId: rid,
                sequence: (seq is num) ? seq.toInt() : int.tryParse(seq.toString()) ?? 0,
              ));
            }
          }
          stops.sort((a, b) => a.sequence.compareTo(b.sequence));
        }

        summaries.add(_PlannedRouteSummary(
          id: id,
          name: (raw['route_name'] ?? raw['name'] ?? 'Unnamed Route').toString(),
          routeDate: (raw['route_date'] ?? raw['routeDate'] ?? '').toString(),
          status: status,
          salespersonId: raw['salesperson_id']?.toString(),
          stops: stops,
        ));
      }

      // Pre-render numbered markers for visible sequence numbers
      final maxSeq = summaries.fold<int>(
        0,
        (acc, r) => r.stops.fold<int>(acc, (m, s) => s.sequence > m ? s.sequence : m),
      );
      for (int i = 0; i < summaries.length; i++) {
        final col = _routeColors[i % _routeColors.length];
        for (int n = 1; n <= maxSeq; n++) {
          final key = '${col.toARGB32()}_$n';
          _pinCache[key] ??= await _createNumberedPin(n, col);
        }
      }

      // Refresh active shops so newly added / deactivated shops match server truth
      await widget.api.refreshRetailersFromServer(token, client: client);

      if (!mounted) return;
      setState(() {
        _routes = summaries;
        if (_selectedRouteId != 'ALL' && !summaries.any((r) => r.id == _selectedRouteId)) {
          _selectedRouteId = 'ALL';
        }
        _loading = false;
      });
      _fitCameraToVisibleStops();
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = 'Unable to reach server. Check your internet connection and tap Refresh.';
      });
    } finally {
      own?.close();
    }
  }

  Future<BitmapDescriptor> _createNumberedPin(int number, Color color) async {
    const size = 84.0;
    final recorder = ui.PictureRecorder();
    final canvas = Canvas(recorder);

    final bgPaint = Paint()..color = color;
    final borderPaint = Paint()
      ..color = Colors.white
      ..style = PaintingStyle.stroke
      ..strokeWidth = 5;

    final center = const Offset(size / 2, size / 2);
    canvas.drawCircle(center, size / 2 - 4, bgPaint);
    canvas.drawCircle(center, size / 2 - 4, borderPaint);

    final tp = TextPainter(
      text: TextSpan(
        text: '$number',
        style: const TextStyle(
          color: Colors.white,
          fontSize: 34,
          fontWeight: FontWeight.w900,
        ),
      ),
      textDirection: TextDirection.ltr,
    )..layout();
    tp.paint(canvas, Offset(center.dx - tp.width / 2, center.dy - tp.height / 2));

    final img = await recorder.endRecording().toImage(size.toInt(), size.toInt());
    final bytes = await img.toByteData(format: ui.ImageByteFormat.png);
    return BitmapDescriptor.bytes(bytes!.buffer.asUint8List());
  }

  List<_PlannedRouteSummary> get _visibleRoutes => _selectedRouteId == 'ALL'
      ? _routes
      : _routes.where((r) => r.id == _selectedRouteId).toList();

  void _fitCameraToVisibleStops() {
    if (_mapController == null) return;
    final shopById = {for (final s in widget.api.retailers) s.id: s};
    final pts = <LatLng>[];
    for (final r in _visibleRoutes) {
      for (final st in r.stops) {
        final shop = shopById[st.retailerId];
        if (shop?.latitude != null && shop?.longitude != null) {
          pts.add(LatLng(shop!.latitude!, shop.longitude!));
        }
      }
    }
    if (pts.isEmpty) return;
    if (pts.length == 1) {
      _mapController!.animateCamera(CameraUpdate.newLatLngZoom(pts.first, 15));
      return;
    }
    double minLat = pts.first.latitude, maxLat = pts.first.latitude;
    double minLng = pts.first.longitude, maxLng = pts.first.longitude;
    for (final p in pts) {
      if (p.latitude < minLat) minLat = p.latitude;
      if (p.latitude > maxLat) maxLat = p.latitude;
      if (p.longitude < minLng) minLng = p.longitude;
      if (p.longitude > maxLng) maxLng = p.longitude;
    }
    _mapController!.animateCamera(
      CameraUpdate.newLatLngBounds(
        LatLngBounds(
          southwest: LatLng(minLat, minLng),
          northeast: LatLng(maxLat, maxLng),
        ),
        64,
      ),
    );
  }

  Future<void> _setShopLocation(RetailerShop shop) async {
    final res = await MapPinPickerDialog.show(
      context,
      shopName: shop.name,
      initialLatitude: shop.latitude ?? 26.2850,
      initialLongitude: shop.longitude ?? 73.0180,
      initialArea: shop.area,
      existingShops: widget.api.retailers.where((r) => r.latitude != null && r.longitude != null).toList(),
    );
    if (res == null || !mounted) return;

    final token = await _getToken();
    if (token == null || token.isEmpty) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Please sign in again to save location.')),
      );
      return;
    }

    final own = widget.client == null ? http.Client() : null;
    try {
      final putRes = await (widget.client ?? own!)
          .put(
            Uri.parse('${widget.api.cloudflareUrl}/retailers/${shop.id}'),
            headers: {
              'Content-Type': 'application/json',
              'Authorization': 'Bearer $token',
            },
            body: jsonEncode({
              'latitude': res.latitude,
              'longitude': res.longitude,
            }),
          )
          .timeout(const Duration(seconds: 20));
      if (!mounted) return;
      if (putRes.statusCode == 200) {
        await widget.api.refreshRetailersFromServer(token, client: widget.client ?? own);
        if (!mounted) return;
        setState(() {});
        _fitCameraToVisibleStops();
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Saved GPS location for "${shop.name}".'),
            backgroundColor: const Color(0xFF166534),
          ),
        );
      } else {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Could not save location (HTTP ${putRes.statusCode}).'),
            backgroundColor: const Color(0xFFB91C1C),
          ),
        );
      }
    } catch (_) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Offline: could not save location to server.'),
          backgroundColor: Color(0xFFB91C1C),
        ),
      );
    } finally {
      own?.close();
    }
  }

  Future<void> _pickDate() async {
    final picked = await showDatePicker(
      context: context,
      initialDate: _selectedDate ?? DateTime.now(),
      firstDate: DateTime(2024),
      lastDate: DateTime(2030),
    );
    if (picked == null) return;
    setState(() => _selectedDate = picked);
    _loadRoutes();
  }

  @override
  Widget build(BuildContext context) {
    final shopById = {for (final s in widget.api.retailers) s.id: s};
    final markers = <Marker>{};
    final polylines = <Polyline>{};
    final missingGpsShops = <RetailerShop>[];
    final seenMissing = <String>{};

    for (int i = 0; i < _routes.length; i++) {
      final route = _routes[i];
      if (_selectedRouteId != 'ALL' && route.id != _selectedRouteId) continue;
      final color = _routeColors[i % _routeColors.length];
      final linePoints = <LatLng>[];

      for (final stop in route.stops) {
        final shop = shopById[stop.retailerId];
        if (shop == null) continue; // deactivated/hidden shop
        if (shop.latitude == null || shop.longitude == null) {
          if (seenMissing.add(shop.id)) {
            missingGpsShops.add(shop);
          }
          continue;
        }
        final pt = LatLng(shop.latitude!, shop.longitude!);
        linePoints.add(pt);
        final pinKey = '${color.toARGB32()}_${stop.sequence}';
        markers.add(
          Marker(
            markerId: MarkerId('${route.id}_${stop.retailerId}_${stop.sequence}'),
            position: pt,
            icon: _pinCache[pinKey] ?? BitmapDescriptor.defaultMarker,
            infoWindow: InfoWindow(
              title: '#${stop.sequence} ${shop.name}',
              snippet: '${route.name} • ${shop.phone}',
            ),
          ),
        );
      }

      if (linePoints.length >= 2) {
        polylines.add(
          Polyline(
            polylineId: PolylineId('planned_line_${route.id}'),
            points: linePoints,
            color: color,
            width: 5,
            jointType: JointType.round,
            startCap: Cap.roundCap,
            endCap: Cap.roundCap,
          ),
        );
      }
    }

    final initialTarget = markers.isNotEmpty
        ? markers.first.position
        : const LatLng(26.2850, 73.0180);

    return Column(
      children: [
        // Filter bar (Route + Date + Refresh)
        Container(
          padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
          color: Colors.white,
          child: Row(
            children: [
              Expanded(
                child: DropdownButtonFormField<String>(
                  initialValue: _selectedRouteId,
                  isExpanded: true,
                  decoration: const InputDecoration(
                    labelText: 'Route',
                    isDense: true,
                    contentPadding: EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                    border: OutlineInputBorder(),
                  ),
                  items: [
                    DropdownMenuItem(value: 'ALL', child: Text('All Routes (${_routes.length})')),
                    ..._routes.map(
                      (r) => DropdownMenuItem(
                        value: r.id,
                        child: Text(
                          '${r.name} (${r.stops.length})',
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ),
                  ],
                  onChanged: (v) {
                    if (v == null) return;
                    setState(() => _selectedRouteId = v);
                    _fitCameraToVisibleStops();
                  },
                ),
              ),
              const SizedBox(width: 8),
              OutlinedButton.icon(
                onPressed: _pickDate,
                icon: const Icon(Icons.calendar_today, size: 15),
                label: Text(
                  _selectedDate == null ? 'All Dates' : _formatDate(_selectedDate!),
                  style: const TextStyle(fontSize: 11.5),
                ),
              ),
              if (_selectedDate != null)
                IconButton(
                  tooltip: 'Clear date',
                  icon: const Icon(Icons.close, size: 18),
                  onPressed: () {
                    setState(() => _selectedDate = null);
                    _loadRoutes();
                  },
                ),
              IconButton(
                tooltip: 'Refresh routes',
                icon: const Icon(Icons.refresh),
                onPressed: _loading ? null : _loadRoutes,
              ),
            ],
          ),
        ),
        const Divider(height: 1, color: AirbnbTheme.border),

        if (_loading) const LinearProgressIndicator(minHeight: 2),
        if (_error != null)
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(10),
            color: const Color(0xFFFEE2E2),
            child: Text(
              _error!,
              style: const TextStyle(color: Color(0xFF991B1B), fontSize: 12, fontWeight: FontWeight.w600),
            ),
          ),

        // Map
        Expanded(
          flex: 3,
          child: Stack(
            children: [
              GoogleMap(
                initialCameraPosition: CameraPosition(target: initialTarget, zoom: 12),
                markers: markers,
                polylines: polylines,
                myLocationButtonEnabled: false,
                onMapCreated: (c) {
                  _mapController = c;
                  _fitCameraToVisibleStops();
                },
              ),
              if (!_loading && _routes.isEmpty && _error == null)
                Center(
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                    decoration: BoxDecoration(
                      color: Colors.white.withValues(alpha: 0.94),
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: AirbnbTheme.border),
                    ),
                    child: const Text(
                      'No saved routes found for this filter.',
                      style: TextStyle(fontWeight: FontWeight.w700),
                    ),
                  ),
                ),
            ],
          ),
        ),

        // Shops without GPS strip
        if (missingGpsShops.isNotEmpty)
          Container(
            constraints: const BoxConstraints(maxHeight: 170),
            color: const Color(0xFFFFFBEB),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(12, 8, 12, 4),
                  child: Text(
                    'Shops without GPS (${missingGpsShops.length})',
                    style: const TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w800,
                      color: Color(0xFF92400E),
                    ),
                  ),
                ),
                Flexible(
                  child: ListView.builder(
                    shrinkWrap: true,
                    itemCount: missingGpsShops.length,
                    itemBuilder: (_, idx) {
                      final s = missingGpsShops[idx];
                      return ListTile(
                        dense: true,
                        visualDensity: VisualDensity.compact,
                        title: Text(s.name, style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700)),
                        subtitle: Text(s.phone, style: const TextStyle(fontSize: 11)),
                        trailing: TextButton.icon(
                          onPressed: () => _setShopLocation(s),
                          icon: const Icon(Icons.add_location_alt_outlined, size: 16),
                          label: const Text('Set location', style: TextStyle(fontSize: 11.5)),
                        ),
                      );
                    },
                  ),
                ),
              ],
            ),
          ),
      ],
    );
  }
}
