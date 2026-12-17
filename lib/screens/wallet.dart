import 'dart:io';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:local_auth/local_auth.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

import '../data.dart' show failMessage;
import '../theme.dart';
import '../wallet.dart';

IconData docIcon(String kind) => switch (kind) {
      'ticket' => Icons.confirmation_number_outlined,
      'id' => Icons.badge_outlined,
      'stay' => Icons.hotel_outlined,
      'insurance' => Icons.health_and_safety_outlined,
      'permit' => Icons.assignment_outlined,
      _ => Icons.description_outlined,
    };

/// The documents wallet. Locked behind the phone's fingerprint, face or screen lock; locks
/// again whenever Safar goes to the background. Works offline: nothing here is on a server.
class WalletScreen extends StatefulWidget {
  const WalletScreen({super.key, this.tripId, this.tripName, this.addFile});
  final String? tripId, tripName; // opened from a trip: new documents belong to it

  /// A file shared into Safar, to add once unlocked.
  final String? addFile;
  @override
  State<WalletScreen> createState() => _WalletState();
}

class _WalletState extends State<WalletScreen> with WidgetsBindingObserver {
  Wallet? wallet;
  String? problem;
  bool unlocking = false, picking = false, thisTrip = false;
  late String? addFile = widget.addFile;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    secureScreen(true);
    thisTrip = widget.tripId != null;
    _unlock();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    secureScreen(false);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState s) {
    // Leaving the app locks the wallet and drops what was read. Our own pickers are exempt.
    if (s == AppLifecycleState.paused && !picking && wallet != null) {
      Navigator.of(context).popUntil((r) => r.settings.name != _docRoute);
      setState(() => wallet = null);
    }
    if (s == AppLifecycleState.resumed && wallet == null && !unlocking && !picking) _unlock();
  }

  Future<void> _unlock() async {
    setState(() {
      unlocking = true;
      problem = null;
    });
    try {
      final auth = LocalAuthentication();
      if (!await auth.isDeviceSupported()) {
        setState(() => problem = 'Set a screen lock on this phone first (Settings, then Lock screen). '
            'The wallet opens only with your fingerprint, face or screen lock.');
        return;
      }
      final ok = await auth.authenticate(localizedReason: 'Unlock your documents', persistAcrossBackgrounding: true);
      if (!ok) {
        setState(() => problem = 'Locked. Unlock to see your documents.');
        return;
      }
      final w = await Wallet.load();
      if (!mounted) return;
      setState(() => wallet = w);
      if (addFile != null) {
        final f = addFile!;
        addFile = null;
        await _save(f);
      }
    } on LocalAuthException catch (e) {
      setState(() => problem = 'Locked. ${e.description ?? 'Try again.'}');
    } catch (e) {
      setState(() => problem = failMessage('Wallet not opened', e));
    } finally {
      if (mounted) setState(() => unlocking = false);
    }
  }

  Future<void> _add() async {
    final how = await showModalBottomSheet<String>(
      context: context,
      builder: (context) => SafeArea(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          for (final (id, label, icon) in const [
            ('camera', 'Photograph a document', Icons.photo_camera),
            ('gallery', 'Pick a photo or screenshot', Icons.image),
            ('pdf', 'Pick a PDF', Icons.picture_as_pdf),
          ])
            ListTile(leading: Icon(icon), title: Text(label), onTap: () => Navigator.pop(context, id)),
        ]),
      ),
    );
    if (how == null) return;
    picking = true;
    String? path;
    try {
      if (how == 'pdf') {
        path = (await FilePicker.pickFile(type: FileType.custom, allowedExtensions: ['pdf']))?.path;
      } else {
        // Large enough that QR codes and small print stay readable.
        path = (await ImagePicker().pickImage(
                source: how == 'camera' ? ImageSource.camera : ImageSource.gallery, maxWidth: 2400, imageQuality: 88))
            ?.path;
      }
    } finally {
      picking = false;
    }
    if (path != null) await _save(path);
  }

  /// Asks for a name and kind, encrypts the file into the wallet, and removes the plain copy
  /// the picker or the share left in the app's cache.
  Future<void> _save(String path) async {
    final file = File(path);
    if (await file.length() > 15 * 1024 * 1024) {
      if (mounted) toast(context, 'That file is over 15 MB. Pick a smaller one.');
      return;
    }
    final base = file.uri.pathSegments.last.replaceAll(RegExp(r'\.[A-Za-z0-9]+$'), '');
    final meta = await _details(
        name: base.startsWith('image_picker') || base.startsWith('shared_') || base.startsWith('scaled_') ? '' : base,
        kind: 'ticket',
        forTrip: widget.tripId != null,
        isNew: true);
    if (meta == null || !mounted) return _dropCopy(file);
    try {
      final bytes = await file.readAsBytes();
      await wallet!.add(bytes,
          name: meta.name,
          kind: meta.kind,
          type: path.toLowerCase().endsWith('.pdf') ? 'pdf' : 'image',
          tripId: meta.forTrip ? widget.tripId : null,
          tripName: meta.forTrip ? widget.tripName : null);
      if (mounted) {
        setState(() {});
        toast(context, 'Added to your documents.');
      }
    } catch (e) {
      if (mounted) toast(context, failMessage('Not added', e));
    } finally {
      await _dropCopy(file);
    }
  }

  Future<void> _dropCopy(File f) async {
    final cache = (await getTemporaryDirectory()).parent.path;
    try {
      if (f.path.startsWith(cache) && await f.exists()) await f.delete();
    } catch (_) {}
  }

  Future<({String name, String kind, bool forTrip})?> _details(
      {required String name, required String kind, required bool forTrip, bool isNew = false}) {
    final ctl = TextEditingController(text: name);
    var k = kind, ft = forTrip;
    return showModalBottomSheet<({String name, String kind, bool forTrip})>(
      context: context,
      isScrollControlled: true,
      builder: (context) => StatefulBuilder(
        builder: (context, set) => Padding(
          padding: EdgeInsets.fromLTRB(16, 20, 16, 16 + MediaQuery.of(context).viewInsets.bottom),
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Text(isNew ? 'Name this document' : 'Edit document', style: numerals(20)),
            TextField(
              controller: ctl,
              autofocus: name.isEmpty,
              maxLength: 60,
              decoration: const InputDecoration(labelText: 'Name', hintText: 'Train to Delhi, Aadhaar, Hotel Ganga'),
            ),
            Wrap(spacing: 6, runSpacing: 6, children: [
              for (final e in docKinds.entries)
                ChoiceChip(
                  avatar: Icon(docIcon(e.key), size: 18),
                  label: Text(e.value),
                  selected: k == e.key,
                  showCheckmark: false,
                  onSelected: (_) => set(() => k = e.key),
                ),
            ]),
            if (widget.tripId != null)
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: Text('For ${widget.tripName}'),
                value: ft,
                onChanged: (v) => set(() => ft = v),
              ),
            if (k == 'id')
              const Padding(
                padding: EdgeInsets.only(top: 6),
                child: Text('IDs stay in the wallet: they cannot be shared to other apps from here.',
                    style: TextStyle(color: C.muted)),
              ),
            const SizedBox(height: 12),
            FilledButton(
              onPressed: () => Navigator.pop(
                  context, (name: ctl.text.trim().isEmpty ? docKinds[k]! : ctl.text.trim(), kind: k, forTrip: ft)),
              child: Text(isNew ? 'Add to wallet' : 'Save changes'),
            ),
          ]),
        ),
      ),
    );
  }

  Future<void> _open(Doc d) async {
    await Navigator.of(context).push(MaterialPageRoute(
      settings: const RouteSettings(name: _docRoute),
      builder: (_) => _DocView(
        wallet!,
        d,
        onEdit: () async {
          final m = await _details(name: d.name, kind: d.kind, forTrip: d.tripId != null && d.tripId == widget.tripId);
          if (m == null) return;
          d
            ..name = m.name
            ..kind = m.kind;
          if (widget.tripId != null) {
            d
              ..tripId = m.forTrip ? widget.tripId : (d.tripId == widget.tripId ? null : d.tripId)
              ..tripName = m.forTrip ? widget.tripName : (d.tripId == null ? null : d.tripName);
          }
          await wallet!.update(d);
        },
      ),
    ));
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final w = wallet;
    final shown = w == null ? <Doc>[] : [for (final d in w.docs) if (!thisTrip || d.tripId == widget.tripId) d];
    return Scaffold(
      appBar: AppBar(title: const Text('Documents')),
      floatingActionButton: w == null
          ? null
          : FloatingActionButton.extended(onPressed: _add, icon: const Icon(Icons.add), label: const Text('Add document')),
      body: w == null
          ? Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Column(mainAxisSize: MainAxisSize.min, children: [
                  const Icon(Icons.lock_outline, size: 48, color: C.blue),
                  const SizedBox(height: 12),
                  Text(problem ?? 'Unlocking…', textAlign: TextAlign.center),
                  const SizedBox(height: 12),
                  if (problem != null && !unlocking) FilledButton(onPressed: _unlock, child: const Text('Unlock')),
                ]),
              ),
            )
          : ListView(padding: const EdgeInsets.fromLTRB(16, 8, 16, 96), children: [
              const Text('Kept only on this phone, encrypted. Never uploaded, never read by the AI. '
                  'Opens without internet.', style: TextStyle(color: C.muted)),
              if (widget.tripId != null)
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Wrap(spacing: 6, children: [
                    ChoiceChip(label: Text('${widget.tripName}'), selected: thisTrip, onSelected: (_) => setState(() => thisTrip = true)),
                    ChoiceChip(label: const Text('All documents'), selected: !thisTrip, onSelected: (_) => setState(() => thisTrip = false)),
                  ]),
                ),
              const SizedBox(height: 8),
              if (shown.isEmpty)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 32),
                  child: Text(
                      thisTrip
                          ? 'No documents for this trip yet. Add tickets, bookings and IDs to have them offline.'
                          : 'No documents yet. Add tickets, bookings and IDs to have them offline.',
                      textAlign: TextAlign.center,
                      style: const TextStyle(color: C.muted)),
                ),
              for (final d in shown)
                Panel(
                  padding: EdgeInsets.zero,
                  child: ListTile(
                    onTap: () => _open(d),
                    leading: CircleAvatar(backgroundColor: C.sky, child: Icon(docIcon(d.kind), color: C.blue)),
                    title: Text(d.name),
                    subtitle: Text([docKinds[d.kind] ?? 'Other', if (d.tripName != null) d.tripName!, if (d.type == 'pdf') 'PDF']
                        .join(', ')),
                    trailing: const Icon(Icons.chevron_right),
                  ),
                ),
            ]),
    );
  }
}

const _docRoute = 'wallet-doc';

class _DocView extends StatefulWidget {
  const _DocView(this.wallet, this.doc, {required this.onEdit});
  final Wallet wallet;
  final Doc doc;
  final Future<void> Function() onEdit;
  @override
  State<_DocView> createState() => _DocViewState();
}

class _DocViewState extends State<_DocView> {
  Future<List<Uint8List>>? pages;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    pages ??= widget.doc.type == 'pdf'
        ? widget.wallet.pdfPages(widget.doc, (MediaQuery.of(context).size.width * MediaQuery.of(context).devicePixelRatio * 1.5).round())
        : widget.wallet.read(widget.doc).then((b) => [b]);
  }

  Future<void> _share() async {
    try {
      final f = await widget.wallet.exportCopy(widget.doc);
      await SharePlus.instance.share(ShareParams(
          files: [XFile(f.path, mimeType: widget.doc.type == 'pdf' ? 'application/pdf' : 'image/jpeg')], text: widget.doc.name));
    } catch (e) {
      if (mounted) toast(context, failMessage('Not shared', e));
    }
  }

  Future<void> _delete() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('Delete ${widget.doc.name}?'),
        content: const Text('It is removed from this phone. There is no other copy in Safar.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Keep')),
          FilledButton(
              style: FilledButton.styleFrom(backgroundColor: C.signal),
              onPressed: () => Navigator.pop(context, true),
              child: const Text('Delete')),
        ],
      ),
    );
    if (ok != true) return;
    await widget.wallet.remove(widget.doc);
    if (mounted) Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        backgroundColor: Colors.white,
        appBar: AppBar(
          title: Text(widget.doc.name),
          actions: [
            IconButton(
              tooltip: 'Rename or change type',
              icon: const Icon(Icons.edit_outlined),
              onPressed: () async {
                await widget.onEdit();
                if (mounted) setState(() {});
              },
            ),
            if (widget.doc.shareable) IconButton(tooltip: 'Share a copy', icon: const Icon(Icons.share_outlined), onPressed: _share),
            IconButton(tooltip: 'Delete', icon: const Icon(Icons.delete_outline), onPressed: _delete),
          ],
        ),
        body: FutureBuilder(
          future: pages,
          builder: (context, snap) {
            if (snap.hasError) {
              return Center(child: Text(failMessage('Could not open it', snap.error!), textAlign: TextAlign.center));
            }
            if (!snap.hasData) return const Center(child: CircularProgressIndicator());
            // Pinch to zoom, e.g. to show a QR code or a PNR to the ticket checker.
            return InteractiveViewer(
              maxScale: 6,
              child: ListView(padding: const EdgeInsets.all(8), children: [
                for (final p in snap.data!)
                  Padding(padding: const EdgeInsets.only(bottom: 8), child: Image.memory(p, gaplessPlayback: true)),
              ]),
            );
          },
        ),
      );
}
