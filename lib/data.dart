import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'money.dart';
import 'reminders.dart';

SupabaseClient get db => Supabase.instance.client;

typedef Row = Map<String, dynamic>;

class Trip {
  Trip(this.row);
  final Row row;
  String get id => row['id'];
  String get name => row['name'];
  DateTime get start => DateTime.parse(row['start_date']);
  DateTime get end => DateTime.parse(row['end_date']);
  int get budget => row['budget_paise'];
}

/// One trip's data. The last good copy is kept on the phone for offline viewing.
class TripStore extends ChangeNotifier {
  TripStore(this.trip);
  final Trip trip;
  List<Row> members = [], expenses = [], settlements = [];
  bool loading = true, offline = false;

  String get _cacheKey => 'trip_${trip.id}';

  Future<void> load() async {
    final prefs = await SharedPreferences.getInstance();
    try {
      final r = await Future.wait([
        db.from('members').select().eq('trip_id', trip.id).order('name'),
        db.from('expenses').select('*, splits(member_id), dues(*)').eq('trip_id', trip.id)
            .order('created_at', ascending: false),
        db.from('settlements').select().eq('trip_id', trip.id),
      ]);
      members = r[0];
      expenses = r[1];
      settlements = r[2];
      offline = false;
      await prefs.setString(_cacheKey, jsonEncode(r));
      await scheduleDueReminders(expenses);
    } catch (e) {
      debugPrint('load failed: $e');
      offline = true;
      final saved = prefs.getString(_cacheKey);
      if (saved != null) {
        final r = (jsonDecode(saved) as List).map((l) => (l as List).cast<Row>()).toList();
        members = r[0];
        expenses = r[1];
        settlements = r[2];
      }
    }
    loading = false;
    notifyListeners();
  }

  static Row? dueOf(Row e) {
    final d = e['dues'];
    if (d is List) return d.isEmpty ? null : d.first as Row;
    return d as Row?;
  }

  static int outstanding(Row e) {
    final d = dueOf(e);
    if (d == null || d['settled'] == true) return 0;
    return (d['total_paise'] as int) - (d['advance_paise'] as int);
  }

  String memberName(String id) =>
      members.firstWhere((m) => m['id'] == id, orElse: () => {'name': 'Someone'})['name'];

  int get total => expenses.fold(0, (s, e) => s + (e['amount_paise'] as int));
  int get unpaid => expenses.fold(0, (s, e) => s + outstanding(e));
  int get perDay => safePerDay(trip.budget, total, daysLeft(trip.start, trip.end, DateTime.now()));

  Map<String, int> get memberBalances => balances(
        expenses.map((e) => Spend(e['payer_id'], (e['amount_paise'] as int) - outstanding(e),
            [for (final s in e['splits'] as List) s['member_id'] as String])),
        settlements.map((s) => Transfer(s['from_member'], s['to_member'], s['amount_paise'])),
      );

  String toCsv() => [
        'date,item,category,amount,unpaid,paid by',
        for (final e in expenses)
          [e['spent_on'], e['label'], e['category'], (e['amount_paise'] / 100).toStringAsFixed(2),
              (outstanding(e) / 100).toStringAsFixed(2), memberName(e['payer_id'])]
              .map((v) => csvCell('$v')).join(','),
      ].join('\n');

  Future<void> addMember(String name, String upi) async {
    await db.from('members').insert({'trip_id': trip.id, 'name': name, 'upi_id': upi.isEmpty ? null : upi});
    await load();
  }

  Future<void> markDuePaid(Row expense) async {
    await db.from('dues').update({'settled': true}).eq('expense_id', expense['id']);
    await load();
  }

  Future<void> addSettlement(Transfer t) async {
    await db.from('settlements').insert({
      'trip_id': trip.id, 'from_member': t.from, 'to_member': t.to, 'amount_paise': t.paise,
    });
    await load();
  }

  Future<void> deleteExpense(String id) async {
    await db.from('expenses').delete().eq('id', id);
    await load();
  }
}

Future<List<Trip>> fetchTrips() async =>
    [for (final r in await db.from('trips').select().order('created_at', ascending: false)) Trip(r)];

String isoDay(DateTime d) => d.toIso8601String().substring(0, 10);

Future<void> createTrip(String name, int budgetPaise, DateTime start, DateTime end) =>
    db.from('trips').insert({
      'name': name, 'budget_paise': budgetPaise, 'start_date': isoDay(start), 'end_date': isoDay(end),
    });

/// Edge function call with the server's message as the error text.
Future<Row> callFunction(String name, [Row? body]) async {
  try {
    final res = await db.functions.invoke(name, body: body ?? {});
    return Map<String, dynamic>.from(res.data as Map);
  } on FunctionException catch (e) {
    final d = e.details;
    throw ServerError(d is Map && d['error'] != null ? d['error'] : 'Request failed (${e.status}).', e.status);
  }
}

class ServerError implements Exception {
  ServerError(this.message, this.status);
  final int status;
  final String message;
  @override
  String toString() => message;
}

Future<String> uploadBill(File file, String key) async {
  final ext = file.path.split('.').last.toLowerCase();
  final path = '${db.auth.currentUser!.id}/$key.$ext';
  await db.storage.from('bills').upload(path, file, fileOptions: const FileOptions(upsert: false));
  return path;
}

Future<void> saveItems(String tripId, String key, List<Row> items, String source, String? filePath) =>
    db.rpc('save_items', params: {
      'p_trip': tripId, 'p_key': key, 'p_items': items, 'p_source': source, 'p_file': filePath,
    });
