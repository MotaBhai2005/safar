import 'package:flutter/material.dart';
import 'package:share_plus/share_plus.dart';

import '../data.dart';
import '../money.dart';
import '../theme.dart';
import 'categories.dart';
import 'charts.dart';
import 'group.dart' show editSplit;

/// Charts, all entries and export.
class MoneyScreen extends StatelessWidget {
  const MoneyScreen(this.store, {super.key});
  final TripStore store;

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
        confirmDismiss: (_) => showDialog<bool>(
          context: context,
          builder: (context) => AlertDialog(
            title: Text('Delete ${e['label']}?'),
            actions: [
              TextButton(onPressed: () => Navigator.pop(context), child: const Text('Keep')),
              FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('Delete')),
            ],
          ),
        ),
        onDismissed: (_) {
          final id = e['id'];
          store.expenses.removeWhere((x) => x['id'] == id);
          _guard(context, () => store.deleteExpense(id));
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

  /// Category, or with others on the trip, who paid and who shares it.
  Future<void> _change(BuildContext context, Json e) async {
    if (store.members.length < 2) return changeCategory(context, store, e);
    final pick = await showModalBottomSheet<String>(
      context: context,
      builder: (context) => SafeArea(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          ListTile(
            leading: const Icon(Icons.category_outlined),
            title: const Text('Change category'),
            onTap: () => Navigator.pop(context, 'category'),
          ),
          ListTile(
            leading: const Icon(Icons.group_outlined),
            title: const Text('Change who paid and who shares it'),
            onTap: () => Navigator.pop(context, 'split'),
          ),
        ]),
      ),
    );
    if (!context.mounted) return;
    if (pick == 'category') {
      await changeCategory(context, store, e);
    } else if (pick == 'split') {
      await editSplit(context, store, e);
    }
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
    final cats = categoryTotals(
        [for (final e in store.expenses) (e['category'] as String, e['amount_paise'] as int)], store.ownCategories);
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
                child: Text('${rupees(store.total)} across ${store.expenses.length} '
                    '${store.expenses.length == 1 ? 'entry' : 'entries'}', style: numerals(16)),
              ),
              OutlinedButton.icon(
                onPressed: () => _export(context),
                icon: const Icon(Icons.download, size: 18),
                label: const Text('Export CSV'),
              ),
            ]),
          ),
        if (store.expenses.isEmpty) const Padding(padding: EdgeInsets.all(24),
            child: Text('Log an expense in Chat to see where money goes.', textAlign: TextAlign.center))
        else ...[
          _heading('Where it went'),
          CategoryRing(cats, own: store.ownCategories),
          _heading('Spending so far'),
          SpendLine(curve, budget: store.trip.budget),
        ],
        Padding(padding: const EdgeInsets.only(top: 8), child: Text('Entries', style: numerals(22))),
        if (store.expenses.isNotEmpty)
          const Text('Tap an entry to change it. Swipe left to delete it.',
              style: TextStyle(color: C.muted, fontSize: 13)),
        for (final d in store.days) ...[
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
