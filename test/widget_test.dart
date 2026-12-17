import 'package:flutter_test/flutter_test.dart';
import 'package:safar/money.dart';

void main() {
  test('rupees use Indian grouping', () {
    expect(rupees(123456700), '₹12,34,567');
    expect(rupees(-1050), '-₹10.50');
  });

  test('safe per day', () {
    final days = daysLeft(DateTime(2026, 12, 20), DateTime(2026, 12, 23), DateTime(2026, 12, 22));
    expect(days, 2);
    expect(safePerDay(500000, 200000, days), 150000);
    expect(safePerDay(100, 200, days), 0);
  });

  test('split keeps every paisa', () {
    final b = balances([const Spend('a', 100, ['a', 'b', 'c'])], const []);
    expect(b.values.fold(0, (x, y) => x + y), 0);
    final t = settleUp(b);
    expect(t.fold(0, (x, y) => x + y.paise), 66);
    expect(t.every((e) => e.to == 'a'), isTrue);
  });

  test('csv blocks formulas', () => expect(csvCell('=1+1'), '"\'=1+1"'));
}
