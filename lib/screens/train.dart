import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../data.dart';
import '../theme.dart';

class TrainScreen extends StatefulWidget {
  const TrainScreen({super.key});
  @override
  State<TrainScreen> createState() => _TrainState();
}

class _TrainState extends State<TrainScreen> {
  final number = TextEditingController();
  Row? train;
  bool loading = false;

  @override
  void initState() {
    super.initState();
    SharedPreferences.getInstance().then((p) {
      final saved = p.getString('last_train');
      if (saved != null && mounted) setState(() => train = jsonDecode(saved));
    });
  }

  Future<void> _find() async {
    setState(() => loading = true);
    try {
      final res = await callFunction('train', {'number': number.text.trim()});
      (await SharedPreferences.getInstance()).setString('last_train', jsonEncode(res));
      if (mounted) setState(() => train = res);
    } catch (e) {
      if (mounted) toast(context, e is ServerError ? e.message : 'No connection.');
    } finally {
      if (mounted) setState(() => loading = false);
    }
  }

  @override
  Widget build(BuildContext context) => Column(children: [
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12),
          child: TextField(
            controller: number,
            keyboardType: TextInputType.number,
            onSubmitted: (_) => _find(),
            decoration: InputDecoration(labelText: 'Train number',
                suffixIcon: IconButton(tooltip: 'Show halts', onPressed: _find, icon: const Icon(Icons.search))),
          ),
        ),
        if (loading) const LinearProgressIndicator(),
        if (train == null)
          const Expanded(child: Center(child: Text('Enter a train number to see where it stops.')))
        else ...[
          Padding(padding: const EdgeInsets.all(8), child: Text('${train!['number']} ${train!['name']}', style: numerals(22))),
          Expanded(child: ListView(children: [
            for (final h in train!['halts'] as List)
              ListTile(
                dense: true,
                title: Text('${h['name']} (${h['code']})'),
                subtitle: Text('Day ${h['day']}, arrives ${h['arrival'] ?? 'starts here'}'),
                trailing: h['halt_minutes'] == null
                    ? null
                    : Chip(
                        label: Text('${h['halt_minutes']} min'),
                        // Five minutes or more is enough to buy food.
                        avatar: h['halt_minutes'] >= 5 ? const Icon(Icons.restaurant, size: 16) : null,
                        backgroundColor: h['halt_minutes'] >= 5 ? C.board : null,
                      ),
              ),
          ])),
        ],
      ]);
}
