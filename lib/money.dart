/// All money maths. Amounts are whole paise. No Flutter imports, so it is easy to test.
library;

String rupees(int paise) {
  final sign = paise < 0 ? '-' : '';
  final p = paise.abs();
  var whole = (p ~/ 100).toString();
  // Indian grouping: 12,34,567
  if (whole.length > 3) {
    final head = whole.substring(0, whole.length - 3);
    final grouped = head.replaceAllMapped(RegExp(r'\B(?=(\d{2})+$)'), (_) => ',');
    whole = '$grouped,${whole.substring(whole.length - 3)}';
  }
  final rest = p % 100;
  return '$sign₹$whole${rest == 0 ? '' : '.${rest.toString().padLeft(2, '0')}'}';
}

DateTime _day(DateTime d) => DateTime.utc(d.year, d.month, d.day);

/// Days left including today. Before the trip it is the whole trip; never below 1.
int daysLeft(DateTime start, DateTime end, DateTime now) {
  final from = _day(now).isBefore(_day(start)) ? _day(start) : _day(now);
  final n = _day(end).difference(from).inDays + 1;
  return n < 1 ? 1 : n;
}

/// (budget - spent - unpaid dues) / days left. `committed` is spent plus unpaid.
int safePerDay(int budget, int committed, int days) =>
    committed >= budget ? 0 : (budget - committed) ~/ days;

enum Budget { none, onTrack, low, over }

/// "Low" means less than half the planned daily amount is left per day.
Budget budgetStatus(int budget, int committed, DateTime start, DateTime end, DateTime now) {
  if (budget == 0) return Budget.none;
  if (committed > budget) return Budget.over;
  final planned = budget ~/ daysLeft(start, end, start);
  final perDay = safePerDay(budget, committed, daysLeft(start, end, now));
  return perDay * 2 < planned ? Budget.low : Budget.onTrack;
}

const _months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];

String shortDate(DateTime d) => '${d.day} ${_months[d.month - 1]}';

String dayLabel(DateTime d, DateTime now) => switch (_day(now).difference(_day(d)).inDays) {
      0 => 'Today',
      1 => 'Yesterday',
      _ => shortDate(d),
    };

/// "20 Dec to 24 Dec, starts in 3 days"
String tripDates(DateTime start, DateTime end, DateTime now) {
  final until = _day(start).difference(_day(now)).inDays;
  final state = until > 0
      ? 'starts in $until ${until == 1 ? 'day' : 'days'}'
      : _day(now).isAfter(_day(end))
          ? 'finished'
          : 'day ${1 - until} of ${_day(end).difference(_day(start)).inDays + 1}';
  return '${shortDate(start)} to ${shortDate(end)}, $state';
}

class Spend {
  const Spend(this.payer, this.paid, this.shares);
  final String payer;
  final int paid; // money that has actually left the payer's pocket
  final List<String> shares;
}

class Transfer {
  const Transfer(this.from, this.to, this.paise);
  final String from, to;
  final int paise;
}

/// Positive means others owe this member. Leftover paise go to the first members.
Map<String, int> balances(Iterable<Spend> spends, Iterable<Transfer> settled) {
  final b = <String, int>{};
  void add(String m, int v) => b[m] = (b[m] ?? 0) + v;
  for (final s in spends) {
    if (s.shares.isEmpty) continue;
    add(s.payer, s.paid);
    final ids = [...s.shares]..sort();
    final each = s.paid ~/ ids.length, extra = s.paid % ids.length;
    for (var i = 0; i < ids.length; i++) {
      add(ids[i], -(each + (i < extra ? 1 : 0)));
    }
  }
  for (final t in settled) {
    add(t.from, t.paise);
    add(t.to, -t.paise);
  }
  return b;
}

/// Fewest-ish payments: biggest debtor pays biggest creditor until all are zero.
List<Transfer> settleUp(Map<String, int> balance) {
  final b = Map.of(balance)..removeWhere((_, v) => v == 0);
  final out = <Transfer>[];
  while (b.length > 1) {
    final sorted = b.keys.toList()..sort((x, y) => b[x]!.compareTo(b[y]!));
    final from = sorted.first, to = sorted.last;
    final amount = (-b[from]!) < b[to]! ? -b[from]! : b[to]!;
    if (amount <= 0) break;
    out.add(Transfer(from, to, amount));
    b[from] = b[from]! + amount;
    b[to] = b[to]! - amount;
    b.removeWhere((_, v) => v == 0);
  }
  return out;
}

Uri upiLink(String upiId, String name, int paise, String note) => Uri.parse(
    'upi://pay?pa=${Uri.encodeQueryComponent(upiId)}&pn=${Uri.encodeComponent(name)}'
    '&am=${(paise / 100).toStringAsFixed(2)}&cu=INR&tn=${Uri.encodeComponent(note)}');

String csvCell(String v) {
  // Stop spreadsheet apps running a label as a formula.
  final safe = RegExp(r'^[=+\-@]').hasMatch(v) ? "'$v" : v;
  return '"${safe.replaceAll('"', '""')}"';
}
