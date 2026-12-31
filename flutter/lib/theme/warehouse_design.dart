import 'package:flutter/material.dart';

/// Shared design tokens and clean, high-contrast UI primitives for the
/// Routidrow Warehouse / Inventory module.
class WarehouseDesign {
  WarehouseDesign._();

  // Warm Alabaster + Soft Coral + Sage Palette (matched to reference UI)
  static const Color navy = Color(0xFF1E232A);
  static const Color navySlate = Color(0xFF3F4652);
  static const Color blue = Color(0xFF3F4652);
  static const Color blueSoft = Color(0xFFF3EFE9);
  static const Color blueBorder = Color(0xFFEAE5DE);

  static const Color green = Color(0xFF1E7E4E);
  static const Color greenSoft = Color(0xFFE6F4EC);
  static const Color greenBorder = Color(0xFFBFE2CE);

  static const Color amber = Color(0xFFA86412);
  static const Color amberSoft = Color(0xFFFDF0DC);
  static const Color amberBorder = Color(0xFFF3DAB1);

  static const Color red = Color(0xFFC93B45);
  static const Color redSoft = Color(0xFFFDECEC);
  static const Color redBorder = Color(0xFFF5C9CC);

  static const Color bg = Color(0xFFFAF8F5);
  static const Color surface = Colors.white;
  static const Color border = Color(0xFFEAE5DE);
  static const Color textPrimary = Color(0xFF1E232A);
  static const Color textSecondary = Color(0xFF4B5058);
  static const Color textMuted = Color(0xFF6E7175);

  // Spacing & Radius Scale
  static const double padScreen = 16.0;
  static const double padCard = 14.0;
  static const double radiusCard = 14.0;
  static const double radiusPill = 8.0;
  static const double buttonHeight = 44.0;

  static BoxDecoration cardDecoration({Color? borderColor}) {
    return BoxDecoration(
      color: surface,
      borderRadius: BorderRadius.circular(radiusCard),
      border: Border.all(color: borderColor ?? border),
      boxShadow: [
        BoxShadow(
          color: Colors.black.withValues(alpha: 0.03),
          blurRadius: 8,
          offset: const Offset(0, 2),
        ),
      ],
    );
  }
}

/// Compact semantic status pill used across all four warehouse screens.
class WarehouseStatusPill extends StatelessWidget {
  final String label;
  final Color fg;
  final Color bg;
  final Color borderColor;
  final IconData? icon;

  const WarehouseStatusPill({
    super.key,
    required this.label,
    required this.fg,
    required this.bg,
    required this.borderColor,
    this.icon,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(WarehouseDesign.radiusPill),
        border: Border.all(color: borderColor),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (icon != null) ...[
            Icon(icon, size: 12, color: fg),
            const SizedBox(width: 4),
          ],
          Flexible(
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 10.5,
                fontWeight: FontWeight.w800,
                color: fg,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
