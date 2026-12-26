/// How late a train is running, worked out on the phone from where you are on its route
/// and its timetable. No network: pure Dart, easy to test.
///
/// At a station the delay is firm: actual time against the scheduled arrival or departure.
/// Between two stations, the scheduled time at your spot is taken in proportion to how far
/// along the stretch you are, so a 1.5-hour gap between halts never freezes the figure, and
/// a train held at a signal shows its delay growing minute by minute.
library;

import 'geo.dart';
import 'wake.dart' show arrivalAt;

/// A stop with its scheduled times as real dates and times.
typedef TimedStop = ({Point at, DateTime? arr, DateTime? dep});

/// One halt as the timetable gives it: running day and "HH:MM" times.
typedef Halt = ({Point at, int day, String? arrival, String? departure});

/// The timetable for the run that left its first station on [start].
List<TimedStop> timetable(DateTime start, List<Halt> halts) {
  final first = halts.isEmpty ? 1 : halts.first.day;
  return [
    for (final h in halts)
      () {
        final arr = arrivalAt(start, first, h.day, h.arrival);
        var dep = arrivalAt(start, first, h.day, h.departure);
        // A halt across midnight leaves the next day.
        if (arr != null && dep != null && dep.isBefore(arr)) dep = dep.add(const Duration(days: 1));
        return (at: h.at, arr: arr, dep: dep);
      }(),
  ];
}

class Running {
  const Running({required this.delay, required this.next, this.atStop, this.start});

  /// Positive is late, negative early.
  final Duration delay;

  /// Index of the next stop ahead (the stop itself while standing at it).
  final int next;

  /// The stop the train is standing at, if any.
  final int? atStop;

  /// The day the run left its first station, when it was worked out by [inferRun].
  final DateTime? start;

  /// Expected arrival at stop [i]: its scheduled time moved by the delay.
  DateTime? eta(List<TimedStop> stops, int i) => (stops[i].arr ?? stops[i].dep)?.add(delay);

  /// "42 min late", "on time", "5 min early", "1 h 30 min late".
  String get words {
    final m = delay.inMinutes;
    if (m.abs() < 3) return 'on time';
    final n = m.abs();
    final t = n < 60 ? '$n min' : '${n ~/ 60} h${n % 60 == 0 ? '' : ' ${n % 60} min'}';
    return m > 0 ? '$t late' : '$t early';
  }
}

/// Within this distance of a station, the train is taken to be at it.
const atStationKm = 1.0;

/// The delay at [me] and [now], or null when [me] is not on this route.
Running? delayAt(List<TimedStop> stops, Point me, DateTime now) {
  final spot = locateOnRoute([for (final s in stops) s.at], me);
  if (spot == null || !spot.onRoute) return null;

  Running at(int k) {
    final s = stops[k];
    final arr = s.arr ?? s.dep, dep = s.dep ?? s.arr;
    if (arr == null || dep == null) return Running(delay: Duration.zero, next: k, atStop: k);
    // Before the scheduled arrival: early. During the scheduled halt: on time. After: late.
    final d = now.isBefore(arr) ? now.difference(arr) : (now.isAfter(dep) ? now.difference(dep) : Duration.zero);
    return Running(delay: d, next: k, atStop: k);
  }

  for (final k in [spot.next - 1, spot.next]) {
    if (k >= 0 && k < stops.length && kmBetween(me, stops[k].at) <= atStationKm) return at(k);
  }
  if (spot.next >= stops.length) return at(stops.length - 1);
  if (spot.next == 0) return at(0);

  final prev = stops[spot.next - 1], next = stops[spot.next];
  final leave = prev.dep ?? prev.arr, reach = next.arr ?? next.dep;
  if (leave == null || reach == null) return null;
  final length = kmBetween(prev.at, next.at);
  final along = length == 0 ? 1.0 : (1 - spot.kmToNext / length).clamp(0.0, 1.0);
  final due = leave.add(Duration(milliseconds: (reach.difference(leave).inMilliseconds * along).round()));
  return Running(delay: now.difference(due), next: spot.next);
}

/// Which run you are on, when the date it started is not known: today's, or one that left
/// up to three days ago (long-distance trains run for days). Picks the run that makes the
/// train least late, without being more than an hour early.
Running? inferRun(List<Halt> halts, Point me, DateTime now) {
  Running? best;
  for (var back = 0; back <= 3; back++) {
    final start = DateTime(now.year, now.month, now.day - back);
    final r = delayAt(timetable(start, halts), me, now);
    if (r == null) return null;
    if (r.delay < const Duration(minutes: -60)) continue;
    if (best == null || r.delay < best.delay) {
      best = Running(delay: r.delay, next: r.next, atStop: r.atStop, start: start);
    }
  }
  return best;
}

/// Stretches scheduled longer than this get a figure between stations too.
const longStretch = Duration(minutes: 90);

/// How often the figure moves on a long stretch.
const stretchUpdate = Duration(minutes: 15);

/// Scheduled time from the stop before [next] to [next], or null when unknown.
Duration? stretchTime(List<TimedStop> stops, int next) {
  if (next <= 0 || next >= stops.length) return null;
  final leave = stops[next - 1].dep ?? stops[next - 1].arr, reach = stops[next].arr ?? stops[next].dep;
  return leave == null || reach == null ? null : reach.difference(leave);
}

/// The delay as shown: taken at each station (on arriving and on leaving), and on a stretch
/// longer than [longStretch] every [stretchUpdate] in between. Otherwise it holds the last
/// figure. Fed with every GPS position and with the clock; the timetable never changes.
class DelayTracker {
  Running? shown;
  DateTime? takenAt;
  String? where; // 'at' a station or 'between' two

  int? _stop; // the station the train was last standing at, while it stands there
  bool _wasAt = false;

  /// Returns true when the shown figure changed.
  bool feed(List<TimedStop> stops, Point me, DateTime now) {
    final r = delayAt(stops, me, now);
    if (r == null) return false;
    final at = r.atStop != null;
    final arrived = at && r.atStop != _stop;
    final leaving = !at && _wasAt;
    final stretch = at ? null : stretchTime(stops, r.next);
    final longDue = !at &&
        stretch != null &&
        stretch > longStretch &&
        (takenAt == null || now.difference(takenAt!) >= stretchUpdate);
    _wasAt = at;
    _stop = r.atStop;
    if (!(arrived || leaving || longDue)) return false;
    shown = r;
    takenAt = now;
    where = at ? 'at' : 'between';
    return true;
  }
}
