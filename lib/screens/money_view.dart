import 'package:flutter/material.dart';
import 'package:share_plus/share_plus.dart';
import 'package:url_launcher/url_launcher.dart';

import '../data.dart';
import '../money.dart';
import '../theme.dart';

/// Dashboard, group split and export.
class MoneyScreen extends StatelessWidget {
  const MoneyScreen(this.store, {super.key});
  final TripStore store;

  Map<String, int> _sumBy(String field) {
    final out = <String, int>{};
    for (final e in store.expenses) {
      out[e[field]] = (out[e[field]] ?? 0) + (e['amount_paise'] as int);
    }
    return out;
  }

  Widget _bars(BuildContext context, String title, List<MapEntry<String, int>> data) {
    final max = data.fold(1, (m, e) => e.value > m ? e.value : m);
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Padding(padding: const EdgeInsets.only(top: 16, bottom: 4), child: Text(title, style: numerals(22))),
      for (final e in data)
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 3),
          child: Row(children: [
            SizedBox(width: 88, child: Text(e.key)),
            Expanded(child: Align(
              alignment: Alignment.centerLeft,
              child: FractionallySizedBox(widthFactor: e.value / max,
                  child: Container(height: 14, color: C.ink)),
            )),
            SizedBox(width: 80, child: Text(rupees(e.value), textAlign: TextAlign.end, style: numerals(17))),
          ]),
        ),
    ]);
  }

  Future<void> _guard(BuildContext context, Future<void> Function() action) async {
    try {
      await action();
    } catch (_) {
      if (context.mounted) toast(context, 'That did not work. Check your connection and try again.');
    }
  }

  Future<void> _addPerson(BuildContext context) async {
    final name = TextEditingController(), upi = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Add person'),
        content: Column(mainAxisSize: MainAxisSize.min, children: [
          TextField(controller: name, decoration: const InputDecoration(labelText: 'Name')),
          const SizedBox(height: 8),
          TextField(controller: upi, decoration: const InputDecoration(labelText: 'UPI ID (optional)')),
        ]),
        actions: [FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('Add person'))],
      ),
    );
    if (ok != true || name.text.trim().isEmpty || !context.mounted) return;
    await _guard(context, () => store.addMember(name.text.trim(), upi.text.trim()));
  }

  @override
  Widget build(BuildContext context) {
    final cats = _sumBy('category').entries.toList()..sort((a, b) => b.value - a.value);
    final days = _sumBy('spent_on').entries.toList()..sort((a, b) => a.key.compareTo(b.key));
    return RefreshIndicator(
      onRefresh: store.load,
      child: ListView(padding: const EdgeInsets.symmetric(horizontal: 16), children: [
        if (store.expenses.isEmpty) const Padding(padding: EdgeInsets.all(24),
            child: Text('Log an expense in Chat to see where money goes.', textAlign: TextAlign.center))
        else ...[
          _bars(context, 'By category', cats),
          _bars(context, 'By day', [for (final d in days) MapEntry(d.key.substring(5), d.value)]),
        ],
        Padding(padding: const EdgeInsets.only(top: 16), child: Text('Who owes whom', style: numerals(22))),
        for (final t in settleUp(store.memberBalances))
          ListTile(
            contentPadding: EdgeInsets.zero,
            title: Text('${store.memberName(t.from)} pays ${store.memberName(t.to)} ${rupees(t.paise)}'),
            trailing: Row(mainAxisSize: MainAxisSize.min, children: [
              if (store.members.any((m) => m['id'] == t.to && m['upi_id'] != null))
                IconButton(
                  tooltip: 'Open UPI app',
                  icon: const Icon(Icons.currency_rupee),
                  onPressed: () => _guard(context, () async {
                    final to = store.members.firstWhere((m) => m['id'] == t.to);
                    final ok = await launchUrl(upiLink(to['upi_id'], to['name'], t.paise, store.trip.name),
                        mode: LaunchMode.externalApplication);
                    if (!ok) throw StateError('no UPI app');
                  }),
                ),
              TextButton(onPressed: () => _guard(context, () => store.addSettlement(t)),
                  child: const Text('Mark paid')),
            ]),
          ),
        Text('People: ${store.members.map((m) => m['name']).join(', ')}'),
        Align(alignment: Alignment.centerLeft,
            child: TextButton(onPressed: () => _addPerson(context), child: const Text('Add person'))),
        Padding(padding: const EdgeInsets.only(top: 8), child: Text('Entries', style: numerals(22))),
        for (final e in store.expenses)
          Dismissible(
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
              title: Text(e['label']),
              subtitle: Text('${e['spent_on']}, paid by ${store.memberName(e['payer_id'])}'),
              trailing: Text(rupees(e['amount_paise']), style: numerals(18)),
            ),
          ),
        OutlinedButton(
          onPressed: () => _guard(context, () async {
            await Share.share(store.toCsv(), subject: '${store.trip.name} expenses');
          }),
          child: const Text('Export CSV'),
        ),
        const SizedBox(height: 24),
      ]),
    );
  }
}
