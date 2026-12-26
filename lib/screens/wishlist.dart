import 'package:flutter/material.dart';

import '../data.dart';
import '../money.dart';
import '../theme.dart';
import 'categories.dart';
import 'journey.dart' show parseAmount;

/// Things to buy or do on the trip. Typed in one line ("rafting 1500"); ticking one off can
/// record it as an expense.
class WishlistScreen extends StatefulWidget {
  const WishlistScreen(this.store, {super.key});
  final TripStore store;

  @override
  State<WishlistScreen> createState() => _WishlistState();
}

class _WishlistState extends State<WishlistScreen> {
  final input = TextEditingController();
  List<Json>? wishes;
  Object? error;
  bool showDone = false;

  TripStore get store => widget.store;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    input.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final list = await fetchWishes(store.trip.id);
      if (mounted) {
        setState(() {
          wishes = list;
          error = null;
        });
      }
    } catch (e) {
      if (mounted) setState(() => error = e);
    }
  }

  Future<void> _guard(String what, Future<void> Function() action) async {
    try {
      await action();
      await _load();
    } catch (e) {
      if (mounted) toast(context, failMessage(what, e));
    }
  }

  Future<void> _add() async {
    final text = input.text.trim();
    if (text.isEmpty) return;
    final w = parseWish(text);
    input.clear();
    await _guard('Not added', () => addWish(store.trip.id, w.label, w.paise));
  }

  /// Label, estimate and a note.
  Future<void> _edit(Json w) async {
    final label = TextEditingController(text: w['label']);
    final amount = TextEditingController(
        text: w['estimate_paise'] == null ? '' : ((w['estimate_paise'] as int) / 100).toStringAsFixed(0));
    final note = TextEditingController(text: w['note'] ?? '');
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Change wish'),
        content: SingleChildScrollView(
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            TextField(controller: label, maxLength: 80, decoration: const InputDecoration(labelText: 'What')),
            TextField(
              controller: amount,
              keyboardType: const TextInputType.numberWithOptions(decimal: true),
              decoration: const InputDecoration(labelText: 'About how much (optional)', prefixText: '₹'),
            ),
            TextField(controller: note, maxLength: 200, maxLines: 3, minLines: 1,
                decoration: const InputDecoration(labelText: 'Note (optional)', hintText: 'Where, who said it was good')),
          ]),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('Save')),
        ],
      ),
    );
    if (ok != true || label.text.trim().isEmpty) return;
    await _guard('Not changed', () => updateWish(w['id'], {
          'label': label.text.trim(),
          'estimate_paise': parseAmount(amount.text),
          'note': note.text.trim().isEmpty ? null : note.text.trim(),
        }));
  }

  /// Ticking a wish: record what it cost as an expense, or just tick it (a free thing to do).
  Future<void> _tick(Json w) async {
    final amount = TextEditingController(
        text: w['estimate_paise'] == null ? '' : ((w['estimate_paise'] as int) / 100).toStringAsFixed(0));
    var category = 'shopping';
    final choice = await showDialog<String>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, set) => AlertDialog(
          title: Text('Done: ${w['label']}'),
          content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            const Text('What did it cost? It is saved as today\'s expense.'),
            TextField(
              controller: amount,
              autofocus: true,
              keyboardType: const TextInputType.numberWithOptions(decimal: true),
              decoration: const InputDecoration(prefixText: '₹', hintText: 'Amount'),
              onChanged: (_) => set(() {}),
            ),
            const SizedBox(height: 8),
            ActionChip(
              avatar: Icon(categoryStyle(category).$1, size: 18),
              label: Text(category),
              onPressed: () async {
                final n = await pickCategory(context, store, w['label'], category);
                if (n != null) set(() => category = n);
              },
            ),
          ]),
          actions: [
            TextButton(onPressed: () => Navigator.pop(context, 'tick'), child: const Text('Just tick it')),
            FilledButton(
              onPressed: parseAmount(amount.text) == null ? null : () => Navigator.pop(context, 'buy'),
              child: Text(parseAmount(amount.text) == null ? 'Record expense' : 'Record ${rupees(parseAmount(amount.text)!)}'),
            ),
          ],
        ),
      ),
    );
    if (choice == 'tick') await _guard('Not ticked', () => updateWish(w['id'], {'done': true}));
    if (choice == 'buy') {
      final paise = parseAmount(amount.text)!;
      String? expense;
      await _guard('Not recorded', () async => expense = await buyWish(store, w, paise, category));
      if (expense != null && mounted) {
        toastUndo(context, '${w['label']}: ${rupees(paise)} added to today\'s spending.', () => _guard('Not undone',
            () => untickWish(store, {...w, 'expense_id': expense}, deleteExpense: true)));
      }
    }
  }

  Future<void> _untick(Json w) async {
    final expense = store.expenses.where((e) => e['id'] == w['expense_id']).firstOrNull;
    var drop = false;
    if (expense != null) {
      final pick = await showDialog<String>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text('Not done: ${w['label']}?'),
          content: Text('It was recorded as ${rupees(expense['amount_paise'])} of spending.'),
          actions: [
            TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
            TextButton(onPressed: () => Navigator.pop(context, 'keep'), child: const Text('Keep the spending')),
            FilledButton(onPressed: () => Navigator.pop(context, 'drop'), child: const Text('Remove the spending too')),
          ],
        ),
      );
      if (pick == null) return;
      drop = pick == 'drop';
    }
    await _guard('Not changed', () => untickWish(store, w, deleteExpense: drop));
  }

  Widget _row(Json w) {
    final done = w['done'] == true;
    final expense = store.expenses.where((e) => e['id'] == w['expense_id']).firstOrNull;
    final sub = [
      if (done && expense != null) 'Spent ${rupees(expense['amount_paise'])}'
      else if (w['estimate_paise'] != null) 'About ${rupees(w['estimate_paise'])}',
      if (w['note'] != null) w['note'] as String,
    ];
    return Dismissible(
      key: ValueKey(w['id']),
      direction: DismissDirection.endToStart,
      background: Container(
        alignment: Alignment.centerRight,
        padding: const EdgeInsets.only(right: 20),
        color: C.signalSoft,
        child: const Icon(Icons.delete_outline, color: C.signal),
      ),
      onDismissed: (_) {
        setState(() => wishes!.removeWhere((x) => x['id'] == w['id']));
        _guard('Not deleted', () => deleteWish(w['id']));
      },
      child: ListTile(
        contentPadding: const EdgeInsets.symmetric(horizontal: 8),
        leading: Checkbox(value: done, onChanged: (_) => done ? _untick(w) : _tick(w)),
        title: Text(w['label'],
            style: TextStyle(
                decoration: done ? TextDecoration.lineThrough : null, color: done ? C.muted : C.ink)),
        subtitle: sub.isEmpty ? null : Text(sub.join(', '), style: const TextStyle(color: C.muted)),
        onTap: () => _edit(w),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final all = wishes ?? const <Json>[];
    final open = [for (final w in all) if (w['done'] != true) w];
    final done = [for (final w in all) if (w['done'] == true) w];
    final estimate = open.fold<int>(0, (a, w) => a + ((w['estimate_paise'] as int?) ?? 0));
    final left = store.trip.budget - store.total;
    return Scaffold(
      appBar: AppBar(
        title: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text('Wishlist', style: numerals(20)),
          Text('Things to buy or do on ${store.trip.name}', style: const TextStyle(fontSize: 13, color: C.muted)),
        ]),
      ),
      body: Column(children: [
        Expanded(
          child: wishes == null
              ? Center(
                  child: error == null
                      ? const CircularProgressIndicator()
                      : Column(mainAxisSize: MainAxisSize.min, children: [
                          Text(failMessage('Wishlist not loaded', error!), textAlign: TextAlign.center),
                          TextButton(onPressed: _load, child: const Text('Try again')),
                        ]),
                )
              : RefreshIndicator(
                  onRefresh: _load,
                  child: ListView(padding: const EdgeInsets.fromLTRB(8, 8, 8, 16), children: [
                    if (estimate > 0)
                      Padding(
                        padding: const EdgeInsets.fromLTRB(8, 0, 8, 8),
                        child: Panel(
                          child: Row(children: [
                            Expanded(
                              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                                const Text('Still to do', style: TextStyle(color: C.muted)),
                                Text('About ${rupees(estimate)}', style: numerals(22)),
                              ]),
                            ),
                            if (store.trip.budget > 0)
                              Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
                                const Text('Left in budget', style: TextStyle(color: C.muted)),
                                Text(rupees(left < 0 ? 0 : left),
                                    style: numerals(22, color: left < estimate ? C.signal : C.clear)),
                              ]),
                          ]),
                        ),
                      ),
                    if (all.isEmpty)
                      const Padding(
                        padding: EdgeInsets.all(24),
                        child: Text('Add what you want to buy or do here, like "rafting 1500" or "try the peda". '
                            'Tick it off when it is done, and it can go straight into your spending.',
                            textAlign: TextAlign.center, style: TextStyle(color: C.muted)),
                      ),
                    for (final w in open) _row(w),
                    if (done.isNotEmpty) ...[
                      TextButton.icon(
                        onPressed: () => setState(() => showDone = !showDone),
                        icon: Icon(showDone ? Icons.expand_less : Icons.expand_more),
                        label: Text('Done (${done.length})'),
                      ),
                      if (showDone) for (final w in done) _row(w),
                    ],
                  ]),
                ),
        ),
        SafeArea(
          top: false,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(12, 4, 8, 8),
            child: Row(children: [
              Expanded(
                child: TextField(
                  controller: input,
                  textCapitalization: TextCapitalization.sentences,
                  maxLength: 100,
                  decoration: const InputDecoration(hintText: 'Add a wish, like "rafting 1500"', counterText: ''),
                  onSubmitted: (_) => _add(),
                ),
              ),
              const SizedBox(width: 8),
              IconButton.filled(tooltip: 'Add to wishlist', onPressed: _add, icon: const Icon(Icons.add)),
            ]),
          ),
        ),
      ]),
    );
  }
}
