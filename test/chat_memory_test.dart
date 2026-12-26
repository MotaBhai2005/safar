import 'package:flutter_test/flutter_test.dart';
import 'package:safar/queue.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  test('chat lines and the unsaved preview come back after a restart', () async {
    final m = ChatMemory('t1');
    expect((await m.load()).log, isEmpty);
    final draft = {'key': 'k1', 'items': [{'label': 'hotel', 'amount_paise': 200000}], 'source': 'chat'};
    await m.save([(true, 'hotel 2000'), (false, 'Saved 1 item.')], draft);
    final back = await ChatMemory('t1').load();
    expect(back.log, [(true, 'hotel 2000'), (false, 'Saved 1 item.')]);
    expect(back.draft, draft);
    expect((await ChatMemory('t2').load()).log, isEmpty); // each trip has its own
  });

  test('only the last lines are kept, and a saved preview is cleared', () async {
    final m = ChatMemory('t1');
    await m.save([for (var i = 0; i < 100; i++) (i.isEven, 'line $i')], {'key': 'k'});
    await m.save((await m.load()).log, null);
    final back = await m.load();
    expect(back.log.length, ChatMemory.keep);
    expect(back.log.first.$2, 'line 40');
    expect(back.draft, isNull);
  });

  test('forgotten with the trip or the account; a damaged copy shows empty', () async {
    await ChatMemory('t1').save([(true, 'a')], null);
    await ChatMemory('t2').save([(true, 'b')], null);
    await ChatMemory.forget('t1');
    expect((await ChatMemory('t1').load()).log, isEmpty);
    expect((await ChatMemory('t2').load()).log, isNotEmpty);
    await ChatMemory.forgetAll();
    expect((await ChatMemory('t2').load()).log, isEmpty);
    SharedPreferences.setMockInitialValues({'chat_t3': '{broken'});
    expect((await ChatMemory('t3').load()).log, isEmpty);
  });
}
