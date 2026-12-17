/// Position maths for "where am I on the train". Pure Dart, no Flutter, so it is easy to test.
library;

import 'dart:math';

typedef Point = ({double lat, double lng});

/// Great-circle distance in km.
double kmBetween(Point a, Point b) {
  const r = 6371.0;
  double rad(double d) => d * pi / 180;
  final dLat = rad(b.lat - a.lat), dLng = rad(b.lng - a.lng);
  final h = pow(sin(dLat / 2), 2) + cos(rad(a.lat)) * cos(rad(b.lat)) * pow(sin(dLng / 2), 2);
  return 2 * r * asin(min(1, sqrt(h)));
}

/// Where a position sits on a route of stops.
class RouteSpot {
  const RouteSpot({required this.next, required this.kmToNext, required this.kmOffRoute});

  /// Index of the next stop ahead. Equal to the number of stops when past the last one.
  final int next;
  final double kmToNext;

  /// Distance from the straight line between the two stops either side. Large means
  /// "not on this train".
  final double kmOffRoute;

  bool get onRoute => kmOffRoute <= maxOffRouteKm;
  static const maxOffRouteKm = 25.0;
}

/// Finds the stretch of route nearest to [me] and the next stop along it.
/// Stops are in travel order. Returns null with fewer than two stops.
RouteSpot? locateOnRoute(List<Point> stops, Point me) {
  if (stops.length < 2) return null;
  // Flat projection around me: accurate enough over a few hundred km for "nearest stretch".
  final kx = 111.32 * cos(me.lat * pi / 180), ky = 110.57;
  (double, double) xy(Point p) => ((p.lng - me.lng) * kx, (p.lat - me.lat) * ky);

  var best = (seg: 0, t: 0.0, d: double.infinity);
  for (var i = 0; i < stops.length - 1; i++) {
    final (ax, ay) = xy(stops[i]);
    final (bx, by) = xy(stops[i + 1]);
    final dx = bx - ax, dy = by - ay, len2 = dx * dx + dy * dy;
    final t = len2 == 0 ? 0.0 : ((-ax * dx - ay * dy) / len2).clamp(0.0, 1.0);
    final px = ax + t * dx, py = ay + t * dy;
    final d = sqrt(px * px + py * py);
    if (d < best.d) best = (seg: i, t: t, d: d);
  }
  // At the very end of the last stretch: past the final stop.
  final last = best.seg == stops.length - 2 && best.t >= 1.0;
  final next = last ? stops.length : best.seg + 1;
  return RouteSpot(
    next: next,
    kmToNext: last ? 0 : kmBetween(me, stops[next]),
    kmOffRoute: best.d,
  );
}

/// The part of a train's route a ride covers: the stops at [from] and [to], matched to a
/// station's name or code ("Dehradun", "DDN", "Bhubaneswar"). A name that matches nothing
/// means the first (for [from]) or last (for [to]) stop. Returns (first, last) stop indexes.
(int, int) trainSegment(List<({String name, String code})> stops, String? from, String? to) {
  int find(String? q, {required bool fromStart}) {
    if (q == null || q.trim().isEmpty) return -1;
    final want = q.trim().toLowerCase();
    bool hit(({String name, String code}) s) {
      final n = s.name.toLowerCase();
      return s.code.toLowerCase() == want || n == want || n.startsWith('$want ') || n.startsWith(want) || want.startsWith(n);
    }
    final order = fromStart ? List.generate(stops.length, (i) => i) : List.generate(stops.length, (i) => stops.length - 1 - i);
    return order.firstWhere((i) => hit(stops[i]), orElse: () => -1);
  }

  if (stops.isEmpty) return (0, -1);
  var a = find(from, fromStart: true), b = find(to, fromStart: false);
  if (a < 0) a = 0;
  if (b < 0) b = stops.length - 1;
  // Stations in the wrong order for this train: show all of it rather than guess.
  if (b <= a) return (0, stops.length - 1);
  return (a, b);
}
