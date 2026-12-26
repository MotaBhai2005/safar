import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:safar/journal.dart';

void main() {
  late Directory root;
  setUp(() async => root = await Directory.systemTemp.createTemp('journal'));
  tearDown(() async => root.delete(recursive: true));

  Future<File> picture(String name) async => File('${root.path}/$name')..writeAsBytesSync([1, 2, 3]);

  test('entries and their photos are kept, changed and deleted', () async {
    final j = Journal('trip1', root: root);
    await j.load();
    expect(j.entries, isEmpty);

    final a = await j.addPhoto((await picture('ganga.jpg')).path);
    final b = await j.addPhoto((await picture('aarti.PNG')).path);
    expect(b, endsWith('.png'));
    final e = JournalEntry(id: 'e1', at: DateTime(2026, 12, 21, 19, 5), title: 'Ganga aarti',
        body: 'Lamps on the water.', photos: [a, b], place: 'Har Ki Pauri', expenseId: 'x1');
    await j.save(e);

    // Read back from disk, as after a restart.
    final again = Journal('trip1', root: root);
    await again.load();
    final got = again.entries.single;
    expect([got.title, got.body, got.place, got.expenseId, got.photos], ['Ganga aarti', 'Lamps on the water.', 'Har Ki Pauri', 'x1', [a, b]]);
    expect(got.at, DateTime(2026, 12, 21, 19, 5));

    // Removing a photo from the entry deletes its copy; the other stays.
    final d = await again.dir;
    got.photos = [b];
    await again.save(got);
    expect(again.photo(d, a).existsSync(), isFalse);
    expect(again.photo(d, b).existsSync(), isTrue);

    // A photo copied in for an entry never saved goes; one in use does not.
    final c = await again.addPhoto((await picture('left.jpg')).path);
    await again.discardPhotos([c, b]);
    expect(again.photo(d, c).existsSync(), isFalse);
    expect(again.photo(d, b).existsSync(), isTrue);

    await again.delete(got);
    expect(again.entries, isEmpty);
    expect(again.photo(d, b).existsSync(), isFalse);
    expect(again.allPhotos, isEmpty);
  });

  test('a damaged journal file shows empty and is not overwritten by loading', () async {
    final j = Journal('trip2', root: root);
    final f = File('${(await j.dir).path}/entries.json')..writeAsStringSync('{not json');
    await j.load();
    expect(j.entries, isEmpty);
    expect(f.readAsStringSync(), '{not json');
  });

  test('timeline: newest first, by trip day, before and after the trip apart', () {
    final start = DateTime(2026, 12, 20), end = DateTime(2026, 12, 23);
    JournalEntry at(String id, DateTime d) => JournalEntry(id: id, at: d, body: id);
    final groups = journalTimeline([
      at('packing', DateTime(2026, 12, 18, 21)),
      at('day1 morning', DateTime(2026, 12, 20, 8)),
      at('day1 night', DateTime(2026, 12, 20, 22)),
      at('day3', DateTime(2026, 12, 22, 12)),
      at('home', DateTime(2026, 12, 25, 10)),
    ], start, end);
    expect([for (final g in groups) g.label],
        ['After the trip', 'Day 3, Tue 22 Dec', 'Day 1, Sun 20 Dec', 'Before the trip']);
    expect([for (final e in groups[2].entries) e.id], ['day1 night', 'day1 morning']);
  });

  test('photos across entries, newest entry first', () {
    final j = Journal('t', root: Directory.systemTemp)
      ..entries = [
        JournalEntry(id: 'old', at: DateTime(2026, 12, 20), photos: ['1.jpg', '2.jpg']),
        JournalEntry(id: 'new', at: DateTime(2026, 12, 22), photos: ['3.jpg']),
      ];
    expect([for (final (e, p) in j.allPhotos) '${e.id}/$p'], ['new/3.jpg', 'old/1.jpg', 'old/2.jpg']);
  });
}
