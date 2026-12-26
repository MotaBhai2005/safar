import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// A message waiting to be read by the server. Survives restarts.
class Pending {
  Pending({required this.key, this.text, this.file});
  final String key;
  final String? text;
  final String? file; // local path

  Map<String, dynamic> toJson() => {'key': key, 'text': text, 'file': file};
  static Pending fromJson(Map<String, dynamic> j) => Pending(key: j['key'], text: j['text'], file: j['file']);
}

String newKey() => '${DateTime.now().microsecondsSinceEpoch}-${Random.secure().nextInt(1 << 32)}';

class Queue {
  Queue(this.tripId);
  final String tripId;
  String get _k => 'queue_$tripId';

  Future<List<Pending>> all() async {
    final p = await SharedPreferences.getInstance();
    return [for (final s in p.getStringList(_k) ?? <String>[]) Pending.fromJson(jsonDecode(s))];
  }

  Future<void> _write(List<Pending> items) async {
    final p = await SharedPreferences.getInstance();
    await p.setStringList(_k, [for (final i in items) jsonEncode(i.toJson())]);
  }

  Future<void> add(Pending item) async => _write([...await all(), item]);
  Future<void> remove(String key) async => _write((await all()).where((i) => i.key != key).toList());

  /// Copies a picked file somewhere the system will not clear.
  static Future<String> keep(String path, String key) async {
    final dir = await getApplicationDocumentsDirectory();
    final ext = path.split('.').last.toLowerCase();
    return (await File(path).copy('${dir.path}/$key.$ext')).path;
  }
}

/// A trip's chat kept on the phone: the last lines said, and the preview not yet saved, so
/// closing the app loses neither. The lines also go to the reader as HISTORY.
class ChatMemory {
  ChatMemory(this.tripId);
  final String tripId;
  static const keep = 60; // lines; older ones are dropped
  String get _k => 'chat_$tripId';

  Future<({List<(bool, String)> log, Map<String, dynamic>? draft})> load() async {
    final p = await SharedPreferences.getInstance();
    final s = p.getString(_k);
    if (s == null) return (log: <(bool, String)>[], draft: null);
    try {
      final j = jsonDecode(s) as Map<String, dynamic>;
      return (
        log: [for (final l in (j['log'] as List? ?? const [])) (l['mine'] == true, '${l['text']}')],
        draft: j['draft'] as Map<String, dynamic>?,
      );
    } on FormatException {
      return (log: <(bool, String)>[], draft: null);
    }
  }

  Future<void> save(List<(bool, String)> log, Map<String, dynamic>? draft) async {
    final p = await SharedPreferences.getInstance();
    final recent = log.length > keep ? log.sublist(log.length - keep) : log;
    await p.setString(_k, jsonEncode({
      'log': [for (final (mine, text) in recent) {'mine': mine, 'text': text}],
      if (draft != null) 'draft': draft,
    }));
  }

  static Future<void> forget(String tripId) async => (await SharedPreferences.getInstance()).remove('chat_$tripId');

  /// Every trip's chat on this phone (when the account is deleted).
  static Future<void> forgetAll() async {
    final p = await SharedPreferences.getInstance();
    for (final k in p.getKeys().where((k) => k.startsWith('chat_')).toList()) {
      await p.remove(k);
    }
  }
}

/// Changes made with no connection, waiting to be sent in the order they were made: Mark
/// paid, money between people, splits, categories and deletions. Kept on the phone per trip.
/// Each op is {id, kind, ...}; see [applyOp] for the kinds.
class Outbox {
  Outbox(this.tripId);
  final String tripId;
  String get _k => 'outbox_$tripId';

  Future<List<Map<String, dynamic>>> all() async {
    final p = await SharedPreferences.getInstance();
    final out = <Map<String, dynamic>>[];
    for (final s in p.getStringList(_k) ?? const <String>[]) {
      try {
        out.add(Map<String, dynamic>.from(jsonDecode(s) as Map));
      } on FormatException {
        // A damaged entry is skipped rather than blocking the rest.
      }
    }
    return out;
  }

  Future<void> _write(List<Map<String, dynamic>> ops) async {
    final p = await SharedPreferences.getInstance();
    if (ops.isEmpty) {
      await p.remove(_k);
    } else {
      await p.setStringList(_k, [for (final o in ops) jsonEncode(o)]);
    }
  }

  Future<void> add(Map<String, dynamic> op) async => _write([...await all(), op]);
  Future<void> remove(String id) async => _write([for (final o in await all()) if (o['id'] != id) o]);

  static Future<void> forget(String tripId) async => (await SharedPreferences.getInstance()).remove('outbox_$tripId');
  static Future<void> forgetAll() async {
    final p = await SharedPreferences.getInstance();
    for (final k in p.getKeys().where((k) => k.startsWith('outbox_')).toList()) {
      await p.remove(k);
    }
  }
}

/// The save key money from an op gets on the server ([saveMoney] adds the item number).
String moneyKey(String opId) => 'manual:$opId:1';

/// The id a settlement made offline has on the phone until it is sent.
String localMoneyId(String opId) => 'local:$opId';

/// Shows a waiting change on the phone's copy of the trip, as the server will once it is sent.
/// Kinds: due_paid {expense}; money {from, to, paise, money_kind, note}; delete_money {money};
/// split {expense, payer, members}; category {expense, category}; delete_expense {expense};
/// edit {expense, label, paise, paid, due_date}: a new label and amount, and what is paid of it;
/// due_unpaid {expense} and delete_money_key {key}: undoing Mark paid and recorded money;
/// splits {items: [{expense, members}], before: same}: who shares many expenses at once.
void applyOp(Map<String, dynamic> op, List<Map<String, dynamic>> expenses, List<Map<String, dynamic>> settlements) {
  Map<String, dynamic>? expense() {
    for (final e in expenses) {
      if (e['id'] == op['expense']) return e;
    }
    return null;
  }

  switch (op['kind']) {
    case 'due_paid':
      final e = expense();
      final d = e?['dues'];
      if (d is List) {
        for (final x in d) {
          (x as Map)['settled'] = true;
        }
      } else if (d is Map) {
        d['settled'] = true;
      }
    case 'money':
      settlements.add({
        'id': localMoneyId(op['id']), 'from_member': op['from'], 'to_member': op['to'],
        'amount_paise': op['paise'], 'kind': op['money_kind'], 'note': op['note'], 'pending': true,
        'client_key': moneyKey(op['id']),
        // Dated the day it was made, as the server dates it when sent (the same day, mostly).
        'paid_on': op['made_on'] ?? DateTime.now().toIso8601String().substring(0, 10),
        'created_at': op['made_at'] ?? DateTime.now().toIso8601String(),
      });
    case 'delete_money':
      settlements.removeWhere((s) => s['id'] == op['money']);
    case 'delete_money_key':
      settlements.removeWhere((s) => s['client_key'] == op['key']);
    case 'due_unpaid':
      final e = expense();
      final d = e?['dues'];
      for (final x in d is List ? d : [if (d is Map) d]) {
        (x as Map)['settled'] = false;
      }
    case 'split':
      final e = expense();
      if (e != null) {
        e['payer_id'] = op['payer'];
        e['splits'] = [for (final m in op['members'] as List) {'member_id': m}];
      }
    case 'category':
      expense()?['category'] = op['category'];
    case 'splits':
      final byId = {for (final e in expenses) e['id']: e};
      for (final it in op['items'] as List) {
        final e = byId[it['expense']];
        if (e != null) e['splits'] = [for (final m in it['members'] as List) {'member_id': m}];
      }
    case 'delete_expense':
      expenses.removeWhere((e) => e['id'] == op['expense']);
    case 'edit':
      final e = expense();
      if (e != null) {
        final amt = op['paise'] as int, paid = op['paid'] as int;
        e['label'] = op['label'];
        e['amount_paise'] = amt;
        e['dues'] = [
          if (paid < amt) {'total_paise': amt, 'advance_paise': paid, 'due_date': op['due_date'], 'settled': false},
        ];
      }
  }
}
