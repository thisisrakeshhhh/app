import 'package:flutter/material.dart';

/// Routidrow Stage 2 — "Bahi-Khata meets modern" design tokens.
/// Traditional Indian account-book palette with crisp modern contrast.
class BahiKhataColors {
  BahiKhataColors._();

  /// Warm account-book paper background
  static const Color paper = Color(0xFFFAF5E9);

  /// Slightly elevated ledger card surface
  static const Color paperCard = Color(0xFFFFFCF5);

  /// Subtle ruled-line border
  static const Color ruleLine = Color(0xFFE6DCC8);

  /// Primary dark ink text
  static const Color ink = Color(0xFF1F1A17);

  /// Secondary muted ink
  static const Color inkMuted = Color(0xFF5C5149);

  /// Primary brand maroon (bahi-khata binding)
  static const Color maroon = Color(0xFF8B1E2D);

  /// Soft maroon tint for active chips/selection
  static const Color maroonSoft = Color(0xFFF6E6E8);

  /// Money received / synced / settled OK
  static const Color green = Color(0xFF1E6B45);

  /// Soft green tint for received badges
  static const Color greenSoft = Color(0xFFE3F2EB);

  /// Due / udhaar / shortage / rejected
  static const Color dueRed = Color(0xFFA3261B);

  /// Soft due tint for alert banners
  static const Color dueRedSoft = Color(0xFFFCE9E7);

  /// Highlight accent ONLY — never use for small body text
  static const Color marigold = Color(0xFFE8A01D);

  /// Soft marigold tint for pending/highlight pills
  static const Color marigoldSoft = Color(0xFFFDF3DC);
}

class BahiKhataTheme {
  BahiKhataTheme._();

  static ThemeData light() {
    const cs = ColorScheme(
      brightness: Brightness.light,
      primary: BahiKhataColors.maroon,
      onPrimary: Colors.white,
      secondary: BahiKhataColors.green,
      onSecondary: Colors.white,
      error: BahiKhataColors.dueRed,
      onError: Colors.white,
      surface: BahiKhataColors.paper,
      onSurface: BahiKhataColors.ink,
      surfaceContainerHighest: BahiKhataColors.paperCard,
      outline: BahiKhataColors.ruleLine,
    );

    return ThemeData(
      useMaterial3: true,
      colorScheme: cs,
      scaffoldBackgroundColor: BahiKhataColors.paper,
      appBarTheme: const AppBarTheme(
        backgroundColor: BahiKhataColors.maroon,
        foregroundColor: Colors.white,
        elevation: 0,
        centerTitle: false,
      ),
      cardTheme: CardThemeData(
        color: BahiKhataColors.paperCard,
        elevation: 0,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(14),
          side: const BorderSide(color: BahiKhataColors.ruleLine),
        ),
      ),
      dividerColor: BahiKhataColors.ruleLine,
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: BahiKhataColors.paperCard,
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: const BorderSide(color: BahiKhataColors.ruleLine),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: const BorderSide(color: BahiKhataColors.ruleLine),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: const BorderSide(color: BahiKhataColors.maroon, width: 1.6),
        ),
      ),
      elevatedButtonTheme: ElevatedButtonThemeData(
        style: ElevatedButton.styleFrom(
          backgroundColor: BahiKhataColors.maroon,
          foregroundColor: Colors.white,
          minimumSize: const Size(0, 48),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
          textStyle: const TextStyle(fontWeight: FontWeight.w700, fontSize: 15),
        ),
      ),
    );
  }
}
