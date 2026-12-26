import 'package:flutter_test/flutter_test.dart';
import 'package:safar/queue.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  test('changes wait in order, per trip, and survive a restart', () async {
    final o = Outbox('t1');
    await o.add({'id': 'a', 'kind': 'due_paid', 'expense': 'e1'});
    await o.add({'id': 'b', 'kind': 'category', 'expense': 'e2', 'category': 'food'});
    await Outbox('t2').add({'id': 'c', 'kind': 'delete_expense', 'expense': 'e9'});
    expect([for (final x in await Outbox('t1').all()) x['id']], ['a', 'b']);
    await o.remove('a');
    expect([for (final x in await o.all()) x['id']], ['b']);
    await Outbox.forget('t1');
    expect(await o.all(), isEmpty);
    expect(await Outbox('t2').all(), hasLength(1));
    await Outbox.forgetAll();
    expect(await Outbox('t2').all(), isEmpty);
  });

  test('a damaged entry is skipped, not blocking the rest', () async {
    SharedPreferences.setMockInitialValues({'outbox_t1': ['{broken', '{"id":"x","kind":"due_paid","expense":"e1"}']});
    expect([for (final x in await Outbox('t1').all()) x['id']], ['x']);
  });

  test('waiting changes show on the phone copy as the server will make them', () {
    final expenses = <Map<String, dynamic>>[
      {'id': 'e1', 'label': 'hotel', 'category': 'stay', 'payer_id': 'me', 'splits': <Map>[],
       'dues': [{'settled': false, 'total_paise': 200000, 'advance_paise': 50000}]},
      {'id': 'e2', 'label': 'chai', 'category': 'other', 'payer_id': 'me', 'splits': <Map>[], 'dues': <Map>[]},
      {'id': 'e3', 'label': 'cab', 'category': 'travel', 'payer_id': 'me', 'splits': <Map>[], 'dues': <Map>[]},
    ];
    final settlements = <Map<String, dynamic>>[{'id': 's1', 'from_member': 'me', 'to_member': 'k', 'amount_paise': 100}];
    for (final op in [
      {'id': 'o1', 'kind': 'due_paid', 'expense': 'e1'},
      {'id': 'o2', 'kind': 'category', 'expense': 'e2', 'category': 'food'},
      {'id': 'o3', 'kind': 'split', 'expense': 'e1', 'payer': 'k', 'members': ['me', 'k']},
      {'id': 'o4', 'kind': 'money', 'from': 'k', 'to': 'me', 'paise': 50000, 'money_kind': 'gave', 'note': null,
       'made_on': '2026-12-27', 'made_at': '2026-12-27T10:00:00Z'},
      {'id': 'o5', 'kind': 'delete_money', 'money': 's1'},
      {'id': 'o6', 'kind': 'delete_expense', 'expense': 'e3'},
      {'id': 'o7', 'kind': 'category', 'expense': 'gone', 'category': 'food'}, // already deleted: no harm
    ]) {
      applyOp(op, expenses, settlements);
    }
    expect((expenses[0]['dues'] as List).first['settled'], isTrue);
    expect(expenses[1]['category'], 'food');
    expect(expenses[0]['payer_id'], 'k');
    expect([for (final s in expenses[0]['splits'] as List) s['member_id']], ['me', 'k']);
    expect(expenses.map((e) => e['id']), ['e1', 'e2']);
    expect(settlements, hasLength(1));
    expect(settlements.single['id'], localMoneyId('o4'));
    expect(settlements.single['pending'], isTrue);
    expect(settlements.single['paid_on'], '2026-12-27');
    expect(settlements.single['kind'], 'gave');
  });
}
