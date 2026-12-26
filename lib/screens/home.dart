import 'package:flutter/material.dart';

import '../data.dart';
import '../share_in.dart';
import 'chat.dart';
import 'dashboard.dart';
import 'dues.dart';
import 'journey.dart';
import 'group.dart';
import 'money_view.dart';

class HomeScreen extends StatefulWidget {
  const HomeScreen(this.trip, {super.key, this.shared});
  final Trip trip;

  /// A payment screenshot, bill or text shared into Safar, to read in the chat.
  final Shared? shared;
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
  void initState() {
    super.initState();
    store.watchConnection();
    store.addListener(_reportSync);
    final sh = widget.shared;
    if (sh == null) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _go(_chat);
      if (sh.file != null) {
        chat.currentState?.sendFile(sh.file!);
      } else if (sh.text != null) {
        chat.currentState?.send(sh.text!);
      }
    });
  }

  /// Tells the user about any change made offline that the server refused when it was sent.
  void _reportSync() {
    if (store.syncProblems.isEmpty || !mounted) return;
    final all = store.syncProblems.join('\n');
    store.syncProblems.clear();
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(all), duration: const Duration(seconds: 8)));
  }

  @override
  void dispose() {
    store.removeListener(_reportSync);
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
              if (store.pendingChanges > 0)
                Tooltip(
                  message: '${store.pendingChanges} ${store.pendingChanges == 1 ? 'change' : 'changes'} '
                      'saved on the phone, sent when you are online',
                  child: Row(mainAxisSize: MainAxisSize.min, children: [
                    const Icon(Icons.cloud_upload_outlined),
                    Text(' ${store.pendingChanges}',
                        semanticsLabel: '${store.pendingChanges} changes waiting to send'),
                  ]),
                )
              else if (store.offline)
                const Icon(Icons.cloud_off, semanticLabel: 'Offline'),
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
            store.loading ? const Center(child: CircularProgressIndicator()) : JourneyTab(store),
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
