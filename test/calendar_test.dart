import 'package:flutter_test/flutter_test.dart';
import 'package:flutter/material.dart';
import 'package:safar/money.dart';
import 'package:safar/screens/calendar.dart';

void main() {
  test('months cover the trip and any spending outside it', () {
    expect(calendarMonths(DateTime(2026, 12, 26), DateTime(2027, 1, 3)), [DateTime(2026, 12), DateTime(2027, 1)]);
    expect(calendarMonths(DateTime(2027, 1, 2), DateTime(2027, 1, 5), first: DateTime(2026, 11, 20)),
        [DateTime(2026, 11), DateTime(2026, 12), DateTime(2027, 1)]);
    expect(calendarMonths(DateTime(2027, 1, 2), DateTime(2027, 1, 5)), [DateTime(2027, 1)]);
  });

  test('a month grid starts on Monday and pads to whole weeks', () {
    final dec = monthGrid(DateTime(2026, 12)); // 1 Dec 2026 is a Tuesday
    expect(dec.first.first, isNull);
    expect(dec.first[1], DateTime(2026, 12, 1));
    expect(dec.every((w) => w.length == 7), isTrue);
    expect(dec.expand((w) => w).whereType<DateTime>().length, 31);
    expect(dec.last.contains(DateTime(2026, 12, 31)), isTrue);
    final feb = monthGrid(DateTime(2027, 2)); // 1 Feb 2027 is a Monday, 28 days
    expect(feb.length, 4);
    expect(feb.first.first, DateTime(2027, 2, 1));
  });

  test('short amounts for calendar cells', () {
    expect(shortRupees(45000), '₹450');
    expect(shortRupees(120000), '₹1.2k');
    expect(shortRupees(200000), '₹2k');
    expect(shortRupees(1250000), '₹13k');
    expect(shortRupees(15000000), '₹1.5L');
    expect(shortRupees(0), '₹0');
  });

  test('moving between days skips days with no spending', () {
    final days = [DateTime(2026, 12, 24), DateTime(2026, 12, 27), DateTime(2026, 12, 27), DateTime(2026, 12, 30)];
    DateTime? ymd(DateTime? d) => d == null ? null : DateTime(d.year, d.month, d.day);
    expect(ymd(stepDay(DateTime(2026, 12, 27), 1, days)), DateTime(2026, 12, 30));
    expect(ymd(stepDay(DateTime(2026, 12, 27), -1, days)), DateTime(2026, 12, 24));
    expect(stepDay(DateTime(2026, 12, 30), 1, days), isNull);
    expect(ymd(stepDay(DateTime(2026, 12, 25), -1, days)), DateTime(2026, 12, 24));
  });

  testWidgets('the calendar shows spending, marks overspending and picks a day', (tester) async {
    DateTime? picked = DateTime(2000);
    final start = DateTime(2026, 12, 26), end = DateTime(2026, 12, 30);
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: TripCalendar(
          start: start,
          end: end,
          spent: {TripCalendar.key_(DateTime(2026, 12, 27)): 450000, TripCalendar.key_(DateTime(2026, 12, 28)): 50000},
          allowance: (_) => 100000,
          selected: null,
          onPick: (d) => picked = d,
        ),
      ),
    ));
    expect(find.text('December 2026'), findsOneWidget);
    expect(find.text('₹4.5k'), findsOneWidget);
    expect(find.text('₹500'), findsOneWidget);
    expect(find.bySemanticsLabel('27 Dec: ₹4,500, over the day\'s share'), findsOneWidget);
    expect(find.bySemanticsLabel('28 Dec: ₹500'), findsOneWidget);
    await tester.tap(find.text('27'));
    expect(picked, DateTime(2026, 12, 27));
    // Only one month: no way back or on.
    expect(tester.widget<IconButton>(find.widgetWithIcon(IconButton, Icons.chevron_left)).onPressed, isNull);
  });
}
