import 'package:flutter/material.dart';

import '../data.dart';
import '../money.dart';
import '../theme.dart';

/// The Home tab. Order follows how often each thing is needed.
class Dashboard extends StatefulWidget {
  const Dashboard(this.store, {super.key, required this.hasDraft, required this.onSend,
      required this.onAttach, required this.onReview, required this.onSeeAll, required this.onDues});
  final TripStore store;
  final bool hasDraft;
  final ValueChanged<String> onSend;
  final VoidCallback onAttach, onReview, onSeeAll, onDues;

  @override
  State<Dashboard> createState() => _DashboardState();
}

class _DashboardState extends State<Dashboard> {
  final input = TextEditingController();

  @override
  void dispose() {
    input.dispose();
    super.dispose();
  }

  void _send() {
    final text = input.text.trim();
    if (text.isEmpty) return;
    input.clear();
    FocusScope.of(context).unfocus();
    widget.onSend(text);
  }

  Widget _safeToSpend() {
    final s = widget.store, t = s.trip, now = DateTime.now();
    final status = budgetStatus(t.budget, s.total, t.start, t.end, now);
    final (label, color) = switch (status) {
      Budget.none => ('No budget', C.muted),
      Budget.onTrack => ('On track', C.clear),
      Budget.low => ('Running low', C.signal),
      Budget.over => ('Over budget', C.signal),
    };
    final days = daysLeft(t.start, t.end, now);
    return Panel(
      color: C.navy,
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          const Expanded(child: Text('Safe to spend per day',
              style: TextStyle(color: Colors.white, fontSize: 15))),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
            decoration: BoxDecoration(color: color, borderRadius: BorderRadius.circular(20)),
            child: Text(label, style: const TextStyle(color: Colors.white, fontSize: 13)),
          ),
        ]),
        Text(status == Budget.none ? 'Not set' : rupees(s.perDay), style: numerals(40, color: Colors.white)),
        Text('$days ${days == 1 ? 'day' : 'days'} left, dues already set aside',
            style: const TextStyle(color: Color(0xFFD5E0F5), fontSize: 13)),
      ]),
    );
  }

  Widget _trip() {
    final s = widget.store, t = s.trip;
    final free = t.budget - s.total;
    final paid = s.total - s.unpaid;
    double part(int v) => t.budget == 0 ? 0 : (v / t.budget).clamp(0, 1).toDouble();
    return Panel(
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(t.name, style: numerals(20)),
        Text(tripDates(t.start, t.end, DateTime.now()), style: const TextStyle(color: C.muted)),
        const SizedBox(height: 12),
        Row(children: [
          Expanded(child: _figure('Total budget', rupees(t.budget), C.ink)),
          Expanded(child: _figure(free < 0 ? 'Over by' : 'Free to spend', rupees(free.abs()),
              free < 0 ? C.signal : C.clear)),
        ]),
        const SizedBox(height: 10),
        // Solid blue is money paid; the orange part is promised but not yet paid.
        ClipRRect(
          borderRadius: BorderRadius.circular(8),
          child: SizedBox(height: 10, child: Stack(fit: StackFit.expand, children: [
            const ColoredBox(color: C.sky),
            FractionallySizedBox(alignment: Alignment.centerLeft, widthFactor: part(s.total),
                child: const ColoredBox(color: Color(0xFFF08A4B))),
            FractionallySizedBox(alignment: Alignment.centerLeft, widthFactor: part(paid),
                child: const ColoredBox(color: C.blue)),
          ])),
        ),
        const SizedBox(height: 6),
        Text('${rupees(paid)} paid, ${rupees(s.unpaid)} still due', style: const TextStyle(fontSize: 13)),
      ]),
    );
  }

  Widget _figure(String label, String value, Color color) => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [Text(label, style: const TextStyle(color: C.muted)), Text(value, style: numerals(24, color: color))],
      );

  Widget _heading(String text, {Widget? action}) => SizedBox(
        height: 44,
        child: Row(children: [Expanded(child: Text(text, style: numerals(18))), if (action != null) action]),
      );

  Widget _tile({required IconData icon, required Color fg, required Color bg, required String title,
      required String subtitle, String? amount, VoidCallback? onTap}) => ListTile(
        onTap: onTap,
        leading: CircleAvatar(backgroundColor: bg, child: Icon(icon, color: fg)),
        title: Text(title, maxLines: 1, overflow: TextOverflow.ellipsis),
        subtitle: Text(subtitle, style: const TextStyle(color: C.muted)),
        trailing: amount == null ? const Icon(Icons.chevron_right) : Text(amount, style: numerals(16)),
      );

  @override
  Widget build(BuildContext context) {
    final s = widget.store;
    final dues = s.expenses.where((e) => TripStore.outstanding(e) > 0).toList()
      ..sort((a, b) => '${TripStore.dueOf(a)!['due_date'] ?? '9999'}'
          .compareTo('${TripStore.dueOf(b)!['due_date'] ?? '9999'}'));
    final recent = s.expenses.take(3).toList();

    return Column(children: [
      Expanded(
        child: RefreshIndicator(
          onRefresh: s.load,
          child: ListView(padding: const EdgeInsets.fromLTRB(16, 4, 16, 8), children: [
            _safeToSpend(),
            if (widget.hasDraft)
              Panel(padding: EdgeInsets.zero, color: C.sky, child: _tile(
                  icon: Icons.description, fg: C.blue, bg: Colors.white,
                  title: 'Waiting for your OK', subtitle: 'Review before saving', onTap: widget.onReview)),
            if (dues.isNotEmpty)
              Panel(padding: EdgeInsets.zero, color: C.signalSoft, child: _tile(
                  icon: Icons.schedule, fg: C.signal, bg: Colors.white,
                  title: '${dues.first['label']}: ${rupees(TripStore.outstanding(dues.first))} due',
                  subtitle: dues.length == 1
                      ? '${TripStore.dueOf(dues.first)!['due_date'] ?? 'No date set'}'
                      : '${dues.length - 1} more pending',
                  onTap: widget.onDues)),
            _trip(),
            _heading('Recent activity',
                action: TextButton(onPressed: widget.onSeeAll, child: const Text('See all'))),
            if (recent.isEmpty)
              const Panel(child: Text('Nothing yet. Type what you spent below.'))
            else
              Panel(
                padding: const EdgeInsets.symmetric(vertical: 4),
                child: Column(children: [
                  for (final e in recent)
                    Builder(builder: (_) {
                      final (icon, fg, bg) = categoryStyle(e['category']);
                      return _tile(icon: icon, fg: fg, bg: bg, title: e['label'],
                          subtitle: '${dayLabel(DateTime.parse(e['spent_on']), DateTime.now())}, ${e['category']}',
                          amount: rupees(e['amount_paise']), onTap: widget.onSeeAll);
                    }),
                ]),
              ),
          ]),
        ),
      ),
      Padding(
        padding: const EdgeInsets.fromLTRB(12, 4, 12, 8),
        child: TextField(
          controller: input,
          textInputAction: TextInputAction.send,
          onSubmitted: (_) => _send(),
          decoration: InputDecoration(
            hintText: 'What did you spend?',
            prefixIcon: IconButton(tooltip: 'Add a bill', onPressed: widget.onAttach,
                icon: const Icon(Icons.attach_file)),
            suffixIcon: IconButton(tooltip: 'Send', onPressed: _send,
                icon: const Icon(Icons.send, color: C.blue)),
          ),
        ),
      ),
    ]);
  }
}
