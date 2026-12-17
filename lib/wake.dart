/// Maths for the wake-me alarm on trains. Pure Dart, so it is easy to test.
library;

import 'dart:math';

import 'geo.dart';

/// When the train reaches a halt: the date it leaves the boarding station, moved on by the
/// halt's running day, at its timetable arrival ("05:40"). Null without an arrival time.
DateTime? arrivalAt(DateTime boardDate, int boardDay, int haltDay, String? arrival) {
  final m = arrival == null ? null : RegExp(r'^(\d{1,2}):(\d{2})').firstMatch(arrival);
  if (m == null) return null;
  return DateTime(boardDate.year, boardDate.month, boardDate.day + haltDay - boardDay, int.parse(m[1]!), int.parse(m[2]!));
}

/// Km left along the route from [me] to stop [target]. 0 once past it; null when [me] is
/// not on this route (another train, or GPS far off), so the alarm never rings by mistake.
double? kmLeft(List<Point> stops, Point me, int target) {
  final spot = locateOnRoute(stops, me);
  if (spot == null || !spot.onRoute) return null;
  if (spot.next > target) return 0;
  var km = spot.kmToNext;
  for (var i = spot.next; i < target; i++) {
    km += kmBetween(stops[i], stops[i + 1]);
  }
  return km;
}

/// How far out to ring so it is about [lead] before arrival. Straight-line km between
/// stations undercount the track, which errs on the side of ringing early. Without a usable
/// speed (stopped, or GPS gave none) assume 55 km/h, an express train's usual average.
double wakeKm(double? speedKmh, Duration lead) {
  final v = speedKmh == null || speedKmh < 15 ? 55.0 : speedKmh;
  return max(5, min(80, v * lead.inMinutes / 60));
}

/// Whether to ring now.
bool shouldWake(List<Point> stops, Point me, int target, double? speedKmh, Duration lead) {
  final km = kmLeft(stops, me, target);
  return km != null && km <= wakeKm(speedKmh, lead);
}
