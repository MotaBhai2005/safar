import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import 'money.dart';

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
      'other' => (Icons.receipt_long, C.muted, const Color(0xFFE6EAF2)),
      // One of the traveller's own categories.
      _ => (Icons.sell_outlined, const Color(0xFF6B5600), const Color(0xFFF6EDC4)),
    };

void toast(BuildContext context, String message) =>
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(message)));

/// A done action with a way back, instead of asking "are you sure" first. [onClosed] runs
/// when the bar goes without Undo being tapped (to finish a delayed action).
void toastUndo(BuildContext context, String message, VoidCallback onUndo, {VoidCallback? onClosed}) {
  final messenger = ScaffoldMessenger.of(context)..hideCurrentSnackBar();
  var undone = false;
  messenger
      .showSnackBar(SnackBar(
        content: Text(message),
        duration: const Duration(seconds: 4),
        persist: false, // with an action Flutter would keep it until tapped
        action: SnackBarAction(label: 'Undo', onPressed: () {
          undone = true;
          onUndo();
        }),
      ))
      .closed
      .then((_) {
    if (!undone) onClosed?.call();
  });
}

/// Station-board palette (see CLAUDE.md, Design). Yellow is used only by [StationBoard].
class Board {
  static const yellow = Color(0xFFF6C519);
  static const yellowDeep = Color(0xFFD9A90E); // the meter's empty track on yellow
  static const ink = Color(0xFF14213D);
  static const platform = Color(0xFFF4F6F8);
  static const rule = Color(0xFFDDE2E8); // row separators on platform grey
  static const inkSoft = Color(0xFF4A5568); // secondary text on grey: 7:1 contrast
  static const signal = Color(0xFFB3261E);
  static const settled = Color(0xFF1F7A4D);
}

/// Barlow Condensed with tabular figures: trip names, headings and amounts.
TextStyle boardType(double size, {Color color = Board.ink, FontWeight weight = FontWeight.w600}) =>
    GoogleFonts.barlowCondensed(
      fontSize: size, fontWeight: weight, color: color, height: 1.1,
      fontFeatures: const [FontFeature.tabularFigures()],
    );

/// Hind: dates and small text.
TextStyle hind(double size, {Color color = Board.ink, FontWeight weight = FontWeight.w400}) =>
    GoogleFonts.hind(fontSize: size, fontWeight: weight, color: color, height: 1.35);

/// The one loud element: a yellow departure board for the trip that matters now.
/// Card colours for the trip list, light to dark. Each card picks ink or white text,
/// whichever reads better on it (all clear 4.5:1; see the test).
const tripColors = <({String name, Color color})>[
  (name: 'Yellow', color: Board.yellow),
  (name: 'Saffron', color: Color(0xFFF39A2D)),
  (name: 'Rose', color: Color(0xFFF0A0B8)),
  (name: 'Lilac', color: Color(0xFFBBA9F2)),
  (name: 'Sky', color: Color(0xFF8EC8F2)),
  (name: 'Mint', color: Color(0xFF86D6B4)),
  (name: 'Sand', color: Color(0xFFE6D7B8)),
  (name: 'Grey', color: Color(0xFFD3D9E1)),
  (name: 'Blue', color: Color(0xFF1E4FB8)),
  (name: 'Teal', color: Color(0xFF0F5E5A)),
  (name: 'Maroon', color: Color(0xFF7A1E2C)),
  (name: 'Ink', color: Board.ink),
];

/// '#RRGGBB' for a colour, as stored on a trip.
String colorHex(Color c) => '#${(c.toARGB32() & 0xFFFFFF).toRadixString(16).padLeft(6, '0').toUpperCase()}';

/// The trip's stored colour, or the default yellow.
Color tripColor(String? hex) {
  final v = hex == null || hex.length != 7 ? null : int.tryParse(hex.substring(1), radix: 16);
  return v == null ? Board.yellow : Color(0xFF000000 | v);
}

double contrast(Color a, Color b) {
  final x = a.computeLuminance(), y = b.computeLuminance();
  return (math.max(x, y) + 0.05) / (math.min(x, y) + 0.05);
}

/// Ink on light cards, white on dark ones.
Color textOn(Color card) => contrast(card, Board.ink) >= contrast(card, Colors.white) ? Board.ink : Colors.white;

class StationBoard extends StatelessWidget {
  const StationBoard({
    super.key,
    required this.name,
    required this.status,
    required this.dates,
    required this.spent,
    required this.budget,
    this.spentBefore = 0,
    this.color = Board.yellow,
    this.onTap,
    this.menu,
  });

  final String name, status, dates;
  final int spent, budget, spentBefore; // paise
  final Color color;
  final VoidCallback? onTap;
  final Widget? menu;

  @override
  Widget build(BuildContext context) {
    final over = budget > 0 && spent > budget;
    final text = textOn(color);
    final dark = text == Colors.white;
    // Red only where it reads on the card; the warning icon carries "over" either way.
    final warn = contrast(color, Board.signal) >= 4.5 ? Board.signal : text;
    final money = budget == 0
        ? '${rupees(spent)} spent'
        : over
            ? '${rupees(spent - budget)} over budget'
            : '${rupees(spent)} spent of ${rupees(budget)}';
    return Semantics(
      button: onTap != null,
      label: '$name, $status, $dates, $money${spentBefore > 0 ? ', includes ${rupees(spentBefore)} bought before the trip' : ''}',
      excludeSemantics: menu == null,
      child: Material(
        color: color,
        borderRadius: BorderRadius.circular(6),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: Container(
            decoration: BoxDecoration(
                border: Border(top: BorderSide(color: dark ? Color.lerp(color, Colors.black, 0.4)! : Board.ink, width: 8))),
            padding: const EdgeInsets.fromLTRB(18, 14, 6, 18),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Expanded(
                  child: Text(name, maxLines: 2, overflow: TextOverflow.ellipsis, style: boardType(40, color: text, weight: FontWeight.w700)),
                ),
                // Inverted like a platform number plate.
                Container(
                  margin: const EdgeInsets.only(top: 6, left: 8),
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                  color: text,
                  child: Text(status, style: boardType(17, color: color)),
                ),
                if (menu != null) menu!,
              ]),
              Padding(
                padding: const EdgeInsets.only(top: 2, right: 12),
                child: Text(dates, style: hind(16, color: text, weight: FontWeight.w500)),
              ),
              const SizedBox(height: 16),
              Padding(
                padding: const EdgeInsets.only(right: 12),
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Row(children: [
                    if (over) Padding(
                      padding: const EdgeInsets.only(right: 6),
                      child: Icon(Icons.warning_amber_rounded, size: 22, color: warn),
                    ),
                    Flexible(child: Text(money, style: boardType(22, color: over ? warn : text))),
                  ]),
                  if (spentBefore > 0)
                    Text('Includes ${rupees(spentBefore)} bought before the trip', style: hind(14, color: text)),
                  if (budget > 0) ...[
                    const SizedBox(height: 8),
                    ClipRRect(
                      borderRadius: BorderRadius.circular(2),
                      child: LinearProgressIndicator(
                        value: (spent / budget).clamp(0, 1).toDouble(),
                        minHeight: 6,
                        backgroundColor: color == Board.yellow ? Board.yellowDeep : Color.lerp(color, text, 0.22),
                        color: over ? warn : text,
                      ),
                    ),
                  ],
                ]),
              ),
            ]),
          ),
        ),
      ),
    );
  }
}
