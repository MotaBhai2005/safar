import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../theme.dart';

/// Brand blue from the launcher icon. Same colour as the Android splash, so the hand-off
/// from the system splash to this screen does not flash.
const brandBlue = Color(0xFF0E64FE);
const _trailOrange = Color(0xFFFA9337);

/// The mark is drawn in a 288 px box centred on the screen: the size and place the
/// Android 12+ splash draws the icon foreground, so the first frame matches it exactly.
const _box = 288.0;

/// Where the trail in the mark is, in the 288 box (measured from the artwork).
const _lastDash = Offset(145.4, 148.1);
const _planeCentre = Offset(176.2, 116.6);
const _dashGap = 20.0; // distance between dash centres along the trail
const _dashLength = 15.0;
const _dashWidth = 7.5;

/// Heading of the trail, in degrees, [s] px along it from the last dash in the mark. It
/// keeps the upward turn the three dashes already make, then flies straight.
double _headingAt(double s) => -45 - 17 * math.min(s / 120, 1);

/// The trail as points one px apart, from the last dash in the mark to well off the screen.
final List<Offset> _path = () {
  final pts = <Offset>[_lastDash];
  var p = _lastDash;
  for (var s = 0; s < 900; s++) {
    final a = _headingAt(s.toDouble()) * math.pi / 180;
    p += Offset(math.cos(a), math.sin(a));
    pts.add(p);
  }
  return pts;
}();

Offset _at(double s) => _path[s.clamp(0, _path.length - 1).round()];

/// How far along the trail the plane sits in the artwork.
final double _planeStart = (_planeCentre - _lastDash).distance;

/// Opening animation, laid over the app while it loads underneath. The logo acts out what
/// it shows: the plane leaves the speech bubble and flies off, laying its dashed route
/// across the screen, while the name settles under the bubble. Then it fades into the app.
/// Tap to skip. With animations turned off on the phone, it shows the name and fades.
class Intro extends StatefulWidget {
  const Intro({super.key, required this.onDone});
  final VoidCallback onDone;

  @override
  State<Intro> createState() => _IntroState();
}

class _IntroState extends State<Intro> with SingleTickerProviderStateMixin {
  late final AnimationController c;
  var reduced = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    reduced = MediaQuery.of(context).disableAnimations;
  }

  @override
  void initState() {
    super.initState();
    c = AnimationController(vsync: this, duration: const Duration(milliseconds: 1400))
      ..addStatusListener((s) {
        if (s == AnimationStatus.completed) widget.onDone();
      });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (reduced) c.duration = const Duration(milliseconds: 700);
      c.forward();
    });
  }

  @override
  void dispose() {
    c.dispose();
    super.dispose();
  }

  /// A slice of the timeline (fractions of the whole), eased.
  Animation<double> _part(double from, double to, Curve curve) =>
      CurvedAnimation(parent: c, curve: Interval(from, to, curve: curve));

  @override
  Widget build(BuildContext context) {
    // Takes off slowly, then climbs away fast: the route draws itself behind it.
    final flight = _part(0.12, 0.62, Curves.easeInCubic);
    final name = _part(0.30, 0.58, Curves.easeOutCubic);
    final line = _part(0.40, 0.66, Curves.easeOut);
    final fadeOut = _part(0.78, 1.0, Curves.easeIn);

    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: const SystemUiOverlayStyle(
        statusBarColor: Colors.transparent,
        statusBarIconBrightness: Brightness.light,
        systemNavigationBarColor: brandBlue,
        systemNavigationBarIconBrightness: Brightness.light,
      ),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () => c.isAnimating ? c.animateTo(1, duration: const Duration(milliseconds: 200)) : null,
        child: AnimatedBuilder(
          animation: c,
          builder: (context, _) {
            final travelled = reduced ? 0.0 : flight.value * 760;
            final s = _planeStart + travelled;
            final turn = (_headingAt(s) - _headingAt(_planeStart)) * math.pi / 180;
            final shift = _at(s) - _at(_planeStart);
            final shrink = 1 - 0.35 * (reduced ? 0 : flight.value);
            final plane = Matrix4.identity()
              ..translateByDouble(_planeCentre.dx + shift.dx, _planeCentre.dy + shift.dy, 0, 1)
              ..rotateZ(turn)
              ..scaleByDouble(shrink, shrink, 1, 1)
              ..translateByDouble(-_planeCentre.dx, -_planeCentre.dy, 0, 1);

            return Opacity(
              opacity: 1 - fadeOut.value,
              child: ColoredBox(
                color: brandBlue,
                child: SizedBox.expand(
                  child: Stack(alignment: Alignment.center, children: [
                    SizedBox.square(
                      dimension: _box,
                      child: Stack(clipBehavior: Clip.none, children: [
                        Image.asset('assets/brand/mark_bubble.png', width: _box, height: _box),
                        // The route, laid under the plane as it passes.
                        CustomPaint(size: const Size.square(_box), painter: _Trail(travelled)),
                        Transform(
                          transform: plane,
                          child: Image.asset('assets/brand/mark_plane.png', width: _box, height: _box),
                        ),
                      ]),
                    ),
                    // The name settles into the space under the bubble.
                    Transform.translate(
                      offset: Offset(0, 118 + (reduced ? 0 : 10 * (1 - name.value))),
                      child: Column(mainAxisSize: MainAxisSize.min, children: [
                        Opacity(
                          opacity: reduced ? 1 : name.value,
                          child: Text('Safar', style: boardType(52, color: Colors.white, weight: FontWeight.w700)),
                        ),
                        Opacity(
                          opacity: reduced ? 1 : line.value,
                          child: Text('Say what you spent. We keep the count.',
                              style: hind(16, color: Colors.white.withValues(alpha: 0.88))),
                        ),
                      ]),
                    ),
                  ]),
                ),
              ),
            );
          },
        ),
      ),
    );
  }
}

/// Dashes like the three in the mark, one every [_dashGap] px along the trail, each
/// appearing once the plane has passed it.
class _Trail extends CustomPainter {
  _Trail(this.travelled);
  final double travelled;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint();
    final laid = _planeStart + travelled - 24; // the plane's tail is about 24 px behind its centre
    for (var s = _dashGap; s < laid; s += _dashGap) {
      paint.color = _trailOrange.withValues(alpha: ((laid - s) / 14).clamp(0.0, 1.0));
      final p = _at(s);
      canvas
        ..save()
        ..translate(p.dx, p.dy)
        ..rotate(_headingAt(s) * math.pi / 180)
        ..drawRRect(
          RRect.fromRectAndRadius(
            Rect.fromCenter(center: Offset.zero, width: _dashLength, height: _dashWidth),
            const Radius.circular(_dashWidth / 2),
          ),
          paint,
        )
        ..restore();
    }
  }

  @override
  bool shouldRepaint(_Trail old) => old.travelled != travelled;
}
