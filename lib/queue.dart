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
