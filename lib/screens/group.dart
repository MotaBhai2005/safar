import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../data.dart';
import '../money.dart';
import '../theme.dart';
import 'journey.dart' show parseAmount;

/// Who is on the trip, money between them, and who owes whom. Every figure here comes from
/// what was recorded: expenses with a split, and money given, owed or paid back.
class GroupScreen extends StatelessWidget {
  const GroupScreen(this.store, {super.key});
  final TripStore store;

  Future<void> _guard(BuildContext context, Future<void> Function() action) async {
    try {
      await action();
    } catch (e) {
      if (context.mounted) toast(context, failMessage('That did not work', e));
    }
  }

  /// Records a suggested payment as made, with Undo.
  Future<void> _markPaid(BuildContext context, Transfer t) async {
    final before = store.lastChange;
    await _guard(context, () => store.addSettlement(t));
    final op = store.lastChange;
    if (op == null || identical(op, before) || !context.mounted) return;
    toastUndo(context, '${store.memberName(t.from)} paid ${store.memberName(t.to)} ${rupees(t.paise)}.',
        () => store.undo(op));
  }

  /// Opens a UPI app with the payment filled in; on coming back, asks whether it went through
  /// and marks it paid, so the payment is never left unrecorded.
  Future<void> _payByUpi(BuildContext context, Transfer t) async {
    final to = store.members.firstWhere((m) => m['id'] == t.to);
    bool opened;
    try {
      opened = await launchUrl(upiLink(to['upi_id'], to['name'], t.paise, store.trip.name),
          mode: LaunchMode.externalApplication);
    } catch (_) {
      opened = false;
    }
    if (!context.mounted) return;
    if (!opened) return toast(context, 'No UPI app found. Pay another way, then tap Mark paid.');
    final paid = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('Did ${rupees(t.paise)} go to ${to['name']}?'),
        content: const Text('Only if the UPI app said the payment was successful.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: const Text('Not yet')),
          FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('Yes, mark paid')),
        ],
      ),
    );
    if (paid == true && context.mounted) await _markPaid(context, t);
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

  /// "Kiran gave Me ₹500" or "Kiran owes Me ₹300", typed by hand.
  Future<void> _recordMoney(BuildContext context) async {
    final ids = [for (final m in store.members) m['id'] as String];
    final me = store.members.firstWhere((m) => m['user_id'] != null, orElse: () => store.members.first)['id'] as String;
    var kind = 'gave';
    var from = me, to = ids.firstWhere((id) => id != me);
    final amount = TextEditingController(), note = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, set) {
          DropdownButtonFormField<String> who(String label, String value, void Function(String) pick) =>
              DropdownButtonFormField<String>(
                initialValue: value,
                decoration: InputDecoration(labelText: label),
                items: [for (final id in ids) DropdownMenuItem(value: id, child: Text(store.memberName(id)))],
                onChanged: (v) => set(() => pick(v!)),
              );
          final valid = from != to && parseAmount(amount.text) != null;
          return AlertDialog(
            title: const Text('Record money'),
            content: SingleChildScrollView(
              child: Column(mainAxisSize: MainAxisSize.min, children: [
                SegmentedButton<String>(
                  segments: const [
                    ButtonSegment(value: 'gave', label: Text('Gave money')),
                    ButtonSegment(value: 'owes', label: Text('Owes money')),
                  ],
                  selected: {kind},
                  onSelectionChanged: (s) => set(() => kind = s.first),
                ),
                const SizedBox(height: 8),
                // "owes" reads borrower first, so the fields swap places, not meaning.
                if (kind == 'gave') ...[
                  who('Who gave it', from, (v) => from = v),
                  who('To whom', to, (v) => to = v),
                ] else ...[
                  who('Who owes', to, (v) => to = v),
                  who('Owes whom', from, (v) => from = v),
                ],
                TextField(
                  controller: amount,
                  keyboardType: const TextInputType.numberWithOptions(decimal: true),
                  decoration: const InputDecoration(labelText: 'Amount', prefixText: '₹'),
                  onChanged: (_) => set(() {}),
                ),
                TextField(
                  controller: note,
                  maxLength: 80,
                  decoration: const InputDecoration(labelText: 'What for (optional)'),
                ),
                if (from == to) const Text('Pick two different people.', style: TextStyle(color: C.signal)),
              ]),
            ),
            actions: [
              TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Cancel')),
              FilledButton(onPressed: valid ? () => Navigator.pop(context, true) : null, child: const Text('Save')),
            ],
          );
        },
      ),
    );
    if (ok != true || !context.mounted) return;
    final before = store.lastChange;
    await _guard(context, () => store.addMoney(kind, from, to, parseAmount(amount.text)!, note.text));
    final op = store.lastChange;
    if (op != null && !identical(op, before) && context.mounted) {
      toastUndo(context, 'Recorded ${rupees(op['paise'])}.', () => store.undo(op));
    }
  }

  String _describe(Json s) => moneyLine(s, store.memberName);

  @override
  Widget build(BuildContext context) {
    final transfers = settleUp(store.memberBalances);
    final sharedCount = store.expenses.where((e) => ((e['splits'] as List?) ?? const []).isNotEmpty).length;
    final money = [...store.settlements]..sort((a, b) => '${b['paid_on']}'.compareTo('${a['paid_on']}'));
    return ListView(padding: const EdgeInsets.all(16), children: [
      Text('Who owes whom', style: numerals(18)),
      const Text('Only from expenses with a split and money recorded below.',
          style: TextStyle(color: C.muted, fontSize: 13)),
      const SizedBox(height: 8),
      if (transfers.isEmpty) const Panel(child: Text('Everyone is settled.')),
      if (sharedCount > 0)
        Align(
          alignment: Alignment.centerLeft,
          child: TextButton.icon(
            onPressed: () => Navigator.push(context, MaterialPageRoute(builder: (_) => SharedReview(store))),
            icon: const Icon(Icons.call_split),
            label: Text('Wrong? Check the $sharedCount shared ${sharedCount == 1 ? 'expense' : 'expenses'}'),
          ),
        ),
      for (final t in transfers)
        Panel(
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Text('${store.memberName(t.from)} pays ${store.memberName(t.to)}'),
            Text(rupees(t.paise), style: numerals(24)),
            Row(mainAxisAlignment: MainAxisAlignment.end, children: [
              if (store.members.any((m) => m['id'] == t.to && m['upi_id'] != null))
                TextButton(
                  onPressed: () => _payByUpi(context, t),
                  child: const Text('Pay by UPI'),
                ),
              FilledButton(onPressed: () => _markPaid(context, t), child: const Text('Mark paid')),
            ]),
          ]),
        ),
      const SizedBox(height: 16),
      Row(children: [
        Expanded(child: Text('Money between people', style: numerals(18))),
        if (store.members.length > 1)
          TextButton.icon(
            onPressed: () => _recordMoney(context),
            icon: const Icon(Icons.add),
            label: const Text('Record money'),
          ),
      ]),
      if (store.members.length < 2)
        const Text('Add a person first.', style: TextStyle(color: C.muted))
      else if (money.isEmpty)
        const Text('Nothing recorded yet.', style: TextStyle(color: C.muted)),
      for (final s in money)
        ListTile(
          contentPadding: EdgeInsets.zero,
          title: Text(_describe(s)),
          subtitle: Text(s['pending'] == true
              ? '${shortDate(DateTime.parse(s['paid_on']))} · waiting to send'
              : shortDate(DateTime.parse(s['paid_on']))),
          trailing: Row(mainAxisSize: MainAxisSize.min, children: [
            Text(rupees(s['amount_paise']), style: numerals(16)),
            IconButton(
              tooltip: 'Delete',
              icon: const Icon(Icons.delete_outline),
              onPressed: () async {
                final ok = await showDialog<bool>(
                  context: context,
                  builder: (context) => AlertDialog(
                    title: Text('Delete "${_describe(s)}"?'),
                    actions: [
                      TextButton(onPressed: () => Navigator.pop(context), child: const Text('Keep')),
                      FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('Delete')),
                    ],
                  ),
                );
                if (ok == true && context.mounted) await _guard(context, () => store.deleteMoney(s['id']));
              },
            ),
          ]),
        ),
      const SizedBox(height: 16),
      Text('People', style: numerals(18)),
      const SizedBox(height: 8),
      Wrap(spacing: 8, children: [for (final m in store.members) Chip(label: Text(m['name']))]),
      Align(alignment: Alignment.centerLeft,
          child: TextButton.icon(onPressed: () => _addPerson(context),
              icon: const Icon(Icons.person_add), label: const Text('Add person'))),
    ]);
  }
}

/// Who paid [expense] and who shares it equally. Sharing with nobody makes it the payer's own.
Future<void> editSplit(BuildContext context, TripStore store, Json expense) async {
  var payer = expense['payer_id'] as String;
  final shares = {for (final s in (expense['splits'] as List?) ?? const []) s['member_id'] as String};
  final ok = await showModalBottomSheet<bool>(
    context: context,
    isScrollControlled: true,
    builder: (context) => StatefulBuilder(
      builder: (context, set) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 20, 16, 16),
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('${expense['label']}, ${rupees(expense['amount_paise'])}', style: numerals(20)),
            const SizedBox(height: 12),
            const Text('Who paid'),
            Wrap(spacing: 8, children: [
              for (final m in store.members)
                ChoiceChip(
                  label: Text(m['name']),
                  selected: payer == m['id'],
                  onSelected: (_) => set(() => payer = m['id']),
                ),
            ]),
            const SizedBox(height: 12),
            const Text('Who shares it'),
            Wrap(spacing: 8, children: [
              for (final m in store.members)
                FilterChip(
                  label: Text(m['name']),
                  selected: shares.contains(m['id']),
                  onSelected: (on) => set(() => on ? shares.add(m['id']) : shares.remove(m['id'])),
                ),
            ]),
            const SizedBox(height: 8),
            Text(
              shares.isEmpty
                  ? 'Nobody shares it, so nobody owes anything for it.'
                  : 'About ${rupees((expense['amount_paise'] as int) ~/ shares.length)} each.',
              style: const TextStyle(color: C.muted),
            ),
            const SizedBox(height: 12),
            Align(
              alignment: Alignment.centerRight,
              child: FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('Save split')),
            ),
          ]),
        ),
      ),
    ),
  );
  if (ok != true || !context.mounted) return;
  try {
    final sent = await store.setSplit(expense, payer, shares.toList());
    if (context.mounted) toast(context, sent ? 'Split saved.' : 'Split saved on the phone. It is sent when you are online.');
  } catch (e) {
    if (context.mounted) toast(context, failMessage('Split not saved', e));
  }
}

/// Every shared expense, to take off the ones that were not shared. Untick, then save once;
/// an unticked one becomes the payer's own. Undo puts the splits back.
class SharedReview extends StatefulWidget {
  const SharedReview(this.store, {super.key});
  final TripStore store;

  @override
  State<SharedReview> createState() => _SharedReviewState();
}

class _SharedReviewState extends State<SharedReview> {
  TripStore get store => widget.store;
  final notShared = <String>{};
  bool saving = false;

  List<Json> get shared => [
        for (final e in store.expenses)
          if (((e['splits'] as List?) ?? const []).isNotEmpty) e,
      ]..sort((a, b) => '${b['spent_on']}'.compareTo('${a['spent_on']}'));

  Future<void> _save() async {
    setState(() => saving = true);
    try {
      final n = notShared.length;
      await store.setSplits({for (final id in notShared) id: <String>[]});
      final op = store.lastChange;
      if (!mounted) return;
      final messenger = ScaffoldMessenger.of(context);
      Navigator.pop(context);
      messenger.hideCurrentSnackBar();
      messenger.showSnackBar(SnackBar(
        duration: const Duration(seconds: 4),
        persist: false,
        content: Text('$n ${n == 1 ? 'entry is' : 'entries are'} no longer shared.'),
        action: op == null ? null : SnackBarAction(label: 'Undo', onPressed: () => store.undo(op)),
      ));
    } catch (e) {
      if (mounted) {
        setState(() => saving = false);
        toast(context, failMessage('Not saved', e));
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final list = shared;
    final allOff = list.isNotEmpty && notShared.length == list.length;
    return Scaffold(
      appBar: AppBar(title: const Text('Shared expenses'), actions: [
        if (list.isNotEmpty)
          TextButton(
            onPressed: () => setState(() => allOff
                ? notShared.clear()
                : notShared.addAll([for (final e in list) e['id'] as String])),
            child: Text(allOff ? 'Tick all' : 'Untick all'),
          ),
      ]),
      body: list.isEmpty
          ? const Center(child: Padding(padding: EdgeInsets.all(24), child: Text('No expense is shared.')))
          : ListView(children: [
              const Padding(
                padding: EdgeInsets.fromLTRB(16, 12, 16, 8),
                child: Text('Untick what was not shared. It becomes the payer\'s own and leaves Who owes whom.',
                    style: TextStyle(color: C.muted)),
              ),
              for (final e in list)
                CheckboxListTile(
                  value: !notShared.contains(e['id']),
                  onChanged: (on) => setState(() => on == true ? notShared.remove(e['id']) : notShared.add(e['id'])),
                  title: Text(e['label']),
                  subtitle: Text('${shortDate(DateTime.parse(e['spent_on']))} · paid by ${store.memberName(e['payer_id'])}'
                      ' · shared by ${(e['splits'] as List).length}'),
                  secondary: Text(rupees(e['amount_paise']), style: numerals(16)),
                ),
              const SizedBox(height: 88),
            ]),
      floatingActionButton: notShared.isEmpty
          ? null
          : FloatingActionButton.extended(
              onPressed: saving ? null : _save,
              icon: const Icon(Icons.check),
              label: Text('Save: ${notShared.length} not shared'),
            ),
    );
  }
}
