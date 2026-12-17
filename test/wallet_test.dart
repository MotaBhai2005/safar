import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:safar/wallet.dart';

void main() {
  final key = List<int>.generate(32, (i) => i);

  test('sealed documents open with the key and only with it', () async {
    final plain = utf8.encode('PNR 4512345678, coach B2, seat 34');
    final a = await seal(plain, key), b = await seal(plain, key);
    expect(a, isNot(b), reason: 'a fresh nonce each time');
    expect(utf8.decode(await open(a, key)), 'PNR 4512345678, coach B2, seat 34');
    expect(utf8.decode(a, allowMalformed: true).contains('PNR'), false, reason: 'not stored in the clear');
    await expectLater(open(a, List<int>.filled(32, 7)), throwsA(anything));
    final changed = [...a]..[20] ^= 1;
    await expectLater(open(changed, key), throwsA(anything), reason: 'tampering is caught');
  });

  test('IDs cannot be shared out of the wallet', () {
    Doc d(String kind) => Doc(id: '1', name: 'x', kind: kind, type: 'image', added: DateTime(2026));
    expect(d('id').shareable, false);
    expect(d('ticket').shareable, true);
  });
}
