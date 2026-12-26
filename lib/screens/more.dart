import 'package:flutter/material.dart';

import '../data.dart';
import '../journal.dart';
import '../money.dart';
import '../theme.dart';
import 'group.dart';
import 'journal.dart';
import 'wishlist.dart';

/// The trip's other pages in one place: Group, Journal and Wishlist. Each row says where it
/// stands, so most of the time there is no need to open it.
class MoreScreen extends StatefulWidget {
  const MoreScreen(this.store, {super.key});
  final TripStore store;

  @override
  State<MoreScreen> createState() => _MoreState();
}

class _MoreState extends State<MoreScreen> {
  TripStore get store => widget.store;
  int? journalEntries, wishesOpen;

  @override
  void initState() {
    super.initState();
    _counts();
  }

  /// The journal's count is read on the phone; the wishlist's needs a connection.
  Future<void> _counts() async {
    try {
      final j = Journal(store.trip.id);
      await j.load();
      if (mounted) setState(() => journalEntries = j.entries.length);
    } catch (e) {
      debugPrint('journal count: $e');
    }
    try {
      final w = await fetchWishes(store.trip.id);
      if (mounted) setState(() => wishesOpen = w.where((x) => x['done'] != true).length);
    } catch (e) {
      debugPrint('wish count: $e');
    }
  }

  Future<void> _open(Widget page) async {
    await Navigator.push(context, MaterialPageRoute(builder: (_) => page));
    _counts(); // what changed in there shows here on return
  }

  String get _groupLine {
    if (store.members.length < 2) return 'Add the people you travel with to split costs';
    final t = settleUp(store.memberBalances);
    if (t.isEmpty) return '${store.members.length} people · everyone is settled';
    if (t.length == 1) {
      return '${store.memberName(t.first.from)} pays ${store.memberName(t.first.to)} ${rupees(t.first.paise)}';
    }
    return '${t.length} payments to settle · ${rupees(t.fold(0, (a, x) => a + x.paise))}';
  }

  @override
  Widget build(BuildContext context) {
    final owing = store.members.length > 1 && settleUp(store.memberBalances).isNotEmpty;
    final j = journalEntries, w = wishesOpen;
    return ListView(padding: const EdgeInsets.all(16), children: [
      _row(
        icon: Icons.group_outlined,
        title: 'Group',
        line: _groupLine,
        alert: owing,
        onTap: () => _open(Scaffold(
          appBar: AppBar(title: const Text('Group')),
          body: ListenableBuilder(listenable: store, builder: (_, __) => GroupScreen(store)),
        )),
      ),
      _row(
        icon: Icons.auto_stories_outlined,
        title: 'Journal',
        line: j == null || j == 0
            ? 'Write about the day and keep its photos'
            : '$j ${j == 1 ? 'entry' : 'entries'} · tap to add today\'s',
        onTap: () => _open(JournalScreen(store)),
      ),
      _row(
        icon: Icons.checklist_rtl,
        title: 'Wishlist',
        line: w == null
            ? 'Things to buy or do, ticked off into spending'
            : w == 0
                ? 'Nothing waiting. Add things to buy or do'
                : '$w to buy or do',
        onTap: () => _open(WishlistScreen(store)),
      ),
    ]);
  }

  Widget _row({
    required IconData icon,
    required String title,
    required String line,
    required VoidCallback onTap,
    bool alert = false,
  }) =>
      Panel(
        onTap: onTap,
        child: Row(children: [
          CircleAvatar(
            backgroundColor: alert ? C.signalSoft : C.sky,
            child: Icon(icon, color: alert ? C.signal : C.navy),
          ),
          const SizedBox(width: 16),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(title, style: numerals(18)),
              const SizedBox(height: 2),
              Text(line, style: TextStyle(color: alert ? C.signal : C.muted)),
            ]),
          ),
          const Icon(Icons.chevron_right, color: C.muted),
        ]),
      );
}
