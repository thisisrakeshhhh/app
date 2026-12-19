import 'dart:math' as math;
import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';

/// Efficiently renders and caches custom numbered shop markers,
/// warehouse/godown marker, directional GPS marker, and cluster badges.
class SalesMapMarkerCache {
  final Map<String, BitmapDescriptor> _cache = {};
  final Set<String> _inFlight = {};

  BitmapDescriptor? getCached(String key) => _cache[key];

  Future<void> prewarmShopMarkers({
    required int count,
    required VoidCallback onUpdated,
    int? nextPendingIndex,
    Set<int> visitedIndices = const {},
    Set<int> checkedInIndices = const {},
    Color? baseRouteColor,
  }) async {
    bool anyNew = false;
    final primaryColor = baseRouteColor ?? const Color(0xFFE11D48);
    for (int i = 0; i < count; i++) {
      final stopNum = i + 1;
      final isVisited = visitedIndices.contains(i);
      final isCheckedIn = !isVisited && checkedInIndices.contains(i);
      final isNext = !isVisited && !isCheckedIn && nextPendingIndex == i;
      final key = _shopKey(
        stopNum,
        isVisited: isVisited,
        isCheckedIn: isCheckedIn,
        isNext: isNext,
        colorHex: primaryColor.value.toRadixString(16),
      );
      if (_cache.containsKey(key) || _inFlight.contains(key)) continue;
      _inFlight.add(key);
      final icon = await _renderNumberedPin(
        label: isVisited ? '✓' : '$stopNum',
        fillColor: primaryColor,
        hasHighlightRing: isCheckedIn || isNext,
      );
      _cache[key] = icon;
      _inFlight.remove(key);
      anyNew = true;
    }
    if (anyNew) onUpdated();
  }

  Future<BitmapDescriptor> getGodownMarker() async {
    const key = 'godown_hub';
    if (_cache.containsKey(key)) return _cache[key]!;
    final icon = await _renderBadgeIcon(
      fillColor: const Color(0xFF0F172A),
      ringColor: Colors.white,
      glyph: 'G',
      size: 40,
    );
    _cache[key] = icon;
    return icon;
  }

  Future<BitmapDescriptor> getClusterMarker(int count) async {
    final key = 'cluster_$count';
    if (_cache.containsKey(key)) return _cache[key]!;
    final icon = await _renderBadgeIcon(
      fillColor: const Color(0xFF1D4ED8),
      ringColor: Colors.white,
      glyph: '$count',
      size: 40,
    );
    _cache[key] = icon;
    return icon;
  }

  Future<BitmapDescriptor> getDeliveryVanMarker(Color routeColor) async {
    final hex = routeColor.value.toRadixString(16);
    final key = 'van_$hex';
    if (_cache.containsKey(key)) return _cache[key]!;
    final icon = await _renderBadgeIcon(
      fillColor: routeColor,
      ringColor: Colors.white,
      glyph: 'VAN',
      size: 40,
    );
    _cache[key] = icon;
    return icon;
  }

  /// Fancy glowing vector pin for Central Depot / Godown on Owner & Admin map.
  Future<BitmapDescriptor> getFancyDepotMarker() async {
    const key = 'fancy_depot_v1';
    if (_cache.containsKey(key)) return _cache[key]!;
    final icon = await _renderFancyIconPin(
      icon: Icons.warehouse_rounded,
      topColor: const Color(0xFFF59E0B),
      bottomColor: const Color(0xFFD97706),
      badgeText: 'DEPOT',
    );
    _cache[key] = icon;
    return icon;
  }

  /// Fancy glowing vector pin for Sales Rep on Owner & Admin map.
  Future<BitmapDescriptor> getFancySalesMarker({required bool isRouteOver}) async {
    final key = 'fancy_sales_${isRouteOver ? 'over' : 'live'}';
    if (_cache.containsKey(key)) return _cache[key]!;
    final icon = await _renderFancyIconPin(
      icon: Icons.directions_walk_rounded,
      topColor: const Color(0xFF3B82F6),
      bottomColor: const Color(0xFF1D4ED8),
      badgeText: isRouteOver ? 'DONE' : 'SALES',
      accentDot: isRouteOver ? const Color(0xFF10B981) : null,
    );
    _cache[key] = icon;
    return icon;
  }

  /// Fancy glowing vector pin for Delivery Van on Owner & Admin map.
  Future<BitmapDescriptor> getFancyVanMarker({required bool isDropsOver}) async {
    final key = 'fancy_van_${isDropsOver ? 'over' : 'live'}';
    if (_cache.containsKey(key)) return _cache[key]!;
    final icon = await _renderFancyIconPin(
      icon: Icons.local_shipping_rounded,
      topColor: const Color(0xFF10B981),
      bottomColor: const Color(0xFF047857),
      badgeText: isDropsOver ? 'DONE' : 'VAN',
      accentDot: isDropsOver ? const Color(0xFF0F172A) : const Color(0xFFFBBF24),
    );
    _cache[key] = icon;
    return icon;
  }

  Future<BitmapDescriptor> _renderFancyIconPin({
    required IconData icon,
    required Color topColor,
    required Color bottomColor,
    required String badgeText,
    Color? accentDot,
  }) async {
    const double w = 60.0;
    const double h = 68.0;
    final recorder = ui.PictureRecorder();
    final canvas = Canvas(recorder);
    const center = Offset(w / 2, 26.0);
    const double r = 20.0;

    // Soft drop shadow
    canvas.drawCircle(
      const Offset(w / 2, 28.0),
      r + 3,
      Paint()
        ..color = Colors.black.withValues(alpha: 0.28)
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 4),
    );

    // Outer crisp white ring
    canvas.drawCircle(center, r + 2.5, Paint()..color = Colors.white);

    // Gradient badge circle
    canvas.drawCircle(
      center,
      r,
      Paint()
        ..shader = ui.Gradient.linear(
          const Offset(0, 6),
          const Offset(0, 46),
          [topColor, bottomColor],
        ),
    );

    // Vector Material icon inside circle
    final iconPainter = TextPainter(textDirection: TextDirection.ltr)
      ..text = TextSpan(
        text: String.fromCharCode(icon.codePoint),
        style: TextStyle(
          fontSize: 22,
          fontFamily: icon.fontFamily,
          package: icon.fontPackage,
          color: Colors.white,
        ),
      )
      ..layout();
    iconPainter.paint(
      canvas,
      Offset(center.dx - iconPainter.width / 2, center.dy - iconPainter.height / 2),
    );

    // Optional live/done status dot
    if (accentDot != null) {
      canvas.drawCircle(const Offset(w / 2 + 15, 11), 5.5, Paint()..color = Colors.white);
      canvas.drawCircle(const Offset(w / 2 + 15, 11), 4.0, Paint()..color = accentDot);
    }

    // Sleek dark pill label underneath ('SALES', 'VAN', 'DEPOT', 'DONE')
    final pillRect = RRect.fromRectAndRadius(
      const Rect.fromLTWH(6, 47, w - 12, 16),
      const Radius.circular(8),
    );
    canvas.drawRRect(pillRect, Paint()..color = const Color(0xFF0F172A));
    canvas.drawRRect(
      pillRect,
      Paint()
        ..color = Colors.white
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.2,
    );

    final tp = TextPainter(
      textDirection: TextDirection.ltr,
      textAlign: TextAlign.center,
      text: TextSpan(
        text: badgeText,
        style: const TextStyle(
          fontSize: 9.5,
          fontWeight: FontWeight.w900,
          color: Colors.white,
          letterSpacing: 0.4,
        ),
      ),
    )..layout(maxWidth: w - 14);
    tp.paint(canvas, Offset((w - tp.width) / 2, 47 + (16 - tp.height) / 2));

    final img = await recorder.endRecording().toImage(w.toInt(), h.toInt());
    final data = await img.toByteData(format: ui.ImageByteFormat.png);
    return BitmapDescriptor.bytes(data!.buffer.asUint8List());
  }

  /// Minimalist subtle route-colored circular stop dot for clean overview map
  Future<BitmapDescriptor> getSubtleDotMarker(Color color) async {
    final hex = color.value.toRadixString(16);
    final key = 'subtle_dot_$hex';
    if (_cache.containsKey(key)) return _cache[key]!;

    final recorder = ui.PictureRecorder();
    final canvas = Canvas(recorder);
    const double size = 24.0;
    const center = Offset(size / 2, size / 2);

    // Subtle dark shadow
    canvas.drawCircle(
      center.translate(0, 1),
      7.0,
      Paint()
        ..color = Colors.black.withValues(alpha: 0.25)
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 2),
    );

    // Clean white outer ring
    canvas.drawCircle(
      center,
      6.5,
      Paint()
        ..color = Colors.white
        ..style = PaintingStyle.fill,
    );

    // Inner route-colored core
    canvas.drawCircle(
      center,
      4.5,
      Paint()
        ..color = color
        ..style = PaintingStyle.fill,
    );

    final picture = recorder.endRecording();
    final img = await picture.toImage(size.toInt(), size.toInt());
    final byteData = await img.toByteData(format: ui.ImageByteFormat.png);
    final desc = BitmapDescriptor.bytes(byteData!.buffer.asUint8List());
    _cache[key] = desc;
    return desc;
  }

  Future<BitmapDescriptor> getRepBlueDot({required bool withHeadingCone}) async {
    final key = withHeadingCone ? 'rep_heading' : 'rep_dot';
    if (_cache.containsKey(key)) return _cache[key]!;

    final recorder = ui.PictureRecorder();
    final canvas = Canvas(recorder);
    const double size = 48.0;
    const center = Offset(size / 2, size / 2);

    if (withHeadingCone) {
      final conePaint = Paint()
        ..shader = ui.Gradient.linear(
          const Offset(size / 2, 4),
          center,
          [const Color(0x001A73E8), const Color(0x881A73E8)],
        );
      final path = Path()
        ..moveTo(center.dx, center.dy)
        ..lineTo(center.dx - 12, 5)
        ..quadraticBezierTo(center.dx, 1, center.dx + 12, 5)
        ..close();
      canvas.drawPath(path, conePaint);
    }

    // Soft outer glow
    canvas.drawCircle(
      center,
      14,
      Paint()
        ..color = const Color(0x381A73E8)
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 4),
    );
    // Crisp white ring
    canvas.drawCircle(center, 10, Paint()..color = Colors.white);
    // Royal blue core
    canvas.drawCircle(center, 7, Paint()..color = const Color(0xFF1A73E8));
    // Inner white dot
    canvas.drawCircle(center, 2.0, Paint()..color = Colors.white);

    final img = await recorder.endRecording().toImage(size.toInt(), size.toInt());
    final data = await img.toByteData(format: ui.ImageByteFormat.png);
    final icon = BitmapDescriptor.bytes(data!.buffer.asUint8List());
    _cache[key] = icon;
    return icon;
  }

  static String shopKey(
    int stopNumber, {
    required bool isVisited,
    bool isCheckedIn = false,
    required bool isNext,
    String? colorHex,
  }) =>
      _shopKey(
        stopNumber,
        isVisited: isVisited,
        isCheckedIn: isCheckedIn,
        isNext: isNext,
        colorHex: colorHex,
      );

  static String _shopKey(
    int stopNumber, {
    required bool isVisited,
    bool isCheckedIn = false,
    required bool isNext,
    String? colorHex,
  }) {
    final state = isVisited ? 'v' : (isCheckedIn ? 'c' : (isNext ? 'n' : 'p'));
    final resolvedHex = colorHex ?? const Color(0xFFE11D48).value.toRadixString(16);
    return 'shop_${stopNumber}_${state}_$resolvedHex';
  }

  Future<BitmapDescriptor> _renderNumberedPin({
    required String label,
    required Color fillColor,
    bool hasHighlightRing = false,
  }) async {
    final recorder = ui.PictureRecorder();
    final canvas = Canvas(recorder);
    const double width = 36.0;
    const double height = 46.0;
    const center = Offset(width / 2, 15.0);
    const double r = 12.0;
    const tip = Offset(width / 2, 41.0);

    // 1. Next-Stop Glowing Pulse Ring
    if (hasHighlightRing) {
      canvas.drawCircle(
        center,
        r + 4.5,
        Paint()..color = fillColor.withValues(alpha: 0.20),
      );
      canvas.drawCircle(
        center,
        r + 2.0,
        Paint()..color = fillColor.withValues(alpha: 0.35),
      );
    }

    // 2. Ground Shadow under tip
    canvas.drawOval(
      Rect.fromCenter(center: Offset(tip.dx, tip.dy + 1.5), width: 12, height: 3.5),
      Paint()
        ..color = Colors.black.withValues(alpha: 0.25)
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 2),
    );

    // 3. Smooth Seamless Teardrop Vector
    final pinPath = Path();
    const double tangentAngle = 0.65; // radians below horizontal
    final double rightTangX = center.dx + r * math.cos(tangentAngle);
    final double rightTangY = center.dy + r * math.sin(tangentAngle);
    final double leftTangX = center.dx - r * math.cos(tangentAngle);
    final double leftTangY = center.dy + r * math.sin(tangentAngle);

    pinPath.moveTo(center.dx, center.dy - r);
    pinPath.arcToPoint(
      Offset(rightTangX, rightTangY),
      radius: const Radius.circular(r),
      largeArc: false,
    );
    pinPath.cubicTo(
      rightTangX - 1.0, rightTangY + 7.0,
      tip.dx + 3.5, tip.dy - 4.5,
      tip.dx, tip.dy,
    );
    pinPath.cubicTo(
      tip.dx - 3.5, tip.dy - 4.5,
      leftTangX + 1.0, leftTangY + 7.0,
      leftTangX, leftTangY,
    );
    pinPath.arcToPoint(
      Offset(center.dx, center.dy - r),
      radius: const Radius.circular(r),
      largeArc: false,
    );
    pinPath.close();

    // 4. Subtle Pin Shadow
    canvas.drawPath(
      pinPath.shift(const Offset(0, 1.5)),
      Paint()
        ..color = Colors.black.withValues(alpha: 0.16)
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 2),
    );

    // 5. Pin Fill with subtle gradient
    final fillPaint = Paint()
      ..shader = ui.Gradient.linear(
        Offset(center.dx, center.dy - r),
        tip,
        [
          fillColor,
          Color.lerp(fillColor, Colors.black, 0.15)!,
        ],
      );
    canvas.drawPath(pinPath, fillPaint);

    // 6. Crisp White Outer Stroke (1.5px)
    canvas.drawPath(
      pinPath,
      Paint()
        ..color = Colors.white
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.5,
    );

    // 7. Pure White Circular Inset Disc for Sequence Number
    const double innerR = 7.5;
    canvas.drawCircle(
      center,
      innerR,
      Paint()..color = Colors.white,
    );

    // 8. Stop Number Text in Small, Sleek, Refined Typography
    final textColor = Color.lerp(fillColor, Colors.black, 0.40)!;
    final tp = TextPainter(
      text: TextSpan(
        text: label,
        style: TextStyle(
          color: textColor,
          fontSize: label.length > 2 ? 6.5 : (label.length == 2 ? 7.5 : 8.5),
          fontWeight: FontWeight.w800,
          letterSpacing: -0.3,
          height: 1.0,
        ),
      ),
      textDirection: TextDirection.ltr,
    )..layout();
    tp.paint(canvas, Offset(center.dx - tp.width / 2, center.dy - tp.height / 2));

    final img = await recorder.endRecording().toImage(width.toInt(), height.toInt());
    final data = await img.toByteData(format: ui.ImageByteFormat.png);
    return BitmapDescriptor.bytes(data!.buffer.asUint8List());
  }

  Future<BitmapDescriptor> _renderBadgeIcon({
    required Color fillColor,
    required Color ringColor,
    required String glyph,
    required double size,
  }) async {
    final recorder = ui.PictureRecorder();
    final canvas = Canvas(recorder);
    final center = Offset(size / 2, size / 2);

    canvas.drawCircle(
      Offset(center.dx, center.dy + 2),
      size * 0.44,
      Paint()
        ..color = Colors.black.withValues(alpha: 0.25)
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 5),
    );
    canvas.drawCircle(center, size * 0.40, Paint()..color = ringColor);
    final fillPaint = Paint()
      ..shader = ui.Gradient.linear(
        Offset(center.dx, center.dy - size * 0.34),
        Offset(center.dx, center.dy + size * 0.34),
        [fillColor, Color.lerp(fillColor, Colors.black, 0.22)!],
      );
    canvas.drawCircle(center, size * 0.34, fillPaint);

    final tp = TextPainter(
      text: TextSpan(
        text: glyph,
        style: TextStyle(
          color: Colors.white,
          fontSize: size * 0.32,
          fontWeight: FontWeight.w900,
          letterSpacing: -0.5,
        ),
      ),
      textDirection: TextDirection.ltr,
    )..layout();
    tp.paint(canvas, Offset(center.dx - tp.width / 2, center.dy - tp.height / 2));

    final img = await recorder.endRecording().toImage(size.toInt(), size.toInt());
    final data = await img.toByteData(format: ui.ImageByteFormat.png);
    return BitmapDescriptor.bytes(data!.buffer.asUint8List());
  }
}
