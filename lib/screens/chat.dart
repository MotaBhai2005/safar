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
import 'categories.dart';
import 'journey.dart';

class ChatScreen extends StatefulWidget {
  const ChatScreen(this.store, {super.key, required this.onDraft});
  final TripStore store;
  final ValueChanged<bool> onDraft; // tells Home a preview is waiting
  @override
  State<ChatScreen> createState() => ChatScreenState();
}

/// A preview waiting for the user's OK. Nothing is saved before that.
class Draft {
  Draft(this.key, this.items, this.source, this.filePath, [this.plans = const [], this.money = const []]);
  final String key, source;
  final String? filePath;
  List<Json> items;

  /// Changed trip days, as validated by the server: day_no, note, and maybe amount_paise, weight.
  List<Json> plans;

  /// Money between people: from_member, to_member, amount_paise, kind, note.
  List<Json> money;

  Json toJson() => {'key': key, 'items': items, 'source': source, 'file': filePath, 'plans': plans, 'money': money};

  static Draft fromJson(Json j) {
    List<Json> rows(Object? v) => [for (final r in (v as List? ?? const [])) Map<String, dynamic>.from(r as Map)];
    return Draft(j['key'], rows(j['items']), j['source'], j['file'], rows(j['plans']), rows(j['money']));
  }
}


const _effort = ['', 'light', 'normal', 'heavy'];

class ChatScreenState extends State<ChatScreen> {
  late final queue = Queue(widget.store.trip.id);
  late final memory = ChatMemory(widget.store.trip.id);
  bool restored = false;
  final input = TextEditingController();
  final log = <(bool mine, String text)>[];
  Draft? draft;
  bool busy = false;
  int waiting = 0;
  StreamSubscription? net;

  @override
  void initState() {
    super.initState();
    _restore();
  }

  /// Brings back the chat and any unsaved preview from last time, then reads what is queued.
  Future<void> _restore() async {
    final m = await memory.load();
    if (!mounted) return;
    setState(() {
      log.insertAll(0, m.log);
      if (m.draft != null && draft == null) {
        try {
          draft = Draft.fromJson(m.draft!);
        } catch (e) {
          debugPrint('old preview not restored: $e');
        }
      }
      restored = true;
    });
    if (draft != null) widget.onDraft(true);
    net = Connectivity().onConnectivityChanged.listen((_) => _drain());
    _drain();
  }

  /// Every change to the chat or the preview is kept on the phone (see [ChatMemory]).
  @override
  void setState(VoidCallback fn) {
    super.setState(fn);
    if (restored) unawaited(memory.save(log, draft?.toJson()));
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
            if (draft != null && draft!.money.isNotEmpty)
              'draft_money': [for (final x in draft!.money) _moneyForModel(x)],
            // The chat before this message, so "that one" and "same for Kiran" make sense.
            'history': [for (final (mine, t) in _before(m.text)) {'mine': mine, 'text': t}],
            if (draft != null && draft!.plans.isNotEmpty)
              'draft_plans': [
                for (final p in draft!.plans)
                  {
                    'day': p['day_no'],
                    'note': p['note'],
                    if (p['weight'] != null) 'effort': _effort[p['weight']],
                    if (p['amount_paise'] != null) 'estimate_rupees': p['amount_paise'] / 100,
                  },
              ],
          });
          if (!mounted) return;
          await queue.remove(m.key);
          final items = (res['items'] as List).map((e) => Map<String, dynamic>.from(e)).toList();
          final plans = ((res['day_plans'] as List?) ?? const []).map((e) => Map<String, dynamic>.from(e)).toList();
          final money = ((res['money'] as List?) ?? const []).map((e) => Map<String, dynamic>.from(e)).toList();
          for (final q in res['questions'] as List) {
            _say(q);
          }
          // A bill with nothing to preview is never saved, so its upload goes.
          if (path != null && items.isEmpty && plans.isEmpty && money.isEmpty) unawaited(removeBill(path));
          if (items.isNotEmpty || plans.isNotEmpty || money.isNotEmpty) {
            setState(() {
              if (draft == null) {
                final source = path == null ? 'chat' : (path.endsWith('.pdf') ? 'pdf' : 'photo');
                draft = Draft(m.key, items, source, path, plans, money);
                widget.onDraft(true);
              } else {
                // An amendment returns the whole draft; days it does not mention stay.
                if (items.isNotEmpty) draft!.items = items;
                if (money.isNotEmpty) draft!.money = money;
                draft!.plans = [
                  ...draft!.plans.where((p) => !plans.any((n) => n['day_no'] == p['day_no'])),
                  ...plans,
                ]..sort((a, b) => (a['day_no'] as int).compareTo(b['day_no'] as int));
              }
            });
          }
          if (m.file != null) unawaited(File(m.file!).delete().catchError((_) => File(m.file!)));
        } on ServerError catch (e) {
          // The next try uploads it again, so this copy is not needed either way.
          if (path != null) unawaited(removeBill(path));
          // Busy or over the limit: keep it for later. Bad input: drop it.
          if (e.status == 429 || e.status >= 500) {
            if (mounted) _say('${e.message} Your message is kept.');
            break;
          }
          await queue.remove(m.key);
          if (mounted) _say(e.message);
        } catch (e) {
          debugPrint('queued: $e');
          if (path != null) unawaited(removeBill(path));
          if (mounted) _say('No connection. Saved on this phone, I will read it when you are back online.');
          break;
        }
      }
    } finally {
      busy = false;
    }
  }

  /// Up to eight chat lines before the message [text], oldest first.
  List<(bool, String)> _before(String? text) {
    var end = log.length;
    final i = text == null ? -1 : log.lastIndexWhere((l) => l.$1 && l.$2 == text);
    if (i >= 0) end = i;
    return log.sublist(end > 8 ? end - 8 : 0, end);
  }

  Json _moneyForModel(Json x) {
    final from = widget.store.memberName(x['from_member']), to = widget.store.memberName(x['to_member']);
    return {
      'kind': x['kind'] == 'settle' ? 'paid_back' : x['kind'],
      // validate.ts stores "who owes whom" with whom first; turn it back.
      'who': x['kind'] == 'owes' ? to : from,
      'whom': x['kind'] == 'owes' ? from : to,
      'amount_rupees': x['amount_paise'] / 100,
      if (x['note'] != null) 'note': x['note'],
    };
  }

  Json _forModel(Json i) => {
        if (i['expense_id'] != null) 'expense_id': i['expense_id'],
        'label': i['label'],
        'category': i['category'],
        'total_rupees': i['amount_paise'] / 100,
        'paid_rupees': i['paid_paise'] / 100,
        if (i['due_date'] != null) 'due_date': i['due_date'],
        if (i['spent_on'] != null) 'spent_on': i['spent_on'],
        if (i['payer_id'] != null) 'payer': widget.store.memberName(i['payer_id']),
        if (i['split_ids'] != null)
          'split_between': [for (final id in i['split_ids']) widget.store.memberName(id)],
        for (final k in ['mode', 'leg', 'from_place', 'to_place', 'train_no'])
          if (i[k] != null) k: i[k],
        if (i['ride_start'] != null) 'travel_date': i['ride_start'],
        if (i['ride_end'] != null) 'arrive_date': i['ride_end'],
        if (i['passengers'] != null)
          'passengers': [
            for (final p in i['passengers']) {'name': p['name'], if (p['seat'] != null) 'seat': p['seat']},
          ],
        if (i['booking_ref'] != null) 'booking_ref': i['booking_ref'],
      };

  /// Trip dates the draft's tickets suggest, when they fall outside the trip.
  (DateTime, DateTime)? _widerTrip(Draft d) {
    final t = widget.store.trip;
    return suggestTripDates(t.start, t.end, [
      for (final i in d.items)
        if (i['mode'] != null && i['ride_start'] != null)
          (DateTime.parse(i['ride_start']), i['ride_end'] == null ? null : DateTime.parse(i['ride_end']), '${i['leg']}'),
    ]);
  }

  Future<void> _widen((DateTime, DateTime) to) async {
    final t = widget.store.trip;
    try {
      await updateTrip(t, t.name, t.budget, to.$1, to.$2, color: t.color);
      t.row['start_date'] = isoDay(to.$1);
      t.row['end_date'] = isoDay(to.$2);
      await widget.store.load();
      if (mounted) {
        setState(() {});
        toast(context, 'Trip now ${shortDate(to.$1)} to ${shortDate(to.$2)}.');
      }
    } catch (e) {
      if (mounted) toast(context, failMessage('Trip dates not changed', e));
    }
  }

  /// Members a ticket names, in the order on it.
  List<String> _travellers(Json i) => [
        for (final p in (i['passengers'] as List?) ?? const [])
          if (p['member_id'] != null) p['member_id'] as String,
      ];

  Future<void> _save() async {
    final d = draft!;
    try {
      if (d.items.isNotEmpty) await saveItems(widget.store.trip.id, d.key, d.items, d.source, d.filePath);
      // Saved once; a retry after a failure here does not add the items again (same key).
      if (d.money.isNotEmpty) await saveMoney(widget.store.trip.id, d.key, d.money);
      if (d.plans.isNotEmpty) await widget.store.savePlans(d.plans);
      if (!mounted) return;
      _setDraft(null);
      final due = d.items.fold<int>(0, (s, i) => s + ((i['amount_paise'] as int) - (i['paid_paise'] as int)));
      final n = d.plans.length;
      _say([
        if (d.items.isNotEmpty)
          'Saved ${d.items.length} ${d.items.length == 1 ? 'item' : 'items'}${due > 0 ? ', ${rupees(due)} due later' : ''}.',
        if (d.money.isNotEmpty) 'Recorded ${d.money.length} money ${d.money.length == 1 ? 'entry' : 'entries'} (More, then Group).',
        if (n > 0) 'Plan saved for $n ${n == 1 ? 'day' : 'days'}.',
      ].join(' '));
      await widget.store.load();
      await _drain();
    } catch (e) {
      if (mounted) toast(context, failMessage('Not saved. Tap Save again', e));
    }
  }

  void send(String text) => _submit(text: text);

  /// A bill or payment screenshot shared into Safar from another app.
  void sendFile(String path) => _submit(file: path);

  void _setDraft(Draft? value) {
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
      final f = await FilePicker.pickFile(type: FileType.custom, allowedExtensions: ['pdf']);
      path = f?.path;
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

  Widget _preview(Draft d) => Card(
        margin: const EdgeInsets.symmetric(vertical: 8),
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            for (final i in d.items) ...[
              Row(children: [
                Expanded(child: Text('${i['action'] == 'update' ? 'Change: ' : ''}${i['label']}')),
                Text(rupees(i['amount_paise']), style: numerals(20)),
              ]),
              // The category can be changed before saving.
              Align(
                alignment: Alignment.centerLeft,
                child: ActionChip(
                  visualDensity: VisualDensity.compact,
                  avatar: Icon(categoryStyle(i['category']).$1, size: 16),
                  label: Text('${i['category']}'),
                  tooltip: 'Change category',
                  onPressed: () async {
                    final n = await pickCategory(context, widget.store, i['label'], i['category']);
                    if (n != null && mounted) {
                      i['category'] = n;
                      _setDraft(d);
                    }
                  },
                ),
              ),
              if (i['mode'] != null)
                Row(children: [
                  Icon(modeIcon(i['mode']), size: 18, color: C.blue),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text('${rideTitle(i)}, ${rideDates(i)}, ${(legs[i['leg']] ?? '').toLowerCase()}',
                        style: const TextStyle(color: C.muted)),
                  ),
                ]),
              if (i['passengers'] != null)
                Padding(
                  padding: const EdgeInsets.only(top: 2),
                  child: Text(
                    [
                      for (final p in i['passengers'])
                        '${p['member_id'] != null ? widget.store.memberName(p['member_id']) : p['name']}'
                            '${p['seat'] != null ? ' (${p['seat']})' : ''}',
                    ].join(', ') +
                        (i['booking_ref'] != null ? '. PNR ${i['booking_ref']}' : ''),
                    style: const TextStyle(color: C.muted),
                  ),
                )
              else if (i['booking_ref'] != null)
                Text('Booking ${i['booking_ref']}', style: const TextStyle(color: C.muted)),
              // Who travels is not who pays, so the split is offered, not made.
              if (_travellers(i).length > 1 && i['split_ids'] == null)
                Align(
                  alignment: Alignment.centerLeft,
                  child: TextButton.icon(
                    icon: const Icon(Icons.group_outlined, size: 18),
                    label: Text('Split between ${_travellers(i).map(widget.store.memberName).join(', ')}'),
                    onPressed: () => setState(() => i['split_ids'] = _travellers(i)),
                  ),
                )
              else if (i['split_ids'] != null && (i['split_ids'] as List).length > 1)
                Row(children: [
                  Expanded(
                    child: Text(
                      'Split between ${(i['split_ids'] as List).map((id) => widget.store.memberName(id)).join(', ')}, '
                      '${rupees((i['amount_paise'] as int) ~/ (i['split_ids'] as List).length)} each'
                      '${i['split_from_ticket'] == true ? ', as on the ticket' : ''}',
                      style: const TextStyle(color: C.muted),
                    ),
                  ),
                  // Someone may have paid for the others as a gift: one tap makes it yours alone.
                  if (i['split_from_ticket'] == true)
                    TextButton(
                      onPressed: () => setState(() => i
                        ..remove('split_ids')
                        ..remove('split_from_ticket')),
                      child: const Text('Don\'t split'),
                    ),
                ]),
              if (i['spent_on'] != null)
                Text(
                    'Bought ${shortDate(DateTime.parse(i['spent_on']))}'
                    '${widget.store.isBeforeTrip(i) ? ', before the trip. Comes off the budget.' : ''}',
                    style: const TextStyle(color: C.muted)),
              if (i['paid_paise'] < i['amount_paise'])
                Text('Paid ${rupees(i['paid_paise'])}, ${rupees(i['amount_paise'] - i['paid_paise'])} due ${i['due_date'] ?? 'later'}',
                    style: const TextStyle(color: C.signal)),
              if (i['possible_duplicate'] != null)
                Text('Looks like "${i['possible_duplicate']}" already saved. Discard if it is the same.',
                    style: const TextStyle(color: C.signal)),
            ],
            if (d.money.isNotEmpty) ...[
              if (d.items.isNotEmpty) const Divider(height: 20),
              Text('Money between people', style: numerals(16)),
              for (final x in d.money)
                Padding(
                  padding: const EdgeInsets.only(top: 6),
                  child: Row(children: [
                    Expanded(child: Text(moneyLine(x, widget.store.memberName))),
                    Text(rupees(x['amount_paise']), style: numerals(16)),
                  ]),
                ),
              const SizedBox(height: 8),
            ],
            if (d.plans.isNotEmpty) ..._planPreview(d),
            if (_widerTrip(d) case final to?)
              Container(
                margin: const EdgeInsets.only(top: 8),
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(color: C.sky, borderRadius: BorderRadius.circular(10)),
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text('This ticket runs outside the trip, '
                      '${shortDate(widget.store.trip.start)} to ${shortDate(widget.store.trip.end)}.'),
                  Align(
                    alignment: Alignment.centerRight,
                    child: TextButton(
                      onPressed: () => _widen(to),
                      child: Text('Change trip to ${shortDate(to.$1)} to ${shortDate(to.$2)}'),
                    ),
                  ),
                ]),
              ),
            Row(mainAxisAlignment: MainAxisAlignment.end, children: [
              TextButton(
                  onPressed: () {
                    if (d.filePath != null) unawaited(removeBill(d.filePath!));
                    _setDraft(null);
                    _drain();
                  },
                  child: const Text('Discard')),
              FilledButton(onPressed: _save, child: const Text('Save')),
            ]),
          ]),
        ),
      );

  /// The changed days, each with what it gets once saved.
  List<Widget> _planPreview(Draft d) {
    final s = widget.store;
    final merged = s.withChanges(d.plans);
    final budgets = dayBudgets(s.trip.budget, s.totalBefore, s.tripDays, merged);
    return [
      if (d.items.isNotEmpty) const Divider(height: 20),
      Text('Day plan', style: numerals(16)),
      for (final p in d.plans)
        Padding(
          padding: const EdgeInsets.only(top: 6),
          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text('Day ${p['day_no']}, ${shortDate(s.trip.start.add(Duration(days: p['day_no'] - 1)))}',
                    style: const TextStyle(fontWeight: FontWeight.w600)),
                if (merged[p['day_no']]!.note.isNotEmpty) Text(merged[p['day_no']]!.note),
                if (merged[p['day_no']]!.amount == null)
                  Text('${_effort[merged[p['day_no']]!.weight]} day, shares the rest of the budget',
                      style: const TextStyle(color: C.muted, fontSize: 13)),
              ]),
            ),
            Text('${merged[p['day_no']]!.amount == null ? 'about ' : ''}${rupees(budgets[p['day_no'] - 1])}',
                style: numerals(16)),
          ]),
        ),
      if (s.trip.budget == 0)
        const Padding(
          padding: EdgeInsets.only(top: 6),
          child: Text('Set a budget for the trip to share it across days.', style: TextStyle(color: C.muted)),
        ),
      const SizedBox(height: 8),
    ];
  }

  @override
  Widget build(BuildContext context) {
    final rows = <Widget>[
      if (log.isEmpty && draft == null)
        const Padding(
          padding: EdgeInsets.all(24),
          child: Text('Type it all at once:\n"chai 20, auto 150, hotel 2000 paid 500, rest Sunday"\n\n'
              'Or plan your days:\n"day 1 travel to Dehradun 3000, day 3 trek, day 4 rest"',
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
