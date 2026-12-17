import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

import '../data.dart';
import '../money.dart';
import '../theme.dart';
import 'journey.dart' show rideTitle;

/// One page about a trip: what it cost against the budget, the dearest day, where the money
/// went, the rides, and who still owes whom. All figures are worked out on the phone.
class TripReportScreen extends StatefulWidget {
  const TripReportScreen(this.store, {super.key, this.owned = false});
  final TripStore store;

  /// Opened from the trip list, the screen made the store and closes it.
  final bool owned;
  @override
  State<TripReportScreen> createState() => _ReportState();
}

class _ReportState extends State<TripReportScreen> {
  final _page = GlobalKey();

  TripStore get s => widget.store;

  @override
  void dispose() {
    if (widget.owned) s.dispose();
    super.dispose();
  }
  Trip get t => s.trip;

  TripReport get _report => tripReport(t.budget, t.start, t.end, [
        for (final e in s.expenses)
          ReportEntry(
            label: e['mode'] != null ? rideTitle(e) : '${e['label']}',
            category: '${e['category']}',
            paise: e['amount_paise'] as int,
            day: DateTime.parse(e['ride_start'] ?? e['spent_on'] ?? '${e['created_at']}'.substring(0, 10)),
            mode: e['mode'] as String?,
          ),
      ]);

  List<String> get _owes => s.members.length < 2
      ? const []
      : [for (final x in settleUp(s.memberBalances)) '${s.memberName(x.from)} pays ${s.memberName(x.to)} ${rupees(x.paise)}'];

  List<String> _text(TripReport r) => [
        '${t.name}, ${shortDate(t.start)} to ${shortDate(t.end)}',
        ...reportLines(r),
        if (_owes.isNotEmpty) 'To settle up: ${_owes.join('; ')}.',
      ];

  Future<void> _shareImage() async {
    try {
      final box = _page.currentContext!.findRenderObject() as RenderRepaintBoundary;
      final image = await box.toImage(pixelRatio: 3);
      final png = await image.toByteData(format: ui.ImageByteFormat.png);
      final name = t.name.replaceAll(RegExp(r'[^A-Za-z0-9]+'), '_');
      final f = File('${(await getTemporaryDirectory()).path}/${name}_report.png');
      await f.writeAsBytes(png!.buffer.asUint8List());
      await SharePlus.instance.share(ShareParams(files: [XFile(f.path, mimeType: 'image/png')], text: '${t.name} trip report'));
    } catch (e) {
      if (mounted) toast(context, failMessage('Image not made', e));
    }
  }

  Widget _figure(String label, String value, {Color color = Board.ink}) => Expanded(
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(value, style: boardType(24, color: color, weight: FontWeight.w700)),
          Text(label, style: hind(13, color: Board.inkSoft)),
        ]),
      );

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: s,
        builder: (context, _) => s.loading
            ? const Scaffold(body: Center(child: CircularProgressIndicator()))
            : _build(context),
      );

  Widget _build(BuildContext context) {
    final r = _report;
    final over = r.budget > 0 && r.total > r.budget;
    final cats = categoryTotals([for (final e in s.expenses) ('${e['category']}', e['amount_paise'] as int)], s.ownCategories)
        .where((c) => c.$2 > 0)
        .toList()
      ..sort((a, b) => b.$2.compareTo(a.$2));
    return Scaffold(
      backgroundColor: Board.platform,
      appBar: AppBar(title: const Text('Trip report')),
      body: ListView(padding: const EdgeInsets.all(16), children: [
        // Everything inside the boundary goes into the shared image.
        RepaintBoundary(
          key: _page,
          child: Container(
            color: Colors.white,
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Container(
                color: tripColor(t.color),
                padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(t.name, style: boardType(30, color: textOn(tripColor(t.color)), weight: FontWeight.w700)),
                  Text('${shortDate(t.start)} to ${shortDate(t.end)} ${t.end.year}, ${r.days} ${r.days == 1 ? 'day' : 'days'}',
                      style: hind(14, color: textOn(tripColor(t.color)))),
                ]),
              ),
              Padding(
                padding: const EdgeInsets.all(16),
                child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                  Row(children: [
                    _figure('spent', rupees(r.total)),
                    if (r.budget > 0)
                      _figure(over ? 'over budget' : 'left of ${rupees(r.budget)}', rupees((r.budget - r.total).abs()),
                          color: over ? Board.signal : Board.settled),
                  ]),
                  const SizedBox(height: 12),
                  for (final line in reportLines(r))
                    Padding(padding: const EdgeInsets.only(bottom: 6), child: Text(line, style: hind(15))),
                  if (cats.isNotEmpty) ...[
                    const Divider(height: 24, color: Board.rule),
                    Text('Where it went', style: boardType(18)),
                    const SizedBox(height: 4),
                    for (final c in cats.take(6))
                      Padding(
                        padding: const EdgeInsets.symmetric(vertical: 2),
                        child: Row(children: [
                          Icon(categoryStyle(c.$1).$1, size: 18, color: Board.inkSoft),
                          const SizedBox(width: 8),
                          Expanded(child: Text('${c.$1[0].toUpperCase()}${c.$1.substring(1)}', style: hind(15))),
                          Text(rupees(c.$2), style: boardType(17)),
                          SizedBox(
                            width: 44,
                            child: Text('${r.total == 0 ? 0 : (c.$2 * 100 / r.total).round()}%',
                                textAlign: TextAlign.right, style: hind(13, color: Board.inkSoft)),
                          ),
                        ]),
                      ),
                  ],
                  if (_owes.isNotEmpty) ...[
                    const Divider(height: 24, color: Board.rule),
                    Text('To settle up', style: boardType(18)),
                    for (final o in _owes) Text(o, style: hind(15)),
                  ],
                  const SizedBox(height: 12),
                  Text('Made with Safar', style: hind(12, color: Board.inkSoft)),
                ]),
              ),
            ]),
          ),
        ),
        const SizedBox(height: 16),
        FilledButton.icon(
          style: FilledButton.styleFrom(backgroundColor: Board.ink, minimumSize: const Size.fromHeight(48)),
          onPressed: _shareImage,
          icon: const Icon(Icons.image_outlined),
          label: const Text('Share as image'),
        ),
        const SizedBox(height: 8),
        OutlinedButton.icon(
          style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(48)),
          onPressed: () => SharePlus.instance.share(ShareParams(text: _text(r).join('\n'))),
          icon: const Icon(Icons.notes),
          label: const Text('Share as text'),
        ),
      ]),
    );
  }
}
