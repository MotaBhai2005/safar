import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../data.dart';
import '../money.dart';
import '../theme.dart';

/// Who is on the trip and who owes whom.
class GroupScreen extends StatelessWidget {
  const GroupScreen(this.store, {super.key});
  final TripStore store;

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
    final transfers = settleUp(store.memberBalances);
    return ListView(padding: const EdgeInsets.all(16), children: [
      Text('Who owes whom', style: numerals(18)),
      const SizedBox(height: 8),
      if (transfers.isEmpty) const Panel(child: Text('Everyone is settled.')),
      for (final t in transfers)
        Panel(
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Text('${store.memberName(t.from)} pays ${store.memberName(t.to)}'),
            Text(rupees(t.paise), style: numerals(24)),
            Row(mainAxisAlignment: MainAxisAlignment.end, children: [
              if (store.members.any((m) => m['id'] == t.to && m['upi_id'] != null))
                TextButton(
                  onPressed: () => _guard(context, () async {
                    final to = store.members.firstWhere((m) => m['id'] == t.to);
                    final ok = await launchUrl(upiLink(to['upi_id'], to['name'], t.paise, store.trip.name),
                        mode: LaunchMode.externalApplication);
                    if (!ok) throw StateError('no UPI app');
                  }),
                  child: const Text('Open UPI app'),
                ),
              FilledButton(
                  onPressed: () => _guard(context, () => store.addSettlement(t)),
                  child: const Text('Mark paid')),
            ]),
          ]),
        ),
      Text('People', style: numerals(18)),
      const SizedBox(height: 8),
      Wrap(spacing: 8, children: [for (final m in store.members) Chip(label: Text(m['name']))]),
      Align(alignment: Alignment.centerLeft,
          child: TextButton.icon(onPressed: () => _addPerson(context),
              icon: const Icon(Icons.person_add), label: const Text('Add person'))),
    ]);
  }
}
