import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';
import '../../features/sales/routing/device_location_helper.dart';
import '../../models/models.dart';
import '../../theme/airbnb_theme.dart';

/// Result returned from the Rapido-style pin drop location picker.
class MapPinResult {
  final double latitude;
  final double longitude;
  final double accuracyMeters;
  final String? addressHint;
  final RetailerShop? selectedExistingShop;

  const MapPinResult({
    required this.latitude,
    required this.longitude,
    this.accuracyMeters = 5.0,
    this.addressHint,
    this.selectedExistingShop,
  });
}

/// Interactive Rapido-style Pin-Point Map Location Picker.
/// Allows the salesperson to pan/drag the map beneath a stationary center pin
/// to pinpoint the exact retailer shop entrance, while clearly displaying
/// all existing territory shops on the map for duplicate avoidance.
class MapPinPickerDialog extends StatefulWidget {
  final double initialLatitude;
  final double initialLongitude;
  final String? shopName;
  final String? initialArea;
  final List<RetailerShop> existingShops;
  final String? targetRouteName;

  const MapPinPickerDialog({
    super.key,
    this.initialLatitude = 26.2850,
    this.initialLongitude = 73.0180,
    this.shopName,
    this.initialArea,
    this.existingShops = const [],
    this.targetRouteName,
  });

  static Future<MapPinResult?> show(
    BuildContext context, {
    double? initialLatitude,
    double? initialLongitude,
    String? shopName,
    String? initialArea,
    List<RetailerShop> existingShops = const [],
    String? targetRouteName,
  }) {
    return Navigator.of(context).push<MapPinResult>(
      MaterialPageRoute(
        fullscreenDialog: true,
        builder: (_) => MapPinPickerDialog(
          initialLatitude: initialLatitude ?? 26.2850,
          initialLongitude: initialLongitude ?? 73.0180,
          shopName: shopName,
          initialArea: initialArea,
          existingShops: existingShops,
          targetRouteName: targetRouteName,
        ),
      ),
    );
  }

  @override
  State<MapPinPickerDialog> createState() => _MapPinPickerDialogState();
}

class _MapPinPickerDialogState extends State<MapPinPickerDialog> with SingleTickerProviderStateMixin {
  late double _currentLat;
  late double _currentLng;
  bool _isMoving = false;
  bool _showSatellite = false;
  bool _useCanvasMode = false;
  GoogleMapController? _mapController;
  RetailerShop? _selectedExistingShop;

  // Canvas pan & zoom state for offline / non-google fallback
  double _canvasOffsetX = 0.0;
  double _canvasOffsetY = 0.0;
  double _canvasZoom = 1.0;

  @override
  void initState() {
    super.initState();
    _currentLat = widget.initialLatitude;
    _currentLng = widget.initialLongitude;
    // The default point is only a map centre, never a shop location.
    _hasPosition = widget.initialLatitude != 26.2850 || widget.initialLongitude != 73.0180;
    if (!_hasPosition) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _onMyLocationPressed());
    }
  }

  bool _hasPosition = false;

  void _onMyLocationPressed() async {
    final res = await DeviceLocationHelper.fetchCurrentPosition(allowPrompt: true, preferFresh: true);
    if (!res.isOk) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(res.message ?? 'Could not capture GPS location.'),
            backgroundColor: const Color(0xFFB45309),
          ),
        );
      }
      return;
    }

    final newLat = res.position!.latitude;
    final newLng = res.position!.longitude;
    if (mounted) {
      setState(() {
        _currentLat = newLat;
        _currentLng = newLng;
        _hasPosition = true;
        _canvasOffsetX = 0.0;
        _canvasOffsetY = 0.0;
      });
      _mapController?.animateCamera(
        CameraUpdate.newLatLng(LatLng(newLat, newLng)),
      );
    }
  }

  void _onConfirm() {
    Navigator.of(context).pop(
      MapPinResult(
        latitude: _currentLat,
        longitude: _currentLng,
        accuracyMeters: 4.5,
        addressHint: _selectedExistingShop?.area ?? widget.initialArea ?? 'Selected on Map',
        selectedExistingShop: _selectedExistingShop,
      ),
    );
  }

  Set<Marker> _buildPickerMarkers() {
    final markers = <Marker>{};
    for (final shop in widget.existingShops) {
      if (shop.latitude == null || shop.longitude == null) continue;
      final isSelected = _selectedExistingShop?.id == shop.id;
      markers.add(
        Marker(
          markerId: MarkerId('existing_${shop.id}'),
          position: LatLng(shop.latitude!, shop.longitude!),
          icon: BitmapDescriptor.defaultMarkerWithHue(
            isSelected ? BitmapDescriptor.hueRose : BitmapDescriptor.hueAzure,
          ),
          infoWindow: InfoWindow(
            title: shop.name,
            snippet: '${shop.ownerName} • Tap to pick',
          ),
          onTap: () {
            setState(() {
              _selectedExistingShop = shop;
              _currentLat = shop.latitude!;
              _currentLng = shop.longitude!;
            });
            _mapController?.animateCamera(
              CameraUpdate.newLatLng(LatLng(shop.latitude!, shop.longitude!)),
            );
          },
        ),
      );
    }
    return markers;
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.white,
      appBar: AppBar(
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'Set Shop Pin Location',
              style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800, color: AirbnbTheme.dark),
            ),
            Text(
              widget.shopName?.isNotEmpty == true
                  ? 'Shop: ${widget.shopName}'
                  : 'Move map to align center pin at shop entrance',
              style: const TextStyle(fontSize: 11.5, color: AirbnbTheme.grey, fontWeight: FontWeight.w500),
            ),
          ],
        ),
        backgroundColor: Colors.white,
        elevation: 1,
        shadowColor: Colors.black12,
        leading: IconButton(
          icon: const Icon(Icons.close, color: AirbnbTheme.dark),
          onPressed: () => Navigator.of(context).pop(),
        ),
        actions: [
          IconButton(
            tooltip: _useCanvasMode ? 'Switch to Google Map' : 'Switch to Canvas Map',
            icon: Icon(_useCanvasMode ? Icons.map_outlined : Icons.brush_outlined, color: AirbnbTheme.coral),
            onPressed: () => setState(() => _useCanvasMode = !_useCanvasMode),
          ),
        ],
      ),
      body: Stack(
        children: [
          // 1. BASE MAP LAYER (GoogleMap or Canvas Interactive Map)
          if (!_useCanvasMode)
            GoogleMap(
              gestureRecognizers: <Factory<OneSequenceGestureRecognizer>>{
                Factory<OneSequenceGestureRecognizer>(() => EagerGestureRecognizer()),
              },
              initialCameraPosition: CameraPosition(
                target: LatLng(_currentLat, _currentLng),
                zoom: 16.5,
              ),
              mapType: _showSatellite ? MapType.hybrid : MapType.normal,
              myLocationEnabled: true,
              myLocationButtonEnabled: false,
              zoomControlsEnabled: false,
              markers: _buildPickerMarkers(),
              onMapCreated: (ctrl) => _mapController = ctrl,
              onCameraMoveStarted: () {
                if (!_isMoving || !_hasPosition) {
                  setState(() {
                    _isMoving = true;
                    _hasPosition = true;
                  });
                }
              },
              onCameraMove: (pos) {
                _currentLat = pos.target.latitude;
                _currentLng = pos.target.longitude;
              },
              onCameraIdle: () {
                if (_isMoving) setState(() => _isMoving = false);
              },
            )
          else
            // Fallback Interactive Canvas Street Map with Dragging
            GestureDetector(
              onPanStart: (_) => setState(() => _isMoving = true),
              onPanUpdate: (details) {
                setState(() {
                  _canvasOffsetX += details.delta.dx;
                  _canvasOffsetY += details.delta.dy;
                  // Micro coordinate conversion based on pan distance
                  _hasPosition = true;
                  _currentLat -= details.delta.dy * 0.000008;
                  _currentLng += details.delta.dx * 0.000008;
                });
              },
              onPanEnd: (_) => setState(() => _isMoving = false),
              child: CustomPaint(
                size: Size.infinite,
                painter: _RapidoCanvasMapPainter(
                  panOffset: Offset(_canvasOffsetX, _canvasOffsetY),
                  zoom: _canvasZoom,
                ),
              ),
            ),

          // 2. TOP FLOATING INSTRUCTION PILL & EXISTING SHOPS BADGE
          Positioned(
            top: 14,
            left: 16,
            right: 16,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 7),
                  decoration: BoxDecoration(
                    color: Colors.black.withValues(alpha: 0.78),
                    borderRadius: BorderRadius.circular(24),
                    boxShadow: [
                      BoxShadow(color: Colors.black.withValues(alpha: 0.15), blurRadius: 6, offset: const Offset(0, 2)),
                    ],
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        _isMoving ? Icons.pan_tool_outlined : Icons.touch_app_outlined,
                        size: 15,
                        color: Colors.amberAccent,
                      ),
                      const SizedBox(width: 8),
                      Text(
                        _isMoving
                            ? 'Aligning pin to entrance...'
                            : 'Drag map • Pin stays at shop door',
                        style: const TextStyle(color: Colors.white, fontSize: 12, fontWeight: FontWeight.w700),
                      ),
                    ],
                  ),
                ),
                if (widget.existingShops.isNotEmpty) ...[
                  const SizedBox(height: 6),
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                    decoration: BoxDecoration(
                      color: const Color(0xFF0284C7).withValues(alpha: 0.90),
                      borderRadius: BorderRadius.circular(16),
                      boxShadow: [
                        BoxShadow(color: Colors.black.withValues(alpha: 0.1), blurRadius: 4, offset: const Offset(0, 1)),
                      ],
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Icon(Icons.storefront_rounded, size: 13, color: Colors.white),
                        const SizedBox(width: 5),
                        Text(
                          '📍 ${widget.existingShops.length} Existing shops visible (Tap shop to link)',
                          style: const TextStyle(color: Colors.white, fontSize: 11, fontWeight: FontWeight.w700),
                        ),
                      ],
                    ),
                  ),
                ],
              ],
            ),
          ),

          // 3. CENTER STATIONARY RAPIDO-STYLE FLOATING PIN
          Center(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                // Floating Tooltip Bubble
                AnimatedContainer(
                  duration: const Duration(milliseconds: 180),
                  transform: Matrix4.translationValues(0, _isMoving ? -14 : -6, 0),
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                  decoration: BoxDecoration(
                    color: AirbnbTheme.dark,
                    borderRadius: BorderRadius.circular(8),
                    boxShadow: [
                      BoxShadow(
                        color: Colors.black.withValues(alpha: 0.25),
                        blurRadius: 6,
                        offset: const Offset(0, 3),
                      ),
                    ],
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: const [
                      Icon(Icons.storefront, size: 13, color: Colors.white),
                      SizedBox(width: 5),
                      Text(
                        'Shop Entrance Here',
                        style: TextStyle(color: Colors.white, fontSize: 11, fontWeight: FontWeight.w800),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 2),

                // Animated Vertical Pin Needle & Head
                AnimatedContainer(
                  duration: const Duration(milliseconds: 180),
                  transform: Matrix4.translationValues(0, _isMoving ? -10 : 0, 0),
                  child: const Icon(
                    Icons.location_on,
                    size: 48,
                    color: Color(0xFFE11D48), // Rapido / RouteFlow Crimson Red
                  ),
                ),

                // Ground Pulse Shadow Dot (Anchored at exact needle tip)
                AnimatedContainer(
                  duration: const Duration(milliseconds: 180),
                  width: _isMoving ? 10 : 16,
                  height: _isMoving ? 4 : 7,
                  decoration: BoxDecoration(
                    color: Colors.black.withValues(alpha: _isMoving ? 0.20 : 0.45),
                    borderRadius: BorderRadius.circular(10),
                  ),
                ),
              ],
            ),
          ),

          // 4. FLOATING MAP CONTROLS (Right side: My Location, Satellite, Zoom)
          Positioned(
            right: 16,
            bottom: 140,
            child: Column(
              children: [
                FloatingActionButton.small(
                  heroTag: 'fab_my_loc',
                  backgroundColor: Colors.white,
                  foregroundColor: AirbnbTheme.coral,
                  onPressed: _onMyLocationPressed,
                  child: const Icon(Icons.my_location, size: 20),
                ),
                const SizedBox(height: 10),
                FloatingActionButton.small(
                  heroTag: 'fab_satellite',
                  backgroundColor: Colors.white,
                  foregroundColor: _showSatellite ? AirbnbTheme.coral : AirbnbTheme.dark,
                  onPressed: () => setState(() => _showSatellite = !_showSatellite),
                  child: const Icon(Icons.layers_outlined, size: 20),
                ),
                const SizedBox(height: 10),
                FloatingActionButton.small(
                  heroTag: 'fab_zoom_in',
                  backgroundColor: Colors.white,
                  foregroundColor: AirbnbTheme.dark,
                  onPressed: () {
                    if (!_useCanvasMode) {
                      _mapController?.animateCamera(CameraUpdate.zoomIn());
                    } else {
                      setState(() => _canvasZoom = (_canvasZoom * 1.25).clamp(0.5, 3.0));
                    }
                  },
                  child: const Icon(Icons.add, size: 20),
                ),
                const SizedBox(height: 6),
                FloatingActionButton.small(
                  heroTag: 'fab_zoom_out',
                  backgroundColor: Colors.white,
                  foregroundColor: AirbnbTheme.dark,
                  onPressed: () {
                    if (!_useCanvasMode) {
                      _mapController?.animateCamera(CameraUpdate.zoomOut());
                    } else {
                      setState(() => _canvasZoom = (_canvasZoom / 1.25).clamp(0.5, 3.0));
                    }
                  },
                  child: const Icon(Icons.remove, size: 20),
                ),
              ],
            ),
          ),

          // 5. BOTTOM RAPIDO-STYLE CONFIRMATION SHEET
          Positioned(
            left: 0,
            right: 0,
            bottom: 0,
            child: Container(
              padding: const EdgeInsets.fromLTRB(20, 16, 20, 24),
              decoration: const BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.vertical(top: Radius.circular(22)),
                boxShadow: [
                  BoxShadow(color: Colors.black12, blurRadius: 12, offset: Offset(0, -3)),
                ],
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  // Handle bar
                  Center(
                    child: Container(
                      width: 40,
                      height: 4,
                      decoration: BoxDecoration(
                        color: Colors.grey.shade300,
                        borderRadius: BorderRadius.circular(4),
                      ),
                    ),
                  ),
                  const SizedBox(height: 14),

                  // Location details card
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.center,
                    children: [
                      Container(
                        width: 44,
                        height: 44,
                        decoration: BoxDecoration(
                          color: (_selectedExistingShop != null ? const Color(0xFF059669) : const Color(0xFFE11D48)).withValues(alpha: 0.12),
                          shape: BoxShape.circle,
                        ),
                        child: Icon(
                          _selectedExistingShop != null ? Icons.store_rounded : Icons.place_rounded,
                          color: _selectedExistingShop != null ? const Color(0xFF059669) : const Color(0xFFE11D48),
                          size: 24,
                        ),
                      ),
                      const SizedBox(width: 14),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              _selectedExistingShop?.name ?? widget.initialArea ?? 'Retail Shop Location',
                              style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w800, color: AirbnbTheme.dark),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                            const SizedBox(height: 3),
                            Text(
                              _selectedExistingShop != null
                                  ? 'Existing Shop (${_selectedExistingShop!.ownerName}) • Ready to assign'
                                  : 'GPS: ${_currentLat.toStringAsFixed(6)}, ${_currentLng.toStringAsFixed(6)} (Acc: ~4.5m)',
                              style: TextStyle(
                                fontSize: 12,
                                color: _selectedExistingShop != null ? const Color(0xFF059669) : AirbnbTheme.grey,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ],
                        ),
                      ),
                      if (_selectedExistingShop != null)
                        TextButton(
                          onPressed: () => setState(() => _selectedExistingShop = null),
                          child: const Text('Reset', style: TextStyle(fontSize: 12, color: Colors.grey)),
                        ),
                    ],
                  ),
                  const SizedBox(height: 16),

                  // Confirm Button (Rapido style full-width primary)
                  ElevatedButton.icon(
                    onPressed: _hasPosition || _selectedExistingShop != null ? _onConfirm : null,
                    icon: Icon(_selectedExistingShop != null ? Icons.link_rounded : Icons.check_circle_outline, size: 20, color: Colors.white),
                    label: Text(
                      _selectedExistingShop != null
                          ? 'Assign "${_selectedExistingShop!.name}" to Beat'
                          : _hasPosition
                              ? 'Confirm Shop Location (यह लोकेशन सेट करें)'
                              : 'Tap my location or move the map first',
                      style: const TextStyle(fontSize: 14.5, fontWeight: FontWeight.w800, color: Colors.white),
                    ),
                    style: ElevatedButton.styleFrom(
                      backgroundColor: _selectedExistingShop != null ? const Color(0xFF059669) : const Color(0xFFE11D48),
                      padding: const EdgeInsets.symmetric(vertical: 15),
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                      elevation: 0,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Painter for interactive offline/canvas street grid in map picker
class _RapidoCanvasMapPainter extends CustomPainter {
  final Offset panOffset;
  final double zoom;

  _RapidoCanvasMapPainter({required this.panOffset, required this.zoom});

  @override
  void paint(Canvas canvas, Size size) {
    // 1. Street background
    final bgPaint = Paint()..color = const Color(0xFFF1F5F9);
    canvas.drawRect(Rect.fromLTWH(0, 0, size.width, size.height), bgPaint);

    canvas.save();
    canvas.translate(size.width / 2, size.height / 2);
    canvas.scale(zoom);
    canvas.translate(panOffset.dx, panOffset.dy);

    // 2. City Blocks & Buildings
    final blockPaint = Paint()..color = const Color(0xFFE2E8F0);
    for (int i = -3; i <= 3; i++) {
      for (int j = -4; j <= 4; j++) {
        canvas.drawRRect(
          RRect.fromRectAndRadius(
            Rect.fromLTWH(i * 120.0 + 15, j * 120.0 + 15, 90, 90),
            const Radius.circular(8),
          ),
          blockPaint,
        );
      }
    }

    // 3. Grid Street Roads
    final roadPaint = Paint()
      ..color = Colors.white
      ..strokeWidth = 20
      ..style = PaintingStyle.stroke;

    for (int i = -3; i <= 3; i++) {
      final x = i * 120.0 - 5;
      canvas.drawLine(Offset(x, -600), Offset(x, 600), roadPaint);
    }
    for (int j = -4; j <= 4; j++) {
      final y = j * 120.0 - 5;
      canvas.drawLine(Offset(-500, y), Offset(500, y), roadPaint);
    }

    // 4. Main Arterial Avenue
    final avenuePaint = Paint()
      ..color = const Color(0xFFFED7AA)
      ..strokeWidth = 32
      ..style = PaintingStyle.stroke;
    canvas.drawLine(const Offset(-500, 0), const Offset(500, 0), avenuePaint);

    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant _RapidoCanvasMapPainter oldDelegate) {
    return oldDelegate.panOffset != panOffset || oldDelegate.zoom != zoom;
  }
}
