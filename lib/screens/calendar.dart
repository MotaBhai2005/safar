import 'package:flutter/material.dart';

import '../money.dart';
import '../theme.dart';

/// A month calendar of a trip's spending. Each day shows what was spent on it, in red when a
/// trip day went over its share of the budget. Trip days are tinted; today is outlined.
/// Tapping a day picks it (tapping it again clears it).
class TripCalendar extends StatefulWidget {
  const TripCalendar({
    super.key,
    required this.start,
    required this.end,
    required this.spent,
    required this.selected,
    required this.onPick,
    this.allowance,
  });

  final DateTime start, end;

  /// Spending per date, keyed by [TripCalendar.key_].
  final Map<String, int> spent;

  /// What a trip date may spend (its carried-forward share), when there is a budget.
  final int? Function(DateTime day)? allowance;

  /// The day picked, if one is.
  final DateTime? selected;
  final void Function(DateTime? day) onPick;

  /// The key of a date in [spent].
  static String key_(DateTime d) => '${d.year}-${d.month}-${d.day}';

  @override
  State<TripCalendar> createState() => _TripCalendarState();
}

class _TripCalendarState extends State<TripCalendar> {
  late List<DateTime> months;
  int at = 0;

  static const _names = ['January', 'February', 'March', 'April', 'May', 'June', 'July', 'August',
    'September', 'October', 'November', 'December'];

  @override
  void initState() {
    super.initState();
    _months();
    // Open on the month of the picked day, else today's if the trip covers it, else the start.
    final now = DateTime.now();
    final open = widget.selected ?? now;
    final i = months.indexWhere((m) => m.year == open.year && m.month == open.month);
    at = i < 0 ? months.indexWhere((m) => m.year == widget.start.year && m.month == widget.start.month) : i;
    if (at < 0) at = 0;
  }

  @override
  void didUpdateWidget(TripCalendar old) {
    super.didUpdateWidget(old);
    _months();
    final s = widget.selected;
    if (s != null && s != old.selected) {
      final i = months.indexWhere((m) => m.year == s.year && m.month == s.month);
      if (i >= 0) at = i;
    }
    if (at >= months.length) at = months.length - 1;
  }

  void _months() {
    DateTime? first, last;
    for (final k in widget.spent.keys) {
      final p = k.split('-').map(int.parse).toList();
      final d = DateTime(p[0], p[1], p[2]);
      if (first == null || d.isBefore(first)) first = d;
      if (last == null || d.isAfter(last)) last = d;
    }
    months = calendarMonths(widget.start, widget.end, first: first, last: last);
  }

  bool _same(DateTime? a, DateTime b) => a != null && a.year == b.year && a.month == b.month && a.day == b.day;

  @override
  Widget build(BuildContext context) {
    final month = months[at];
    final s = DateTime(widget.start.year, widget.start.month, widget.start.day);
    final e = DateTime(widget.end.year, widget.end.month, widget.end.day);
    final now = DateTime.now();
    return Column(children: [
      Row(children: [
        IconButton(
          tooltip: 'Month before',
          onPressed: at == 0 ? null : () => setState(() => at--),
          icon: const Icon(Icons.chevron_left),
        ),
        Expanded(
          child: Text('${_names[month.month - 1]} ${month.year}', textAlign: TextAlign.center, style: numerals(16)),
        ),
        IconButton(
          tooltip: 'Month after',
          onPressed: at == months.length - 1 ? null : () => setState(() => at++),
          icon: const Icon(Icons.chevron_right),
        ),
      ]),
      Row(children: [
        for (final d in const ['M', 'T', 'W', 'T', 'F', 'S', 'S'])
          Expanded(
            child: Text(d, textAlign: TextAlign.center, style: const TextStyle(color: C.muted, fontSize: 12)),
          ),
      ]),
      const SizedBox(height: 4),
      for (final week in monthGrid(month))
        Row(children: [
          for (final day in week)
            Expanded(
              child: day == null ? const SizedBox(height: 52) : _cell(day, s, e, now),
            ),
        ]),
    ]);
  }

  Widget _cell(DateTime day, DateTime s, DateTime e, DateTime now) {
    final spent = widget.spent[TripCalendar.key_(day)] ?? 0;
    final inTrip = !day.isBefore(s) && !day.isAfter(e);
    final limit = inTrip ? widget.allowance?.call(day) : null;
    final over = limit != null && spent > limit;
    final picked = _same(widget.selected, day);
    final today = _same(now, day);
    final fg = picked ? Colors.white : C.ink;
    final amountColor = picked ? Colors.white : (over ? C.signal : C.muted);
    final label = '${shortDate(day)}: ${spent == 0 ? 'nothing spent' : rupees(spent)}'
        '${over ? ', over the day\'s share' : ''}${inTrip ? '' : ', outside the trip'}';
    return Semantics(
      button: true,
      selected: picked,
      label: label,
      excludeSemantics: true,
      child: Padding(
        padding: const EdgeInsets.all(2),
        child: Material(
          color: picked ? C.ink : (inTrip ? C.sky : Colors.transparent),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(8),
            side: today && !picked ? const BorderSide(color: C.blue, width: 1.5) : BorderSide.none,
          ),
          child: InkWell(
            borderRadius: BorderRadius.circular(8),
            onTap: () => widget.onPick(picked ? null : day),
            child: SizedBox(
              height: 48,
              child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
                Text('${day.day}', style: TextStyle(color: fg, fontWeight: inTrip ? FontWeight.w600 : FontWeight.w400)),
                if (spent > 0)
                  FittedBox(
                    child: Text(shortRupees(spent),
                        style: TextStyle(color: amountColor, fontSize: 11, fontWeight: over ? FontWeight.w700 : FontWeight.w500)),
                  ),
              ]),
            ),
          ),
        ),
      ),
    );
  }
}
