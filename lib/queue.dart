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
