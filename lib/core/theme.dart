import 'package:flutter/material.dart';

class CafeColors {
  static const Color espresso = Color(0xFF3E2723);
  static const Color roast = Color(0xFF6F4E37);
  static const Color caramel = Color(0xFFC58B56);
  static const Color matcha = Color(0xFF4E6E52);
  static const Color cream = Color(0xFFFAF6F2);
  static const Color latte = Color(0xFFF2E8DE);
  static const Color border = Color(0xFFE7DACD);
  static const Color textDark = Color(0xFF2B1D17);
  static const Color textMuted = Color(0xFF7B6A61);
  static const Color pending = Color(0xFFD97706);
  static const Color paid = Color(0xFF2E7D32);
  static const Color danger = Color(0xFFC62828);
}

class OrderStatusColors {
  // Pending / Received (Amber)
  static const Color pendingSolid = Color(0xFFB45309);
  static const Color pendingBg = Color(0xFFFFF4E5);
  static const Color pendingBorder = Color(0xFFF0C48C);
  static const Color pendingText = Color(0xFF92400E);

  // Preparing (Blue)
  static const Color preparingSolid = Color(0xFF1D6FA5);
  static const Color preparingBg = Color(0xFFEAF3FA);
  static const Color preparingBorder = Color(0xFFA2CAE8);
  static const Color preparingText = Color(0xFF15537C);

  // Ready / Served (Green)
  static const Color readySolid = Color(0xFF2E6F40);
  static const Color readyBg = Color(0xFFEAF5ED);
  static const Color readyBorder = Color(0xFF9FD0AD);
  static const Color readyText = Color(0xFF1E522C);

  // Inactive stepper elements
  static const Color inactiveCircle = Color(0xFFEAE2D8);
  static const Color inactiveLine = Color(0xFFDFD5CA);
  static const Color inactiveText = Color(0xFF8C7E73);
}

const List<Color> _dinerPalette = [
  Color(0xFF6F4E37),
  Color(0xFF3F6A52),
  Color(0xFF9C523B),
  Color(0xFF4A6178),
  Color(0xFF8C6239),
  Color(0xFF6A4E77),
  Color(0xFF2F6F73),
];

/// Consistent earthy avatar color based on a diner's UID or nickname.
Color dinerAvatarColor(String seed) {
  if (seed.isEmpty) return CafeColors.roast;
  int hash = 0;
  for (int i = 0; i < seed.length; i++) {
    hash = (hash * 31 + seed.codeUnitAt(i)) & 0x7fffffff;
  }
  return _dinerPalette[hash % _dinerPalette.length];
}

String dinerInitials(String name) {
  final parts = name.trim().split(RegExp(r'\s+'));
  if (parts.isEmpty || parts.first.isEmpty) return '?';
  if (parts.length == 1) {
    final w = parts.first;
    return (w.length >= 2 ? w.substring(0, 2) : w).toUpperCase();
  }
  return '${parts.first[0]}${parts.last[0]}'.toUpperCase();
}

ThemeData buildCafeTheme() {
  final scheme = ColorScheme.fromSeed(
    seedColor: CafeColors.roast,
    primary: CafeColors.roast,
    secondary: CafeColors.matcha,
    surface: CafeColors.cream,
    brightness: Brightness.light,
  );

  return ThemeData(
    useMaterial3: true,
    colorScheme: scheme,
    scaffoldBackgroundColor: CafeColors.cream,
    appBarTheme: const AppBarTheme(
      backgroundColor: CafeColors.cream,
      foregroundColor: CafeColors.espresso,
      elevation: 0,
      scrolledUnderElevation: 1,
      centerTitle: false,
      titleTextStyle: TextStyle(
        color: CafeColors.espresso,
        fontSize: 19,
        fontWeight: FontWeight.w800,
        letterSpacing: -0.3,
      ),
    ),
    cardTheme: CardThemeData(
      color: Colors.white,
      elevation: 0,
      margin: EdgeInsets.zero,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(18),
        side: const BorderSide(color: CafeColors.border),
      ),
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: Colors.white,
      contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(14),
        borderSide: const BorderSide(color: CafeColors.border),
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(14),
        borderSide: const BorderSide(color: CafeColors.border),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(14),
        borderSide: const BorderSide(color: CafeColors.roast, width: 1.6),
      ),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        backgroundColor: CafeColors.roast,
        foregroundColor: Colors.white,
        padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(12),
        ),
        textStyle: const TextStyle(fontWeight: FontWeight.w700),
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        foregroundColor: CafeColors.espresso,
        side: const BorderSide(color: CafeColors.border, width: 1.3),
        padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(12),
        ),
        textStyle: const TextStyle(fontWeight: FontWeight.w700),
      ),
    ),
    snackBarTheme: SnackBarThemeData(
      behavior: SnackBarBehavior.floating,
      backgroundColor: CafeColors.espresso,
      contentTextStyle: const TextStyle(
        color: Colors.white,
        fontWeight: FontWeight.w500,
      ),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
      ),
    ),
    dividerTheme: const DividerThemeData(
      color: CafeColors.border,
      thickness: 1,
    ),
  );
}