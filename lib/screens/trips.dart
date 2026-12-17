import 'package:flutter/material.dart';

import '../data.dart';
import '../main.dart';
import '../money.dart';
import '../theme.dart';
import 'home.dart';

class TripsScreen extends StatefulWidget {
  const TripsScreen({super.key});
  @override
  State<TripsScreen> createState() => _TripsState();
}

class _TripsState extends State<TripsScreen> {
  late Future<List<Trip>> trips = fetchTrips();
  void _reload() => setState(() => trips = fetchTrips());

  Future<void> _newTrip() async {
    final name = TextEditingController(), budget = TextEditingController();
    var range = DateTimeRange(start: DateTime.now(), end: DateTime.now().add(const Duration(days: 3)));
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, set) => AlertDialog(
          title: const Text('New trip'),
          content: Column(mainAxisSize: MainAxisSize.min, children: [
            TextField(controller: name, decoration: const InputDecoration(labelText: 'Where to?')),
            const SizedBox(height: 8),
            TextField(controller: budget, keyboardType: TextInputType.number,
                decoration: const InputDecoration(labelText: 'Budget', prefixText: '₹ ')),
            TextButton(
              onPressed: () async {
                final r = await showDateRangePicker(context: context, initialDateRange: range,
                    firstDate: DateTime(2025), lastDate: DateTime(2035));
                if (r != null) set(() => range = r);
              },
              child: Text('${isoDay(range.start)} to ${isoDay(range.end)}'),
            ),
          ]),
          actions: [FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('Create trip'))],
        ),
      ),
    );
    if (ok != true || name.text.trim().isEmpty) return;
    try {
      final rs = int.tryParse(budget.text.replaceAll(',', '').trim()) ?? 0;
      await createTrip(name.text.trim(), rs * 100, range.start, range.end);
      _reload();
    } catch (e) {
      if (mounted) toast(context, 'Trip not created. Check your connection.');
    }
  }

  Future<void> _account(String action) async {
    if (action == 'delete') {
      final sure = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('Delete your account?'),
          content: const Text('All trips, expenses and bills are removed. This cannot be undone.'),
          actions: [
            TextButton(onPressed: () => Navigator.pop(context), child: const Text('Keep account')),
            FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('Delete account')),
          ],
        ),
      );
      if (sure != true) return;
      try {
        await callFunction('delete-account');
      } catch (e) {
        if (mounted) toast(context, 'Account not deleted: $e');
        return;
      }
    }
    navigatorKey.currentState?.popUntil((r) => r.isFirst);
    await db.auth.signOut();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('Your trips'), actions: [
          PopupMenuButton<String>(onSelected: _account, itemBuilder: (_) => const [
            PopupMenuItem(value: 'out', child: Text('Sign out')),
            PopupMenuItem(value: 'delete', child: Text('Delete account')),
          ]),
        ]),
        floatingActionButton: FloatingActionButton.extended(
            onPressed: _newTrip, icon: const Icon(Icons.add), label: const Text('New trip')),
        body: FutureBuilder<List<Trip>>(
          future: trips,
          builder: (context, s) {
            if (s.hasError) {
              return Center(child: TextButton(onPressed: _reload, child: const Text('Could not load trips. Try again')));
            }
            if (!s.hasData) return const Center(child: CircularProgressIndicator());
            if (s.data!.isEmpty) return const Center(child: Text('Create a trip to start logging.'));
            return ListView(children: [
              for (final t in s.data!)
                ListTile(
                  title: Text(t.name, style: numerals(24)),
                  subtitle: Text('${isoDay(t.start)} to ${isoDay(t.end)}'),
                  trailing: Text(rupees(t.budget), style: numerals(20)),
                  onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => HomeScreen(t))),
                ),
            ]);
          },
        ),
      );
}
