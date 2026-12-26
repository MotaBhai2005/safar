import 'package:flutter/material.dart';
import 'package:share_plus/share_plus.dart';

import '../data.dart';
import '../money.dart';
import '../theme.dart';
import 'calendar.dart';
import 'categories.dart';
import 'charts.dart';
import 'group.dart' show editSplit;
import 'journey.dart' show parseAmount;

/// Charts, all entries and export, with filters that combine.
class MoneyScreen extends StatefulWidget {
  const MoneyScreen(this.store, {super.key});
  final TripStore store;

  @override
  State<MoneyScreen> createState() => _MoneyState();
}

class _MoneyState extends State<MoneyScreen> {
  TripStore get store => widget.store;
  SpendFilter filter = const SpendFilter();

  String _cap(String s) => s.isEmpty ? s : '${s[0].toUpperCase()}${s.substring(1)}';

  Future<void> _pickDates() async {
    final t = store.trip;
    final range = await showDateRangePicker(
      context: context,
      firstDate: t.start.subtract(const Duration(days: 366)),
      lastDate: t.end.add(const Duration(days: 366)),
      initialDateRange: filter.from == null ? DateTimeRange(start: t.start, end: t.end)
          : DateTimeRange(start: filter.from!, end: filter.to ?? filter.from!),
      helpText: 'Show spending from',
      saveText: 'Show these days',
    );
    if (range != null) setState(() => filter = filter.copyWith(from: range.start, to: range.end));
  }

  Future<void> _pickCategories() async {
    final chosen = {...filter.categories};
    final used = {for (final e in store.expenses) e['category'] as String};
    final all = [...chartCategories, ...store.ownCategories].where(used.contains).toList();
    final ok = await showModalBottomSheet<bool>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, set) => SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 20, 16, 16),
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('Show categories', style: numerals(20)),
              const Text('Pick one or more. None picked shows them all.', style: TextStyle(color: C.muted)),
              const SizedBox(height: 12),
              Wrap(spacing: 8, runSpacing: 8, children: [
                for (final c in all)
                  FilterChip(
                    avatar: Icon(categoryStyle(c).$1, size: 18),
                    label: Text(_cap(c)),
                    selected: chosen.contains(c),
                    onSelected: (on) => set(() => on ? chosen.add(c) : chosen.remove(c)),
                  ),
              ]),
              const SizedBox(height: 12),
              Row(mainAxisAlignment: MainAxisAlignment.end, children: [
                TextButton(onPressed: () => set(chosen.clear), child: const Text('Clear')),
                FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('Show')),
              ]),
            ]),
          ),
        ),
      ),
    );
    if (ok == true) setState(() => filter = filter.copyWith(categories: chosen));
  }

  Widget _filters() {
    final dates = filter.from == null
        ? 'All days'
        : filter.to == null || isoDay(filter.to!) == isoDay(filter.from!)
            ? shortDate(filter.from!)
            : '${shortDate(filter.from!)} to ${shortDate(filter.to!)}';
    final cats = filter.categories.isEmpty
        ? 'All categories'
        : filter.categories.length == 1
            ? _cap(filter.categories.first)
            : '${filter.categories.length} categories';
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      padding: const EdgeInsets.only(top: 12),
      child: Row(children: [
        InputChip(
          avatar: const Icon(Icons.date_range, size: 18),
          label: Text(dates),
          selected: filter.from != null,
          showCheckmark: false,
          onPressed: _pickDates,
          onDeleted: filter.from == null ? null : () => setState(() => filter = filter.copyWith(clearDates: true)),
        ),
        const SizedBox(width: 8),
        InputChip(
          avatar: const Icon(Icons.category_outlined, size: 18),
          label: Text(cats),
          selected: filter.categories.isNotEmpty,
          showCheckmark: false,
          onPressed: _pickCategories,
          onDeleted: filter.categories.isEmpty ? null : () => setState(() => filter = filter.copyWith(categories: {})),
        ),
        const SizedBox(width: 8),
        if (store.totalBefore > 0)
          FilterChip(
            label: const Text('Leave out before the trip'),
            selected: filter.skipBefore,
            onSelected: (on) => setState(() => filter = filter.copyWith(skipBefore: on)),
          ),
      ]),
    );
  }

  /// The one day picked, when the date filter is a single day.
  DateTime? get _oneDay {
    final f = filter.from, t = filter.to;
    if (f == null || t == null) return null;
    return f.year == t.year && f.month == t.month && f.day == t.day ? f : null;
  }

  void _pickDay(DateTime? d) => setState(() =>
      filter = d == null ? filter.copyWith(clearDates: true) : filter.copyWith(from: d, to: d));

  Widget _calendar() {
    final spent = <String, int>{};
    for (final e in store.expenses) {
      final k = TripCalendar.key_(DateTime.parse(e['spent_on']));
      spent[k] = (spent[k] ?? 0) + (e['amount_paise'] as int);
    }
    final rolling = store.trip.budget > 0 ? store.rollingBudget : null;
    return Panel(
      child: TripCalendar(
        start: store.trip.start,
        end: store.trip.end,
        spent: spent,
        selected: _oneDay,
        onPick: _pickDay,
        allowance: rolling == null
            ? null
            : (day) {
                final n = tripDay(day, store.trip.start, store.trip.end).order;
                return n >= 1 && n <= rolling.length ? rolling[n - 1] : null;
              },
      ),
    );
  }

  /// "‹ 27 Dec ›": steps to the day before or after that has spending.
  Widget _dayStepper(DateTime day) {
    final days = [
      for (final e in store.expenses)
        if (filter.copyWith(clearDates: true).shows(DateTime.parse(e['spent_on']), e['category'], store.trip.start))
          DateTime.parse(e['spent_on']),
    ];
    final back = stepDay(day, -1, days), on = stepDay(day, 1, days);
    DateTime local(DateTime d) => DateTime(d.year, d.month, d.day);
    final n = tripDay(day, store.trip.start, store.trip.end);
    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: Row(children: [
        IconButton.outlined(
          tooltip: back == null ? 'No earlier day with spending' : 'Back to ${shortDate(back)}',
          onPressed: back == null ? null : () => _pickDay(local(back)),
          icon: const Icon(Icons.chevron_left),
        ),
        Expanded(
          child: Text('${shortDate(day)}  ·  ${n.label.split(',').first}',
              textAlign: TextAlign.center, style: numerals(16)),
        ),
        IconButton.outlined(
          tooltip: on == null ? 'No later day with spending' : 'On to ${shortDate(on)}',
          onPressed: on == null ? null : () => _pickDay(local(on)),
          icon: const Icon(Icons.chevron_right),
        ),
      ]),
    );
  }

  Widget _heading(String text) =>
      Padding(padding: const EdgeInsets.only(top: 20, bottom: 8), child: Text(text, style: numerals(22)));

  /// Shares the trip's expenses as a .csv file that opens in Sheets or Excel.
  Future<void> _export(BuildContext context) => _guard(context, () async {
        final f = await store.csvFile();
        await SharePlus.instance.share(ShareParams(
          files: [XFile(f.path, mimeType: 'text/csv')],
          subject: '${store.trip.name} expenses',
        ));
      });

  Widget _entry(BuildContext context, Json e, {required bool showDate}) => Dismissible(
        key: ValueKey(e['id']),
        direction: DismissDirection.endToStart,
        background: Container(
          alignment: Alignment.centerRight,
          padding: const EdgeInsets.only(right: 20),
          color: C.signalSoft,
          child: const Icon(Icons.delete_outline, color: C.signal, semanticLabel: 'Delete'),
        ),
        // Deleted at once with Undo; the server delete waits until the Undo bar has gone.
        onDismissed: (_) {
          final id = e['id'];
          setState(() => store.expenses.removeWhere((x) => x['id'] == id));
          final s = store;
          toastUndo(context, '${e['label']} deleted.', s.load, onClosed: () async {
            try {
              await s.deleteExpense(id);
            } catch (err) {
              debugPrint('delete failed: $err');
              await s.load(); // it comes back, rather than seeming gone
            }
          });
        },
        child: ListTile(
          contentPadding: EdgeInsets.zero,
          onTap: () => _change(context, e),
          title: Text(e['label']),
          subtitle: Text([
            if (showDate) shortDate(DateTime.parse(e['spent_on'])),
            e['category'],
            'paid by ${store.memberName(e['payer_id'])}',
            if (((e['splits'] as List?) ?? const []).isNotEmpty) 'shared by ${(e['splits'] as List).length}',
          ].join(', ')),
          trailing: Text(rupees(e['amount_paise']), style: numerals(18)),
        ),
      );

  /// Amount and name, category, or with others on the trip, who paid and who shares it.
  Future<void> _change(BuildContext context, Json e) async {
    final pick = await showModalBottomSheet<String>(
      context: context,
      builder: (context) => SafeArea(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          ListTile(
            leading: const Icon(Icons.edit_outlined),
            title: const Text('Change amount or name'),
            onTap: () => Navigator.pop(context, 'amount'),
          ),
          ListTile(
            leading: const Icon(Icons.category_outlined),
            title: const Text('Change category'),
            onTap: () => Navigator.pop(context, 'category'),
          ),
          if (((e['splits'] as List?) ?? const []).isNotEmpty)
            ListTile(
              leading: const Icon(Icons.person_outline),
              title: const Text('Not shared: make it the payer\'s own'),
              onTap: () => Navigator.pop(context, 'unshare'),
            ),
          if (store.members.length > 1)
            ListTile(
              leading: const Icon(Icons.group_outlined),
              title: const Text('Change who paid and who shares it'),
              onTap: () => Navigator.pop(context, 'split'),
            ),
        ]),
      ),
    );
    if (!context.mounted) return;
    if (pick == 'unshare') {
      try {
        await store.setSplits({e['id'] as String: <String>[]});
        final op = store.lastChange;
        if (op != null && context.mounted) toastUndo(context, '${e['label']} is no longer shared.', () => store.undo(op));
      } catch (err) {
        if (context.mounted) toast(context, failMessage('Not changed', err));
      }
    } else if (pick == 'amount') {
      await _editAmount(context, e);
    } else if (pick == 'category') {
      await changeCategory(context, store, e);
    } else if (pick == 'split') {
      await editSplit(context, store, e);
    }
  }

  /// Changes an entry's name and amount by hand. With a due still open, also what is paid so
  /// far; paying it all closes the due.
  Future<void> _editAmount(BuildContext context, Json e) async {
    final open = TripStore.outstanding(e) > 0;
    final amountNow = e['amount_paise'] as int;
    final paidNow = open ? TripStore.dueOf(e)!['advance_paise'] as int : amountNow;
    String plain(int p) => p % 100 == 0 ? '${p ~/ 100}' : (p / 100).toStringAsFixed(2);
    final label = TextEditingController(text: e['label']);
    final amount = TextEditingController(text: plain(amountNow));
    final paid = TextEditingController(text: plain(paidNow));
    String? error;
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, set) => AlertDialog(
          title: const Text('Change entry'),
          content: Column(mainAxisSize: MainAxisSize.min, children: [
            TextField(
              controller: label,
              maxLength: 80,
              textCapitalization: TextCapitalization.sentences,
              decoration: const InputDecoration(labelText: 'Name'),
            ),
            TextField(
              controller: amount,
              autofocus: true,
              keyboardType: const TextInputType.numberWithOptions(decimal: true),
              decoration: const InputDecoration(labelText: 'Amount', prefixText: '₹ '),
            ),
            if (open)
              TextField(
                controller: paid,
                keyboardType: const TextInputType.numberWithOptions(decimal: true),
                decoration: const InputDecoration(labelText: 'Paid so far', prefixText: '₹ ',
                    helperText: 'The rest stays due. Paying it all clears the due.'),
              ),
            if (error != null)
              Padding(
                padding: const EdgeInsets.only(top: 12),
                child: Text(error!, style: const TextStyle(color: C.signal)),
              ),
          ]),
          actions: [
            TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
            FilledButton(
              onPressed: () {
                final a = parseAmount(amount.text);
                final p = open ? _paidAmount(paid.text) : a;
                if (label.text.trim().isEmpty) return set(() => error = 'Give it a name.');
                if (a == null) return set(() => error = 'Enter an amount above zero.');
                if (p == null || p > a) return set(() => error = 'Paid so far can be 0 up to the amount.');
                Navigator.pop(context, true);
              },
              child: const Text('Save changes'),
            ),
          ],
        ),
      ),
    );
    if (ok != true || !context.mounted) return;
    final a = parseAmount(amount.text)!;
    final p = open ? _paidAmount(paid.text)! : a;
    final name = label.text.trim();
    if (a == amountNow && p == paidNow && name == e['label']) return;
    try {
      final sent = await store.editExpense(e, name, a, p);
      if (context.mounted) {
        toast(context, sent ? '$name is now ${rupees(a)}.' : '$name changed on the phone. It is sent when you are online.');
      }
    } catch (err) {
      if (context.mounted) toast(context, failMessage('Not changed', err));
    }
  }

  /// Paid so far: zero is allowed.
  static int? _paidAmount(String s) {
    final t = s.replaceAll(',', '').trim();
    if (t.isEmpty) return 0;
    final v = double.tryParse(t);
    return v == null || v < 0 || v > 10000000 ? null : (v * 100).round();
  }

  /// A group heading: what part of the trip, and what it came to.
  Widget _group(String label, int total, {String? note, int? planned}) => Padding(
        padding: const EdgeInsets.only(top: 16, bottom: 2),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            Expanded(child: Text(label, style: numerals(16))),
            Text(planned == null ? rupees(total) : '${rupees(total)} of ${rupees(planned)}', style: numerals(16)),
          ]),
          if (note != null) Text(note, style: const TextStyle(color: C.muted, fontSize: 13)),
          const Divider(height: 10),
        ]),
      );

  Future<void> _guard(BuildContext context, Future<void> Function() action) async {
    try {
      await action();
    } catch (e) {
      if (context.mounted) toast(context, failMessage('That did not work', e));
    }
  }

  @override
  Widget build(BuildContext context) {
    final shown = [
      for (final e in store.expenses)
        if (filter.shows(DateTime.parse(e['spent_on']), e['category'], store.trip.start)) e,
    ];
    final shownTotal = shown.fold<int>(0, (a, e) => a + (e['amount_paise'] as int));
    final cats = categoryTotals(
        [for (final e in shown) (e['category'] as String, e['amount_paise'] as int)], store.ownCategories);
    final curve = spendCurve(
      [for (final e in store.expenses) (DateTime.parse(e['spent_on']), e['amount_paise'] as int)],
      store.trip.start, store.trip.end, store.trip.budget, DateTime.now(),
      plans: store.plans,
    );
    return RefreshIndicator(
      onRefresh: store.load,
      child: ListView(padding: const EdgeInsets.symmetric(horizontal: 16), children: [
        if (store.expenses.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 12),
            child: Row(children: [
              Expanded(
                child: Text('${rupees(shownTotal)} across ${shown.length} '
                    '${shown.length == 1 ? 'entry' : 'entries'}'
                    '${filter.active ? ' of ${store.expenses.length}' : ''}', style: numerals(16)),
              ),
              OutlinedButton.icon(
                onPressed: () => _export(context),
                icon: const Icon(Icons.download, size: 18),
                label: const Text('Export CSV'),
              ),
            ]),
          ),
        if (store.expenses.isNotEmpty) ...[
          _filters(),
          _heading('Calendar'),
          const Text('Tap a day to see only its spending. Red is over the day\'s share.',
              style: TextStyle(color: C.muted, fontSize: 13)),
          const SizedBox(height: 8),
          _calendar(),
          if (_oneDay != null) _dayStepper(_oneDay!),
        ],
        if (store.expenses.isEmpty) const Padding(padding: EdgeInsets.all(24),
            child: Text('Log an expense in Chat to see where money goes.', textAlign: TextAlign.center))
        else if (shown.isEmpty)
          Padding(
            padding: const EdgeInsets.all(24),
            child: Column(children: [
              const Text('Nothing matches these filters.', textAlign: TextAlign.center),
              TextButton(onPressed: () => setState(() => filter = const SpendFilter()), child: const Text('Clear filters')),
            ]),
          )
        else ...[
          _heading('Where it went'),
          CategoryRing(cats, own: store.ownCategories),
          _heading('Spending so far'),
          // The line is measured against the whole budget, so it always shows all spending.
          if (filter.active)
            const Text('Shows all spending, not just the filtered entries.', style: TextStyle(color: C.muted, fontSize: 13)),
          SpendLine(curve, budget: store.trip.budget),
        ],
        Padding(padding: const EdgeInsets.only(top: 8), child: Text('Entries', style: numerals(22))),
        if (store.expenses.isNotEmpty)
          const Text('Tap an entry to change it. Swipe left to delete it.',
              style: TextStyle(color: C.muted, fontSize: 13)),
        for (final d in store.daysOf(shown)) ...[
          () {
            final n = d.label.startsWith('Day ') ? int.tryParse(d.label.split(RegExp(r'[ ,]'))[1]) : null;
            final plan = n == null ? null : store.plans[n];
            return _group(d.label, d.total,
                planned: n == null || store.trip.budget == 0 ? null : store.rollingBudget[n - 1],
                note: d.label == 'Before the trip'
                    ? 'Bought ahead of the trip. Counts against the budget.'
                    : (plan == null || plan.note.isEmpty ? null : plan.note));
          }(),
          // Day headings carry the date, so only before and after the trip show it per entry.
          for (final e in d.items) _entry(context, e, showDate: !d.label.startsWith('Day')),
        ],
        const SizedBox(height: 24),
      ]),
    );
  }
}
