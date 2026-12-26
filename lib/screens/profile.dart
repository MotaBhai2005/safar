import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../data.dart';
import '../money.dart';
import '../theme.dart';

/// Your name, sign-in and what your trips add up to. Account actions live here too.
class ProfileScreen extends StatefulWidget {
  const ProfileScreen({super.key, required this.trips, required this.onSignOut, required this.onDelete});
  final List<Trip> trips;
  final VoidCallback onSignOut, onDelete;

  @override
  State<ProfileScreen> createState() => _ProfileState();
}

class _ProfileState extends State<ProfileScreen> {
  User? get user => db.auth.currentUser;
  String get name => '${user?.userMetadata?['full_name'] ?? ''}'.trim();

  Future<void> _editName() async {
    final c = TextEditingController(text: name);
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Your name'),
        content: TextField(
          controller: c,
          autofocus: true,
          maxLength: 60,
          textCapitalization: TextCapitalization.words,
          decoration: const InputDecoration(
              helperText: 'Used to greet you, and to find you on tickets', helperMaxLines: 2),
          onSubmitted: (_) => Navigator.pop(context, true),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('Save name')),
        ],
      ),
    );
    if (ok != true || c.text.trim() == name) return;
    try {
      await db.auth.updateUser(UserAttributes(data: {'full_name': c.text.trim()}));
      if (mounted) setState(() {});
    } catch (e) {
      if (mounted) toast(context, failMessage('Name not saved', e));
    }
  }

  Future<void> _changePassword() async {
    final a = TextEditingController(), b = TextEditingController();
    String? problem;
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, set) => AlertDialog(
          title: const Text('Change password'),
          content: Column(mainAxisSize: MainAxisSize.min, children: [
            TextField(controller: a, obscureText: true, autofillHints: const [AutofillHints.newPassword],
                decoration: const InputDecoration(labelText: 'New password', helperText: 'At least 8 characters')),
            TextField(controller: b, obscureText: true,
                decoration: InputDecoration(labelText: 'Type it again', errorText: problem)),
          ]),
          actions: [
            TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Cancel')),
            FilledButton(
              onPressed: () {
                final p = a.text.length < 8
                    ? 'Use at least 8 characters.'
                    : a.text != b.text
                        ? 'The two do not match.'
                        : null;
                if (p != null) return set(() => problem = p);
                Navigator.pop(context, true);
              },
              child: const Text('Change password'),
            ),
          ],
        ),
      ),
    );
    if (ok != true) return;
    try {
      await db.auth.updateUser(UserAttributes(password: a.text));
      if (mounted) toast(context, 'Password changed.');
    } catch (e) {
      if (mounted) toast(context, failMessage('Password not changed', e));
    }
  }

  Widget _stat(String label, String value) => Expanded(
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(value, style: numerals(22)),
          Text(label, style: const TextStyle(color: C.muted, fontSize: 13)),
        ]),
      );

  @override
  Widget build(BuildContext context) {
    final now = DateTime.now();
    final started = [for (final t in widget.trips) if (!now.isBefore(t.start)) t];
    // Days away: every day of finished trips, and the days so far of the one under way.
    final days = started.fold<int>(0, (a, t) {
      final last = now.isBefore(t.end) ? DateTime(now.year, now.month, now.day) : t.end;
      return a + last.difference(t.start).inDays + 1;
    });
    final spent = widget.trips.fold<int>(0, (a, t) => a + t.spent);
    final shown = name.isEmpty ? 'Add your name' : name;
    final initials = name.isEmpty
        ? '?'
        : name.split(RegExp(r'\s+')).where((w) => w.isNotEmpty).take(2).map((w) => w[0].toUpperCase()).join();
    return Scaffold(
      appBar: AppBar(title: const Text('Profile')),
      body: ListView(padding: const EdgeInsets.all(16), children: [
        Row(children: [
          CircleAvatar(radius: 32, backgroundColor: C.sky,
              child: Text(initials, style: numerals(22, color: C.navy))),
          const SizedBox(width: 16),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(shown, style: numerals(22, color: name.isEmpty ? C.muted : C.ink)),
              Text(user?.email ?? '', style: const TextStyle(color: C.muted)),
            ]),
          ),
          IconButton(tooltip: 'Change name', icon: const Icon(Icons.edit_outlined), onPressed: _editName),
        ]),
        const SizedBox(height: 20),
        Panel(
          child: Row(children: [
            _stat(widget.trips.length == 1 ? 'trip' : 'trips', '${widget.trips.length}'),
            _stat(days == 1 ? 'day away' : 'days away', '$days'),
            _stat('spent in all', rupees((spent / 100).round() * 100)),
          ]),
        ),
        const SizedBox(height: 20),
        Text('Sign-in', style: numerals(18)),
        ListTile(
          contentPadding: EdgeInsets.zero,
          leading: const Icon(Icons.password),
          title: const Text('Change password'),
          onTap: _changePassword,
        ),
        ListTile(
          contentPadding: EdgeInsets.zero,
          leading: const Icon(Icons.logout),
          title: const Text('Sign out'),
          onTap: widget.onSignOut,
        ),
        const SizedBox(height: 12),
        Text('On this phone only', style: numerals(18)),
        const Padding(
          padding: EdgeInsets.symmetric(vertical: 6),
          child: Text('Your documents wallet and trip journals never leave this phone. They are not '
              'backed up, so a new phone starts without them.', style: TextStyle(color: C.muted)),
        ),
        const SizedBox(height: 12),
        ListTile(
          contentPadding: EdgeInsets.zero,
          leading: const Icon(Icons.delete_forever_outlined, color: C.signal),
          title: const Text('Delete account', style: TextStyle(color: C.signal)),
          subtitle: const Text('Removes every trip, expense and bill, and this phone\'s wallet and journals'),
          onTap: widget.onDelete,
        ),
      ]),
    );
  }
}
