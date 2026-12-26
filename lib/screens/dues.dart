import 'package:flutter/material.dart';

import '../data.dart';
import '../money.dart';
import '../theme.dart';

class DuesScreen extends StatelessWidget {
  const DuesScreen(this.store, {super.key});
  final TripStore store;

  @override
  Widget build(BuildContext context) {
    final open = store.expenses.where((e) => TripStore.outstanding(e) > 0).toList()
      ..sort((a, b) => '${TripStore.dueOf(a)!['due_date'] ?? '9999'}'
          .compareTo('${TripStore.dueOf(b)!['due_date'] ?? '9999'}'));
    if (open.isEmpty) return const Center(child: Text('Nothing left to pay.'));
    return RefreshIndicator(
      onRefresh: store.load,
      child: ListView(children: [
        for (final e in open)
          ListTile(
            title: Text('${e['label']}: ${rupees(TripStore.outstanding(e))}'),
            subtitle: Text('Due ${TripStore.dueOf(e)!['due_date'] ?? 'date not set'} of ${rupees(e['amount_paise'])}'),
            trailing: TextButton(
              onPressed: () async {
                final owed = TripStore.outstanding(e);
                try {
                  await store.markDuePaid(e);
                  final op = store.lastChange;
                  if (op != null && context.mounted) {
                    toastUndo(context, '${e['label']}: ${rupees(owed)} marked paid.',
                        () => store.undo(op));
                  }
                } catch (err) {
                  if (context.mounted) toast(context, failMessage('Not updated', err));
                }
              },
              child: const Text('Mark paid'),
            ),
          ),
      ]),
    );
  }
}
