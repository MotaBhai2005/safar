// Everything you spent, on every trip, as a CSV or an Excel file.
// Kept apart from the screens: the excel package has its own Border and TextSpan.
import 'dart:io';

import 'package:excel/excel.dart';
import 'package:path_provider/path_provider.dart';

import 'data.dart';
import 'money.dart';

typedef SpendRow = ({
  Trip trip,
  DateTime date,
  String when,
  String item,
  String category,
  int amount,
  int unpaid,
  String paidBy,
  String? mode,
  String? leg,
  String? from,
  String? to,
  DateTime? rideStart,
  DateTime? rideEnd,
});

/// All trips (oldest first) and every expense on them.
class Spending {
  Spending(this.trips, this.rows);
  final List<Trip> trips;
  final List<SpendRow> rows;
}

Future<Spending> fetchSpending() async {
  final r = await Future.wait([
    db.from('trips').select('*, expenses(amount_paise,spent_on)').order('start_date'),
    db.from('expenses').select(
        'trip_id,label,category,amount_paise,spent_on,created_at,payer_id,mode,leg,from_place,to_place,ride_start,ride_end,'
        'dues(total_paise,advance_paise,settled)'),
    db.from('members').select('id,name'),
  ]);
  final trips = [for (final t in r[0]) Trip(t)];
  final byId = {for (final t in trips) t.id: t};
  final names = {for (final m in r[2]) m['id'] as String: m['name'] as String};
  final expenses = [for (final e in r[1]) if (byId.containsKey(e['trip_id'])) e]
    ..sort((a, b) {
      final t = byId[a['trip_id']]!.start.compareTo(byId[b['trip_id']]!.start);
      if (t != 0) return t;
      final d = '${a['spent_on']}'.compareTo('${b['spent_on']}');
      return d != 0 ? d : '${a['created_at']}'.compareTo('${b['created_at']}');
    });
  return Spending(trips, [
    for (final e in expenses)
      () {
        final trip = byId[e['trip_id']]!;
        final day = DateTime.parse(e['spent_on']);
        return (
          trip: trip,
          date: day,
          when: tripDay(day, trip.start, trip.end).label,
          item: e['label'] as String,
          category: e['category'] as String,
          amount: e['amount_paise'] as int,
          unpaid: TripStore.outstanding(e),
          paidBy: names[e['payer_id']] ?? 'Someone',
          mode: e['mode'] as String?,
          leg: e['leg'] as String?,
          from: e['from_place'] as String?,
          to: e['to_place'] as String?,
          rideStart: e['ride_start'] == null ? null : DateTime.parse(e['ride_start']),
          rideEnd: e['ride_end'] == null ? null : DateTime.parse(e['ride_end']),
        );
      }(),
  ]);
}

String _r(int paise) => (paise / 100).toStringAsFixed(2);

/// One row per expense, with its trip.
String spendingCsv(Spending s) => [
      'trip,date,when,item,category,amount,unpaid,paid by,ride,part,from,to,ride date,arrives',
      for (final x in s.rows)
        [x.trip.name, isoDay(x.date), x.when, x.item, x.category, _r(x.amount), _r(x.unpaid), x.paidBy,
              x.mode ?? '', x.leg ?? '', x.from ?? '', x.to ?? '',
              x.rideStart == null ? '' : isoDay(x.rideStart!), x.rideEnd == null ? '' : isoDay(x.rideEnd!)]
            .map((v) => csvCell(v))
            .join(','),
    ].join('\r\n');

/// Two sheets: "Trips" lists every trip with its totals; "All spending" has every expense.
List<int> spendingXlsx(Spending s) {
  final x = Excel.createExcel();
  final first = x.getDefaultSheet()!;
  x.rename(first, 'Trips');
  TextCellValue t(String v) => TextCellValue(v);
  DoubleCellValue rs(int paise) => DoubleCellValue(paise / 100);
  DateCellValue day(DateTime d) => DateCellValue(year: d.year, month: d.month, day: d.day);

  final trips = x['Trips'];
  trips.appendRow([
    for (final h in ['Trip', 'From', 'To', 'Days', 'Budget (₹)', 'Spent (₹)', 'Bought before (₹)', 'Left (₹)', 'Entries'])
      t(h),
  ]);
  for (final trip in s.trips) {
    final n = s.rows.where((r) => r.trip.id == trip.id).length;
    trips.appendRow([
      t(trip.name),
      day(trip.start),
      day(trip.end),
      IntCellValue(trip.end.difference(trip.start).inDays + 1),
      rs(trip.budget),
      rs(trip.spent),
      rs(trip.spentBefore),
      trip.budget == 0 ? null : rs(trip.budget - trip.spent),
      IntCellValue(n),
    ]);
  }

  final all = x['All spending'];
  all.appendRow([
    for (final h in ['Trip', 'Date', 'When', 'Item', 'Category', 'Amount (₹)', 'Unpaid (₹)', 'Paid by', 'Ride', 'Part', 'From', 'To', 'Ride date', 'Arrives'])
      t(h),
  ]);
  for (final r in s.rows) {
    all.appendRow([
      t(r.trip.name), day(r.date), t(r.when), t(r.item), t(r.category), rs(r.amount), rs(r.unpaid), t(r.paidBy),
      r.mode == null ? null : t(r.mode!), r.leg == null ? null : t(r.leg!),
      r.from == null ? null : t(r.from!), r.to == null ? null : t(r.to!),
      r.rideStart == null ? null : day(r.rideStart!), r.rideEnd == null ? null : day(r.rideEnd!),
    ]);
  }
  for (final (sheet, widths) in [
    (trips, [22.0, 12.0, 12.0, 6.0, 12.0, 12.0, 16.0, 12.0, 8.0]),
    (all, [22.0, 12.0, 16.0, 28.0, 14.0, 12.0, 12.0, 14.0, 10.0, 10.0, 16.0, 16.0, 12.0, 12.0]),
  ]) {
    for (var i = 0; i < widths.length; i++) {
      sheet.setColumnWidth(i, widths[i]);
    }
  }
  x.setDefaultSheet('Trips');
  return x.save()!;
}

/// Writes the export to a file named for today, ready to share.
Future<File> spendingFile(Spending s, {required bool excel}) async {
  final dir = await getTemporaryDirectory();
  final f = File('${dir.path}/Safar spending ${isoDay(DateTime.now())}.${excel ? 'xlsx' : 'csv'}');
  return excel ? f.writeAsBytes(spendingXlsx(s), flush: true) : f.writeAsString('\uFEFF${spendingCsv(s)}\r\n', flush: true);
}
