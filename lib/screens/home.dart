import 'package:flutter/material.dart';

import '../data.dart';
import '../theme.dart';
import 'chat.dart';
import 'dashboard.dart';
import 'dues.dart';
import 'group.dart';
import 'money_view.dart';
import 'train.dart';

class HomeScreen extends StatefulWidget {
  const HomeScreen(this.trip, {super.key});
  final Trip trip;
  @override
  State<HomeScreen> createState() => _HomeState();
}

class _HomeState extends State<HomeScreen> {
  static const _home = 0, _money = 1, _chat = 2;
  late final store = TripStore(widget.trip)..load();
  final chat = GlobalKey<ChatScreenState>();
  bool hasDraft = false;
  int tab = _home;

  @override
  void dispose() {
    store.dispose();
    super.dispose();
  }

  void _go(int i) => setState(() => tab = i);

  String get _greeting {
    final h = DateTime.now().hour;
    final part = h < 12 ? 'Good morning' : h < 17 ? 'Good afternoon' : 'Good evening';
    final name = '${db.auth.currentUser?.userMetadata?['full_name'] ?? ''}'.split(' ').first;
    return name.isEmpty ? part : '$part, $name';
  }

  void _openDues() => Navigator.push(context, MaterialPageRoute(
        builder: (_) => Scaffold(
          appBar: AppBar(title: const Text('Dues')),
          body: ListenableBuilder(listenable: store, builder: (_, __) => DuesScreen(store)),
        ),
      ));

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: store,
        builder: (context, _) => Scaffold(
          appBar: AppBar(
            title: Text(tab == _home ? _greeting : widget.trip.name),
            actions: [
              if (store.offline) const Icon(Icons.cloud_off, semanticLabel: 'Offline'),
              TextButton.icon(
                  onPressed: () => Navigator.pop(context),
                  icon: const Icon(Icons.swap_horiz), label: const Text('Trips')),
            ],
          ),
          // IndexedStack keeps the chat and its preview alive across tabs.
          body: IndexedStack(index: tab, children: [
            store.loading
                ? const Center(child: CircularProgressIndicator())
                : Dashboard(store,
                    hasDraft: hasDraft,
                    onSend: (text) {
                      _go(_chat);
                      chat.currentState?.send(text);
                    },
                    onAttach: () {
                      _go(_chat);
                      chat.currentState?.attach();
                    },
                    onReview: () => _go(_chat),
                    onSeeAll: () => _go(_money),
                    onDues: _openDues),
            MoneyScreen(store),
            ChatScreen(store, key: chat, onDraft: (v) => setState(() => hasDraft = v)),
            const TrainScreen(),
            GroupScreen(store),
          ]),
          bottomNavigationBar: NavigationBar(
            selectedIndex: tab,
            onDestinationSelected: _go,
            destinations: const [
              NavigationDestination(icon: Icon(Icons.home_outlined), selectedIcon: Icon(Icons.home), label: 'Home'),
              NavigationDestination(icon: Icon(Icons.account_balance_wallet_outlined), label: 'Money'),
              NavigationDestination(icon: Icon(Icons.chat_bubble_outline), label: 'Chat'),
              NavigationDestination(icon: Icon(Icons.train_outlined), label: 'Journey'),
              NavigationDestination(icon: Icon(Icons.group_outlined), label: 'Group'),
            ],
          ),
        ),
      );
}
