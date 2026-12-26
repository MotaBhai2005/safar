import 'package:flutter_test/flutter_test.dart';
import 'package:safar/running.dart';

void main() {
  // A line north, about 111 km between stations.
  final halts = <Halt>[
    (at: (lat: 20.0, lng: 85.0), day: 1, arrival: null, departure: '10:00'),
    (at: (lat: 21.0, lng: 85.0), day: 1, arrival: '12:00', departure: '12:10'),
    (at: (lat: 22.0, lng: 85.0), day: 1, arrival: '14:00', departure: '14:05'),
    (at: (lat: 23.0, lng: 85.0), day: 2, arrival: '01:00', departure: null),
  ];
  final run = timetable(DateTime(2026, 12, 17), halts);
  DateTime at(int d, int h, int m) => DateTime(2026, 12, d, h, m);

  test('between stations: in proportion along the stretch', () {
    // Halfway from 12:10 to 14:00 is 13:05; at 13:30 that is 25 min late.
    final r = delayAt(run, (lat: 21.5, lng: 85.0), at(17, 13, 30))!;
    expect(r.delay.inMinutes, 25);
    expect(r.next, 2);
    expect(r.words, '25 min late');
    expect(r.eta(run, 3), at(18, 1, 25));
  });

  test('a long stretch keeps updating, and a stop at a signal shows the delay growing', () {
    // 14:05 to 01:00 next day is 655 min; halfway is 19:32:30.
    expect(delayAt(run, (lat: 22.5, lng: 85.0), at(17, 19, 32))!.words, 'on time');
    expect(delayAt(run, (lat: 22.5, lng: 85.0), at(17, 21, 3))!.words, '1 h 30 min late');
  });

  test('at a station: early, on time during the halt, late after it', () {
    const s1 = (lat: 21.0, lng: 85.0);
    expect(delayAt(run, s1, at(17, 11, 50))!.words, '10 min early');
    expect(delayAt(run, s1, at(17, 12, 5))!.words, 'on time');
    final late = delayAt(run, s1, at(17, 12, 52))!;
    expect([late.words, late.atStop], ['42 min late', 1]);
  });

  test('off the route gives nothing', () {
    expect(delayAt(run, (lat: 21.5, lng: 88.0), at(17, 13, 30)), null);
  });

  test('works out which day the run started', () {
    // Just after midnight, 90% of the way to the last stop (due there 23:54): the run that
    // left yesterday, 25 min late, not today's run 23 hours early.
    final r = inferRun(halts, (lat: 22.9, lng: 85.0), at(18, 0, 20))!;
    expect(r.start, DateTime(2026, 12, 17));
    expect(r.delay.inMinutes, 25);
    // In the afternoon: today's run.
    final today = inferRun(halts, (lat: 21.5, lng: 85.0), at(17, 13, 30))!;
    expect([today.start, today.delay.inMinutes], [DateTime(2026, 12, 17), 25]);
  });

  test('the figure moves at stations, and between them only on long stretches', () {
    final t = DelayTracker();
    // Leaves station 1 (12:10) at 12:52: firm figure on leaving.
    expect(t.feed(run, (lat: 21.0, lng: 85.0), at(17, 12, 52)), true);
    expect([t.shown!.words, t.where], ['42 min late', 'at']);
    expect(t.feed(run, (lat: 21.05, lng: 85.0), at(17, 12, 56)), true, reason: 'left the station');
    // Stretch 1 to 2 is 110 min, a long one: the next figure 15 min later, not before.
    expect(t.feed(run, (lat: 21.2, lng: 85.0), at(17, 13, 5)), false);
    expect(t.feed(run, (lat: 21.4, lng: 85.0), at(17, 13, 11)), true);
    expect(t.where, 'between');
    // Held at a signal: same place, the clock moves, the delay grows at the next update.
    final before = t.shown!.delay;
    expect(t.feed(run, (lat: 21.4, lng: 85.0), at(17, 13, 26)), true);
    expect(t.shown!.delay - before, const Duration(minutes: 15));
  });

  test('a short stretch holds the figure until the next station', () {
    final short = timetable(DateTime(2026, 12, 17), [
      (at: (lat: 20.0, lng: 85.0), day: 1, arrival: null, departure: '10:00'),
      (at: (lat: 20.5, lng: 85.0), day: 1, arrival: '10:40', departure: '10:42'),
      (at: (lat: 21.0, lng: 85.0), day: 1, arrival: '11:30', departure: null),
    ]);
    final t = DelayTracker();
    expect(t.feed(short, (lat: 20.5, lng: 85.0), at(17, 11, 0)), true); // at station 2, 18 min late
    expect(t.feed(short, (lat: 20.55, lng: 85.0), at(17, 11, 3)), true); // leaving
    expect(t.feed(short, (lat: 20.8, lng: 85.0), at(17, 11, 30)), false, reason: '48 min stretch: hold');
    expect(t.feed(short, (lat: 21.0, lng: 85.0), at(17, 11, 52)), true); // next station
    expect(t.shown!.words, '22 min late');
  });
}
