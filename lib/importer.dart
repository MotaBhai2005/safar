// Bringing past spending in from a CSV or Excel file. Reading the file and working out the
// trips is pure (tested in test/import_test.dart); [runImport] then saves it.
// The file is read on the phone; nothing in it goes to the model.
import 'dart:convert';

import 'package:excel/excel.dart';

import 'data.dart';
import 'money.dart';

class ImportRow {
  ImportRow({
    required this.date,
    required this.label,
    required this.category,
    required this.amount,
    this.unpaid = 0,
    this.paidBy,
    this.mode,
    this.leg,
    this.from,
    this.to,
    this.rideStart,
    this.rideEnd,
    this.beforeTrip = false,
  });
  final DateTime date;
  final String label, category;
  final int amount, unpaid; // paise
  final String? paidBy, mode, leg, from, to;
  final DateTime? rideStart, rideEnd; // when the ride ran, if not the day bought
  final bool beforeTrip; // marked "Before the trip" in a Safar export
}

class ImportTrip {
  ImportTrip(this.name, this.rows, {this.start, this.end, this.budget});
  final String name;
  final List<ImportRow> rows;
  DateTime? start, end; // from a Trips sheet, else worked out from the rows
  int? budget; // paise, from a Trips sheet

  int get total => rows.fold(0, (a, r) => a + r.amount);

  /// The trip's dates: as given, else the first and last day spent, leaving out what was
  /// bought before the trip.
  (DateTime, DateTime) get dates {
    final days = [for (final r in rows) if (!r.beforeTrip) r.date]..sort();
    final all = [for (final r in rows) r.date]..sort();
    final use = days.isEmpty ? all : days;
    return (start ?? use.first, end ?? use.last);
  }
}

class ImportPlan {
  ImportPlan(this.trips, this.skipped, this.problem);
  final List<ImportTrip> trips;
  final int skipped; // rows without a date or an amount
  final String? problem; // why nothing could be read
  int get rows => trips.fold(0, (a, t) => a + t.rows.length);
}

/// RFC 4180 CSV: quoted fields, doubled quotes, commas and line breaks inside quotes,
/// CRLF or LF, and a leading byte order mark.
List<List<String>> parseCsv(String text) {
  final rows = <List<String>>[];
  var row = <String>[];
  final cell = StringBuffer();
  var quoted = false;
  var i = text.startsWith('\uFEFF') ? 1 : 0;
  void endCell() {
    row.add(cell.toString());
    cell.clear();
  }

  void endRow() {
    endCell();
    if (row.any((c) => c.trim().isNotEmpty)) rows.add(row);
    row = <String>[];
  }

  for (; i < text.length; i++) {
    final c = text[i];
    if (quoted) {
      if (c == '"') {
        if (i + 1 < text.length && text[i + 1] == '"') {
          cell.write('"');
          i++;
        } else {
          quoted = false;
        }
      } else {
        cell.write(c);
      }
    } else if (c == '"') {
      quoted = true;
    } else if (c == ',') {
      endCell();
    } else if (c == '\n' || c == '\r') {
      if (c == '\r' && i + 1 < text.length && text[i + 1] == '\n') i++;
      endRow();
    } else {
      cell.write(c);
    }
  }
  if (cell.isNotEmpty || row.isNotEmpty) endRow();
  return rows;
}

const _monthNames = ['jan', 'feb', 'mar', 'apr', 'may', 'jun', 'jul', 'aug', 'sep', 'oct', 'nov', 'dec'];

/// Dates as Indian spreadsheets write them: 2026-12-17, 17/12/2026, 17-12-26, 17.12.2026,
/// 17 Dec 2026, 17-Dec-2026, Dec 17, 2026. Day before month when it is ambiguous.
DateTime? parseDate(String s) {
  final t = s.trim().toLowerCase();
  if (t.isEmpty) return null;
  DateTime? make(int y, int m, int d) {
    if (y < 100) y += 2000;
    if (m < 1 || m > 12 || d < 1 || d > 31 || y < 2000 || y > 2100) return null;
    final dt = DateTime(y, m, d);
    return dt.month == m ? dt : null; // no 31 Feb
  }

  var m = RegExp(r'^(\d{4})-(\d{1,2})-(\d{1,2})').firstMatch(t);
  if (m != null) return make(int.parse(m[1]!), int.parse(m[2]!), int.parse(m[3]!));
  m = RegExp(r'^(\d{1,2})[/\-.](\d{1,2})[/\-.](\d{2,4})$').firstMatch(t);
  if (m != null) return make(int.parse(m[3]!), int.parse(m[2]!), int.parse(m[1]!));
  m = RegExp(r'^(\d{1,2})[ \-]?([a-z]{3})[a-z]*[ \-,]*(\d{2,4})$').firstMatch(t);
  if (m != null && _monthNames.contains(m[2])) {
    return make(int.parse(m[3]!), _monthNames.indexOf(m[2]!) + 1, int.parse(m[1]!));
  }
  m = RegExp(r'^([a-z]{3})[a-z]* (\d{1,2}),? (\d{2,4})$').firstMatch(t);
  if (m != null && _monthNames.contains(m[1])) {
    return make(int.parse(m[3]!), _monthNames.indexOf(m[1]!) + 1, int.parse(m[2]!));
  }
  return null;
}

/// Rupees as written in a sheet ("1,200", "₹1,200.50", "Rs. 300", "300/-") to paise.
/// Null when it is not an amount; negative amounts (refunds) are not imported.
int? parseRupees(String s) {
  final t = s
      .trim()
      .toLowerCase()
      .replaceAll(RegExp(r'^(₹|rs\.?|inr)\s*'), '')
      .replaceAll(RegExp(r'/-$'), '')
      .replaceAll(',', '')
      .trim();
  final v = double.tryParse(t);
  if (v == null || v <= 0 || v > 10000000) return null;
  return (v * 100).round();
}

/// A spreadsheet cell that a CSV export protected from running as a formula ('=Puri).
String _unguard(String s) => RegExp(r"^'[=+\-@]").hasMatch(s) ? s.substring(1) : s;

String _key(String h) => h.toLowerCase().replaceAll(RegExp(r'\((₹|rs\.?|inr)\)'), '').replaceAll(RegExp(r'[^a-z ]'), '').trim();

const _columns = {
  'trip': ['trip', 'trip name', 'tour', 'journey name'],
  'date': ['date', 'spent on', 'day', 'txn date', 'transaction date', 'bought on'],
  'when': ['when'],
  'item': ['item', 'label', 'description', 'details', 'particulars', 'expense', 'what', 'narration', 'note', 'notes'],
  'category': ['category', 'type', 'head'],
  'amount': ['amount', 'cost', 'price', 'total', 'spent', 'debit', 'amount paid', 'value', 'rupees', 'inr', 'rs'],
  'unpaid': ['unpaid', 'due', 'balance due'],
  'paid by': ['paid by', 'payer', 'who paid'],
  'mode': ['ride', 'mode', 'transport'],
  'leg': ['part', 'leg'],
  'from': ['from'],
  'to': ['to'],
  'ride date': ['ride date', 'travel date', 'journey date'],
  'arrives': ['arrives', 'arrive date', 'arrival date'],
};

/// Which column holds what, by header. Missing ones are absent.
Map<String, int> mapColumns(List<String> header) {
  final keys = [for (final h in header) _key(h)];
  return {
    for (final e in _columns.entries)
      if (keys.indexWhere((k) => e.value.contains(k)) >= 0) e.key: keys.indexWhere((k) => e.value.contains(k)),
  };
}

const _modes = {'bus', 'taxi', 'auto', 'train', 'flight', 'metro', 'car', 'bike', 'boat', 'other'};
const _legs = {
  'going': 'going', 'there': 'going', 'on the way there': 'going', 'outbound': 'going',
  'return': 'return', 'back': 'return', 'on the way back': 'return',
  'local': 'local', 'getting around': 'local',
};

/// Works out trips and rows from a table whose first row is the header. Rows with no trip
/// column go into one trip called [fallbackTrip]. [trips] is an optional Trips sheet from a
/// Safar Excel export, for dates and budgets.
ImportPlan planImport(List<List<String>> table, {required String fallbackTrip, List<List<String>>? trips}) {
  if (table.isEmpty) return ImportPlan([], 0, 'The file is empty.');
  final col = mapColumns(table.first);
  if (!col.containsKey('date') || !col.containsKey('amount')) {
    return ImportPlan([], 0,
        'Could not find a date and an amount column. The first row should name the columns, for example: date, item, category, amount.');
  }
  String? place(String s) => s.isEmpty ? null : (s.length > 60 ? s.substring(0, 60) : s);
  String at(List<String> r, String k) => col[k] == null || col[k]! >= r.length ? '' : _unguard(r[col[k]!].trim());

  final byTrip = <String, ImportTrip>{};
  var skipped = 0;
  for (final r in table.skip(1)) {
    final date = parseDate(at(r, 'date'));
    final amount = parseRupees(at(r, 'amount'));
    if (date == null || amount == null) {
      skipped++;
      continue;
    }
    final unpaid = parseRupees(at(r, 'unpaid')) ?? 0;
    final cat = categoryName(at(r, 'category'));
    final mode = at(r, 'mode').toLowerCase();
    final leg = _legs[at(r, 'leg').toLowerCase()];
    final trip = at(r, 'trip').isEmpty ? fallbackTrip : at(r, 'trip');
    final label = at(r, 'item').isEmpty ? (cat.isEmpty ? 'Imported' : cat) : at(r, 'item');
    byTrip.putIfAbsent(trip.toLowerCase(), () => ImportTrip(trip.length > 80 ? trip.substring(0, 80) : trip, [])).rows.add(ImportRow(
          date: date,
          label: label.length > 80 ? label.substring(0, 80) : label,
          category: cat.isEmpty ? 'other' : cat,
          amount: amount,
          unpaid: unpaid > amount ? 0 : unpaid,
          paidBy: at(r, 'paid by').isEmpty ? null : at(r, 'paid by'),
          mode: _modes.contains(mode) ? mode : null,
          leg: _modes.contains(mode) ? leg : null,
          from: _modes.contains(mode) ? place(at(r, 'from')) : null,
          to: _modes.contains(mode) ? place(at(r, 'to')) : null,
          rideStart: _modes.contains(mode) ? parseDate(at(r, 'ride date')) : null,
          rideEnd: _modes.contains(mode) && parseDate(at(r, 'ride date')) != null &&
                  (parseDate(at(r, 'arrives'))?.isAfter(parseDate(at(r, 'ride date'))!) ?? false)
              ? parseDate(at(r, 'arrives'))
              : null,
          beforeTrip: at(r, 'when').toLowerCase() == 'before the trip',
        ));
  }

  // Dates and budgets from a Trips sheet (Safar's Excel export).
  if (trips != null && trips.length > 1) {
    final h = [for (final c in trips.first) _key(c)];
    int ix(String k) => h.indexOf(k);
    for (final r in trips.skip(1)) {
      String v(int i) => i < 0 || i >= r.length ? '' : _unguard(r[i].trim());
      final t = byTrip[v(ix('trip')).toLowerCase()];
      if (t == null) continue;
      t.start = parseDate(v(ix('from')));
      t.end = parseDate(v(ix('to')));
      t.budget = parseRupees(v(ix('budget')));
      if (t.start != null && t.end != null && t.end!.isBefore(t.start!)) t.start = t.end = null;
    }
  }
  final out = byTrip.values.toList()..sort((a, b) => a.dates.$1.compareTo(b.dates.$1));
  return ImportPlan(out, skipped, out.isEmpty ? 'No rows had both a date and an amount.' : null);
}

String _cellText(Data? d) {
  final v = d?.value;
  return switch (v) {
    null => '',
    DateCellValue() => isoDay(DateTime(v.year, v.month, v.day)),
    DateTimeCellValue() => isoDay(DateTime(v.year, v.month, v.day)),
    DoubleCellValue() => v.value.toString(),
    IntCellValue() => v.value.toString(),
    _ => v.toString(),
  };
}

/// Reads an Excel file: the "All spending" sheet if there is one (a Safar export), else the
/// first sheet; and the "Trips" sheet when present.
ImportPlan planXlsx(List<int> bytes, {required String fallbackTrip}) {
  final Excel x;
  try {
    x = Excel.decodeBytes(bytes);
  } catch (_) {
    return ImportPlan([], 0, 'Could not open that Excel file. Save it as .xlsx or .csv and try again.');
  }
  List<List<String>> sheet(String name) =>
      [for (final r in x.tables[name]!.rows) [for (final c in r) _cellText(c)]]..removeWhere((r) => r.every((c) => c.trim().isEmpty));
  final names = x.tables.keys.toList();
  if (names.isEmpty) return ImportPlan([], 0, 'The file has no sheets.');
  final main = names.contains('All spending') ? 'All spending' : names.firstWhere((n) => n != 'Trips', orElse: () => names.first);
  return planImport(sheet(main), fallbackTrip: fallbackTrip, trips: names.contains('Trips') ? sheet('Trips') : null);
}

/// A key that is the same for the same file, so importing it twice adds nothing twice.
String fileKey(List<int> bytes) {
  var h = 0xcbf29ce484222325;
  for (final b in bytes) {
    h ^= b;
    h = (h * 0x100000001b3) & 0xFFFFFFFFFFFFFFFF;
  }
  return h.toUnsigned(64).toRadixString(16);
}

/// Saves a planned import: finds each trip by name or creates it, adds the people who paid,
/// makes any new categories, and saves the rows in batches. Returns rows saved.
Future<int> runImport(ImportPlan plan, String key) async {
  final existing = {
    for (final t in await db.from('trips').select('id,name')) (t['name'] as String).toLowerCase(): t['id'] as String,
  };
  final cats = {for (final c in await db.from('categories').select('name')) c['name'] as String};
  final newCats = {
    for (final t in plan.trips)
      for (final r in t.rows)
        if (!chartCategories.contains(r.category) && !cats.contains(r.category)) r.category,
  };
  if (newCats.isNotEmpty) {
    await db.from('categories').upsert([for (final c in newCats) {'name': c}], onConflict: 'owner,name', ignoreDuplicates: true);
  }
  var saved = 0;
  for (final t in plan.trips) {
    final (start, end) = t.dates;
    final id = existing[t.name.toLowerCase()] ?? await createTrip(t.name, t.budget ?? 0, start, end);
    // By name, and "me" for the traveller's own member whatever it is called.
    final members = <String, String>{};
    for (final m in await db.from('members').select('id,name,user_id').eq('trip_id', id)) {
      members[(m['name'] as String).toLowerCase()] = m['id'] as String;
      if (m['user_id'] != null) members['me'] = m['id'] as String;
    }
    final payers = {for (final r in t.rows) if (r.paidBy != null && !members.containsKey(r.paidBy!.toLowerCase())) r.paidBy!};
    for (final p in payers) {
      final m = await db.from('members').insert({'trip_id': id, 'name': p}).select('id').single();
      members[p.toLowerCase()] = m['id'] as String;
    }
    final everyone = members.values.toSet().toList();
    for (var b = 0; b * 200 < t.rows.length; b++) {
      final batch = t.rows.skip(b * 200).take(200);
      await saveItems(id, 'import:$key:${base64Url.encode(utf8.encode(t.name.toLowerCase())).replaceAll('=', '')}:$b', [
        for (final r in batch)
          {
            'action': 'add',
            'label': r.label,
            'category': r.category,
            'amount_paise': r.amount,
            'paid_paise': r.amount - r.unpaid,
            'spent_on': isoDay(r.date),
            if (r.paidBy != null) 'payer_id': members[r.paidBy!.toLowerCase()],
            'split_ids': everyone,
            if (r.mode != null) ...{
              'mode': r.mode,
              'leg': r.leg ?? guessLeg(r.rideStart ?? r.date, start, end),
              if (r.rideStart != null) 'ride_start': isoDay(r.rideStart!),
              if (r.rideEnd != null) 'ride_end': isoDay(r.rideEnd!),
              if (r.from != null) 'from_place': r.from,
              if (r.to != null) 'to_place': r.to,
            },
          },
      ], 'import', null);
      saved += batch.length;
    }
  }
  return saved;
}
