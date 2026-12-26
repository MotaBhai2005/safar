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

enum TripPhase { upcoming, now, done }

TripPhase tripPhase(DateTime start, DateTime end, DateTime now) => _day(now).isBefore(_day(start))
    ? TripPhase.upcoming
    : _day(now).isAfter(_day(end))
        ? TripPhase.done
        : TripPhase.now;

/// "Day 2 of 5", "Starts tomorrow", "Starts in 3 days" or "Finished".
String tripStatus(DateTime start, DateTime end, DateTime now) {
  final until = _day(start).difference(_day(now)).inDays;
  return switch (tripPhase(start, end, now)) {
    TripPhase.upcoming => until == 1 ? 'Starts tomorrow' : 'Starts in $until days',
    TripPhase.done => 'Finished',
    TripPhase.now => 'Day ${1 - until} of ${_day(end).difference(_day(start)).inDays + 1}',
  };
}

/// Which trip the station board shows: the one under way (the latest to start, if several),
/// else the next to start. -1 when every trip is finished.
int boardIndex(List<(DateTime start, DateTime end)> trips, DateTime now) {
  var best = -1;
  for (var i = 0; i < trips.length; i++) {
    final (s, e) = trips[i];
    if (tripPhase(s, e, now) == TripPhase.now && (best < 0 || s.isAfter(trips[best].$1))) best = i;
  }
  if (best >= 0) return best;
  for (var i = 0; i < trips.length; i++) {
    final (s, e) = trips[i];
    if (tripPhase(s, e, now) == TripPhase.upcoming && (best < 0 || s.isBefore(trips[best].$1))) best = i;
  }
  return best;
}

/// Bought before the trip's first day (tickets, gear). Still counts against the budget.
bool beforeTrip(DateTime spentOn, DateTime tripStart) => _day(spentOn).isBefore(_day(tripStart));

/// Category order for charts. Fixed, so each category keeps its colour and its neighbours
/// (the ring's neighbouring colours were checked for colour-blind safety in this order).
const chartCategories = ['travel', 'food', 'tickets', 'stay', 'shopping', 'other'];

/// Totals per category, leaving out empty ones. Built-in categories first in [chartCategories]
/// order, then the traveller's own in the order they were made, then "other" last. A name that
/// is neither (a category since deleted) counts as "other".
List<(String, int)> categoryTotals(Iterable<(String category, int paise)> spends, [List<String> own = const []]) {
  final sums = <String, int>{};
  for (final (c, p) in spends) {
    final k = chartCategories.contains(c) || own.contains(c) ? c : 'other';
    sums[k] = (sums[k] ?? 0) + p;
  }
  final order = [...chartCategories.where((c) => c != 'other'), ...own, 'other'];
  return [for (final c in order) if ((sums[c] ?? 0) > 0) (c, sums[c]!)];
}

/// One point on the spending line. [day] is null for "before the trip".
class CurvePoint {
  const CurvePoint(this.day, this.thatDay, this.soFar, this.pace);
  final DateTime? day;
  final int thatDay, soFar, pace; // paise
}

/// Spending so far against an even budget pace, one point per trip day up to today.
/// Starts with what was bought before the trip; spending after the trip lands on its last day.
List<CurvePoint> spendCurve(
    Iterable<(DateTime day, int paise)> spends, DateTime start, DateTime end, int budget, DateTime now,
    {Map<int, DayPlan> plans = const {}}) {
  final s = _day(start), e = _day(end), last = _day(now).isBefore(e) ? _day(now) : e;
  final tripDays = e.difference(s).inDays + 1;
  var before = 0;
  final byDay = <DateTime, int>{};
  for (final (d, p) in spends) {
    final day = _day(d);
    if (day.isBefore(s)) {
      before += p;
    } else {
      final k = day.isAfter(e) ? e : day;
      byDay[k] = (byDay[k] ?? 0) + p;
    }
  }
  // The pace starts at what was bought before the trip (already spent) and then follows
  // each day's share of the rest, so it ends on the budget.
  final share = dayBudgets(budget, before, tripDays, plans);
  var pace = budget == 0 ? 0 : (before < budget ? before : budget);
  final out = [CurvePoint(null, before, before, pace)];
  var soFar = before;
  for (var i = 1; !s.add(Duration(days: i - 1)).isAfter(last); i++) {
    final d = s.add(Duration(days: i - 1));
    soFar += byDay[d] ?? 0;
    pace += share[i - 1];
    out.add(CurvePoint(d, byDay[d] ?? 0, soFar, pace));
  }
  return out;
}

/// Where a purchase falls in a trip: before it, on a numbered trip day, or after it.
/// [order] sorts these in time order (before is -1, day N is N, after is past every day).
({int order, String label}) tripDay(DateTime spentOn, DateTime start, DateTime end) {
  final d = _day(spentOn), s = _day(start), e = _day(end);
  if (d.isBefore(s)) return (order: -1, label: 'Before the trip');
  if (d.isAfter(e)) return (order: 1 << 30, label: 'After the trip');
  final n = d.difference(s).inDays + 1;
  return (order: n, label: 'Day $n');
}

/// A category name as stored: trimmed, lower case, single spaces, at most 24 characters.
String categoryName(String s) {
  final n = s.trim().toLowerCase().replaceAll(RegExp(r'\s+'), ' ');
  return n.length > 24 ? n.substring(0, 24).trim() : n;
}

/// A trip day's plan, from chat. [amount] fixes what the day may spend; without it the day
/// shares what is left of the budget by [weight]: 1 light, 2 normal, 3 heavy.
class DayPlan {
  const DayPlan({this.amount, this.weight = 2, this.note = ''});
  final int? amount; // paise
  final int weight;
  final String note;
}

/// What each trip day may spend, day 1 first. Days with an amount keep it. What is left of the
/// budget after those and what was bought [before] the trip is shared by the other days by
/// weight; a day with no plan counts as normal. Keeps every paisa (largest remainder).
List<int> dayBudgets(int budget, int before, int tripDays, Map<int, DayPlan> plans) {
  if (tripDays < 1) return const [];
  final fixed = List<int?>.generate(tripDays, (i) => plans[i + 1]?.amount);
  final weights = List<int>.generate(tripDays, (i) => fixed[i] != null ? 0 : (plans[i + 1]?.weight ?? 2).clamp(1, 3));
  final set = fixed.fold<int>(0, (a, v) => a + (v ?? 0));
  var pool = budget - before - set;
  if (pool < 0) pool = 0;
  final total = weights.fold<int>(0, (a, w) => a + w);
  final out = [for (var i = 0; i < tripDays; i++) fixed[i] ?? (total == 0 ? 0 : pool * weights[i] ~/ total)];
  if (total > 0) {
    // Hand out the paise lost to rounding, biggest remainders first.
    var left = pool - [for (var i = 0; i < tripDays; i++) if (fixed[i] == null) out[i]].fold<int>(0, (a, v) => a + v);
    final order = [for (var i = 0; i < tripDays; i++) if (fixed[i] == null) i]
      ..sort((a, b) => (pool * weights[b] % total).compareTo(pool * weights[a] % total));
    for (final i in order) {
      if (left-- <= 0) break;
      out[i]++;
    }
  }
  return out;
}

/// What can be spent today: what is left of the budget (after spending and unpaid dues),
/// shared from today to the last day in proportion to their planned budgets. [rest] is the
/// plan from today on. With no plan it is an even split, as before.
int safeToday(int budget, int committed, List<int> rest) {
  if (committed >= budget || rest.isEmpty) return 0;
  final left = budget - committed;
  final total = rest.fold<int>(0, (a, v) => a + v);
  return total == 0 ? left ~/ rest.length : left * rest.first ~/ total;
}

/// Carry-forward. What each trip day may spend once the days before [today] are over: those
/// days keep their [plan]; what is left of the budget after spending [before] the trip and on
/// those days is shared from today to the last day in proportion to the plan (evenly when the
/// plan is all zero). So money a day did not spend moves to the days ahead, and overspending
/// takes from them. [spent] is per trip day, day 1 first; [today] is 1-based and clamped to
/// the trip. Keeps every paisa (largest remainder).
List<int> rollingBudgets(int budget, int before, List<int> plan, List<int> spent, int today) {
  final n = plan.length;
  if (n == 0) return const [];
  final t = today < 1 ? 1 : (today > n ? n : today);
  var left = budget - before;
  for (var i = 0; i < t - 1; i++) {
    left -= spent[i];
  }
  if (left < 0) left = 0;
  final rest = plan.sublist(t - 1);
  final planned = rest.fold<int>(0, (a, v) => a + v);
  final weights = planned == 0 ? List.filled(rest.length, 1) : rest;
  final total = planned == 0 ? rest.length : planned;
  final share = [for (final w in weights) left * w ~/ total];
  var extra = left - share.fold<int>(0, (a, v) => a + v);
  final order = List.generate(rest.length, (i) => i)
    ..sort((a, b) => (left * weights[b] % total).compareTo(left * weights[a] % total));
  for (final i in order) {
    if (extra-- <= 0) break;
    share[i]++;
  }
  return [...plan.sublist(0, t - 1), ...share];
}

/// What can still be spent today: today's carried-forward allowance less what today spent.
int safeTodayRolling(List<int> rolling, List<int> spent, int today) {
  if (rolling.isEmpty) return 0;
  final i = (today < 1 ? 1 : (today > rolling.length ? rolling.length : today)) - 1;
  final v = rolling[i] - spent[i];
  return v < 0 ? 0 : v;
}

/// Running low when today's safe amount is under half of today's plan.
Budget planStatus(int budget, int committed, int safe, int plannedToday) {
  if (budget == 0) return Budget.none;
  if (committed > budget) return Budget.over;
  return safe * 2 < plannedToday ? Budget.low : Budget.onTrack;
}

/// Which trip day [now] is, 1-based: day 1 before the trip, the last day after it.
int dayOfTrip(DateTime start, DateTime end, DateTime now) {
  final n = _day(end).difference(_day(start)).inDays + 1;
  final i = _day(now).difference(_day(start)).inDays + 1;
  return i < 1 ? 1 : (i > n ? n : i);
}

/// Which part of the trip a ride on [day] was, when nobody said: rides before the trip or on
/// its first day are the journey there, rides on its last day the journey back. Same rule as
/// guessLeg in supabase/functions/_shared/validate.ts.
String guessLeg(DateTime day, DateTime start, DateTime end) =>
    !_day(day).isAfter(_day(start)) ? 'going' : (!_day(day).isBefore(_day(end)) ? 'return' : 'local');

/// One saved expense, as the trip report needs it. [day] is when it happened: a ride's
/// travel day, else the day it was paid.
class ReportEntry {
  const ReportEntry({required this.label, required this.category, required this.paise, required this.day, this.mode});
  final String label, category;
  final int paise;
  final DateTime day;
  final String? mode;
}

class TripReport {
  const TripReport({
    required this.total,
    required this.budget,
    required this.before,
    required this.days,
    required this.entries,
    required this.travel,
    this.topDay,
    this.topCategory,
    this.dearestRide,
    this.cheapestRide,
  });
  final int total, budget, before, days, entries, travel;
  final (DateTime, int)? topDay;
  final (String, int)? topCategory;
  final ReportEntry? dearestRide, cheapestRide;

  /// Average per trip day, leaving out what was bought before the trip.
  int get perDay => days == 0 ? 0 : (total - before) ~/ days;
}

TripReport tripReport(int budget, DateTime start, DateTime end, List<ReportEntry> entries) {
  final total = entries.fold(0, (a, e) => a + e.paise);
  final before = entries.where((e) => beforeTrip(e.day, start)).fold(0, (a, e) => a + e.paise);
  final byDay = <DateTime, int>{};
  for (final e in entries) {
    final d = _day(e.day);
    if (!d.isBefore(_day(start)) && !d.isAfter(_day(end))) byDay[d] = (byDay[d] ?? 0) + e.paise;
  }
  final top = byDay.entries.fold<MapEntry<DateTime, int>?>(null, (b, e) => b == null || e.value > b.value ? e : b);
  final cats = categoryTotals([for (final e in entries) (e.category, e.paise)]);
  final rides = [for (final e in entries) if (e.mode != null) e]..sort((a, b) => a.paise.compareTo(b.paise));
  return TripReport(
    total: total,
    budget: budget,
    before: before,
    days: _day(end).difference(_day(start)).inDays + 1,
    entries: entries.length,
    travel: entries.where((e) => e.category == 'travel').fold(0, (a, e) => a + e.paise),
    topDay: top == null ? null : (DateTime(top.key.year, top.key.month, top.key.day), top.value),
    topCategory: cats.isEmpty ? null : cats.reduce((a, b) => b.$2 > a.$2 ? b : a),
    dearestRide: rides.isEmpty ? null : rides.last,
    cheapestRide: rides.length < 2 ? null : rides.first,
  );
}

/// The report in plain sentences. All the numbers come from [tripReport].
List<String> reportLines(TripReport r) {
  String pct(int part) => r.total == 0 ? '0%' : '${(part * 100 / r.total).round()}%';
  final gap = r.budget - r.total;
  return [
    if (r.entries == 0) 'Nothing was logged on this trip.'
    else if (r.budget == 0) 'You spent ${rupees(r.total)} across ${r.entries} ${r.entries == 1 ? 'entry' : 'entries'}.'
    else 'You spent ${rupees(r.total)} of ${rupees(r.budget)}, ${gap >= 0 ? '${rupees(gap)} under' : '${rupees(-gap)} over'} budget.',
    if (r.before > 0) '${rupees(r.before)} of it was bought before the trip.',
    if (r.entries > 0) 'About ${rupees((r.perDay / 100).round() * 100)} a day over ${r.days} ${r.days == 1 ? 'day' : 'days'}.',
    if (r.topDay != null) 'Your most expensive day was ${shortDate(r.topDay!.$1)}, at ${rupees(r.topDay!.$2)}.',
    if (r.topCategory != null && r.topCategory!.$2 > 0)
      '${r.topCategory!.$1[0].toUpperCase()}${r.topCategory!.$1.substring(1)} took the most: ${rupees(r.topCategory!.$2)}, ${pct(r.topCategory!.$2)} of the total.',
    if (r.travel > 0 && r.topCategory?.$1 != 'travel') 'Travel came to ${rupees(r.travel)}, ${pct(r.travel)}.',
    if (r.dearestRide != null)
      r.cheapestRide == null
          ? 'Your one ride, ${r.dearestRide!.label}, cost ${rupees(r.dearestRide!.paise)}.'
          : 'Dearest ride: ${r.dearestRide!.label}, ${rupees(r.dearestRide!.paise)}. '
              'Cheapest: ${r.cheapestRide!.label}, ${rupees(r.cheapestRide!.paise)}.',
  ];
}

/// One money record in words: "Me gave Kiran", "Kiran owes Me" or "Kiran paid Me back",
/// then its note. [m] has from_member, to_member, kind and note, as in `settlements`.
String moneyLine(Map m, String Function(String id) name) {
  final from = name(m['from_member']), to = name(m['to_member']);
  final what = switch (m['kind']) {
    'owes' => '$to owes $from',
    'gave' => '$from gave $to',
    _ => '$from paid $to back',
  };
  return m['note'] == null ? what : '$what, ${m['note']}';
}

/// Filters on the Money tab, combined: a day range, some categories, and leaving out what was
/// bought before the trip. An empty [categories] means every category.
class SpendFilter {
  const SpendFilter({this.from, this.to, this.categories = const {}, this.skipBefore = false});
  final DateTime? from, to;
  final Set<String> categories;
  final bool skipBefore;

  bool get active => from != null || to != null || categories.isNotEmpty || skipBefore;

  /// Whether an expense paid on [day] in [category] shows. [from] and [to] include their days.
  bool shows(DateTime day, String category, DateTime tripStart) {
    final d = _day(day);
    if (skipBefore && beforeTrip(d, tripStart)) return false;
    if (from != null && d.isBefore(_day(from!))) return false;
    if (to != null && d.isAfter(_day(to!))) return false;
    return categories.isEmpty || categories.contains(category);
  }

  SpendFilter copyWith({DateTime? from, DateTime? to, bool clearDates = false, Set<String>? categories, bool? skipBefore}) =>
      SpendFilter(
        from: clearDates ? null : (from ?? this.from),
        to: clearDates ? null : (to ?? this.to),
        categories: categories ?? this.categories,
        skipBefore: skipBefore ?? this.skipBefore,
      );
}

/// Trip dates a ticket suggests: a journey there that leaves before the trip starts moves the
/// start back to it, a journey back that ends after the trip moves the end on. Only ever
/// widens the trip, by at most 30 days each way (more is likely a misread date). Null when the
/// trip already covers every ticket. Rides are (travel day, arrival day or null, leg).
(DateTime, DateTime)? suggestTripDates(DateTime start, DateTime end, Iterable<(DateTime, DateTime?, String)> rides) {
  var s = _day(start), e = _day(end);
  for (final (go, arrive, leg) in rides) {
    final g = _day(go), a = _day(arrive ?? go);
    if (leg == 'going' && g.isBefore(s) && _day(start).difference(g).inDays <= 30) s = g;
    if (leg == 'return' && a.isAfter(e) && a.difference(_day(end)).inDays <= 30) e = a;
  }
  if (s == _day(start) && e == _day(end)) return null;
  return (DateTime(s.year, s.month, s.day), DateTime(e.year, e.month, e.day));
}

/// A wishlist line typed quickly: "Rafting at Shivpuri 1500" is the label and ₹1,500 as the
/// estimate; "₹200 peda" and "peda rs 200" too. No amount, no estimate.
({String label, int? paise}) parseWish(String text) {
  final t = text.trim().replaceAll(RegExp(r'\s+'), ' ');
  final money = r'(?:₹|rs\.?|inr)?\s*(\d[\d,]*(?:\.\d{1,2})?)\s*(?:rs\.?|rupees|/-)?';
  for (final (re, label, amount) in [
    (RegExp('^(.*?)[\\s,:-]+$money\$', caseSensitive: false), 1, 2),
    (RegExp('^(?:₹|rs\\.?|inr)\\s*(\\d[\\d,]*(?:\\.\\d{1,2})?)\\s+(.+)\$', caseSensitive: false), 2, 1),
  ]) {
    final m = re.firstMatch(t);
    if (m == null) continue;
    final l = m.group(label)!.trim();
    final v = double.tryParse(m.group(amount)!.replaceAll(',', ''));
    if (l.isEmpty || v == null || v <= 0 || v > 10000000) continue;
    return (label: l.length > 80 ? l.substring(0, 80).trim() : l, paise: (v * 100).round());
  }
  return (label: t.length > 80 ? t.substring(0, 80).trim() : t, paise: null);
}

/// The months a trip calendar shows: every month from the earliest of the trip's start and
/// [first] (the first spending) to the latest of its end and [last], as the 1st of each.
List<DateTime> calendarMonths(DateTime start, DateTime end, {DateTime? first, DateTime? last}) {
  var a = _day(start), b = _day(end);
  if (first != null && _day(first).isBefore(a)) a = _day(first);
  if (last != null && _day(last).isAfter(b)) b = _day(last);
  return [
    for (var m = DateTime(a.year, a.month); !m.isAfter(DateTime(b.year, b.month)); m = DateTime(m.year, m.month + 1)) m,
  ];
}

/// A month as calendar rows, Monday first: null pads the days outside it.
List<List<DateTime?>> monthGrid(DateTime month) {
  final first = DateTime(month.year, month.month);
  final days = DateTime(month.year, month.month + 1, 0).day;
  final cells = <DateTime?>[
    for (var i = 1; i < first.weekday; i++) null,
    for (var d = 1; d <= days; d++) DateTime(month.year, month.month, d),
  ];
  while (cells.length % 7 != 0) {
    cells.add(null);
  }
  return [for (var i = 0; i < cells.length; i += 7) cells.sublist(i, i + 7)];
}

/// An amount short enough for a calendar cell: ₹450, ₹1.2k, ₹12k, ₹1.5L.
String shortRupees(int paise) {
  final r = paise / 100;
  String trim(double v) => v >= 10 || v == v.roundToDouble() ? v.round().toString() : v.toStringAsFixed(1);
  if (r >= 100000) return '₹${trim(r / 100000)}L';
  if (r >= 1000) return '₹${trim(r / 1000)}k';
  return '₹${r.round()}';
}

/// The day before or after [day] ([step] -1 or 1) that has spending, within [days]; null when
/// there is none that way. Used to move between days on the Money tab.
DateTime? stepDay(DateTime day, int step, Iterable<DateTime> days) {
  final d = _day(day);
  DateTime? best;
  for (final x in days.map(_day)) {
    if (step < 0 ? !x.isBefore(d) : !x.isAfter(d)) continue;
    if (best == null || (step < 0 ? x.isAfter(best) : x.isBefore(best))) best = x;
  }
  return best;
}
