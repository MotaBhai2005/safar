import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';

/// The look comes from Indian railway station boards: yellow, black lettering.
class C {
  static const board = Color(0xFFF6C519);
  static const ink = Color(0xFF14213D);
  static const platform = Color(0xFFF4F6F8);
  static const signal = Color(0xFFB3261E); // money owed, over budget
  static const clear = Color(0xFF1F7A4D); // paid, settled
}

TextStyle numerals(double size, {Color color = C.ink}) => GoogleFonts.barlowCondensed(
    fontSize: size, fontWeight: FontWeight.w700, color: color, height: 1.05,
    fontFeatures: const [FontFeature.tabularFigures()]);

ThemeData appTheme() {
  final scheme = ColorScheme.fromSeed(seedColor: C.board).copyWith(
      primary: C.ink, onPrimary: Colors.white, surface: C.platform, onSurface: C.ink,
      secondaryContainer: C.board, onSecondaryContainer: C.ink, error: C.signal);
  final base = ThemeData(useMaterial3: true, colorScheme: scheme);
  return base.copyWith(
    scaffoldBackgroundColor: C.platform,
    textTheme: GoogleFonts.hindTextTheme(base.textTheme).apply(bodyColor: C.ink, displayColor: C.ink),
    appBarTheme: AppBarTheme(backgroundColor: C.platform, scrolledUnderElevation: 0,
        titleTextStyle: numerals(26)),
    inputDecorationTheme: InputDecorationTheme(filled: true, fillColor: Colors.white,
        border: OutlineInputBorder(borderRadius: BorderRadius.circular(8))),
    filledButtonTheme: FilledButtonThemeData(style: FilledButton.styleFrom(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)))),
  );
}

/// The one loud element: a station name board showing the number that matters now.
class StationBoard extends StatelessWidget {
  const StationBoard({super.key, required this.value, required this.caption, this.left, this.right, this.over = false});
  final String value, caption;
  final String? left, right;
  final bool over;

  @override
  Widget build(BuildContext context) => Container(
        margin: const EdgeInsets.fromLTRB(12, 4, 12, 8),
        padding: const EdgeInsets.all(4),
        decoration: BoxDecoration(color: C.board, borderRadius: BorderRadius.circular(6)),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
          decoration: BoxDecoration(border: Border.all(color: C.ink, width: 2)),
          child: Column(children: [
            Text(value, style: numerals(44, color: over ? C.signal : C.ink)),
            Text(caption, textAlign: TextAlign.center),
            if (left != null || right != null)
              Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
                Text(left ?? '', style: numerals(17)),
                Text(right ?? '', style: numerals(17)),
              ]),
          ]),
        ),
      );
}

void toast(BuildContext context, String message) =>
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(message)));
