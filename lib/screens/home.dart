import 'package:flutter/material.dart';

import '../data.dart';
import '../money.dart';
import '../theme.dart';
import 'chat.dart';
import 'dues.dart';
import 'money_view.dart';
import 'train.dart';

class HomeScreen extends StatefulWidget {
  const HomeScreen(this.trip, {super.key});
  final Trip trip;
  @override
  State<HomeScreen> createState() => _HomeState();
}

class _HomeState extends State<HomeScreen> {
  late final store = TripStore(widget.trip)..load();
  int tab = 0;

  @override
  void dispose() {
    store.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: store,
        builder: (context, _) => Scaffold(
          appBar: AppBar(title: Text(store.offline ? '${widget.trip.name} (offline)' : widget.trip.name)),
          body: Column(children: [
            if (!store.loading)
              StationBoard(
                value: rupees(store.perDay),
                caption: widget.trip.budget == 0 ? 'no budget set' : 'safe to spend per day',
                left: 'Spent ${rupees(store.total - store.unpaid)}',
                right: 'Due ${rupees(store.unpaid)}',
                over: widget.trip.budget > 0 && store.total > widget.trip.budget,
              ),
            // IndexedStack keeps the chat preview alive while you look at other tabs.
            Expanded(child: IndexedStack(index: tab, children: [
              ChatScreen(store), DuesScreen(store), MoneyScreen(store), const TrainScreen(),
            ])),
          ]),
          bottomNavigationBar: NavigationBar(
            selectedIndex: tab,
            onDestinationSelected: (i) => setState(() => tab = i),
            destinations: const [
              NavigationDestination(icon: Icon(Icons.chat_bubble_outline), label: 'Chat'),
              NavigationDestination(icon: Icon(Icons.event_note), label: 'Dues'),
              NavigationDestination(icon: Icon(Icons.pie_chart_outline), label: 'Money'),
              NavigationDestination(icon: Icon(Icons.train), label: 'Train'),
            ],
          ),
        ),
      );
}
