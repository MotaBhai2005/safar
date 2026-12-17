import 'package:flutter_test/flutter_test.dart';
import 'package:safar/data.dart';
import 'package:safar/export.dart';
import 'package:safar/importer.dart';

void main() {
  test('csv parsing handles quotes, commas, line breaks and a byte order mark', () {
    expect(parseCsv('\uFEFFa,"b, c","say ""hi"""\r\n1,"two\nlines",3\n\n'), [
      ['a', 'b, c', 'say "hi"'],
      ['1', 'two\nlines', '3'],
    ]);
  });

  test('dates and amounts as people write them', () {
    for (final s in ['2026-12-17', '17/12/2026', '17-12-26', '17.12.2026', '17 Dec 2026', '17-Dec-2026', 'Dec 17, 2026', '17 December 2026']) {
      expect(parseDate(s), DateTime(2026, 12, 17), reason: s);
    }
    expect(parseDate('31/02/2026'), isNull);
    expect(parseDate('yesterday'), isNull);
    expect(parseRupees('₹1,200.50'), 120050);
    expect(parseRupees('Rs. 300'), 30000);
    expect(parseRupees('300/-'), 30000);
    expect(parseRupees('-50'), isNull);
    expect(parseRupees('abc'), isNull);
  });

  test('a hand-made sheet without a trip column becomes one trip', () {
    final plan = planImport(parseCsv('''Date,Description,Category,Cost
02/10/2025,Hotel,Stay,"₹2,500"
03/10/2025,Lunch,food,380
04/10/2025,Bus,,450
,Missing date,food,100
05/10/2025,No amount,food,
'''), fallbackTrip: 'Goa 2025');
    expect(plan.problem, isNull);
    expect(plan.skipped, 2);
    expect(plan.trips.single.name, 'Goa 2025');
    expect(plan.trips.single.total, 333000);
    expect(plan.trips.single.dates, (DateTime(2025, 10, 2), DateTime(2025, 10, 4)));
    expect(plan.trips.single.rows.map((r) => r.category), ['stay', 'food', 'other']);
  });

  test('a file without date or amount columns says what it needs', () {
    final plan = planImport(parseCsv('what,how much\nchai,20\n'), fallbackTrip: 'x');
    expect(plan.trips, isEmpty);
    expect(plan.problem, contains('date and an amount'));
  });

  Trip trip(String id, String name, String start, String end, int budget) => Trip({
        'id': id, 'name': name, 'start_date': start, 'end_date': end, 'budget_paise': budget, 'expenses': [],
      });
  final harshil = trip('t1', 'Harshil', '2026-12-17', '2026-12-27', 1600000);
  final puri = trip('t0', '=Puri', '2026-10-01', '2026-10-03', 0);
  SpendRow row(Trip t, String day, String when, String item, String cat, int amt,
          {String? mode, String? leg, String? from, String? to}) =>
      (trip: t, date: DateTime.parse(day), when: when, item: item, category: cat, amount: amt, unpaid: 0,
          paidBy: 'Me', mode: mode, leg: leg, from: from, to: to,
          rideStart: mode == null ? null : DateTime(2026, 12, 17), rideEnd: mode == null ? null : DateTime(2026, 12, 18));
  final spending = Spending([puri, harshil], [
    row(puri, '2026-10-02', 'Day 2', 'hotel', 'stay', 50000),
    row(harshil, '2026-12-02', 'Before the trip', 'train', 'travel', 180000,
        mode: 'train', leg: 'going', from: 'Bhubaneswar', to: 'Dehradun'),
    row(harshil, '2026-12-16', 'Before the trip', 'camphor', 'puja', 27000),
    row(harshil, '2026-12-18', 'Day 2', 'chai, "masala"', 'food', 2000),
  ]);

  test("Safar's own Excel export comes back with trips, budgets, dates and rides", () {
    final plan = planXlsx(spendingXlsx(spending), fallbackTrip: 'unused');
    expect(plan.problem, isNull);
    expect(plan.skipped, 0);
    expect(plan.trips.map((t) => t.name), ['=Puri', 'Harshil']);
    final h = plan.trips[1];
    expect(h.budget, 1600000);
    expect(h.dates, (DateTime(2026, 12, 17), DateTime(2026, 12, 27)));
    expect(h.rows.map((r) => r.label), ['train', 'camphor', 'chai, "masala"']);
    expect([h.rows[0].mode, h.rows[0].leg, h.rows[0].from, h.rows[0].to], ['train', 'going', 'Bhubaneswar', 'Dehradun']);
    expect([h.rows[0].rideStart, h.rows[0].rideEnd], [DateTime(2026, 12, 17), DateTime(2026, 12, 18)]);
    expect(h.rows[1].category, 'puja');
    expect(h.rows[1].beforeTrip, isTrue);
  });

  test("Safar's own CSV export comes back too, and its trip dates skip what was bought before", () {
    final plan = planImport(parseCsv(spendingCsv(spending)), fallbackTrip: 'unused');
    expect(plan.trips.map((t) => t.name), ['=Puri', 'Harshil']); // the formula guard is removed
    expect(plan.trips[1].dates, (DateTime(2026, 12, 18), DateTime(2026, 12, 18)));
    expect(plan.rows, 4);
  });

  test('the same file gives the same key', () {
    expect(fileKey([1, 2, 3]), fileKey([1, 2, 3]));
    expect(fileKey([1, 2, 3]), isNot(fileKey([1, 2, 4])));
  });
}
