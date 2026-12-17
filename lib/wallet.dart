import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:math';

import 'package:cryptography/cryptography.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:path_provider/path_provider.dart';

/// The documents wallet (R14): tickets, IDs, bookings. Kept on this phone only, never uploaded
/// and never sent to the model. Each file and the list of files are encrypted with AES-256-GCM;
/// the key sits in Android's Keystore (flutter_secure_storage). Files live in the app's
/// no-backup folder, so a cloud backup never carries them.
const _native = MethodChannel('safar/wallet');
const _keyName = 'wallet_key_v1';
const _storage = FlutterSecureStorage();

const docKinds = {
  'ticket': 'Ticket',
  'id': 'ID',
  'stay': 'Hotel booking',
  'insurance': 'Insurance',
  'permit': 'Permit or visa',
  'other': 'Other',
};

class Doc {
  Doc({required this.id, required this.name, required this.kind, required this.type, required this.added, this.tripId, this.tripName});
  final String id, type; // type: 'image' or 'pdf'
  String name, kind;
  String? tripId, tripName;
  final DateTime added;

  /// IDs are never shared out of the app; tickets and bookings can be.
  bool get shareable => kind != 'id';

  Map<String, dynamic> toJson() =>
      {'id': id, 'name': name, 'kind': kind, 'type': type, 'added': added.toIso8601String(), 'trip_id': tripId, 'trip_name': tripName};
  static Doc fromJson(Map<String, dynamic> j) => Doc(
      id: j['id'],
      name: j['name'],
      kind: j['kind'],
      type: j['type'],
      added: DateTime.parse(j['added']),
      tripId: j['trip_id'],
      tripName: j['trip_name']);
}

/// Encrypts with a fresh nonce: nonce (12) + ciphertext + tag (16).
Future<Uint8List> seal(List<int> plain, List<int> key) async {
  final box = await AesGcm.with256bits().encrypt(plain, secretKey: SecretKey(key));
  return Uint8List.fromList(box.concatenation());
}

/// Decrypts what [seal] made. Throws if the data was changed or the key is wrong.
Future<Uint8List> open(List<int> sealed, List<int> key) async {
  final box = SecretBox.fromConcatenation(sealed, nonceLength: 12, macLength: 16);
  return Uint8List.fromList(await AesGcm.with256bits().decrypt(box, secretKey: SecretKey(key)));
}

class Wallet {
  Wallet._(this._dir, this._key);
  final Directory _dir;
  final List<int> _key;
  List<Doc> docs = [];

  static Future<Wallet> load() async {
    final dir = Directory('${await _native.invokeMethod<String>('dir')}/wallet');
    await dir.create(recursive: true);
    var k = await _storage.read(key: _keyName);
    if (k == null) {
      final r = Random.secure();
      k = base64Encode(List<int>.generate(32, (_) => r.nextInt(256)));
      await _storage.write(key: _keyName, value: k);
    }
    final w = Wallet._(dir, base64Decode(k));
    final index = File('${dir.path}/index.bin');
    if (await index.exists()) {
      final list = jsonDecode(utf8.decode(await open(await index.readAsBytes(), w._key))) as List;
      w.docs = [for (final j in list) Doc.fromJson(j)]..sort((a, b) => b.added.compareTo(a.added));
    }
    await clearShared();
    return w;
  }

  Future<void> _saveIndex() async {
    final f = File('${_dir.path}/index.bin.tmp');
    await f.writeAsBytes(await seal(utf8.encode(jsonEncode([for (final d in docs) d.toJson()])), _key), flush: true);
    await f.rename('${_dir.path}/index.bin');
  }

  // Big files are encrypted off the main thread, so the screen does not freeze.
  Future<Uint8List> _seal(Uint8List b) {
    final key = _key;
    return Isolate.run(() => seal(b, key));
  }

  Future<Uint8List> read(Doc d) async {
    final b = await File('${_dir.path}/${d.id}.bin').readAsBytes();
    final key = _key;
    return Isolate.run(() => open(b, key));
  }

  Future<Doc> add(Uint8List bytes, {required String name, required String kind, required String type, String? tripId, String? tripName}) async {
    final id = '${DateTime.now().microsecondsSinceEpoch}${Random.secure().nextInt(1 << 20)}';
    await File('${_dir.path}/$id.bin').writeAsBytes(await _seal(bytes), flush: true);
    final d = Doc(id: id, name: name, kind: kind, type: type, added: DateTime.now(), tripId: tripId, tripName: tripName);
    docs.insert(0, d);
    await _saveIndex();
    return d;
  }

  Future<void> update(Doc d) => _saveIndex();

  Future<void> remove(Doc d) async {
    docs.remove(d);
    await _saveIndex();
    final f = File('${_dir.path}/${d.id}.bin');
    if (await f.exists()) await f.delete();
  }

  /// Pages of a PDF as images, drawn by Android. The PDF is decrypted to a private file only
  /// for as long as that takes.
  Future<List<Uint8List>> pdfPages(Doc d, int width) async {
    final tmp = File('${(await getTemporaryDirectory()).path}/wallet_view_${d.id}.pdf');
    try {
      await tmp.writeAsBytes(await read(d), flush: true);
      final pages = await _native.invokeListMethod<Uint8List>('pdf', {'path': tmp.path, 'width': width});
      return pages ?? [];
    } finally {
      if (await tmp.exists()) await tmp.delete();
    }
  }

  /// A plain copy to hand to another app (tickets and bookings only). Removed the next time
  /// the wallet opens.
  Future<File> exportCopy(Doc d) async {
    if (!d.shareable) throw StateError('IDs stay in the wallet.');
    final dir = Directory('${(await getTemporaryDirectory()).path}/wallet_out');
    await dir.create(recursive: true);
    final safe = d.name.replaceAll(RegExp(r'[^A-Za-z0-9 _-]+'), '').trim();
    final f = File('${dir.path}/${safe.isEmpty ? 'document' : safe}.${d.type == 'pdf' ? 'pdf' : 'jpg'}');
    await f.writeAsBytes(await read(d), flush: true);
    return f;
  }

  static Future<void> clearShared() async {
    final dir = Directory('${(await getTemporaryDirectory()).path}/wallet_out');
    if (await dir.exists()) await dir.delete(recursive: true);
  }

  /// Deletes every document and the key. Used when the account is deleted.
  static Future<void> wipe() async {
    try {
      final dir = Directory('${await _native.invokeMethod<String>('dir')}/wallet');
      if (await dir.exists()) await dir.delete(recursive: true);
      await _storage.delete(key: _keyName);
      await clearShared();
    } catch (_) {}
  }
}

/// Screenshots and the recent-apps preview are blocked while [on].
Future<void> secureScreen(bool on) async {
  try {
    await _native.invokeMethod('secure', on);
  } catch (_) {}
}
