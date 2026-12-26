import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter/services.dart';

import 'money.dart';

/// The trip journal: free entries on a timeline, each with writing and chosen photos.
/// Kept on this phone only, never uploaded and never sent to the model. Each trip has a folder
/// with `entries.json` and copies of the chosen photos, so the journal still shows them after
/// they are deleted from the gallery. The folder is in Android's no-backup storage (as the
/// wallet's): photos would soon pass the 25 MB auto-backup limit, which stops the app's whole
/// backup.
class JournalEntry {
  JournalEntry({
    required this.id,
    required this.at,
    this.title = '',
    this.body = '',
    List<String>? photos,
    this.place,
    this.expenseId,
  }) : photos = photos ?? [];

  final String id;

  /// When it happened. The traveller can change it, so a memory can be written later.
  DateTime at;
  String title, body;

  /// File names inside the trip's journal folder, in the order chosen.
  List<String> photos;

  /// Where it happened, in the traveller's words.
  String? place;

  /// An expense this belongs with ("the boat ride").
  String? expenseId;

  bool get isEmpty => title.trim().isEmpty && body.trim().isEmpty && photos.isEmpty;

  Map<String, dynamic> toJson() => {
        'id': id,
        'at': at.toIso8601String(),
        'title': title,
        'body': body,
        'photos': photos,
        if (place != null) 'place': place,
        if (expenseId != null) 'expense_id': expenseId,
      };

  static JournalEntry fromJson(Map<String, dynamic> j) => JournalEntry(
        id: j['id'],
        at: DateTime.parse(j['at']),
        title: j['title'] ?? '',
        body: j['body'] ?? '',
        photos: [for (final p in (j['photos'] as List?) ?? const []) p as String],
        place: j['place'],
        expenseId: j['expense_id'],
      );
}

/// Entries grouped for the timeline, newest first: each group is a trip day (or before or
/// after the trip), and entries inside it run newest first too.
List<({String label, List<JournalEntry> entries})> journalTimeline(
    List<JournalEntry> entries, DateTime start, DateTime end) {
  final groups = <int, List<JournalEntry>>{};
  for (final e in entries) {
    final d = DateTime(e.at.year, e.at.month, e.at.day);
    // Before and after the trip are one group each, as on the Money tab.
    groups.putIfAbsent(tripDay(d, start, end).order, () => []).add(e);
  }
  String label(int order) {
    if (order < 0) return 'Before the trip';
    if (order > 100000) return 'After the trip';
    final day = DateTime(start.year, start.month, start.day + order - 1);
    return 'Day $order, ${weekday(day)} ${shortDate(day)}';
  }

  return [
    for (final k in groups.keys.toList()..sort((a, b) => b.compareTo(a)))
      (label: label(k), entries: groups[k]!..sort((a, b) => b.at.compareTo(a.at))),
  ];
}

const _weekdays = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
String weekday(DateTime d) => _weekdays[d.weekday - 1];

/// One trip's journal on disk.
class Journal {
  Journal(this.tripId, {Directory? root}) : _root = root;
  final String tripId;
  final Directory? _root;
  Directory? _dir;
  List<JournalEntry> entries = [];

  /// Each entry's photos as last written to disk, so a save can tell which ones it dropped
  /// even when the caller changed the entry in place.
  final _onDisk = <String, List<String>>{};

  /// noBackupFilesDir, from MainActivity (the same call the wallet uses).
  static Future<Directory> _base() async =>
      Directory('${await const MethodChannel('safar/wallet').invokeMethod<String>('dir')}/journal');

  Future<Directory> get dir async =>
      _dir ??= await Directory('${(_root ?? await _base()).path}/$tripId').create(recursive: true);

  File photo(Directory d, String name) => File('${d.path}/$name');

  Future<void> load() async {
    final f = File('${(await dir).path}/entries.json');
    entries = [];
    if (await f.exists()) {
      try {
        entries = [for (final j in jsonDecode(await f.readAsString()) as List) JournalEntry.fromJson(j)];
      } on FormatException {
        // A damaged file shows an empty journal rather than crashing; it is kept.
      }
    }
    _onDisk
      ..clear()
      ..addAll({for (final e in entries) e.id: [...e.photos]});
  }

  /// Writes the list to a new file, then swaps it in, so a crash never leaves half a file.
  Future<void> _write() async {
    final d = await dir;
    final tmp = File('${d.path}/entries.json.tmp');
    await tmp.writeAsString(jsonEncode([for (final e in entries) e.toJson()]), flush: true);
    await tmp.rename('${d.path}/entries.json');
  }

  static String newId() =>
      '${DateTime.now().microsecondsSinceEpoch}${Random.secure().nextInt(1 << 20).toRadixString(36)}';

  /// Copies a picked photo into the journal and returns its file name.
  Future<String> addPhoto(String path) async {
    final ext = path.split('.').last.toLowerCase();
    final name = '${newId()}.${ext.length <= 4 ? ext : 'jpg'}';
    await File(path).copy(photo(await dir, name).path);
    return name;
  }

  /// Saves a new or changed entry. Photos it no longer uses are deleted.
  Future<void> save(JournalEntry entry) async {
    final i = entries.indexWhere((e) => e.id == entry.id);
    final before = _onDisk[entry.id] ?? const <String>[];
    if (i < 0) {
      entries.add(entry);
    } else {
      entries[i] = entry;
    }
    await _write();
    _onDisk[entry.id] = [...entry.photos];
    await _deletePhotos(before.where((p) => !entry.photos.contains(p)));
  }

  Future<void> delete(JournalEntry entry) async {
    entries.removeWhere((e) => e.id == entry.id);
    await _write();
    final had = _onDisk.remove(entry.id) ?? const <String>[];
    await _deletePhotos({...had, ...entry.photos});
  }

  /// Removes photos copied for an entry that was then not saved.
  Future<void> discardPhotos(Iterable<String> names) => _deletePhotos(names.where(
      (n) => !entries.any((e) => e.photos.contains(n))));

  Future<void> _deletePhotos(Iterable<String> names) async {
    final d = await dir;
    for (final n in names) {
      try {
        await photo(d, n).delete();
      } on FileSystemException {
        // already gone
      }
    }
  }

  /// Every photo in the journal, newest entry first, with the entry it belongs to.
  List<(JournalEntry, String)> get allPhotos => [
        for (final e in [...entries]..sort((a, b) => b.at.compareTo(a.at)))
          for (final p in e.photos) (e, p),
      ];

  /// Deletes one trip's journal (when the trip is deleted).
  static Future<void> wipeTrip(String tripId) async {
    final d = Directory('${(await _base()).path}/$tripId');
    if (await d.exists()) await d.delete(recursive: true);
  }

  /// Deletes every journal on this phone (when the account is deleted).
  static Future<void> wipe() async {
    final d = await _base();
    if (await d.exists()) await d.delete(recursive: true);
  }
}
