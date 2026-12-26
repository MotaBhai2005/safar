import 'package:flutter_test/flutter_test.dart';
import 'package:safar/money.dart';
import 'package:safar/theme.dart';

void main() {
  test('rupees use Indian grouping', () {
    expect(rupees(123456700), '₹12,34,567');
    expect(rupees(-1050), '-₹10.50');
  });

  test('safe per day', () {
    final days = daysLeft(DateTime(2026, 12, 20), DateTime(2026, 12, 23), DateTime(2026, 12, 22));
    expect(days, 2);
    expect(safePerDay(500000, 200000, days), 150000);
    expect(safePerDay(100, 200, days), 0);
  });

  test('trip dates and budget status', () {
    final s = DateTime(2026, 12, 20), e = DateTime(2026, 12, 24);
    expect(tripDates(s, e, DateTime(2026, 12, 17)), '20 Dec to 24 Dec, starts in 3 days');
    expect(tripDates(s, e, DateTime(2026, 12, 21)), '20 Dec to 24 Dec, day 2 of 5');
    expect(budgetStatus(1000000, 200000, s, e, s), Budget.onTrack);
    expect(budgetStatus(1000000, 900000, s, e, s), Budget.low);
    expect(budgetStatus(1000000, 1100000, s, e, s), Budget.over);
  });

  test('split keeps every paisa', () {
    final b = balances([const Spend('a', 100, ['a', 'b', 'c'])], const []);
    expect(b.values.fold(0, (x, y) => x + y), 0);
    final t = settleUp(b);
    expect(t.fold(0, (x, y) => x + y.paise), 66);
    expect(t.every((e) => e.to == 'a'), isTrue);
  });

  test('trip status and which trip the board shows', () {
    final s = DateTime(2026, 12, 20), e = DateTime(2026, 12, 24);
    expect(tripStatus(s, e, DateTime(2026, 12, 19)), 'Starts tomorrow');
    expect(tripStatus(s, e, DateTime(2026, 12, 17)), 'Starts in 3 days');
    expect(tripStatus(s, e, DateTime(2026, 12, 20, 23, 59)), 'Day 1 of 5');
    expect(tripStatus(s, e, DateTime(2026, 12, 25)), 'Finished');

    final now = DateTime(2026, 12, 21);
    final done = (DateTime(2026, 11, 1), DateTime(2026, 11, 5));
    final soon = (DateTime(2026, 12, 28), DateTime(2026, 12, 30));
    final sooner = (DateTime(2026, 12, 23), DateTime(2026, 12, 25));
    final onNow = (DateTime(2026, 12, 19), DateTime(2026, 12, 22));
    expect(boardIndex([done, soon, onNow], now), 2, reason: 'trip under way wins');
    expect(boardIndex([done, soon, sooner], now), 2, reason: 'else the next to start');
    expect(boardIndex([done], now), -1);
    expect(boardIndex([], now), -1);
  });

  test('bought before the trip', () {
    final start = DateTime(2026, 12, 20);
    expect(beforeTrip(DateTime(2026, 12, 19, 23, 59), start), isTrue);
    expect(beforeTrip(DateTime(2026, 12, 20), start), isFalse);
    expect(beforeTrip(DateTime(2026, 12, 22), start), isFalse);
  });

  test('category totals keep a fixed order', () {
    expect(categoryTotals([('food', 100), ('travel', 50), ('food', 20), ('snacks', 5)]),
        [('travel', 50), ('food', 120), ('other', 5)]);
  });

  test('spending curve against budget pace', () {
    final s = DateTime(2026, 12, 20), e = DateTime(2026, 12, 23); // 4 days
    final c = spendCurve([
      (DateTime(2026, 12, 2), 3000), // before the trip
      (DateTime(2026, 12, 20), 500),
      (DateTime(2026, 12, 21, 21), 200),
    ], s, e, 8000, DateTime(2026, 12, 21, 8));
    expect(c.length, 3, reason: 'before + 2 days so far');
    // The pace starts at what was bought before; the other 5000 is shared over 4 days.
    expect([c[0].day, c[0].soFar, c[0].pace], [null, 3000, 3000]);
    expect([c[1].thatDay, c[1].soFar, c[1].pace], [500, 3500, 4250]);
    expect([c[2].thatDay, c[2].soFar, c[2].pace], [200, 3700, 5500]);
    // Before the trip: only the first point.
    expect(spendCurve([], s, e, 8000, DateTime(2026, 12, 10)).length, 1);
    // After the trip: every day, ending on the full budget.
    expect(spendCurve([], s, e, 8000, DateTime(2027, 1, 5)).last.pace, 8000);
  });

  test('day budgets follow the plan and keep every paisa', () {
    // No plan: an even split of what is left after buying before the trip.
    expect(dayBudgets(10000, 1000, 3, {}), [3000, 3000, 3000]);
    // Day 1 fixed, day 2 heavy, day 3 light, day 4 unplanned (normal): 6000 shared 3:1:2.
    final plan = {1: const DayPlan(amount: 4000), 2: const DayPlan(weight: 3), 3: const DayPlan(weight: 1)};
    expect(dayBudgets(10000, 0, 4, plan), [4000, 3000, 1000, 2000]);
    // Rounding: 100 paise over 3 equal days.
    final r = dayBudgets(100, 0, 3, {});
    expect(r.fold<int>(0, (a, v) => a + v), 100);
    expect(r.toSet(), {33, 34});
    // Fixed days over the budget leave nothing for the rest, never less than zero.
    expect(dayBudgets(5000, 0, 3, {1: const DayPlan(amount: 6000)}), [6000, 0, 0]);
    // A plan beyond the last day is ignored.
    expect(dayBudgets(900, 0, 3, {7: const DayPlan(amount: 500)}), [300, 300, 300]);
    expect(dayBudgets(0, 0, 2, {}), [0, 0]);
  });

  test('unspent money carries forward to the days ahead', () {
    // 9000 over three even days. Day 1 spent 1000 of 3000: days 2 and 3 share 8000.
    expect(rollingBudgets(9000, 0, [3000, 3000, 3000], [1000, 0, 0], 2), [3000, 4000, 4000]);
    // Day 1 overspent by 2000: the days ahead lose it.
    expect(rollingBudgets(9000, 0, [3000, 3000, 3000], [5000, 0, 0], 2), [3000, 2000, 2000]);
    // A heavy day keeps its share of what is carried: 2:1 of 7000.
    expect(rollingBudgets(9000, 0, [2000, 4000, 2000], [2000, 0, 0], 2), [2000, 4667, 2333]);
    // Before the trip, or on day 1, nothing has been carried yet.
    expect(rollingBudgets(9000, 0, [3000, 3000, 3000], [0, 0, 0], 1), [3000, 3000, 3000]);
    // Spending before the trip is already out of the plan, so it is not taken twice.
    expect(rollingBudgets(9000, 3000, [2000, 2000, 2000], [0, 0, 0], 1), [2000, 2000, 2000]);
    // Over budget: nothing left for the days ahead. Every paisa kept otherwise.
    expect(rollingBudgets(9000, 0, [3000, 3000, 3000], [9500, 0, 0], 2), [3000, 0, 0]);
    expect(rollingBudgets(1000, 0, [0, 0, 0, 0], [0, 0, 0, 0], 2).skip(1).fold<int>(0, (a, v) => a + v), 1000);
    expect(rollingBudgets(9000, 0, [3000, 3000, 3000], [0, 0, 0], 9), [3000, 3000, 9000]); // last day
    // Today's safe amount: today's allowance less what today has spent, never below zero.
    expect(safeTodayRolling([3000, 4000, 4000], [1000, 1500, 0], 2), 2500);
    expect(safeTodayRolling([3000, 4000, 4000], [1000, 5000, 0], 2), 0);
  });

  test('filters combine: days, categories, before the trip', () {
    final start = DateTime(2026, 12, 20);
    final f = SpendFilter(from: DateTime(2026, 12, 21), to: DateTime(2026, 12, 22, 23), categories: {'food', 'stay'});
    expect(f.active, isTrue);
    expect(f.shows(DateTime(2026, 12, 21), 'food', start), isTrue);
    expect(f.shows(DateTime(2026, 12, 22, 18), 'stay', start), isTrue); // the last day counts whole
    expect(f.shows(DateTime(2026, 12, 23), 'food', start), isFalse);
    expect(f.shows(DateTime(2026, 12, 21), 'travel', start), isFalse);
    const none = SpendFilter();
    expect(none.active, isFalse);
    expect(none.shows(DateTime(2026, 12, 1), 'x', start), isTrue);
    const skip = SpendFilter(skipBefore: true);
    expect(skip.shows(DateTime(2026, 12, 19), 'travel', start), isFalse);
    expect(skip.shows(DateTime(2026, 12, 20), 'travel', start), isTrue);
    expect(f.copyWith(clearDates: true).from, isNull);
  });

  test('tickets suggest wider trip dates, never narrower', () {
    final s = DateTime(2026, 12, 20), e = DateTime(2026, 12, 24);
    expect(suggestTripDates(s, e, [(DateTime(2026, 12, 19, 22), DateTime(2026, 12, 20), 'going'),
        (DateTime(2026, 12, 25), DateTime(2026, 12, 26), 'return')]), (DateTime(2026, 12, 19), DateTime(2026, 12, 26)));
    expect(suggestTripDates(s, e, [(DateTime(2026, 12, 21), null, 'going')]), isNull); // inside already
    expect(suggestTripDates(s, e, [(DateTime(2026, 12, 18), null, 'local')]), isNull); // only legs there and back
    expect(suggestTripDates(s, e, [(DateTime(2026, 10, 1), null, 'going')]), isNull); // too far: a misread
    expect(suggestTripDates(s, e, [(DateTime(2026, 12, 26), null, 'return')]), (s, DateTime(2026, 12, 26)));
  });

  test('wishlist lines: label and estimate', () {
    expect(parseWish('Rafting at Shivpuri 1500'), (label: 'Rafting at Shivpuri', paise: 150000));
    expect(parseWish('peda rs 200'), (label: 'peda', paise: 20000));
    expect(parseWish('₹2,500 shawl'), (label: 'shawl', paise: 250000));
    expect(parseWish('Shawl - ₹2,500/-'), (label: 'Shawl', paise: 250000));
    expect(parseWish('see the Ganga aarti'), (label: 'see the Ganga aarti', paise: null));
    expect(parseWish('Room 101'), (label: 'Room', paise: 10100)); // a trailing number reads as money
    expect(parseWish('1500'), (label: '1500', paise: null));
  });

  test('money lines read the right way round', () {
    String name(String id) => {'m1': 'Me', 'm2': 'Kiran'}[id]!;
    expect(moneyLine({'from_member': 'm1', 'to_member': 'm2', 'kind': 'gave', 'note': 'cash'}, name), 'Me gave Kiran, cash');
    expect(moneyLine({'from_member': 'm1', 'to_member': 'm2', 'kind': 'owes'}, name), 'Kiran owes Me');
    expect(moneyLine({'from_member': 'm2', 'to_member': 'm1', 'kind': 'settle'}, name), 'Kiran paid Me back');
    // Every kind makes to_member owe from_member more, as balances() reads a settlement.
    final b = balances(const [], const [Transfer('m1', 'm2', 500)]);
    expect(b, {'m1': 500, 'm2': -500});
  });

  test('safe today shares what is left by the plan', () {
    expect(safeToday(10000, 1000, [3000, 3000, 3000]), 3000); // even
    expect(safeToday(10000, 4000, [3000, 1000, 2000]), 3000); // heavy day today
    expect(safeToday(10000, 4000, [1000, 3000, 2000]), 1000); // light day today
    expect(safeToday(10000, 10000, [1000]), 0);
    expect(safeToday(10000, 0, [0, 0]), 5000); // nothing planned: even split
    expect(planStatus(10000, 4000, 1000, 3000), Budget.low);
    expect(planStatus(10000, 4000, 3000, 3000), Budget.onTrack);
    expect(dayOfTrip(DateTime(2026, 12, 17), DateTime(2026, 12, 27), DateTime(2026, 12, 19, 22)), 3);
    expect(dayOfTrip(DateTime(2026, 12, 17), DateTime(2026, 12, 27), DateTime(2026, 12, 1)), 1);
    expect(dayOfTrip(DateTime(2026, 12, 17), DateTime(2026, 12, 27), DateTime(2027, 1, 9)), 11);
  });

  test('trip day groups purchases', () {
    final s = DateTime(2026, 12, 17), e = DateTime(2026, 12, 27);
    expect(tripDay(DateTime(2026, 12, 2), s, e), (order: -1, label: 'Before the trip'));
    expect(tripDay(DateTime(2026, 12, 16, 23, 59), s, e).label, 'Before the trip');
    expect(tripDay(DateTime(2026, 12, 17), s, e), (order: 1, label: 'Day 1'));
    expect(tripDay(DateTime(2026, 12, 27, 22), s, e), (order: 11, label: 'Day 11'));
    expect(tripDay(DateTime(2026, 12, 28), s, e).label, 'After the trip');
    // Across a month end.
    expect(tripDay(DateTime(2027, 1, 2), DateTime(2026, 12, 30), DateTime(2027, 1, 5)).label, 'Day 4');
  });

  test('every trip card colour keeps its text readable', () {
    for (final c in tripColors) {
      expect(contrast(c.color, textOn(c.color)), greaterThanOrEqualTo(4.5), reason: c.name);
      expect(tripColor(colorHex(c.color)), c.color, reason: c.name);
    }
    expect(tripColor(null), Board.yellow);
    expect(tripColor('#XYZ'), Board.yellow);
  });

  test('own categories in totals and names', () {
    final spends = [('food', 100), ('puja', 300), ('gone', 50), ('gifts', 200), ('other', 10)];
    expect(categoryTotals(spends, ['gifts', 'puja']),
        [('food', 100), ('gifts', 200), ('puja', 300), ('other', 60)]);
    // Without them, they count as other.
    expect(categoryTotals(spends), [('food', 100), ('other', 560)]);
    expect(categoryName('  Puja   Items '), 'puja items');
    expect(categoryName('x' * 30).length, 24);
  });

  test('csv blocks formulas', () => expect(csvCell('=1+1'), '"\'=1+1"'));

  test('trip report', () {
    ReportEntry e(String l, String c, int rupee, int day, [String? mode]) =>
        ReportEntry(label: l, category: c, paise: rupee * 100, day: DateTime(2026, 12, day), mode: mode);
    final r = tripReport(2000000, DateTime(2026, 12, 17), DateTime(2026, 12, 27), [
      e('Train 12801', 'travel', 1800, 17, 'train'),
      e('camphor', 'other', 270, 16),
      e('hotel', 'stay', 6000, 18),
      e('dinner', 'food', 800, 18),
      e('Auto', 'travel', 60, 19, 'auto'),
      e('Bus', 'travel', 1200, 27, 'bus'),
    ]);
    expect([r.total, r.before, r.days, r.travel, r.perDay], [1013000, 27000, 11, 306000, 89636]);
    expect(r.topDay, (DateTime(2026, 12, 18), 680000));
    expect(r.topCategory, ('stay', 600000));
    expect([r.dearestRide!.label, r.cheapestRide!.label], ['Train 12801', 'Auto']);
    expect(reportLines(r), [
      'You spent ₹10,130 of ₹20,000, ₹9,870 under budget.',
      '₹270 of it was bought before the trip.',
      'About ₹896 a day over 11 days.',
      'Your most expensive day was 18 Dec, at ₹6,800.',
      'Stay took the most: ₹6,000, 59% of the total.',
      'Travel came to ₹3,060, 30%.',
      'Dearest ride: Train 12801, ₹1,800. Cheapest: Auto, ₹60.',
    ]);
    expect(reportLines(tripReport(0, DateTime(2026, 1, 1), DateTime(2026, 1, 2), [])), ['Nothing was logged on this trip.']);
  });
}
