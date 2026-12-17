import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';

class C {
  static const ink = Color(0xFF0B1B3F);
  static const muted = Color(0xFF4A5878); // darkest "grey": stays readable outdoors
  static const blue = Color(0xFF0F6BFF);
  static const sky = Color(0xFFDCEBFF);
  static const background = Color(0xFFF3F7FD);
  static const navy = Color(0xFF12264F);
  static const signal = Color(0xFFB83A0E); // money owed, over budget
  static const signalSoft = Color(0xFFFFE9DA);
  static const clear = Color(0xFF087A50);
}

TextStyle numerals(double size, {Color color = C.ink}) => GoogleFonts.plusJakartaSans(
    fontSize: size, fontWeight: FontWeight.w700, color: color, height: 1.2,
    fontFeatures: const [FontFeature.tabularFigures()]);

ThemeData appTheme() {
  final scheme = ColorScheme.fromSeed(seedColor: C.blue).copyWith(
      primary: C.blue, onPrimary: Colors.white, surface: C.background, onSurface: C.ink,
      onSurfaceVariant: C.muted, secondaryContainer: C.sky, onSecondaryContainer: C.ink,
      error: C.signal);
  final base = ThemeData(useMaterial3: true, colorScheme: scheme);
  return base.copyWith(
    scaffoldBackgroundColor: C.background,
    textTheme: GoogleFonts.plusJakartaSansTextTheme(base.textTheme)
        .apply(bodyColor: C.ink, displayColor: C.ink),
    appBarTheme: AppBarTheme(backgroundColor: C.background, scrolledUnderElevation: 0,
        titleTextStyle: numerals(22)),
    navigationBarTheme: const NavigationBarThemeData(backgroundColor: Colors.white, indicatorColor: C.sky),
    inputDecorationTheme: InputDecorationTheme(filled: true, fillColor: Colors.white,
        border: OutlineInputBorder(borderRadius: BorderRadius.circular(16),
            borderSide: const BorderSide(color: C.sky))),
    filledButtonTheme: FilledButtonThemeData(style: FilledButton.styleFrom(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)))),
  );
}

/// White rounded card used across the app. Tappable when [onTap] is set.
class Panel extends StatelessWidget {
  const Panel({super.key, required this.child, this.color = Colors.white, this.onTap,
      this.padding = const EdgeInsets.all(16)});
  final Widget child;
  final Color color;
  final VoidCallback? onTap;
  final EdgeInsets padding;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(bottom: 12),
        child: Material(
          color: color,
          elevation: 1.5,
          shadowColor: const Color(0x330B1B3F),
          borderRadius: BorderRadius.circular(20),
          clipBehavior: Clip.antiAlias,
          child: InkWell(onTap: onTap, child: Padding(padding: padding, child: child)),
        ),
      );
}

/// Icon and colours for each expense category.
(IconData, Color, Color) categoryStyle(String category) => switch (category) {
      'food' => (Icons.local_cafe, const Color(0xFF9A3B0B), const Color(0xFFFFE4CF)),
      'travel' => (Icons.directions_car, const Color(0xFF0B55C4), C.sky),
      'stay' => (Icons.bed, const Color(0xFF4B238F), const Color(0xFFE9DEFF)),
      'shopping' => (Icons.shopping_bag, const Color(0xFF9C1F5B), const Color(0xFFFFDDEC)),
      'tickets' => (Icons.confirmation_number, const Color(0xFF076653), const Color(0xFFD5F3EA)),
      _ => (Icons.receipt_long, C.muted, const Color(0xFFE6EAF2)),
    };

void toast(BuildContext context, String message) =>
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(message)));
