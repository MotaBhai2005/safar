import 'dart:io';

import 'package:excel/excel.dart' show Excel;
import 'package:flutter_test/flutter_test.dart';
import 'package:safar/data.dart';
import 'package:safar/export.dart';

void main() {
  final harshil = Trip({
    'id': 't1', 'name': 'Harshil', 'start_date': '2026-12-17', 'end_date': '2026-12-27', 'budget_paise': 1600000,
    'expenses': [
      {'amount_paise': 27000, 'spent_on': '2026-12-16'},
      {'amount_paise': 2000, 'spent_on': '2026-12-17'},
    ],
  });
  final puri = Trip({
    'id': 't0', 'name': '=Puri', 'start_date': '2026-10-01', 'end_date': '2026-10-03', 'budget_paise': 0,
    'expenses': [{'amount_paise': 50000, 'spent_on': '2026-10-02'}],
  });
  SpendRow row(Trip t, String day, String when, String item, String cat, int amt, int unpaid) => (
        trip: t, date: DateTime.parse(day), when: when, item: item, category: cat,
        amount: amt, unpaid: unpaid, paidBy: 'Me', mode: null, leg: null, from: null, to: null, rideStart: null, rideEnd: null,
      );
  final s = Spending([puri, harshil], [
    row(puri, '2026-10-02', 'Day 2', 'hotel', 'stay', 50000, 20000),
    row(harshil, '2026-12-16', 'Before the trip', 'camphor', 'puja', 27000, 0),
    row(harshil, '2026-12-17', 'Day 1', 'chai, "masala"', 'food', 2000, 0),
  ]);

  test('csv has one row per expense, with its trip', () {
    final lines = spendingCsv(s).split('\r\n');
    expect(lines.first, 'trip,date,when,item,category,amount,unpaid,paid by,ride,part,from,to,ride date,arrives');
    expect(lines[1], '"\'=Puri","2026-10-02","Day 2","hotel","stay","500.00","200.00","Me","","","","","",""');
    expect(lines[3], contains('"chai, ""masala"""'));
    expect(lines.length, 4);
  });

  test('excel has a trips sheet and an all spending sheet', () {
    final bytes = spendingXlsx(s);
    final out = Platform.environment['XLSX_OUT'];
    if (out != null) File(out).writeAsBytesSync(bytes);
    final x = Excel.decodeBytes(bytes);
    expect(x.tables.keys.toList(), ['Trips', 'All spending']);
    final trips = x.tables['Trips']!.rows;
    expect(trips.length, 3);
    expect(trips[2][0]!.value.toString(), 'Harshil');
    expect(num.parse(trips[2][5]!.value.toString()), 290); // spent
    expect(num.parse(trips[2][6]!.value.toString()), 270); // before the trip
    expect(num.parse(trips[2][7]!.value.toString()), 15710); // left
    expect(trips[1][7]?.value, isNull); // no budget, nothing left to show
    final all = x.tables['All spending']!.rows;
    expect(all.length, 4);
    expect(all[2][2]!.value.toString(), 'Before the trip');
  });
}
