import 'package:flutter/material.dart';

import '../data.dart';
import '../money.dart';
import '../theme.dart';
import 'journal.dart';
import 'wishlist.dart';
import 'report.dart';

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
    final status = planStatus(t.budget, s.total, s.perDay, s.dayBudget[s.today - 1]);
    final todayPlan = s.plans[s.today];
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
          Expanded(child: Text(now.isBefore(t.start) ? 'Safe to spend on day 1' : 'Safe to spend today',
              style: const TextStyle(color: Colors.white, fontSize: 15))),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
            decoration: BoxDecoration(color: color, borderRadius: BorderRadius.circular(20)),
            child: Text(label, style: const TextStyle(color: Colors.white, fontSize: 13)),
          ),
        ]),
        Text(status == Budget.none ? 'Not set' : rupees(s.perDay), style: numerals(40, color: Colors.white)),
        if (todayPlan != null && todayPlan.note.isNotEmpty)
          Text('Day ${s.today}: ${todayPlan.note}', style: const TextStyle(color: Colors.white, fontSize: 14)),
        Text('$days ${days == 1 ? 'day' : 'days'} left, dues already set aside'
            '${s.plans.isEmpty ? '' : ', shared by your day plan'}',
            style: const TextStyle(color: Color(0xFFD5E0F5), fontSize: 13)),
        if (s.totalBefore > 0)
          Text('${rupees(s.totalBefore)} bought before the trip is already taken off the budget',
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

  /// What was bought ahead of the trip: one line here, the full list on tap.
  Widget _beforeTrip() {
    final s = widget.store, t = s.trip;
    final items = [for (final e in s.expenses) if (s.isBeforeTrip(e)) e]
      ..sort((a, b) => '${a['spent_on']}'.compareTo('${b['spent_on']}'));
    final share = t.budget == 0 ? '' : ', ${(s.totalBefore * 100 / t.budget).round()}% of the budget';
    return Panel(
      padding: EdgeInsets.zero,
      child: _tile(
        icon: Icons.luggage_outlined, fg: C.blue, bg: C.sky,
        title: 'Bought before the trip',
        subtitle: '${items.length} ${items.length == 1 ? 'item' : 'items'}$share',
        amount: rupees(s.totalBefore),
        onTap: () => showModalBottomSheet<void>(
          context: context,
          isScrollControlled: true,
          builder: (context) => SafeArea(
            child: ConstrainedBox(
              constraints: BoxConstraints(maxHeight: MediaQuery.of(context).size.height * 0.7),
              child: ListView(shrinkWrap: true, padding: const EdgeInsets.fromLTRB(16, 20, 16, 16), children: [
                Text('Bought before the trip', style: numerals(20)),
                Text('Counts against the ${rupees(t.budget)} budget.', style: const TextStyle(color: C.muted)),
                const SizedBox(height: 8),
                for (final e in items)
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    title: Text(e['label']),
                    subtitle: Text('${shortDate(DateTime.parse(e['spent_on']))}, ${e['category']}'),
                    trailing: Text(rupees(e['amount_paise']), style: numerals(16)),
                  ),
                const Divider(),
                Row(children: [
                  Expanded(child: Text('Total', style: numerals(16))),
                  Text(rupees(s.totalBefore), style: numerals(16)),
                ]),
              ]),
            ),
          ),
        ),
      ),
    );
  }

  /// Each trip day: its plan, what it may spend, and what it has spent.
  Widget _days() {
    final s = widget.store, t = s.trip;
    final spentOn = <int, int>{};
    for (final e in s.expenses) {
      final d = tripDay(DateTime.parse(e['spent_on']), t.start, t.end).order;
      if (d >= 1 && d <= s.tripDays) spentOn[d] = (spentOn[d] ?? 0) + (e['amount_paise'] as int);
    }
    // Days from today on include what earlier days did not spend, or overspent.
    final budgets = s.rollingBudget, planned = s.dayBudget;
    final started = !DateTime.now().isBefore(t.start);
    return Panel(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Column(children: [
        for (var d = 1; d <= s.tripDays; d++)
          Builder(builder: (_) {
            final plan = s.plans[d];
            final spent = spentOn[d] ?? 0;
            final isToday = started && d == s.today;
            return Container(
              color: isToday ? C.sky : null,
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
              child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                SizedBox(
                  width: 64,
                  child: Text('Day $d\n${shortDate(t.start.add(Duration(days: d - 1)))}',
                      style: TextStyle(fontWeight: isToday ? FontWeight.w700 : FontWeight.w500, fontSize: 13)),
                ),
                Expanded(
                  child: Text(
                    plan == null || plan.note.isEmpty ? (isToday ? 'Today' : 'No plan') : plan.note,
                    style: TextStyle(color: plan == null ? C.muted : C.ink),
                  ),
                ),
                Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
                  Text(rupees(t.budget == 0 ? spent : budgets[d - 1]), style: numerals(15)),
                  if (isToday && t.budget > 0 && budgets[d - 1] != planned[d - 1])
                    Text(budgets[d - 1] > planned[d - 1]
                            ? '${rupees(budgets[d - 1] - planned[d - 1])} carried in'
                            : '${rupees(planned[d - 1] - budgets[d - 1])} less, earlier days went over',
                        style: TextStyle(fontSize: 12, color: budgets[d - 1] > planned[d - 1] ? C.clear : C.signal)),
                  if (spent > 0 && t.budget > 0)
                    Text('${rupees(spent)} spent',
                        style: TextStyle(fontSize: 12, color: spent > budgets[d - 1] ? C.signal : C.muted)),
                ]),
              ]),
            );
          }),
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
            if (tripPhase(s.trip.start, s.trip.end, DateTime.now()) == TripPhase.done)
              Panel(padding: EdgeInsets.zero, color: C.sky, child: _tile(
                  icon: Icons.summarize_outlined, fg: C.blue, bg: Colors.white,
                  title: 'Trip report', subtitle: 'What it cost, the dearest day, who owes whom',
                  onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => TripReportScreen(s))))),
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
            if (s.totalBefore > 0) _beforeTrip(),
            _heading('Day by day'),
            if (s.plans.isEmpty)
              const Padding(
                padding: EdgeInsets.only(bottom: 6),
                child: Text('Plan your days in chat, like "day 1 travel 3000, day 3 trek, day 4 rest". '
                    'Busy days then get more of the budget.', style: TextStyle(color: C.muted)),
              ),
            _days(),
            Padding(
              padding: const EdgeInsets.only(top: 12),
              child: Panel(
                padding: const EdgeInsets.symmetric(vertical: 4),
                child: Column(children: [
                  _tile(
                      icon: Icons.auto_stories_outlined, fg: C.navy, bg: C.sky,
                      title: 'Journal', subtitle: 'Write about the trip and keep its photos',
                      onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => JournalScreen(s)))),
                  _tile(
                      icon: Icons.checklist_rtl, fg: C.navy, bg: C.sky,
                      title: 'Wishlist', subtitle: 'Things to buy or do, ticked off into spending',
                      onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => WishlistScreen(s)))),
                ]),
              ),
            ),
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
                          subtitle: '${widget.store.isBeforeTrip(e) ? 'Before the trip' : dayLabel(DateTime.parse(e['spent_on']), DateTime.now())}, ${e['category']}',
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
