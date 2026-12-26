import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'journal.dart';
import 'money.dart';
import 'reminders.dart';

SupabaseClient get db => Supabase.instance.client;

typedef Json = Map<String, dynamic>;

class Trip {
  Trip(this.row);
  final Json row;
  String get id => row['id'];
  String get name => row['name'];
  DateTime get start => DateTime.parse(row['start_date']);
  DateTime get end => DateTime.parse(row['end_date']);
  int get budget => row['budget_paise'];

  /// The card colour chosen on the trip list, as '#RRGGBB'. Null means the default yellow.
  String? get color => row['color'];

  List<Map> get _expenses => [for (final e in (row['expenses'] as List?) ?? const []) e as Map];

  /// Total of the trip's expenses, when they were fetched with it (see [fetchTrips]).
  int get spent => _expenses.fold(0, (a, e) => a + (e['amount_paise'] as num).toInt());

  /// The part of [spent] bought before the trip started.
  int get spentBefore => _expenses
      .where((e) => e['spent_on'] != null && beforeTrip(DateTime.parse(e['spent_on']), start))
      .fold(0, (a, e) => a + (e['amount_paise'] as num).toInt());
}

/// One trip's data. The last good copy is kept on the phone for offline viewing.
class TripStore extends ChangeNotifier {
  TripStore(this.trip);
  final Trip trip;
  List<Json> members = [], expenses = [], settlements = [];

  /// The traveller's own categories, oldest first. Shared by every trip.
  List<String> ownCategories = [];

  /// The plan for each trip day that has one, by day number (1 is the first day).
  Map<int, DayPlan> plans = {};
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
        db.from('categories').select('name').order('created_at'),
        db.from('day_plans').select().eq('trip_id', trip.id),
      ]);
      members = r[0];
      expenses = r[1];
      settlements = r[2];
      ownCategories = [for (final c in r[3]) c['name'] as String];
      plans = _plans(r[4]);
      offline = false;
      await prefs.setString(_cacheKey, jsonEncode(r));
      await scheduleDueReminders(expenses);
    } catch (e) {
      debugPrint('load failed: $e');
      offline = true;
      final saved = prefs.getString(_cacheKey);
      if (saved != null) {
        final r = (jsonDecode(saved) as List).map((l) => (l as List).cast<Json>()).toList();
        members = r[0];
        expenses = r[1];
        settlements = r[2];
        if (r.length > 3) ownCategories = [for (final c in r[3]) c['name'] as String];
        if (r.length > 4) plans = _plans(r[4]);
      }
    }
    loading = false;
    notifyListeners();
  }

  static Json? dueOf(Json e) {
    final d = e['dues'];
    if (d is List) return d.isEmpty ? null : d.first as Json;
    return d as Json?;
  }

  static int outstanding(Json e) {
    final d = dueOf(e);
    if (d == null || d['settled'] == true) return 0;
    return (d['total_paise'] as int) - (d['advance_paise'] as int);
  }

  String memberName(String id) =>
      members.firstWhere((m) => m['id'] == id, orElse: () => {'name': 'Someone'})['name'];

  int get total => expenses.fold(0, (s, e) => s + (e['amount_paise'] as int));
  bool isBeforeTrip(Json e) => beforeTrip(DateTime.parse(e['spent_on']), trip.start);
  int get totalBefore => expenses.where(isBeforeTrip).fold(0, (s, e) => s + (e['amount_paise'] as int));
  /// Entries in the order the trip went: before it, each trip day, after it.
  List<({String label, int total, List<Json> items})> get days => daysOf(expenses);

  /// [days] for some of the entries (the Money tab's filters).
  List<({String label, int total, List<Json> items})> daysOf(Iterable<Json> list) {
    final groups = <int, List<Json>>{};
    for (final e in list) {
      groups.putIfAbsent(tripDay(DateTime.parse(e['spent_on']), trip.start, trip.end).order, () => []).add(e);
    }
    String label(int order) => order < 0
        ? 'Before the trip'
        : order > 100000
            ? 'After the trip'
            : 'Day $order, ${shortDate(trip.start.add(Duration(days: order - 1)))}';
    return [
      for (final k in groups.keys.toList()..sort())
        (
          label: label(k),
          total: groups[k]!.fold(0, (a, e) => a + (e['amount_paise'] as int)),
          items: groups[k]!..sort(_byWhen),
        ),
    ];
  }

  static int _byWhen(Json a, Json b) {
    final d = '${a['spent_on']}'.compareTo('${b['spent_on']}');
    return d != 0 ? d : '${a['created_at']}'.compareTo('${b['created_at']}');
  }

  int get unpaid => expenses.fold(0, (s, e) => s + outstanding(e));
  static Map<int, DayPlan> _plans(List rows) => {
        for (final p in rows)
          p['day_no'] as int: DayPlan(
            amount: (p['amount_paise'] as num?)?.toInt(),
            weight: p['weight'] as int,
            note: p['note'] as String,
          ),
      };

  int get tripDays => trip.end.difference(trip.start).inDays + 1;

  /// What each trip day may spend under the plan, day 1 first.
  List<int> get dayBudget => dayBudgets(trip.budget, totalBefore, tripDays, plans);

  /// Today's trip day: day 1 before the trip, the last day after it.
  int get today => dayOfTrip(trip.start, trip.end, DateTime.now());

  /// Spending per trip day, day 1 first. Spending after the trip counts on its last day;
  /// spending before it is [totalBefore].
  List<int> get spentByDay {
    final out = List.filled(tripDays, 0);
    for (final e in expenses) {
      final d = tripDay(DateTime.parse(e['spent_on']), trip.start, trip.end).order;
      if (d < 1) continue;
      out[(d > tripDays ? tripDays : d) - 1] += e['amount_paise'] as int;
    }
    return out;
  }

  /// [dayBudget] with what earlier days did not spend (or overspent) carried to today and the
  /// days after it.
  List<int> get rollingBudget => rollingBudgets(trip.budget, totalBefore, dayBudget, spentByDay, today);

  /// What is still safe to spend today: today's carried-forward allowance less today's spending.
  int get perDay => safeTodayRolling(rollingBudget, spentByDay, today);

  /// A changed day from chat, keeping saved fields the message did not change.
  DayPlan _merge(Json p) {
    final old = plans[p['day_no']];
    final note = '${p['note'] ?? ''}';
    return DayPlan(
      amount: p.containsKey('amount_paise') ? p['amount_paise'] as int? : old?.amount,
      weight: p['weight'] as int? ?? old?.weight ?? 2,
      note: note.isEmpty ? (old?.note ?? '') : note,
    );
  }

  /// The plan as it would be with [changed] days saved.
  Map<int, DayPlan> withChanges(List<Json> changed) => {...plans, for (final p in changed) p['day_no'] as int: _merge(p)};

  /// Saves day plans from chat.
  Future<void> savePlans(List<Json> changed) async {
    await db.from('day_plans').upsert([
      for (final p in changed)
        () {
          final d = _merge(p);
          return {'trip_id': trip.id, 'day_no': p['day_no'], 'amount_paise': d.amount, 'weight': d.weight, 'note': d.note};
        }(),
    ], onConflict: 'trip_id,day_no');
    await load();
  }

  Map<String, int> get memberBalances => balances(
        expenses.map((e) => Spend(e['payer_id'], (e['amount_paise'] as int) - outstanding(e),
            [for (final s in e['splits'] as List) s['member_id'] as String])),
        settlements.map((s) => Transfer(s['from_member'], s['to_member'], s['amount_paise'])),
      );

  /// One row per expense, oldest first. "when" says before the trip, the trip day, or after it.
  String toCsv() => [
        'date,when,item,category,amount,unpaid,paid by,ride,part,from,to,ride date,arrives',
        for (final e in [...expenses]..sort(_byWhen))
          [
            e['spent_on'],
            tripDay(DateTime.parse(e['spent_on']), trip.start, trip.end).label,
            e['label'],
            e['category'],
            (e['amount_paise'] / 100).toStringAsFixed(2),
            (outstanding(e) / 100).toStringAsFixed(2),
            memberName(e['payer_id']),
            e['mode'] ?? '',
            e['leg'] ?? '',
            e['from_place'] ?? '',
            e['to_place'] ?? '',
            e['ride_start'] ?? '',
            e['ride_end'] ?? '',
          ].map((v) => csvCell('$v')).join(','),
      ].join('\r\n');

  /// Writes the CSV to a file named after the trip, ready to share. Starts with a byte order
  /// mark so Excel reads names in Hindi and other scripts correctly.
  Future<File> csvFile() async {
    final dir = await getTemporaryDirectory();
    final name = trip.name.replaceAll(RegExp(r'[^\w\- ]'), '').trim();
    final f = File('${dir.path}/${name.isEmpty ? 'Trip' : name} expenses.csv');
    return f.writeAsString('\uFEFF${toCsv()}\r\n', flush: true);
  }

  Future<void> addMember(String name, String upi) async {
    await db.from('members').insert({'trip_id': trip.id, 'name': name, 'upi_id': upi.isEmpty ? null : upi});
    await load();
  }

  Future<void> markDuePaid(Json expense) async {
    await db.from('dues').update({'settled': true}).eq('expense_id', expense['id']);
    await load();
  }

  Future<void> addSettlement(Transfer t) async {
    await db.from('settlements').insert({
      'trip_id': trip.id, 'from_member': t.from, 'to_member': t.to, 'amount_paise': t.paise,
    });
    await load();
  }

  /// Money recorded by hand. [kind] is 'gave' ([from] gave or lent [to] the money) or 'owes'
  /// ([to] owes [from], nothing paid now). Both make [to] owe [from] more.
  Future<void> addMoney(String kind, String from, String to, int paise, String note) async {
    await db.from('settlements').insert({
      'trip_id': trip.id, 'from_member': from, 'to_member': to, 'amount_paise': paise, 'kind': kind,
      'note': note.trim().isEmpty ? null : note.trim(),
    });
    await load();
  }

  Future<void> deleteMoney(String id) async {
    final rows = await db.from('settlements').delete().eq('id', id).select('id');
    if (rows.isEmpty) throw const PostgrestException(message: 'Entry not found');
    await load();
  }

  /// Who paid an expense and who shares it equally. No one sharing means it is the payer's own.
  Future<void> setSplit(Json expense, String payer, List<String> members) async {
    await db.rpc('set_split', params: {'p_expense': expense['id'], 'p_payer': payer, 'p_members': members});
    await load();
  }

  /// Moves a saved expense to another category.
  Future<void> setCategory(Json expense, String category) async {
    final rows = await db.from('expenses').update({'category': category}).eq('id', expense['id']).select('id');
    if (rows.isEmpty) throw const PostgrestException(message: 'Entry not found');
    await load();
  }

  /// Makes a new category of your own and returns its stored name.
  Future<String> addCategory(String name) async {
    final n = categoryName(name);
    if (!chartCategories.contains(n) && !ownCategories.contains(n)) {
      await db.from('categories').insert({'name': n});
      ownCategories = [...ownCategories, n];
    }
    return n;
  }

  /// Renames one of your categories, and every expense in it, on every trip.
  Future<void> renameCategory(String from, String to) async {
    await db.rpc('rename_category', params: {'p_old': from, 'p_new': categoryName(to)});
    await load();
  }

  /// Deletes one of your categories; its expenses move to "other".
  Future<void> deleteCategory(String name) async {
    await db.rpc('delete_category', params: {'p_name': name});
    await load();
  }

  Future<void> deleteExpense(String id) async {
    await db.from('expenses').delete().eq('id', id);
    await load();
  }
}

Future<List<Trip>> fetchTrips() async =>
    [
      for (final r in await db.from('trips').select('*, expenses(amount_paise,spent_on)').order('start_date'))
        Trip(r)
    ];

String isoDay(DateTime d) => d.toIso8601String().substring(0, 10);

/// Returns the new trip's id.
Future<String> createTrip(String name, int budgetPaise, DateTime start, DateTime end, {String? color}) async {
  final row = await db.from('trips').insert({
    'name': name, 'budget_paise': budgetPaise, 'start_date': isoDay(start), 'end_date': isoDay(end),
    'color': color,
  }).select('id').single();
  return row['id'] as String;
}

/// Changes a trip's name, budget and dates. Nothing inside the trip changes.
Future<void> updateTrip(Trip trip, String name, int budgetPaise, DateTime start, DateTime end,
    {String? color}) async {
  final rows = await db.from('trips').update({
    'name': name, 'budget_paise': budgetPaise, 'start_date': isoDay(start), 'end_date': isoDay(end),
    'color': color,
  }).eq('id', trip.id).select('id');
  // Row security hides other people's trips, so an update that matched nothing is not "done".
  if (rows.isEmpty) throw const PostgrestException(message: 'Trip not found');
}

/// Changes only the trip's card colour on the trip list. Null goes back to the default.
Future<void> setTripColor(Trip trip, String? color) async {
  final rows = await db.from('trips').update({'color': color}).eq('id', trip.id).select('id');
  if (rows.isEmpty) throw const PostgrestException(message: 'Trip not found');
}

/// Deletes a trip and everything in it. The database removes its members, expenses, splits,
/// dues and settlements by cascade; this also removes its bill files, reminders and the copies
/// kept on the phone.
Future<void> deleteTrip(Trip trip) async {
  final rows = await db.from('expenses').select('id,file_path').eq('trip_id', trip.id);
  final gone = await db.from('trips').delete().eq('id', trip.id).select('id');
  // Row security hides other people's trips, so a delete that matched nothing is not "done".
  if (gone.isEmpty) throw const PostgrestException(message: 'Trip not found');

  final files = [for (final r in rows) if (r['file_path'] != null) r['file_path'] as String];
  if (files.isNotEmpty) {
    try {
      await db.storage.from('bills').remove(files);
    } catch (e) {
      debugPrint('bills left in storage for deleted trip ${trip.id}: $e');
    }
  }
  await cancelReminders([for (final r in rows) r['id'] as String]);

  final prefs = await SharedPreferences.getInstance();
  for (final s in prefs.getStringList('queue_${trip.id}') ?? const <String>[]) {
    final file = (jsonDecode(s) as Map)['file'];
    if (file is String) {
      try {
        await File(file).delete();
      } catch (_) {}
    }
  }
  await prefs.remove('queue_${trip.id}');
  await prefs.remove('trip_${trip.id}');
  await prefs.remove('chat_${trip.id}'); // its chat lines and unsaved preview (ChatMemory)
  // The journal is only on this phone, so it goes with the trip.
  await Journal.wipeTrip(trip.id);
}

/// A user-facing sentence for a failed action. Logs the real error, and blames the connection
/// only when the network is the actual cause.
String failMessage(String what, Object e) {
  debugPrint('$what: ${e.runtimeType}: $e');
  if (e is SocketException || e is TimeoutException || e.toString().contains('ClientException')) {
    return '$what. Check your connection and try again.';
  }
  if (e is PostgrestException) return '$what: ${e.message}';
  if (e is AuthException) return '$what: ${e.message}. Try signing in again.';
  if (e is ServerError) return '$what: ${e.message}';
  return '$what: $e';
}

/// Edge function call with the server's message as the error text.
Future<Json> callFunction(String name, [Json? body]) async {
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

/// Removes an uploaded bill that will not be saved with an expense. Best effort: a failure
/// only leaves the file in storage, so it is logged, not shown.
Future<void> removeBill(String path) async {
  try {
    await db.storage.from('bills').remove([path]);
  } catch (e) {
    debugPrint('bill left in storage: $path: $e');
  }
}

Future<void> saveItems(String tripId, String key, List<Json> items, String source, String? filePath) =>
    db.rpc('save_items', params: {
      'p_trip': tripId, 'p_key': key, 'p_items': items, 'p_source': source, 'p_file': filePath,
    });

/// Money between people from chat, as checked by validate.ts. Safe to retry with the same key.
Future<void> saveMoney(String tripId, String key, List<Json> money) =>
    db.rpc('save_money', params: {'p_trip': tripId, 'p_key': key, 'p_items': money});

/// Your own categories, oldest first. Shared by every trip (the Categories screen).
Future<List<String>> fetchCategories() async =>
    [for (final c in await db.from('categories').select('name').order('created_at')) c['name'] as String];

/// Adds a category of your own; returns its stored name. A built-in name is not added again.
Future<String> addOwnCategory(String name) async {
  final n = categoryName(name);
  if (!chartCategories.contains(n)) await db.from('categories').upsert({'name': n}, onConflict: 'owner,name', ignoreDuplicates: true);
  return n;
}

/// Renames one of your categories and moves its expenses on every trip.
Future<void> renameOwnCategory(String from, String to) =>
    db.rpc('rename_category', params: {'p_old': from, 'p_new': categoryName(to)});

/// Deletes one of your categories; its expenses on every trip move to "other".
Future<void> deleteOwnCategory(String name) => db.rpc('delete_category', params: {'p_name': name});

/// A trip's wishlist: things to buy or do, oldest first.
Future<List<Json>> fetchWishes(String tripId) async =>
    List<Json>.from(await db.from('wishlist_items').select().eq('trip_id', tripId).order('created_at'));

Future<void> addWish(String tripId, String label, int? estimatePaise, {String? note}) =>
    db.from('wishlist_items').insert({
      'trip_id': tripId, 'label': label, 'estimate_paise': estimatePaise,
      if (note != null && note.trim().isNotEmpty) 'note': note.trim(),
    });

Future<void> updateWish(String id, Json fields) async {
  final rows = await db.from('wishlist_items').update(fields).eq('id', id).select('id');
  if (rows.isEmpty) throw const PostgrestException(message: 'Wish not found');
}

Future<void> deleteWish(String id) async {
  final rows = await db.from('wishlist_items').delete().eq('id', id).select('id');
  if (rows.isEmpty) throw const PostgrestException(message: 'Wish not found');
}

/// Records a wish as bought: an expense today for [paise] in [category], linked to the wish.
/// The save key comes from the wish, so doing it twice records one expense.
Future<void> buyWish(TripStore store, Json wish, int paise, String category) async {
  final key = 'wish:${wish['id']}';
  await saveItems(store.trip.id, key, [
    {'action': 'add', 'label': wish['label'], 'category': category, 'amount_paise': paise, 'paid_paise': paise},
  ], 'manual', null);
  final row = await db.from('expenses').select('id').eq('trip_id', store.trip.id).eq('client_key', '$key:1').maybeSingle();
  await updateWish(wish['id'], {'done': true, 'expense_id': row?['id']});
  await store.load();
}
