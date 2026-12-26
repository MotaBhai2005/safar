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

  test('an amount changed by hand: a due stays open for what is unpaid, and clears when all is paid', () {
    final expenses = <Map<String, dynamic>>[
      {'id': 'e1', 'label': 'hotel', 'amount_paise': 200000,
       'dues': [{'settled': false, 'total_paise': 200000, 'advance_paise': 50000, 'due_date': '2027-01-03'}]},
    ];
    applyOp({'id': 'o1', 'kind': 'edit', 'expense': 'e1', 'label': 'Hotel Snow View', 'paise': 220000,
             'paid': 50000, 'due_date': '2027-01-03'}, expenses, []);
    expect(expenses[0]['label'], 'Hotel Snow View');
    expect(expenses[0]['amount_paise'], 220000);
    final due = (expenses[0]['dues'] as List).single;
    expect([due['total_paise'], due['advance_paise'], due['due_date'], due['settled']], [220000, 50000, '2027-01-03', false]);
    applyOp({'id': 'o2', 'kind': 'edit', 'expense': 'e1', 'label': 'Hotel Snow View', 'paise': 220000,
             'paid': 220000, 'due_date': '2027-01-03'}, expenses, []);
    expect(expenses[0]['dues'], isEmpty);
  });

  test('undo: a due paid opens again, and money recorded (even offline) goes by its key', () {
    final expenses = <Map<String, dynamic>>[
      {'id': 'e1', 'dues': [{'settled': false, 'total_paise': 200000, 'advance_paise': 50000}]},
    ];
    final settlements = <Map<String, dynamic>>[];
    applyOp({'id': 'o1', 'kind': 'due_paid', 'expense': 'e1'}, expenses, settlements);
    applyOp({'id': 'o2', 'kind': 'due_unpaid', 'expense': 'e1'}, expenses, settlements);
    expect((expenses[0]['dues'] as List).single['settled'], isFalse);
    applyOp({'id': 'o3', 'kind': 'money', 'from': 'k', 'to': 'me', 'paise': 100, 'money_kind': 'settle'}, expenses, settlements);
    settlements.add({'id': 's9', 'client_key': moneyKey('other')});
    expect(settlements.first['client_key'], moneyKey('o3'));
    applyOp({'id': 'o4', 'kind': 'delete_money_key', 'key': moneyKey('o3')}, expenses, settlements);
    expect(settlements.map((s) => s['id']), ['s9']);
  });

  test('many splits at once: removed together, and put back', () {
    final expenses = <Map<String, dynamic>>[
      {'id': 'e1', 'splits': [{'member_id': 'me'}, {'member_id': 'raj'}]},
      {'id': 'e2', 'splits': [{'member_id': 'me'}, {'member_id': 'raj'}]},
    ];
    applyOp({'id': 'o1', 'kind': 'splits', 'items': [
      {'expense': 'e1', 'members': <String>[]}, {'expense': 'e2', 'members': <String>[]}, {'expense': 'gone', 'members': <String>[]},
    ]}, expenses, []);
    expect(expenses.every((e) => (e['splits'] as List).isEmpty), isTrue);
    applyOp({'id': 'o2', 'kind': 'splits', 'items': [{'expense': 'e2', 'members': ['me', 'raj']}]}, expenses, []);
    expect([for (final s in expenses[1]['splits'] as List) s['member_id']], ['me', 'raj']);
  });
}
