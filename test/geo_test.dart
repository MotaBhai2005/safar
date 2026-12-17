import 'package:flutter_test/flutter_test.dart';
import 'package:safar/geo.dart';

void main() {
  // Mumbai Central -> Vadodara -> Ratlam, roughly along the 12951's route.
  const mmct = (lat: 18.9708, lng: 72.8194);
  const brc = (lat: 22.3106, lng: 73.1812);
  const rtm = (lat: 23.3415, lng: 75.0490);
  const route = [mmct, brc, rtm];

  test('distance', () => expect(kmBetween(mmct, brc), closeTo(372, 5)));

  test('between two stops, the next one is ahead', () {
    final s = locateOnRoute(route, (lat: 21.0, lng: 72.95))!; // between Mumbai and Vadodara
    expect(s.next, 1);
    expect(s.onRoute, isTrue);
    expect(s.kmToNext, closeTo(kmBetween((lat: 21.0, lng: 72.95), brc), 0.01));
  });

  test('just past a stop, the following one is next', () {
    final s = locateOnRoute(route, (lat: 22.5, lng: 73.5))!;
    expect(s.next, 2);
  });

  test('far away is off route', () {
    final s = locateOnRoute(route, (lat: 28.61, lng: 77.21))!; // Delhi
    expect(s.onRoute, isFalse);
  });

  test('past the last stop', () {
    final s = locateOnRoute(route, (lat: 23.40, lng: 75.15))!;
    expect(s.next, 3);
    expect(s.kmToNext, 0);
  });

  test('needs two stops', () => expect(locateOnRoute([mmct], mmct), isNull));

  test('train segment between the stations of a ride', () {
    final stops = [
      (name: 'Puri', code: 'PURI'),
      (name: 'Bhubaneswar', code: 'BBS'),
      (name: 'Cuttack Junction', code: 'CTC'),
      (name: 'Kanpur Central', code: 'CNB'),
      (name: 'New Delhi', code: 'NDLS'),
    ];
    expect(trainSegment(stops, 'Bhubaneswar', 'New Delhi'), (1, 4));
    expect(trainSegment(stops, 'bbs', 'cnb'), (1, 3));
    expect(trainSegment(stops, 'Cuttack', 'Kanpur'), (2, 3));
    expect(trainSegment(stops, null, null), (0, 4));
    expect(trainSegment(stops, 'Goa', 'Kanpur'), (0, 3));
    expect(trainSegment(stops, 'New Delhi', 'Puri'), (0, 4), reason: 'wrong way round: the whole route');
    expect(trainSegment([], 'x', 'y'), (0, -1));
  });
}
