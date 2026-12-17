import 'dart:async';
import 'dart:io';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';

import '../data.dart';
import '../money.dart';
import '../queue.dart';
import '../theme.dart';

class ChatScreen extends StatefulWidget {
  const ChatScreen(this.store, {super.key, required this.onDraft});
  final TripStore store;
  final ValueChanged<bool> onDraft; // tells Home a preview is waiting
  @override
  State<ChatScreen> createState() => ChatScreenState();
}

/// A preview waiting for the user's OK. Nothing is saved before that.
class _Draft {
  _Draft(this.key, this.items, this.source, this.filePath);
  final String key, source;
  final String? filePath;
  List<Row> items;
}

class ChatScreenState extends State<ChatScreen> {
  late final queue = Queue(widget.store.trip.id);
  final input = TextEditingController();
  final log = <(bool mine, String text)>[];
  _Draft? draft;
  bool busy = false;
  int waiting = 0;
  StreamSubscription? net;

  @override
  void initState() {
    super.initState();
    net = Connectivity().onConnectivityChanged.listen((_) => _drain());
    _drain();
  }

  @override
  void dispose() {
    net?.cancel();
    input.dispose();
    super.dispose();
  }

  void _say(String text, {bool mine = false}) => setState(() => log.add((mine, text)));

  Future<void> _submit({String? text, String? file}) async {
    final key = newKey();
    final kept = file == null ? null : await Queue.keep(file, key);
    await queue.add(Pending(key: key, text: text, file: kept));
    if (!mounted) return;
    _say(text ?? 'Bill: ${file!.split('/').last}', mine: true);
    await _drain();
  }

  /// Reads queued messages one at a time, oldest first.
  Future<void> _drain() async {
    if (busy || !mounted) return;
    busy = true;
    try {
      while (mounted) {
        final all = await queue.all();
        if (!mounted) return;
        setState(() => waiting = all.length);
        if (all.isEmpty) break;
        // Bills wait until the open preview is saved; text can still amend it.
        final ready = draft == null ? all : all.where((p) => p.file == null).toList();
        if (ready.isEmpty) break;
        final m = ready.first;

        String? path;
        try {
          if (m.file != null) path = await uploadBill(File(m.file!), '${m.key}-${newKey()}');
          final res = await callFunction('parse', {
            'trip_id': widget.store.trip.id,
            if (m.text != null) 'text': m.text,
            if (path != null) 'file_path': path,
            if (draft != null) 'draft': [for (final i in draft!.items) _forModel(i)],
          });
          if (!mounted) return;
          await queue.remove(m.key);
          final items = (res['items'] as List).map((e) => Map<String, dynamic>.from(e)).toList();
          for (final q in res['questions'] as List) {
            _say(q);
          }
          if (items.isNotEmpty) {
            setState(() {
              if (draft == null) {
                final source = path == null ? 'chat' : (path.endsWith('.pdf') ? 'pdf' : 'photo');
                draft = _Draft(m.key, items, source, path);
                widget.onDraft(true);
              } else {
                draft!.items = items;
              }
            });
          }
          if (m.file != null) unawaited(File(m.file!).delete().catchError((_) => File(m.file!)));
        } on ServerError catch (e) {
          // Busy or over the limit: keep it for later. Bad input: drop it.
          if (e.status == 429 || e.status >= 500) {
            if (mounted) _say('${e.message} Your message is kept.');
            break;
          }
          await queue.remove(m.key);
          if (mounted) _say(e.message);
        } catch (e) {
          debugPrint('queued: $e');
          if (mounted) _say('No connection. Saved on this phone, I will read it when you are back online.');
          break;
        }
      }
    } finally {
      busy = false;
    }
  }

  Row _forModel(Row i) => {
        if (i['expense_id'] != null) 'expense_id': i['expense_id'],
        'label': i['label'],
        'category': i['category'],
        'total_rupees': i['amount_paise'] / 100,
        'paid_rupees': i['paid_paise'] / 100,
        if (i['due_date'] != null) 'due_date': i['due_date'],
        if (i['payer_id'] != null) 'payer': widget.store.memberName(i['payer_id']),
        if (i['split_ids'] != null)
          'split_between': [for (final id in i['split_ids']) widget.store.memberName(id)],
      };

  Future<void> _save() async {
    final d = draft!;
    try {
      await saveItems(widget.store.trip.id, d.key, d.items, d.source, d.filePath);
      if (!mounted) return;
      _setDraft(null);
      final due = d.items.fold<int>(0, (s, i) => s + (i['amount_paise'] - i['paid_paise'] as int));
      _say('Saved ${d.items.length} ${d.items.length == 1 ? 'item' : 'items'}'
          '${due > 0 ? ', ${rupees(due)} due later' : ''}.');
      await widget.store.load();
      await _drain();
    } catch (e) {
      if (mounted) toast(context, 'Not saved. Check your connection and tap Save again.');
    }
  }

  void send(String text) => _submit(text: text);

  void _setDraft(_Draft? value) {
    setState(() => draft = value);
    widget.onDraft(value != null);
  }

  Future<void> attach() async {
    final choice = await showModalBottomSheet<String>(
      context: context,
      builder: (context) => SafeArea(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          for (final (id, label, icon) in const [
            ('camera', 'Photograph a bill', Icons.photo_camera),
            ('gallery', 'Pick a photo or screenshot', Icons.image),
            ('pdf', 'Attach a PDF', Icons.picture_as_pdf),
          ])
            ListTile(leading: Icon(icon), title: Text(label), onTap: () => Navigator.pop(context, id)),
        ]),
      ),
    );
    if (choice == null) return;
    String? path;
    if (choice == 'pdf') {
      final r = await FilePicker.platform.pickFiles(type: FileType.custom, allowedExtensions: ['pdf']);
      path = r?.files.single.path;
    } else {
      final x = await ImagePicker().pickImage(
          source: choice == 'camera' ? ImageSource.camera : ImageSource.gallery,
          maxWidth: 1600, imageQuality: 75);
      path = x?.path;
    }
    if (path == null) return;
    if (await File(path).length() > 8 * 1024 * 1024) {
      if (mounted) toast(context, 'That file is over 8 MB. Pick a smaller one.');
      return;
    }
    await _submit(file: path);
  }

  Widget _preview(_Draft d) => Card(
        margin: const EdgeInsets.symmetric(vertical: 8),
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            for (final i in d.items) ...[
              Row(children: [
                Expanded(child: Text('${i['action'] == 'update' ? 'Change: ' : ''}${i['label']} (${i['category']})')),
                Text(rupees(i['amount_paise']), style: numerals(20)),
              ]),
              if (i['paid_paise'] < i['amount_paise'])
                Text('Paid ${rupees(i['paid_paise'])}, ${rupees(i['amount_paise'] - i['paid_paise'])} due ${i['due_date'] ?? 'later'}',
                    style: const TextStyle(color: C.signal)),
              if (i['possible_duplicate'] != null)
                Text('Looks like "${i['possible_duplicate']}" already saved. Discard if it is the same.',
                    style: const TextStyle(color: C.signal)),
            ],
            Row(mainAxisAlignment: MainAxisAlignment.end, children: [
              TextButton(
                  onPressed: () {
                    _setDraft(null);
                    _drain();
                  },
                  child: const Text('Discard')),
              FilledButton(onPressed: _save, child: const Text('Save')),
            ]),
          ]),
        ),
      );

  @override
  Widget build(BuildContext context) {
    final rows = <Widget>[
      if (log.isEmpty && draft == null)
        const Padding(
          padding: EdgeInsets.all(24),
          child: Text('Type it all at once:\n"chai 20, auto 150, hotel 2000 paid 500, rest Sunday"',
              textAlign: TextAlign.center),
        ),
      for (final (mine, text) in log)
        Align(
          alignment: mine ? Alignment.centerRight : Alignment.centerLeft,
          child: Container(
            margin: const EdgeInsets.symmetric(vertical: 3),
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            constraints: const BoxConstraints(maxWidth: 300),
            decoration: BoxDecoration(
                color: mine ? C.blue : Colors.white, borderRadius: BorderRadius.circular(12)),
            child: Text(text, style: TextStyle(color: mine ? Colors.white : C.ink)),
          ),
        ),
      if (draft != null) _preview(draft!),
    ];
    return Column(children: [
      // Reversed, so the newest message stays in view.
      Expanded(child: ListView(reverse: true, padding: const EdgeInsets.all(12),
          children: rows.reversed.toList())),
      if (waiting > 0) Padding(
        padding: const EdgeInsets.all(4),
        child: InkWell(onTap: _drain, child: Text('$waiting waiting to be read. Tap to retry.')),
      ),
      Padding(
        padding: const EdgeInsets.fromLTRB(4, 0, 8, 8),
        child: Row(children: [
          IconButton(tooltip: 'Add a bill', onPressed: attach, icon: const Icon(Icons.attach_file)),
          Expanded(child: TextField(controller: input, minLines: 1, maxLines: 4, maxLength: 4000,
              decoration: const InputDecoration(hintText: 'What did you spend?', counterText: ''))),
          const SizedBox(width: 8),
          IconButton.filled(
              tooltip: 'Send',
              onPressed: () {
                final t = input.text.trim();
                if (t.isEmpty) return;
                input.clear();
                _submit(text: t);
              },
              icon: const Icon(Icons.send)),
        ]),
      ),
    ]);
  }
}
