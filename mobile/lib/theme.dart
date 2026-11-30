import 'dart:ui' show ImageFilter;

import 'package:flutter/material.dart';

/// Soft, map-first look in the spirit of 2GIS (warm map palette, green accent, floating cards)
/// and Apple Maps (frosted-glass panels, large rounded sheets, gentle shadows).
/// Plain Material 3 - no extra packages.
class SafeTripTheme {
  // accents
  static const green = Color(0xFF22B566);
  static const greenDark = Color(0xFF168A4C);
  static const blue = Color(0xFF2F80ED); // route line, my position
  static const ink = Color(0xFF1C1C1E);
  static const muted = Color(0xFF8E8E93);
  static const danger = Color(0xFFFF453A);
  static const amber = Color(0xFFFFB020);
  static const bg = Color(0xFFF2F2F7);

  // map palette (2GIS-like)
  static const land = Color(0xFFF4EFE6);
  static const sand = land;
  static const sea = Color(0xFFA6CDEB);
  static const lake = Color(0xFFB4D6EF);
  static const town = Color(0xFFE9E1D3);
  static const industrial = Color(0xFFE4DDE3);
  static const salt = Color(0xFFEDE6D2);
  static const park = Color(0xFFD5E8C4);
  static const roadMajor = Color(0xFFF7B955);
  static const roadMajorCasing = Color(0xFFE0952B);
  static const roadMinor = Colors.white;
  static const roadMinorCasing = Color(0xFFDED6C6);
  static const track = Color(0xFFC9B79A);

  static ThemeData light() {
    final scheme = ColorScheme.fromSeed(seedColor: green, primary: green, surface: Colors.white);
    final radius = BorderRadius.circular(16);
    return ThemeData(
      useMaterial3: true,
      colorScheme: scheme,
      scaffoldBackgroundColor: bg,
      appBarTheme: const AppBarTheme(
        backgroundColor: bg,
        foregroundColor: ink,
        elevation: 0,
        scrolledUnderElevation: 0,
        centerTitle: false,
        titleTextStyle: TextStyle(color: ink, fontSize: 22, fontWeight: FontWeight.w700, letterSpacing: -0.3),
      ),
      cardTheme: CardThemeData(
        color: Colors.white,
        elevation: 0,
        margin: const EdgeInsets.symmetric(vertical: 6),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
      ),
      listTileTheme: const ListTileThemeData(iconColor: ink),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          minimumSize: const Size(48, 50),
          shape: RoundedRectangleBorder(borderRadius: radius),
          textStyle: const TextStyle(fontWeight: FontWeight.w600, fontSize: 15),
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          minimumSize: const Size(48, 50),
          side: const BorderSide(color: Color(0xFFE0E0E5)),
          foregroundColor: ink,
          backgroundColor: Colors.white,
          shape: RoundedRectangleBorder(borderRadius: radius),
        ),
      ),
      elevatedButtonTheme: ElevatedButtonThemeData(
        style: ElevatedButton.styleFrom(
          elevation: 0,
          minimumSize: const Size(48, 48),
          shape: RoundedRectangleBorder(borderRadius: radius),
        ),
      ),
      textButtonTheme: TextButtonThemeData(
        style: TextButton.styleFrom(shape: RoundedRectangleBorder(borderRadius: radius)),
      ),
      chipTheme: ChipThemeData(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        side: BorderSide.none,
        backgroundColor: Colors.white,
        selectedColor: green.withValues(alpha: 0.16),
        labelStyle: const TextStyle(color: ink, fontWeight: FontWeight.w500),
      ),
      segmentedButtonTheme: SegmentedButtonThemeData(
        style: SegmentedButton.styleFrom(
          backgroundColor: Colors.white,
          selectedBackgroundColor: green.withValues(alpha: 0.16),
          selectedForegroundColor: greenDark,
          side: const BorderSide(color: Color(0xFFE0E0E5)),
        ),
      ),
      sliderTheme: const SliderThemeData(trackHeight: 5),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: Colors.white,
        border: OutlineInputBorder(borderRadius: radius, borderSide: BorderSide.none),
        contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
      ),
      tabBarTheme: TabBarThemeData(
        labelColor: ink,
        unselectedLabelColor: muted,
        dividerColor: Colors.transparent,
        indicatorSize: TabBarIndicatorSize.tab,
        indicator: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(12),
          boxShadow: const [BoxShadow(color: Color(0x1A000000), blurRadius: 6, offset: Offset(0, 2))],
        ),
        labelStyle: const TextStyle(fontWeight: FontWeight.w600, fontSize: 13),
      ),
      bottomSheetTheme: const BottomSheetThemeData(
        backgroundColor: Colors.white,
        showDragHandle: true,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(28))),
      ),
      snackBarTheme: SnackBarThemeData(
        behavior: SnackBarBehavior.floating,
        backgroundColor: ink,
        shape: RoundedRectangleBorder(borderRadius: radius),
      ),
      dialogTheme: DialogThemeData(shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24))),
    );
  }

  static Color riskColor(String? risk) => switch (risk) {
        'red' => danger,
        'yellow' => amber,
        'green' => green,
        _ => muted,
      };

  static IconData placeIcon(String type) => switch (type) {
        'fuel' => Icons.local_gas_station_rounded,
        'water' => Icons.water_drop_rounded,
        'sacred' => Icons.mosque_rounded,
        'settlement' => Icons.location_city_rounded,
        'overnight' => Icons.bed_rounded,
        'sight' => Icons.photo_camera_rounded,
        'gps' => Icons.my_location_rounded,
        _ => Icons.place_rounded,
      };

  static Color placeColor(String type) => switch (type) {
        'fuel' => const Color(0xFFFF8A00),
        'water' => const Color(0xFF2F80ED),
        'sacred' => const Color(0xFF8E5CD9),
        'settlement' => const Color(0xFF5B6470),
        'overnight' => const Color(0xFF14A89B),
        'sight' => const Color(0xFFFF5A5F),
        _ => muted,
      };

  static const softShadow = [
    BoxShadow(color: Color(0x14000000), blurRadius: 24, offset: Offset(0, 8)),
    BoxShadow(color: Color(0x0A000000), blurRadius: 4, offset: Offset(0, 1)),
  ];
}

/// Frosted-glass panel (Apple Maps style): blurred, translucent white, rounded, soft shadow.
class Glass extends StatelessWidget {
  const Glass({super.key, required this.child, this.radius = 24, this.padding = const EdgeInsets.all(12), this.opacity = 0.82});
  final Widget child;
  final double radius;
  final EdgeInsets padding;
  final double opacity;

  @override
  Widget build(BuildContext context) => DecoratedBox(
        decoration: BoxDecoration(borderRadius: BorderRadius.circular(radius), boxShadow: SafeTripTheme.softShadow),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(radius),
          child: BackdropFilter(
            filter: ImageFilter.blur(sigmaX: 22, sigmaY: 22),
            child: Container(
              padding: padding,
              decoration: BoxDecoration(
                color: Colors.white.withValues(alpha: opacity),
                borderRadius: BorderRadius.circular(radius),
                border: Border.all(color: Colors.white.withValues(alpha: 0.6), width: 0.8),
              ),
              child: child,
            ),
          ),
        ),
      );
}

/// Rounded floating card used over the map (frosted).
class FloatingCard extends StatelessWidget {
  const FloatingCard({super.key, required this.child, this.padding = const EdgeInsets.all(14)});
  final Widget child;
  final EdgeInsets padding;

  @override
  Widget build(BuildContext context) => Glass(padding: padding, radius: 22, opacity: 0.9, child: child);
}

/// White rounded section with an optional small grey header (iOS grouped-list style).
class Section extends StatelessWidget {
  const Section({super.key, this.title, required this.children, this.padding = const EdgeInsets.all(16)});
  final String? title;
  final List<Widget> children;
  final EdgeInsets padding;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(bottom: 14),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          if (title != null)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 6),
              child: Text(title!.toUpperCase(),
                  style: const TextStyle(fontSize: 12, color: SafeTripTheme.muted, fontWeight: FontWeight.w600, letterSpacing: 0.4)),
            ),
          Container(
            padding: padding,
            decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(20)),
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: children),
          ),
        ]),
      );
}

/// Round icon in a soft tinted circle.
class TintIcon extends StatelessWidget {
  const TintIcon(this.icon, {super.key, this.color = SafeTripTheme.green, this.size = 40});
  final IconData icon;
  final Color color;
  final double size;

  @override
  Widget build(BuildContext context) => Container(
        width: size,
        height: size,
        decoration: BoxDecoration(color: color.withValues(alpha: 0.13), shape: BoxShape.circle),
        child: Icon(icon, color: color, size: size * 0.55),
      );
}
