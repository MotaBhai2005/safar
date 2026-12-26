import 'dart:convert';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:share_plus/share_plus.dart';

import '../data.dart';
import '../export.dart';
import '../importer.dart';
import '../reminders.dart';
import '../share_in.dart';
import 'report.dart';
import 'wallet.dart';
import '../journal.dart' show Journal;
import '../queue.dart' show ChatMemory, Outbox;
import 'journal.dart' show JournalScreen;
import 'wishlist.dart' show WishlistScreen;
import 'categories.dart' show CategoriesScreen;
import 'profile.dart';
import '../wallet.dart' show Wallet;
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
  late Future<List<Trip>> trips = _fetch();
  void _reload() => setState(() {
        trips = _fetch();
      });

  Future<List<Trip>> _fetch() async {
    final all = await fetchTrips();
    scheduleReportReminders([for (final t in all) (id: t.id, name: t.name, end: t.end)]);
    return all;
  }

  @override
  void initState() {
    super.initState();
    incoming.addListener(_onShare);
    listenForShares();
  }

  @override
  void dispose() {
    incoming.removeListener(_onShare);
    super.dispose();
  }

  /// Something shared into Safar: ask which trip, then read it in that trip's chat.
  Future<void> _onShare() async {
    final sh = incoming.value;
    if (sh == null || !mounted) return;
    incoming.value = null;
    if (sh.error != null) {
      toast(context, sh.error!);
      return;
    }
    final List<Trip> all;
    try {
      all = await trips;
    } catch (e) {
      if (mounted) toast(context, failMessage('Trips not loaded', e));
      return;
    }
    if (!mounted) return;
    if (all.isEmpty) {
      toast(context, 'Make a trip first, then share it again.');
      return;
    }
    // Trips on now first, then the next ones, then the past, most recent first.
    final now = DateTime.now();
    int rank(Trip t) => switch (tripPhase(t.start, t.end, now)) { TripPhase.now => 0, TripPhase.upcoming => 1, TripPhase.done => 2 };
    final sorted = [...all]..sort((a, b) {
        final r = rank(a).compareTo(rank(b));
        if (r != 0) return r;
        return rank(a) == 2 ? b.end.compareTo(a.end) : a.start.compareTo(b.start);
      });
    final t = await showModalBottomSheet<Trip>(
      context: context,
      backgroundColor: Board.platform,
      isScrollControlled: true,
      builder: (context) => SafeArea(
        child: ConstrainedBox(
          constraints: BoxConstraints(maxHeight: MediaQuery.of(context).size.height * 0.7),
          child: ListView(shrinkWrap: true, padding: const EdgeInsets.fromLTRB(16, 20, 16, 8), children: [
            Text('Add to which trip?', style: boardType(26, weight: FontWeight.w700)),
            Text(sh.file != null ? 'Safar reads it and shows the expense for you to save.' : 'Safar reads the text and shows the expense for you to save.',
                style: hind(14, color: Board.inkSoft)),
            if (sh.file != null)
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.wallet_outlined, color: Board.ink),
                title: Text('Keep in documents instead', style: boardType(20)),
                subtitle: const Text('A ticket, booking or ID: stored encrypted on this phone, not read by the AI'),
                onTap: () {
                  Navigator.pop(context);
                  Navigator.push(this.context, MaterialPageRoute(builder: (_) => WalletScreen(addFile: sh.file)));
                },
              ),
            for (final t in sorted)
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: CircleAvatar(radius: 8, backgroundColor: tripColor(t.color)),
                title: Text(t.name, style: boardType(20)),
                subtitle: Text(tripStatus(t.start, t.end, now)),
                onTap: () => Navigator.pop(context, t),
              ),
          ]),
        ),
      ),
    );
    if (t == null || !mounted) return;
    await Navigator.of(context).push(MaterialPageRoute(builder: (_) => HomeScreen(t, shared: sh)));
    _reload();
  }

  /// The trip just created or edited gets a short highlight, so you can see where it went.
  String? flashed;
  void _flash(String id) {
    if (MediaQuery.of(context).disableAnimations) return;
    setState(() => flashed = id);
    Future.delayed(const Duration(milliseconds: 1400), () {
      if (mounted && flashed == id) setState(() => flashed = null);
    });
  }

  void _open(Trip t) =>
      Navigator.push(context, MaterialPageRoute(builder: (_) => HomeScreen(t))).then((_) => _reload());

  Widget _menu(Trip t, {Color color = Board.ink}) => PopupMenuButton<String>(
        tooltip: 'Trip options',
        icon: Icon(Icons.more_vert, color: color),
        onSelected: (v) => switch (v) {
          'edit' => _edit(t),
          'colour' => _changeColor(t),
          'report' => Navigator.push(
              context, MaterialPageRoute(builder: (_) => TripReportScreen(TripStore(t)..load(), owned: true))),
          'journal' => Navigator.push(context, MaterialPageRoute(builder: (_) => _TripPage(t, JournalScreen.new))),
          'wishlist' => Navigator.push(context, MaterialPageRoute(builder: (_) => _TripPage(t, WishlistScreen.new))),
          _ => _delete(t),
        },
        itemBuilder: (_) => const [
          PopupMenuItem(value: 'edit', child: Text('Edit trip')),
          PopupMenuItem(value: 'colour', child: Text('Change colour')),
          PopupMenuItem(value: 'report', child: Text('Trip report')),
          PopupMenuItem(value: 'journal', child: Text('Journal')),
          PopupMenuItem(value: 'wishlist', child: Text('Wishlist')),
          PopupMenuItem(value: 'delete', child: Text('Delete trip')),
        ],
      );

  Widget _row(Trip t, DateTime now) => AnimatedContainer(
        duration: const Duration(milliseconds: 600),
        color: flashed == t.id ? Board.yellow.withValues(alpha: 0.35) : Colors.transparent,
        child: InkWell(
          onTap: () => _open(t),
          onLongPress: () => _delete(t),
          child: Container(
            decoration: const BoxDecoration(border: Border(bottom: BorderSide(color: Board.rule))),
            padding: const EdgeInsets.fromLTRB(16, 12, 4, 12),
            child: Row(children: [
              // The trip's card colour, so each trip keeps its colour in the list too.
              Container(
                width: 6,
                height: 44,
                margin: const EdgeInsets.only(right: 12),
                decoration: BoxDecoration(
                  color: tripColor(t.color),
                  borderRadius: BorderRadius.circular(3),
                  border: tripColor(t.color) == Board.platform ? Border.all(color: Board.rule) : null,
                ),
              ),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(t.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: boardType(24)),
                  const SizedBox(height: 2),
                  Text('${shortDate(t.start)} to ${shortDate(t.end)}, ${tripStatus(t.start, t.end, now).toLowerCase()}',
                      style: hind(14, color: Board.inkSoft)),
                ]),
              ),
              Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
                Text(rupees(t.spent), style: boardType(22, color: t.budget > 0 && t.spent > t.budget ? Board.signal : Board.ink)),
                if (t.budget > 0) Text('of ${rupees(t.budget)}', style: hind(13, color: Board.inkSoft)),
              ]),
              _menu(t),
            ]),
          ),
        ),
      );

  Widget _group(String title, List<Trip> list, DateTime now) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 24, 20, 4),
            child: Text(title, style: hind(15, weight: FontWeight.w600)),
          ),
          for (final t in list) _row(t, now),
        ],
      );

  /// The trip form, empty for a new trip or filled in from [trip] to edit it.
  /// Returns null when cancelled or when no name was given.
  Future<({String name, int budgetPaise, DateTimeRange range, Color color})?> _tripForm({Trip? trip}) async {
    final name = TextEditingController(text: trip?.name ?? '');
    final budget = TextEditingController(
        text: trip == null || trip.budget == 0 ? '' : (trip.budget ~/ 100).toString());
    final today = DateUtils.dateOnly(DateTime.now());
    var range = trip == null
        ? DateTimeRange(start: today, end: today.add(const Duration(days: 3)))
        : DateTimeRange(start: trip.start, end: trip.end);
    var color = tripColor(trip?.color);

    // One date at a time: a plain calendar with OK, easier than the full-screen range picker.
    Widget dateField(BuildContext context, String label, DateTime value, ValueChanged<DateTime> onPick,
            {DateTime? first}) =>
        InkWell(
          borderRadius: BorderRadius.circular(16),
          onTap: () async {
            final d = await showDatePicker(
              context: context,
              initialDate: value,
              firstDate: first ?? DateTime(2025),
              lastDate: DateTime(2035),
              helpText: label,
            );
            if (d != null) onPick(d);
          },
          child: InputDecorator(
            decoration: InputDecoration(labelText: label, suffixIcon: const Icon(Icons.calendar_today, size: 20)),
            child: Text(shortDate(value)),
          ),
        );

    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, set) => AlertDialog(
          title: Text(trip == null ? 'New trip' : 'Edit trip'),
          content: SingleChildScrollView(
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              TextField(
                controller: name,
                textCapitalization: TextCapitalization.words,
                decoration: const InputDecoration(labelText: 'Where to?'),
              ),
              const SizedBox(height: 12),
              TextField(controller: budget, keyboardType: TextInputType.number,
                  decoration: const InputDecoration(labelText: 'Budget', prefixText: '₹ ')),
              const SizedBox(height: 12),
              Row(children: [
                Expanded(
                  child: dateField(context, 'From', range.start, (d) => set(() {
                    // Keep the trip length when the start moves past the end.
                    final end = range.end.isBefore(d) ? d.add(range.duration) : range.end;
                    range = DateTimeRange(start: d, end: end);
                  })),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: dateField(context, 'To', range.end,
                      (d) => set(() => range = DateTimeRange(start: range.start, end: d)),
                      first: range.start),
                ),
              ]),
              const SizedBox(height: 16),
              Align(alignment: Alignment.centerLeft, child: Text('Card colour', style: hind(14, color: Board.inkSoft))),
              const SizedBox(height: 6),
              ColorChoice(selected: color, size: 36, onPick: (c) => set(() => color = c)),
              if (trip != null)
                const Padding(
                  padding: EdgeInsets.only(top: 12),
                  child: Text('Expenses, dues and members stay as they are.'),
                ),
            ]),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Cancel')),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: Text(trip == null ? 'Create trip' : 'Save changes'),
            ),
          ],
        ),
      ),
    );
    if (ok != true) return null;
    if (name.text.trim().isEmpty) {
      if (mounted) toast(context, 'Add where you are going.');
      return null;
    }
    final rs = int.tryParse(budget.text.replaceAll(',', '').trim()) ?? 0;
    return (name: name.text.trim(), budgetPaise: rs * 100, range: range, color: color);
  }

  Future<void> _newTrip() async {
    final f = await _tripForm();
    if (f == null) return;
    try {
      _flash(await createTrip(f.name, f.budgetPaise, f.range.start, f.range.end, color: _stored(f.color)));
    } catch (e) {
      if (mounted) toast(context, failMessage('Trip not created', e));
    }
    _reload();
  }

  Future<void> _edit(Trip t) async {
    final f = await _tripForm(trip: t);
    if (f == null) return;
    try {
      await updateTrip(t, f.name, f.budgetPaise, f.range.start, f.range.end, color: _stored(f.color));
      _flash(t.id);
      if (mounted) toast(context, 'Trip updated.');
    } catch (e) {
      if (mounted) toast(context, failMessage('Trip not updated', e));
    }
    _reload();
  }

  /// Yellow is the default, stored as no colour.
  String? _stored(Color c) => c == Board.yellow ? null : colorHex(c);

  /// Pick a card colour with the trip's own card as a live preview.
  Future<void> _changeColor(Trip t) async {
    var color = tripColor(t.color);
    final now = DateTime.now();
    final save = await showModalBottomSheet<bool>(
      context: context,
      backgroundColor: Board.platform,
      isScrollControlled: true,
      builder: (context) => StatefulBuilder(
        builder: (context, set) => SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 20, 16, 16),
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Text('Card colour', style: boardType(26, weight: FontWeight.w700)),
              const SizedBox(height: 12),
              ExcludeSemantics(
                child: StationBoard(
                  name: t.name,
                  status: tripStatus(t.start, t.end, now),
                  dates: '${shortDate(t.start)} to ${shortDate(t.end)}',
                  spent: t.spent,
                  spentBefore: t.spentBefore,
                  budget: t.budget,
                  color: color,
                ),
              ),
              const SizedBox(height: 16),
              ColorChoice(selected: color, onPick: (c) => set(() => color = c)),
              const SizedBox(height: 16),
              FilledButton(
                style: FilledButton.styleFrom(
                  backgroundColor: Board.ink,
                  foregroundColor: Colors.white,
                  minimumSize: const Size.fromHeight(48),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(6)),
                ),
                onPressed: () => Navigator.pop(context, true),
                child: const Text('Save colour'),
              ),
            ]),
          ),
        ),
      ),
    );
    if (save != true || colorHex(color) == colorHex(tripColor(t.color))) return;
    try {
      await setTripColor(t, _stored(color));
      _flash(t.id);
    } catch (e) {
      if (mounted) toast(context, failMessage('Colour not saved', e));
    }
    _reload();
  }

  Future<void> _delete(Trip t) async {
    final sure = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('Delete ${t.name}?'),
        content: const Text('Its expenses, dues, splits and bills are removed. This cannot be undone.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: const Text('Keep trip')),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: C.signal),
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Delete trip'),
          ),
        ],
      ),
    );
    if (sure != true) return;
    try {
      await deleteTrip(t);
      if (mounted) toast(context, '${t.name} deleted.');
    } catch (e) {
      if (mounted) toast(context, failMessage('Trip not deleted', e));
    }
    _reload();
  }

  /// Shares everything spent on every trip, as Excel (trips and spending on two sheets) or CSV.
  Future<void> _exportAll() async {
    final excel = await showModalBottomSheet<bool>(
      context: context,
      backgroundColor: Board.platform,
      builder: (context) => SafeArea(
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 20, 16, 4),
            child: Text('Export all spending', style: boardType(26, weight: FontWeight.w700)),
          ),
          ListTile(
            leading: const Icon(Icons.grid_on),
            title: const Text('Excel file'),
            subtitle: const Text('Your trips on one sheet, every expense on another'),
            onTap: () => Navigator.pop(context, true),
          ),
          ListTile(
            leading: const Icon(Icons.description_outlined),
            title: const Text('CSV file'),
            subtitle: const Text('Every expense with its trip, for any spreadsheet'),
            onTap: () => Navigator.pop(context, false),
          ),
          const SizedBox(height: 8),
        ]),
      ),
    );
    if (excel == null) return;
    try {
      final s = await fetchSpending();
      if (s.rows.isEmpty) {
        if (mounted) toast(context, 'Nothing spent yet, so there is nothing to export.');
        return;
      }
      final f = await spendingFile(s, excel: excel);
      await SharePlus.instance.share(ShareParams(
        files: [
          XFile(f.path,
              mimeType: excel ? 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet' : 'text/csv'),
        ],
        subject: 'Safar spending',
      ));
    } catch (e) {
      if (mounted) toast(context, failMessage('Export did not work', e));
    }
  }

  /// Brings in past spending from a CSV or Excel file: shows what it found, then saves it.
  Future<void> _import() async {
    final picked = await FilePicker.pickFile(type: FileType.custom, allowedExtensions: ['csv', 'xlsx']);
    if (picked?.path == null) return;
    final file = File(picked!.path!);
    if (await file.length() > 5 * 1024 * 1024) {
      if (mounted) toast(context, 'That file is over 5 MB. Split it and import each part.');
      return;
    }
    final bytes = await file.readAsBytes();
    final name = file.uri.pathSegments.last;
    final title = name.replaceAll(RegExp(r'\.(csv|xlsx)$', caseSensitive: false), '').trim();
    final plan = name.toLowerCase().endsWith('.xlsx')
        ? planXlsx(bytes, fallbackTrip: title.isEmpty ? 'Imported trip' : title)
        : planImport(parseCsv(utf8.decode(bytes, allowMalformed: true)), fallbackTrip: title.isEmpty ? 'Imported trip' : title);
    if (!mounted) return;
    if (plan.problem != null) {
      toast(context, plan.problem!);
      return;
    }
    final have = {for (final t in await trips) t.name.toLowerCase()};
    if (!mounted) return;
    final go = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Board.platform,
      builder: (context) => SafeArea(
        child: ConstrainedBox(
          constraints: BoxConstraints(maxHeight: MediaQuery.of(context).size.height * 0.8),
          child: ListView(shrinkWrap: true, padding: const EdgeInsets.fromLTRB(16, 20, 16, 16), children: [
            Text('Import spending', style: boardType(26, weight: FontWeight.w700)),
            Text('From $name', style: hind(14, color: Board.inkSoft)),
            const SizedBox(height: 8),
            for (final t in plan.trips)
              ListTile(
                contentPadding: EdgeInsets.zero,
                title: Text(t.name, style: boardType(20)),
                subtitle: Text([
                  have.contains(t.name.toLowerCase()) ? 'Adds to your trip' : 'New trip',
                  '${shortDate(t.dates.$1)} to ${shortDate(t.dates.$2)}',
                  '${t.rows.length} ${t.rows.length == 1 ? 'entry' : 'entries'}',
                ].join(', ')),
                trailing: Text(rupees(t.total), style: boardType(20)),
              ),
            if (plan.skipped > 0)
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Text('${plan.skipped} ${plan.skipped == 1 ? 'row has' : 'rows have'} no date or amount and will be left out.',
                    style: hind(14, color: Board.signal)),
              ),
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Text('Importing the same file again adds nothing twice.', style: hind(14, color: Board.inkSoft)),
            ),
            const SizedBox(height: 12),
            FilledButton(
              style: FilledButton.styleFrom(
                backgroundColor: Board.ink,
                foregroundColor: Colors.white,
                minimumSize: const Size.fromHeight(48),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(6)),
              ),
              onPressed: () => Navigator.pop(context, true),
              child: Text('Import ${plan.rows} ${plan.rows == 1 ? 'entry' : 'entries'}'),
            ),
          ]),
        ),
      ),
    );
    if (go != true || !mounted) return;
    toast(context, 'Importing…');
    try {
      final n = await runImport(plan, fileKey(bytes));
      if (mounted) toast(context, 'Imported $n ${n == 1 ? 'entry' : 'entries'} into ${plan.trips.length} ${plan.trips.length == 1 ? 'trip' : 'trips'}.');
    } catch (e) {
      if (mounted) toast(context, failMessage('Import stopped. Nothing is added twice if you try again', e));
    }
    _reload();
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
      // The wallet is only on this phone: delete it with the account.
      await Wallet.wipe();
      await Journal.wipe();
      await ChatMemory.forgetAll();
      await Outbox.forgetAll();
    }
    navigatorKey.currentState?.popUntil((r) => r.isFirst);
    await db.auth.signOut();
  }

  Future<void> _profile() async {
    List<Trip> all;
    try {
      all = await trips;
    } catch (_) {
      all = const [];
    }
    if (!mounted) return;
    await Navigator.push(context, MaterialPageRoute(builder: (context) => ProfileScreen(
          trips: all,
          onSignOut: () => _account('out'),
          onDelete: () => _account('delete'),
        )));
    if (mounted) setState(() {}); // the name may have changed
  }

  /// The main menu, in sections: you, your trips' data, what stays on this phone, the account.
  Widget _drawer() {
    final user = db.auth.currentUser;
    final name = '${user?.userMetadata?['full_name'] ?? ''}'.trim();
    // Closes the menu, then opens [go].
    Widget item(IconData icon, String label, VoidCallback go, {String? hint, Color color = Board.ink}) => ListTile(
          leading: Icon(icon, color: color),
          title: Text(label, style: hind(16, color: color, weight: FontWeight.w500)),
          subtitle: hint == null ? null : Text(hint, style: hind(13, color: Board.inkSoft)),
          onTap: () {
            Navigator.pop(context);
            go();
          },
        );
    Widget section(String label) => Padding(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 4),
          child: Text(label.toUpperCase(),
              style: hind(12, color: Board.inkSoft, weight: FontWeight.w600).copyWith(letterSpacing: 1.2)),
        );
    return Drawer(
      backgroundColor: Board.platform,
      child: SafeArea(
        child: ListView(padding: EdgeInsets.zero, children: [
          InkWell(
            onTap: () {
              Navigator.pop(context);
              _profile();
            },
            child: Container(
              color: Board.yellow,
              padding: const EdgeInsets.fromLTRB(16, 20, 16, 16),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text('SAFAR', style: boardType(16, weight: FontWeight.w700).copyWith(letterSpacing: 3)),
                const SizedBox(height: 12),
                Text(name.isEmpty ? 'Your profile' : name, style: boardType(28, weight: FontWeight.w700)),
                Text(user?.email ?? '', style: hind(14)),
              ]),
            ),
          ),
          section('Trips'),
          item(Icons.add, 'New trip', _newTrip),
          item(Icons.upload_file_outlined, 'Import spending', _import, hint: 'From a CSV or Excel file'),
          item(Icons.download_outlined, 'Export all spending', _exportAll, hint: 'Every trip, as Excel or CSV'),
          section('Organise'),
          item(Icons.category_outlined, 'Categories', () => Navigator.push(
              context, MaterialPageRoute(builder: (_) => const CategoriesScreen())), hint: 'Built in and your own, for every trip'),
          section('On this phone'),
          item(Icons.wallet_outlined, 'Documents', () => Navigator.push(
              context, MaterialPageRoute(builder: (_) => const WalletScreen())), hint: 'Tickets and IDs, locked'),
          section('Account'),
          item(Icons.person_outline, 'Profile', _profile),
          item(Icons.logout, 'Sign out', () => _account('out')),
          item(Icons.delete_forever_outlined, 'Delete account', () => _account('delete'), color: Board.signal),
          const SizedBox(height: 16),
        ]),
      ),
    );
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        backgroundColor: Board.platform,
        drawer: _drawer(),
        appBar: AppBar(
          backgroundColor: Board.platform,
          title: Text('Your trips', style: boardType(30, weight: FontWeight.w700)),
          actions: [
            IconButton(
              tooltip: 'Documents',
              icon: const Icon(Icons.wallet_outlined, color: Board.ink),
              onPressed: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const WalletScreen())),
            ),
          ],
        ),
        body: FutureBuilder<List<Trip>>(
          future: trips,
          builder: (context, s) {
            if (s.hasError) {
              return _message('Could not load your trips.', 'Check your connection, then try again.',
                  FilledButton(onPressed: _reload, child: const Text('Try again')));
            }
            if (!s.hasData) return const Center(child: CircularProgressIndicator(color: Board.ink));
            final all = s.data!;
            if (all.isEmpty) {
              return _message('No trips yet.', 'Add one to start logging what you spend.',
                  FilledButton.icon(onPressed: _newTrip, icon: const Icon(Icons.add), label: const Text('New trip')));
            }
            final now = DateTime.now();
            final b = boardIndex([for (final t in all) (t.start, t.end)], now);
            final rest = [for (var i = 0; i < all.length; i++) if (i != b) all[i]];
            final onNow = [for (final t in rest) if (tripPhase(t.start, t.end, now) == TripPhase.now) t];
            final coming = [for (final t in rest) if (tripPhase(t.start, t.end, now) == TripPhase.upcoming) t];
            // Most recent first for finished trips.
            final done = [for (final t in rest.reversed) if (tripPhase(t.start, t.end, now) == TripPhase.done) t];
            return RefreshIndicator(
              color: Board.ink,
              onRefresh: () async {
                _reload();
                await trips;
              },
              child: ListView(padding: const EdgeInsets.only(bottom: 96), children: [
                if (b >= 0)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
                    child: StationBoard(
                      name: all[b].name,
                      status: tripStatus(all[b].start, all[b].end, now),
                      dates: '${shortDate(all[b].start)} to ${shortDate(all[b].end)}',
                      spent: all[b].spent,
                      spentBefore: all[b].spentBefore,
                      budget: all[b].budget,
                      color: tripColor(all[b].color),
                      onTap: () => _open(all[b]),
                      menu: _menu(all[b], color: textOn(tripColor(all[b].color))),
                    ),
                  ),
                if (onNow.isNotEmpty) _group('Also on now', onNow, now),
                if (coming.isNotEmpty) _group('Coming up', coming, now),
                if (done.isNotEmpty) _group('Done', done, now),
              ]),
            );
          },
        ),
        floatingActionButton: FutureBuilder<List<Trip>>(
          future: trips,
          builder: (context, s) => (s.data?.isEmpty ?? true)
              ? const SizedBox.shrink()
              : FloatingActionButton.extended(
                  backgroundColor: Board.ink,
                  foregroundColor: Colors.white,
                  elevation: 0,
                  highlightElevation: 0,
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(6)),
                  onPressed: _newTrip,
                  icon: const Icon(Icons.add),
                  label: Text('New trip', style: boardType(20, color: Colors.white)),
                ),
        ),
      );

  Widget _message(String title, String body, Widget action) => Center(
        child: Padding(
          padding: const EdgeInsets.all(32),
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(title, style: boardType(30, weight: FontWeight.w700)),
            const SizedBox(height: 4),
            Text(body, style: hind(16, color: Board.inkSoft)),
            const SizedBox(height: 20),
            FilledButtonTheme(
              data: FilledButtonThemeData(
                style: FilledButton.styleFrom(backgroundColor: Board.ink, foregroundColor: Colors.white),
              ),
              child: action,
            ),
          ]),
        ),
      );
}

/// The trip card colours as round swatches. The chosen one shows a tick.
class ColorChoice extends StatelessWidget {
  const ColorChoice({super.key, required this.selected, required this.onPick, this.size = 44});
  final Color selected;
  final ValueChanged<Color> onPick;
  final double size;

  @override
  Widget build(BuildContext context) => Wrap(spacing: 10, runSpacing: 10, children: [
        for (final c in tripColors)
          Semantics(
            label: '${c.name} card',
            selected: c.color == selected,
            button: true,
            child: Tooltip(
              message: c.name,
              child: InkResponse(
                onTap: () => onPick(c.color),
                radius: size / 2 + 4,
                child: Container(
                  width: size,
                  height: size,
                  decoration: BoxDecoration(
                    color: c.color,
                    shape: BoxShape.circle,
                    // A ring marks the choice; light swatches also get a thin edge on the grey page.
                    border: Border.all(
                      color: c.color == selected ? Board.ink : Board.rule,
                      width: c.color == selected ? 3 : 1,
                    ),
                  ),
                  child: c.color == selected ? Icon(Icons.check, size: size * 0.5, color: textOn(c.color)) : null,
                ),
              ),
            ),
          ),
      ]);
}

/// A trip's page opened from the trip list (journal, wishlist), with a store of its own.
class _TripPage extends StatefulWidget {
  const _TripPage(this.trip, this.page);
  final Trip trip;
  final Widget Function(TripStore store, {Key? key}) page;

  @override
  State<_TripPage> createState() => _TripPageState();
}

class _TripPageState extends State<_TripPage> {
  late final store = TripStore(widget.trip)..load();

  @override
  void dispose() {
    store.dispose();
    super.dispose();
  }

  @override
  // Redraws once the trip's expenses arrive, so they can be linked.
  Widget build(BuildContext context) => ListenableBuilder(listenable: store, builder: (_, __) => widget.page(store));
}
