import 'dart:io';

import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:image_picker/image_picker.dart';

import '../data.dart';
import '../journal.dart';
import '../money.dart';
import '../theme.dart';

/// Journal writing: a quiet serif, so it reads like a notebook and not like a form.
TextStyle _prose(double size, {Color color = C.ink, FontStyle? style}) =>
    GoogleFonts.lora(fontSize: size, height: 1.55, color: color, fontStyle: style);

const _paper = Color(0xFFFBF8F2); // warm page behind the entries
const _rule = Color(0xFFE4DCCB); // the timeline's line

String _time(DateTime d) {
  final h = d.hour % 12 == 0 ? 12 : d.hour % 12;
  return '$h:${d.minute.toString().padLeft(2, '0')} ${d.hour < 12 ? 'am' : 'pm'}';
}

/// The trip's journal: entries on a timeline, newest first, or all its photos in a grid.
class JournalScreen extends StatefulWidget {
  const JournalScreen(this.store, {super.key});
  final TripStore store;

  @override
  State<JournalScreen> createState() => _JournalState();
}

class _JournalState extends State<JournalScreen> {
  late final journal = Journal(widget.store.trip.id);
  bool loading = true, photos = false;

  @override
  void initState() {
    super.initState();
    journal.load().then((_) {
      if (mounted) setState(() => loading = false);
    });
  }

  Future<void> _write([JournalEntry? entry]) async {
    final changed = await Navigator.push<bool>(
        context, MaterialPageRoute(builder: (_) => JournalEditor(widget.store, journal, entry: entry)));
    if (changed == true && mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final t = widget.store.trip;
    return Scaffold(
      backgroundColor: _paper,
      appBar: AppBar(
        backgroundColor: _paper,
        title: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text('Journal', style: numerals(20)),
          Text('${t.name}, ${shortDate(t.start)} to ${shortDate(t.end)}',
              style: const TextStyle(fontSize: 13, color: C.muted)),
        ]),
        actions: [
          if (journal.entries.isNotEmpty)
            IconButton(
              tooltip: photos ? 'Show entries' : 'Show all photos',
              icon: Icon(photos ? Icons.view_agenda_outlined : Icons.photo_library_outlined),
              onPressed: () => setState(() => photos = !photos),
            ),
        ],
      ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: () => _write(),
        icon: const Icon(Icons.edit_outlined),
        label: const Text('Write an entry'),
      ),
      body: loading
          ? const Center(child: CircularProgressIndicator())
          : journal.entries.isEmpty
              ? _empty()
              : photos
                  ? _grid()
                  : _timeline(),
    );
  }

  Widget _empty() => Center(
        child: Padding(
          padding: const EdgeInsets.all(32),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            const Icon(Icons.auto_stories_outlined, size: 48, color: C.muted),
            const SizedBox(height: 16),
            Text('Nothing written yet', style: _prose(20)),
            const SizedBox(height: 8),
            Text('Write what you saw and felt, and add the photos you want to keep with it. '
                'It stays on this phone.',
                textAlign: TextAlign.center, style: _prose(15, color: C.muted)),
          ]),
        ),
      );

  Widget _timeline() {
    final t = widget.store.trip;
    final groups = journalTimeline(journal.entries, t.start, t.end);
    return ListView(padding: const EdgeInsets.fromLTRB(16, 8, 16, 96), children: [
      for (final g in groups) ...[
        Padding(
          padding: const EdgeInsets.only(top: 16, bottom: 8),
          child: Row(children: [
            Container(width: 10, height: 10, decoration: const BoxDecoration(color: C.blue, shape: BoxShape.circle)),
            const SizedBox(width: 10),
            Text(g.label, style: numerals(15, color: C.navy)),
          ]),
        ),
        for (final e in g.entries)
          // The line down the left joins a day's entries.
          IntrinsicHeight(
            child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Container(width: 2, margin: const EdgeInsets.only(left: 4, right: 14), color: _rule),
              Expanded(child: Padding(padding: const EdgeInsets.only(bottom: 14), child: _card(e))),
            ]),
          ),
      ],
    ]);
  }

  Widget _card(JournalEntry e) {
    final expense = widget.store.expenses.where((x) => x['id'] == e.expenseId).firstOrNull;
    return Material(
      color: Colors.white,
      borderRadius: BorderRadius.circular(16),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: () => _write(e),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          if (e.photos.isNotEmpty) _Mosaic(journal, e, onOpen: (i) => _view(e, i)),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 14, 16, 16),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text([_time(e.at), if (e.place != null) e.place!].join('  ·  '),
                  style: const TextStyle(fontSize: 12, color: C.muted, letterSpacing: 0.3)),
              if (e.title.trim().isNotEmpty) ...[
                const SizedBox(height: 4),
                Text(e.title, style: _prose(19).copyWith(fontWeight: FontWeight.w600)),
              ],
              if (e.body.trim().isNotEmpty) ...[
                const SizedBox(height: 6),
                Text(e.body, style: _prose(15.5), maxLines: 8, overflow: TextOverflow.fade),
              ],
              if (expense != null) ...[
                const SizedBox(height: 10),
                Row(children: [
                  Icon(categoryStyle(expense['category']).$1, size: 16, color: C.muted),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text('${expense['label']}, ${rupees(expense['amount_paise'])}',
                        style: const TextStyle(fontSize: 13, color: C.muted)),
                  ),
                ]),
              ],
            ]),
          ),
        ]),
      ),
    );
  }

  Widget _grid() {
    final all = journal.allPhotos;
    return FutureBuilder<Directory>(
      future: journal.dir,
      builder: (context, snap) => !snap.hasData
          ? const SizedBox()
          : GridView.builder(
              padding: const EdgeInsets.fromLTRB(4, 4, 4, 96),
              gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                  crossAxisCount: 3, mainAxisSpacing: 4, crossAxisSpacing: 4),
              itemCount: all.length,
              itemBuilder: (_, i) => GestureDetector(
                onTap: () => _viewAll(i),
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(6),
                  child: Image.file(journal.photo(snap.data!, all[i].$2), fit: BoxFit.cover, cacheWidth: 400,
                      errorBuilder: (_, __, ___) => const ColoredBox(color: _rule)),
                ),
              ),
            ),
    );
  }

  Future<void> _view(JournalEntry e, int i) async {
    final d = await journal.dir;
    if (!mounted) return;
    Navigator.push(context, MaterialPageRoute(builder: (_) => PhotoViewer(
          [for (final p in e.photos) (journal.photo(d, p), _caption(e))], start: i)));
  }

  Future<void> _viewAll(int i) async {
    final d = await journal.dir;
    if (!mounted) return;
    Navigator.push(context, MaterialPageRoute(builder: (_) => PhotoViewer(
          [for (final (e, p) in journal.allPhotos) (journal.photo(d, p), _caption(e))], start: i)));
  }

  String _caption(JournalEntry e) =>
      [if (e.title.trim().isNotEmpty) e.title.trim(), '${weekday(e.at)} ${shortDate(e.at)}', if (e.place != null) e.place!]
          .join('  ·  ');
}

/// An entry's photos: one wide, two side by side, three as one tall and two stacked, more
/// as four with a count on the last.
class _Mosaic extends StatelessWidget {
  const _Mosaic(this.journal, this.entry, {required this.onOpen});
  final Journal journal;
  final JournalEntry entry;
  final ValueChanged<int> onOpen;

  @override
  Widget build(BuildContext context) => FutureBuilder<Directory>(
        future: journal.dir,
        builder: (context, snap) {
          if (!snap.hasData) return const AspectRatio(aspectRatio: 4 / 3, child: ColoredBox(color: _rule));
          final p = entry.photos;
          Widget tile(int i, {String? more}) => Expanded(
                child: GestureDetector(
                  onTap: () => onOpen(i),
                  child: Stack(fit: StackFit.expand, children: [
                    Image.file(journal.photo(snap.data!, p[i]), fit: BoxFit.cover, cacheWidth: 900,
                        errorBuilder: (_, __, ___) => const ColoredBox(color: _rule,
                            child: Icon(Icons.broken_image_outlined, color: C.muted))),
                    if (more != null)
                      ColoredBox(
                        color: Colors.black45,
                        child: Center(child: Text(more, style: numerals(24, color: Colors.white))),
                      ),
                  ]),
                ),
              );
          const gap = SizedBox(width: 2, height: 2);
          final Widget body = switch (p.length) {
            1 => Row(children: [tile(0)]),
            2 => Row(children: [tile(0), gap, tile(1)]),
            3 => Row(children: [
                Expanded(flex: 2, child: Column(children: [tile(0)])),
                gap,
                Expanded(child: Column(children: [tile(1), gap, tile(2)])),
              ]),
            _ => Column(children: [
                Expanded(child: Row(children: [tile(0), gap, tile(1)])),
                gap,
                Expanded(child: Row(children: [tile(2), gap, tile(3, more: p.length > 4 ? '+${p.length - 4}' : null)])),
              ]),
          };
          return AspectRatio(aspectRatio: p.length == 2 ? 2 : 4 / 3, child: body);
        },
      );
}

/// Photos full screen: swipe between them, pinch to zoom.
class PhotoViewer extends StatefulWidget {
  const PhotoViewer(this.photos, {super.key, this.start = 0});
  final List<(File, String)> photos; // file, caption
  final int start;

  @override
  State<PhotoViewer> createState() => _PhotoViewerState();
}

class _PhotoViewerState extends State<PhotoViewer> {
  late final pages = PageController(initialPage: widget.start);
  late int at = widget.start;

  @override
  void dispose() {
    pages.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        backgroundColor: Colors.black,
        appBar: AppBar(
          backgroundColor: Colors.black,
          foregroundColor: Colors.white,
          title: Text('${at + 1} of ${widget.photos.length}', style: const TextStyle(color: Colors.white)),
        ),
        body: Column(children: [
          Expanded(
            child: PageView.builder(
              controller: pages,
              itemCount: widget.photos.length,
              onPageChanged: (i) => setState(() => at = i),
              itemBuilder: (_, i) => InteractiveViewer(
                maxScale: 5,
                child: Center(
                  child: Image.file(widget.photos[i].$1,
                      errorBuilder: (_, __, ___) => const Icon(Icons.broken_image_outlined, color: Colors.white54)),
                ),
              ),
            ),
          ),
          SafeArea(
            top: false,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
              child: Text(widget.photos[at].$2, textAlign: TextAlign.center,
                  style: _prose(15, color: Colors.white70, style: FontStyle.italic)),
            ),
          ),
        ]),
      );
}

/// Writing or changing an entry. Only what is written and the photos matter; when, where and
/// which expense are optional chips above.
class JournalEditor extends StatefulWidget {
  const JournalEditor(this.store, this.journal, {super.key, this.entry});
  final TripStore store;
  final Journal journal;
  final JournalEntry? entry;

  @override
  State<JournalEditor> createState() => _EditorState();
}

class _EditorState extends State<JournalEditor> {
  late final JournalEntry e = widget.entry == null
      ? JournalEntry(id: Journal.newId(), at: _defaultTime())
      : JournalEntry.fromJson(widget.entry!.toJson()); // a copy, so leaving without saving changes nothing
  late final title = TextEditingController(text: e.title), body = TextEditingController(text: e.body);
  final added = <String>{}; // photos copied in during this edit
  bool saving = false;

  /// Now, or for a trip already over, its last evening, so the entry lands inside the trip.
  DateTime _defaultTime() {
    final t = widget.store.trip, now = DateTime.now();
    final end = DateTime(t.end.year, t.end.month, t.end.day, 20);
    return now.isAfter(end.add(const Duration(days: 1))) ? end : now;
  }

  bool get _dirty {
    final o = widget.entry;
    return added.isNotEmpty ||
        title.text != (o?.title ?? '') ||
        body.text != (o?.body ?? '') ||
        e.place != o?.place ||
        e.expenseId != o?.expenseId ||
        (o != null && (e.at != o.at || e.photos.join('|') != o.photos.join('|')));
  }

  @override
  void dispose() {
    title.dispose();
    body.dispose();
    super.dispose();
  }

  Future<void> _addPhotos() async {
    final picked = await ImagePicker().pickMultiImage(maxWidth: 2048, imageQuality: 85);
    for (final x in picked) {
      final name = await widget.journal.addPhoto(x.path);
      added.add(name);
      e.photos.add(name);
    }
    if (mounted) setState(() {});
  }

  Future<void> _pickWhen() async {
    final t = widget.store.trip;
    final day = await showDatePicker(
      context: context,
      initialDate: e.at,
      firstDate: t.start.subtract(const Duration(days: 365)),
      lastDate: t.end.add(const Duration(days: 365)),
      helpText: 'When was this?',
    );
    if (day == null || !mounted) return;
    final time = await showTimePicker(context: context, initialTime: TimeOfDay.fromDateTime(e.at));
    setState(() => e.at = DateTime(day.year, day.month, day.day, time?.hour ?? e.at.hour, time?.minute ?? e.at.minute));
  }

  Future<void> _pickPlace() async {
    final c = TextEditingController(text: e.place ?? '');
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Where was this?'),
        content: TextField(controller: c, autofocus: true, maxLength: 60,
            decoration: const InputDecoration(hintText: 'For example, Har Ki Pauri'),
            onSubmitted: (_) => Navigator.pop(context, true)),
        actions: [
          if (e.place != null) TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Remove place')),
          FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('Set place')),
        ],
      ),
    );
    if (ok == null) return;
    setState(() => e.place = ok && c.text.trim().isNotEmpty ? c.text.trim() : null);
  }

  Future<void> _pickExpense() async {
    final list = [...widget.store.expenses]..sort((a, b) => '${b['spent_on']}'.compareTo('${a['spent_on']}'));
    final picked = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      builder: (context) => SafeArea(
        child: ConstrainedBox(
          constraints: BoxConstraints(maxHeight: MediaQuery.of(context).size.height * 0.7),
          child: ListView(shrinkWrap: true, children: [
            Padding(padding: const EdgeInsets.all(16), child: Text('Goes with which expense?', style: numerals(18))),
            if (e.expenseId != null)
              ListTile(leading: const Icon(Icons.link_off), title: const Text('None'),
                  onTap: () => Navigator.pop(context, '')),
            if (list.isEmpty) const ListTile(title: Text('No expenses on this trip yet.')),
            for (final x in list)
              ListTile(
                leading: Icon(categoryStyle(x['category']).$1),
                title: Text(x['label']),
                subtitle: Text(shortDate(DateTime.parse(x['spent_on']))),
                trailing: Text(rupees(x['amount_paise']), style: numerals(15)),
                selected: x['id'] == e.expenseId,
                onTap: () => Navigator.pop(context, x['id'] as String),
              ),
          ]),
        ),
      ),
    );
    if (picked == null) return;
    setState(() => e.expenseId = picked.isEmpty ? null : picked);
  }

  Future<void> _save() async {
    e.title = title.text.trim();
    e.body = body.text.trim();
    if (e.isEmpty) {
      toast(context, 'Write something or add a photo first.');
      return;
    }
    setState(() => saving = true);
    try {
      await widget.journal.save(e);
      // Photos added and then removed again in this edit are not kept.
      await widget.journal.discardPhotos(added);
      if (mounted) Navigator.pop(context, true);
    } catch (err) {
      if (mounted) {
        setState(() => saving = false);
        toast(context, 'Not saved: $err');
      }
    }
  }

  Future<void> _delete() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Delete this entry?'),
        content: const Text('Its writing and its copies of the photos are removed. Photos in your gallery stay.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: const Text('Keep')),
          FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('Delete entry')),
        ],
      ),
    );
    if (ok != true) return;
    await widget.journal.delete(widget.entry!);
    await widget.journal.discardPhotos(added);
    if (mounted) Navigator.pop(context, true);
  }

  /// Leaving without saving: confirm if anything changed, and drop the photos copied in.
  Future<void> _leave() async {
    if (_dirty) {
      final go = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('Leave without saving?'),
          actions: [
            TextButton(onPressed: () => Navigator.pop(context), child: const Text('Keep writing')),
            FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('Leave')),
          ],
        ),
      );
      if (go != true) return;
    }
    await widget.journal.discardPhotos(added);
    if (mounted) Navigator.pop(context, false);
  }

  @override
  Widget build(BuildContext context) {
    final expense = widget.store.expenses.where((x) => x['id'] == e.expenseId).firstOrNull;
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _leave();
      },
      child: Scaffold(
        backgroundColor: _paper,
        appBar: AppBar(
          backgroundColor: _paper,
          title: Text(widget.entry == null ? 'New entry' : 'Entry'),
          actions: [
            if (widget.entry != null)
              IconButton(tooltip: 'Delete entry', icon: const Icon(Icons.delete_outline), onPressed: _delete),
            Padding(
              padding: const EdgeInsets.only(right: 8),
              child: FilledButton(onPressed: saving ? null : _save, child: const Text('Save entry')),
            ),
          ],
        ),
        body: ListView(padding: const EdgeInsets.fromLTRB(20, 8, 20, 32), children: [
          Wrap(spacing: 8, runSpacing: 8, children: [
            ActionChip(
              avatar: const Icon(Icons.schedule, size: 18),
              label: Text('${weekday(e.at)} ${shortDate(e.at)}, ${_time(e.at)}'),
              onPressed: _pickWhen,
            ),
            ActionChip(
              avatar: const Icon(Icons.place_outlined, size: 18),
              label: Text(e.place ?? 'Add place'),
              onPressed: _pickPlace,
            ),
            ActionChip(
              avatar: const Icon(Icons.receipt_long_outlined, size: 18),
              label: Text(expense == null ? 'Link an expense' : '${expense['label']}, ${rupees(expense['amount_paise'])}'),
              onPressed: _pickExpense,
            ),
          ]),
          const SizedBox(height: 16),
          SizedBox(
            height: 112,
            child: ListView(scrollDirection: Axis.horizontal, children: [
              _AddPhotos(onTap: _addPhotos),
              FutureBuilder<Directory>(
                future: widget.journal.dir,
                builder: (context, snap) => !snap.hasData
                    ? const SizedBox()
                    : ReorderableListView(
                        // Long-press and drag to change the order; the first photo leads the card.
                        shrinkWrap: true,
                        scrollDirection: Axis.horizontal,
                        buildDefaultDragHandles: false,
                        physics: const NeverScrollableScrollPhysics(),
                        onReorderItem: (from, to) => setState(() => e.photos.insert(to, e.photos.removeAt(from))),
                        children: [
                          for (final (i, p) in e.photos.indexed)
                            ReorderableDelayedDragStartListener(
                              key: ValueKey(p),
                              index: i,
                              child: Padding(
                                padding: const EdgeInsets.only(left: 8),
                                child: Stack(children: [
                                  ClipRRect(
                                    borderRadius: BorderRadius.circular(12),
                                    child: Image.file(widget.journal.photo(snap.data!, p),
                                        width: 112, height: 112, fit: BoxFit.cover, cacheWidth: 300),
                                  ),
                                  Positioned(
                                    right: 4,
                                    top: 4,
                                    child: IconButton.filledTonal(
                                      visualDensity: VisualDensity.compact,
                                      tooltip: 'Remove photo',
                                      icon: const Icon(Icons.close, size: 16),
                                      onPressed: () => setState(() => e.photos.remove(p)),
                                    ),
                                  ),
                                ]),
                              ),
                            ),
                        ],
                      ),
              ),
            ]),
          ),
          const SizedBox(height: 20),
          TextField(
            controller: title,
            maxLength: 80,
            textCapitalization: TextCapitalization.sentences,
            style: _prose(22).copyWith(fontWeight: FontWeight.w600),
            decoration: InputDecoration(
              hintText: 'Title, if you like',
              hintStyle: _prose(22, color: C.muted),
              border: InputBorder.none,
              counterText: '',
            ),
          ),
          TextField(
            controller: body,
            autofocus: widget.entry == null,
            maxLines: null,
            minLines: 10,
            keyboardType: TextInputType.multiline,
            textCapitalization: TextCapitalization.sentences,
            style: _prose(17),
            decoration: InputDecoration(
              hintText: 'What happened? What do you want to remember?',
              hintStyle: _prose(17, color: C.muted, style: FontStyle.italic),
              border: InputBorder.none,
            ),
          ),
        ]),
      ),
    );
  }
}

class _AddPhotos extends StatelessWidget {
  const _AddPhotos({required this.onTap});
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Material(
        color: Colors.white,
        borderRadius: BorderRadius.circular(12),
        child: InkWell(
          borderRadius: BorderRadius.circular(12),
          onTap: onTap,
          child: const SizedBox(
            width: 112,
            height: 112,
            child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
              Icon(Icons.add_photo_alternate_outlined, color: C.blue),
              SizedBox(height: 6),
              Text('Add photos', style: TextStyle(color: C.blue)),
            ]),
          ),
        ),
      );
}
