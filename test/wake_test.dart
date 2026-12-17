import 'package:flutter_test/flutter_test.dart';
import 'package:safar/wake.dart';

void main() {
  test('arrival time from the running day', () {
    // Leaves Bhubaneswar (day 1) on 17 Dec; New Delhi is day 2 at 05:40.
    expect(arrivalAt(DateTime(2026, 12, 17), 1, 2, '05:40'), DateTime(2026, 12, 18, 5, 40));
    // Boarding mid-route on its day 2: the date given is that day.
    expect(arrivalAt(DateTime(2026, 12, 31), 2, 3, '23:05'), DateTime(2027, 1, 1, 23, 5));
    expect(arrivalAt(DateTime(2026, 12, 17), 1, 1, null), null);
  });

  // A straight line north: about 111 km a degree of latitude.
  final stops = [for (var i = 0; i < 5; i++) (lat: 20.0 + i, lng: 85.0)];

  test('km left along the route', () {
    expect(kmLeft(stops, (lat: 20.5, lng: 85.0), 3)!, closeTo(278, 2));
    expect(kmLeft(stops, (lat: 23.5, lng: 85.0), 3), 0, reason: 'past the station');
    expect(kmLeft(stops, (lat: 20.5, lng: 88.0), 3), null, reason: 'not on this route');
  });

  test('rings about half an hour out', () {
    const lead = Duration(minutes: 30);
    expect(wakeKm(null, lead), 27.5);
    expect(wakeKm(100, lead), 50);
    expect(wakeKm(5, lead), 27.5, reason: 'standing still: assume the usual speed');
    expect(wakeKm(300, const Duration(minutes: 60)), 80);
    expect(shouldWake(stops, (lat: 22.8, lng: 85.0), 3, 80, lead), true); // 22 km out
    expect(shouldWake(stops, (lat: 22.0, lng: 85.0), 3, 80, lead), false); // 111 km out
    expect(shouldWake(stops, (lat: 22.9, lng: 87.0), 3, 80, lead), false); // off the route
  });
}
