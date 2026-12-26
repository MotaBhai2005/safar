import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart' hide Path;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:url_launcher/url_launcher.dart';

import '../alarm.dart';
import '../data.dart';
import '../geo.dart';
import '../money.dart';
import '../queue.dart' show newKey;
import '../running.dart';
import '../theme.dart';
import '../wake.dart';
import 'train.dart';
import 'wallet.dart';

const modes = [
  'train',
  'bus',
  'taxi',
  'auto',
  'flight',
  'metro',
  'car',
  'bike',
  'boat',
  'other'
];
const legs = {
  'going': 'On the way there',
  'local': 'Getting around',
  'return': 'On the way back'
};

IconData modeIcon(String? mode) => switch (mode) {
      'train' => Icons.train,
      'bus' => Icons.directions_bus,
      'taxi' => Icons.local_taxi,
      'auto' => Icons.electric_rickshaw,
      'flight' => Icons.flight,
      'metro' => Icons.subway,
      'car' => Icons.directions_car,
      'bike' => Icons.two_wheeler,
      'boat' => Icons.directions_boat,
      _ => Icons.commute,
    };

String _cap(String s) =>
    s.isEmpty ? s : '${s[0].toUpperCase()}${s.substring(1)}';

/// When a ride runs: its own dates if given, else the day it was paid for (today for a new
/// item in a preview, which has neither yet).
DateTime rideDay(Json e) {
  final d = e['ride_start'] ?? e['spent_on'];
  return d == null ? DateUtils.dateOnly(DateTime.now()) : DateTime.parse(d);
}

/// "17 Dec" or "17 to 18 Dec" for an overnight ride.
String rideDates(Json e) {
  final a = rideDay(e);
  final b = e['ride_end'] == null ? null : DateTime.parse(e['ride_end']);
  if (b == null || !b.isAfter(a)) return shortDate(a);
  return a.month == b.month
      ? '${a.day} to ${shortDate(b)}'
      : '${shortDate(a)} to ${shortDate(b)}';
}

/// "Bus, Dehradun to Uttarkashi" or "Train 12801, Puri to Delhi".
String rideTitle(Json e) {
  final how = e['mode'] == 'train' && e['train_no'] != null
      ? 'Train ${e['train_no']}'
      : _cap('${e['mode']}');
  final from = e['from_place'], to = e['to_place'];
  final where = from != null && to != null
      ? '$from to $to'
      : (to != null ? 'to $to' : (from != null ? 'from $from' : ''));
  return where.isEmpty ? how : '$how, $where';
}

/// The Journey tab: each ride as a ticket, in travel order, grouped into the way there,
/// getting around and the way back. No network calls: a ticket shows only what was saved;
/// the map (and any train lookup) waits for a tap.
class JourneyTab extends StatelessWidget {
  const JourneyTab(this.store, {super.key});
  final TripStore store;

  @override
  Widget build(BuildContext context) {
    final rides = [for (final e in store.expenses) if (e['mode'] != null) e]
      ..sort((a, b) => rideDay(a).compareTo(rideDay(b)));
    int sum(Iterable<Json> l) => l.fold(0, (a, e) => a + (e['amount_paise'] as int));
    return ColoredBox(
      color: Board.platform,
      child: RefreshIndicator(
        onRefresh: store.load,
        child: ValueListenableBuilder(
          valueListenable: wakeOn,
          builder: (context, wake, _) => ListView(
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 24),
            children: [
              Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text('Your rides', style: boardType(30, weight: FontWeight.w700)),
                    Text(
                      rides.isEmpty
                          ? 'Trains, buses, taxis and flights'
                          : '${rides.length} ${rides.length == 1 ? 'ride' : 'rides'}, ${rupees(sum(rides))}',
                      style: hind(15, color: Board.inkSoft),
                    ),
                  ]),
                ),
                FilledButton.icon(
                  style: FilledButton.styleFrom(
                    backgroundColor: Board.ink,
                    foregroundColor: Colors.white,
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(6)),
                  ),
                  onPressed: () => addRide(context, store),
                  icon: const Icon(Icons.add),
                  label: const Text('Add a ride'),
                ),
              ]),
              const SizedBox(height: 12),
              if (rides.isEmpty) const _EmptyTicket(),
              for (final leg in legs.keys)
                if (rides.any((e) => e['leg'] == leg)) ...[
                  Padding(
                    padding: const EdgeInsets.fromLTRB(2, 10, 2, 8),
                    child: Row(children: [
                      Expanded(child: Text(legs[leg]!, style: boardType(20))),
                      Text(rupees(sum(rides.where((e) => e['leg'] == leg))),
                          style: boardType(18, color: Board.inkSoft)),
                    ]),
                  ),
                  for (final e in rides.where((e) => e['leg'] == leg))
                    Padding(
                      padding: const EdgeInsets.only(bottom: 10),
                      child: RideTicket(
                        e,
                        alarm: e['mode'] == 'train' && wake != null && wake.train == '${e['train_no']}',
                        onTap: () => Navigator.push(
                            context, MaterialPageRoute(builder: (_) => RideScreen(store, e))),
                      ),
                    ),
                ],
              const SizedBox(height: 16),
              _link(context, Icons.wallet_outlined, 'Documents', 'Tickets, bookings and IDs, offline and locked',
                  () => WalletScreen(tripId: store.trip.id, tripName: store.trip.name)),
              _link(context, Icons.search, 'Look up any train', 'Halts, times and where you are on the route',
                  () => Scaffold(appBar: AppBar(title: const Text('Train lookup')), body: const TrainScreen())),
            ],
          ),
        ),
      ),
    );
  }

  Widget _link(BuildContext context, IconData icon, String title, String sub, Widget Function() page) => InkWell(
        onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => page())),
        child: Container(
          padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 2),
          decoration: const BoxDecoration(border: Border(top: BorderSide(color: Board.rule))),
          child: Row(children: [
            Icon(icon, color: Board.ink),
            const SizedBox(width: 14),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(title, style: boardType(19)),
                Text(sub, style: hind(14, color: Board.inkSoft)),
              ]),
            ),
            const Icon(Icons.chevron_right, color: Board.inkSoft),
          ]),
        ),
      );
}

/// A ride drawn as a ticket: the route in large type on the left, the fare on a stub behind
/// a perforation. White paper on platform grey, no shadow.
class RideTicket extends StatelessWidget {
  const RideTicket(this.ride, {super.key, this.alarm = false, this.onTap});
  final Json ride;
  final bool alarm;
  final VoidCallback? onTap;

  static const stub = 96.0;

  @override
  Widget build(BuildContext context) {
    // Non-breaking spaces keep "New Delhi" on one line when the route wraps.
    String? keep(Object? v) => (v as String?)?.replaceAll(' ', '\u00A0');
    final from = keep(ride['from_place']), to = keep(ride['to_place']);
    final what = ride['mode'] == 'train' && ride['train_no'] != null ? 'Train ${ride['train_no']}' : _cap('${ride['mode']}');
    final place = boardType(25, weight: FontWeight.w700);
    const shape = TicketShape(stub);
    return Semantics(
      button: true,
      excludeSemantics: true,
      label: '${rideTitle(ride)}, ${rideDates(ride)}, ${rupees(ride['amount_paise'])}${alarm ? ', wake-me alarm on' : ''}',
      child: Material(
        color: Colors.white,
        shape: shape,
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          customBorder: shape,
          child: IntrinsicHeight(
            child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(14, 12, 12, 12),
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Row(children: [
                      Icon(modeIcon(ride['mode']), size: 18, color: Board.ink),
                      const SizedBox(width: 6),
                      Expanded(child: Text(what, style: hind(14, weight: FontWeight.w600))),
                      if (alarm) ...[
                        const Icon(Icons.alarm_on, size: 16, color: Board.ink),
                        const SizedBox(width: 3),
                        Text('Alarm on', style: hind(12)),
                      ],
                    ]),
                    const SizedBox(height: 6),
                    // One line that wraps, so long station names are never cut short.
                    Text.rich(
                      from != null && to != null
                          ? TextSpan(children: [
                              TextSpan(text: '$from '),
                              const WidgetSpan(
                                alignment: PlaceholderAlignment.middle,
                                child: Icon(Icons.arrow_forward, size: 18, color: Board.inkSoft),
                              ),
                              TextSpan(text: ' $to'),
                            ])
                          : TextSpan(text: to != null ? 'To $to' : (from != null ? 'From $from' : what)),
                      style: place.copyWith(height: 1.1),
                      maxLines: 3,
                      overflow: TextOverflow.ellipsis,
                    ),
                    const SizedBox(height: 4),
                    Text(rideDates(ride), style: hind(14, color: Board.inkSoft)),
                  ]),
                ),
              ),
              const CustomPaint(painter: _Perforation(), child: SizedBox(width: 1)),
              SizedBox(
                width: stub,
                child: Center(
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 8),
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Text(rupees(ride['amount_paise']), style: boardType(24, weight: FontWeight.w700)),
                    ),
                  ),
                ),
              ),
            ]),
          ),
        ),
      ),
    );
  }
}

/// A ticket's outline: rounded corners, with a notch punched top and bottom where the stub
/// tears off ([stub] from the right edge).
class TicketShape extends ShapeBorder {
  const TicketShape(this.stub, {this.notch = 7, this.radius = 6});
  final double stub, notch, radius;

  @override
  EdgeInsetsGeometry get dimensions => EdgeInsets.zero;

  @override
  Path getOuterPath(Rect rect, {TextDirection? textDirection}) {
    final x = rect.right - stub - 0.5;
    final body = Path()..addRRect(RRect.fromRectAndRadius(rect, Radius.circular(radius)));
    final holes = Path()
      ..addOval(Rect.fromCircle(center: Offset(x, rect.top), radius: notch))
      ..addOval(Rect.fromCircle(center: Offset(x, rect.bottom), radius: notch));
    return Path.combine(PathOperation.difference, body, holes);
  }

  @override
  Path getInnerPath(Rect rect, {TextDirection? textDirection}) => getOuterPath(rect);

  @override
  void paint(Canvas canvas, Rect rect, {TextDirection? textDirection}) => canvas.drawPath(
      getOuterPath(rect),
      Paint()
        ..style = PaintingStyle.stroke
        ..color = Board.rule);

  @override
  ShapeBorder scale(double t) => TicketShape(stub * t, notch: notch * t, radius: radius * t);
}

const _perf = Color(0xFFB4BCC8);

class _Perforation extends CustomPainter {
  const _Perforation();
  @override
  void paint(Canvas canvas, Size size) {
    final p = Paint()
      ..color = _perf
      ..strokeWidth = 1.2;
    for (var y = 11.0; y < size.height - 11; y += 7) {
      canvas.drawLine(Offset(0.5, y), Offset(0.5, (y + 3.5).clamp(0, size.height - 11)), p);
    }
  }

  @override
  bool shouldRepaint(_Perforation old) => false;
}

/// Where the first ticket will go: the ticket's outline, dashed, with what to do.
class _EmptyTicket extends StatelessWidget {
  const _EmptyTicket();
  @override
  Widget build(BuildContext context) => CustomPaint(
        painter: const _DashedTicket(),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 18, RideTicket.stub + 12, 18),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('No rides yet', style: boardType(24, weight: FontWeight.w700, color: Board.inkSoft)),
            const SizedBox(height: 4),
            Text('Add one here, or tell the chat: "bus Dehradun to Uttarkashi 450" or '
                '"12801 Puri to Delhi 1800 on 17 Dec". Tap a ride to see it on a map.',
                style: hind(14, color: Board.inkSoft)),
          ]),
        ),
      );
}

class _DashedTicket extends CustomPainter {
  const _DashedTicket();
  @override
  void paint(Canvas canvas, Size size) {
    final p = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.2
      ..color = _perf;
    final outline = const TicketShape(RideTicket.stub).getOuterPath(Offset.zero & size);
    for (final m in outline.computeMetrics()) {
      for (var d = 0.0; d < m.length; d += 10) {
        canvas.drawPath(m.extractPath(d, d + 5), p);
      }
    }
    // The stub's tear line.
    final x = size.width - RideTicket.stub;
    for (var y = 11.0; y < size.height - 11; y += 7) {
      canvas.drawLine(Offset(x, y), Offset(x, y + 3.5), p);
    }
  }

  @override
  bool shouldRepaint(_DashedTicket old) => false;
}

/// Log a ride by hand: how, from where to where, what it cost, and when.
Future<void> addRide(BuildContext context, TripStore store) async {
  final t = store.trip;
  var mode = 'bus';
  final from = TextEditingController(),
      to = TextEditingController(),
      amount = TextEditingController();
  final trainNo = TextEditingController();
  var start = DateUtils.dateOnly(DateTime.now());
  DateTime? end;
  String? leg; // null: worked out from the date
  final ok = await showModalBottomSheet<bool>(
    context: context,
    isScrollControlled: true,
    builder: (context) => StatefulBuilder(
      builder: (context, set) {
        final shownLeg = leg ?? guessLeg(start, t.start, t.end);
        Future<DateTime?> pick(DateTime initial, String help,
                {DateTime? first}) =>
            showDatePicker(
                context: context,
                initialDate: initial,
                firstDate: first ?? DateTime(2020),
                lastDate: DateTime(2035),
                helpText: help);
        return Padding(
          padding: EdgeInsets.fromLTRB(
              16, 20, 16, 16 + MediaQuery.of(context).viewInsets.bottom),
          child: SingleChildScrollView(
            child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text('Add a ride', style: numerals(20)),
                  const SizedBox(height: 10),
                  Wrap(spacing: 6, runSpacing: 6, children: [
                    for (final m in modes)
                      ChoiceChip(
                        avatar: Icon(modeIcon(m), size: 18),
                        label: Text(_cap(m)),
                        selected: mode == m,
                        showCheckmark: false,
                        onSelected: (_) => set(() => mode = m),
                      ),
                  ]),
                  if (mode == 'train')
                    TextField(
                      controller: trainNo,
                      keyboardType: TextInputType.number,
                      maxLength: 5,
                      decoration: const InputDecoration(
                          labelText: 'Train number (for the route map)',
                          counterText: ''),
                    ),
                  Row(children: [
                    Expanded(
                        child: TextField(
                            controller: from,
                            decoration:
                                const InputDecoration(labelText: 'From'))),
                    const SizedBox(width: 8),
                    Expanded(
                        child: TextField(
                            controller: to,
                            decoration:
                                const InputDecoration(labelText: 'To'))),
                  ]),
                  TextField(
                      controller: amount,
                      keyboardType: TextInputType.number,
                      decoration: const InputDecoration(
                          labelText: 'Cost', prefixText: '₹ ')),
                  const SizedBox(height: 10),
                  Wrap(
                      spacing: 8,
                      runSpacing: 6,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        ActionChip(
                          avatar: const Icon(Icons.event, size: 18),
                          label: Text('On ${shortDate(start)}'),
                          onPressed: () async {
                            final d = await pick(start, 'Ride date');
                            if (d != null) set(() => start = d);
                          },
                        ),
                        ActionChip(
                          avatar: const Icon(Icons.event_available, size: 18),
                          label: Text(end == null
                              ? 'Arrives same day'
                              : 'Arrives ${shortDate(end!)}'),
                          onPressed: () async {
                            final d = await pick(end ?? start, 'Arrives on',
                                first: start);
                            if (d != null) {
                              set(() => end = d.isAfter(start) ? d : null);
                            }
                          },
                        ),
                      ]),
                  const SizedBox(height: 6),
                  SegmentedButton<String>(
                    segments: [
                      for (final l in legs.entries)
                        ButtonSegment(
                            value: l.key,
                            label: Text(l.value, textAlign: TextAlign.center))
                    ],
                    selected: {shownLeg},
                    showSelectedIcon: false,
                    onSelectionChanged: (v) => set(() => leg = v.first),
                  ),
                  const SizedBox(height: 12),
                  FilledButton(
                      onPressed: () => Navigator.pop(context, true),
                      child: const Text('Save ride')),
                ]),
          ),
        );
      },
    ),
  );
  if (ok != true || !context.mounted) return;
  final paise = parseAmount(amount.text);
  if (paise == null) {
    toast(context, 'Add what the ride cost.');
    return;
  }
  String? place(TextEditingController c) => c.text.trim().isEmpty
      ? null
      : c.text.trim().substring(0, c.text.trim().length.clamp(0, 60));
  final item = <String, dynamic>{
    'action': 'add',
    'label': rideTitle({
      'mode': mode,
      'from_place': place(from),
      'to_place': place(to),
      'train_no': null
    }),
    'category': 'travel',
    'amount_paise': paise,
    'paid_paise': paise,
    'spent_on': isoDay(start),
    'mode': mode,
    'leg': leg ?? guessLeg(start, t.start, t.end),
    if (place(from) != null) 'from_place': place(from),
    if (place(to) != null) 'to_place': place(to),
    if (mode == 'train' && RegExp(r'^\d{5}$').hasMatch(trainNo.text.trim()))
      'train_no': trainNo.text.trim(),
    'ride_start': isoDay(start),
    if (end != null) 'ride_end': isoDay(end!),
  };
  try {
    await saveItems(t.id, newKey(), [item], 'manual', null);
    await store.load();
    if (context.mounted) toast(context, 'Ride saved.');
  } catch (e) {
    if (context.mounted) toast(context, failMessage('Ride not saved', e));
  }
}

/// Rupees typed in a field, to paise. Null when empty or not a positive amount.
int? parseAmount(String s) {
  final v = double.tryParse(s.replaceAll(',', '').trim());
  return v == null || v <= 0 || v > 10000000 ? null : (v * 100).round();
}

/// One ride on a map. A train with a number draws its real route from RailRadar (cached on
/// the phone for 30 days, so reopening it costs no lookup); anything else marks its two
/// places, found on OpenStreetMap, with a straight line between them.
class RideScreen extends StatefulWidget {
  const RideScreen(this.store, this.ride, {super.key});
  final TripStore store;
  final Json ride;
  @override
  State<RideScreen> createState() => _RideState();
}

typedef _Stop = ({
  String name,
  String? detail,
  Point at,
  String? arrival,
  String? departure,
  int day
});

class _RideState extends State<RideScreen> {
  late Json ride = widget.ride;
  late Future<({List<_Stop> stops, bool route, String? note})> found = _find();

  static const _trainFresh = Duration(days: 30);

  Future<Json> _train(String number) async {
    final prefs = await SharedPreferences.getInstance();
    final saved = prefs.getString('train_$number');
    if (saved != null) {
      final s = jsonDecode(saved) as Map<String, dynamic>;
      if (DateTime.now().difference(DateTime.parse(s['at'])) < _trainFresh) {
        return s['data'] as Json;
      }
    }
    final data = await callFunction('train', {'number': number});
    await prefs.setString('train_$number',
        jsonEncode({'at': DateTime.now().toIso8601String(), 'data': data}));
    return data;
  }

  Future<Point?> _place(String? name) async {
    if (name == null) return null;
    final prefs = await SharedPreferences.getInstance();
    final key = 'place_${name.toLowerCase()}';
    final saved = prefs.getString(key);
    final Json r = saved != null
        ? jsonDecode(saved)
        : await callFunction('geocode', {'place': name});
    if (saved == null) await prefs.setString(key, jsonEncode(r));
    return r['found'] == true
        ? (lat: (r['lat'] as num).toDouble(), lng: (r['lng'] as num).toDouble())
        : null;
  }

  Future<({List<_Stop> stops, bool route, String? note})> _find() async {
    final from = ride['from_place'] as String?,
        to = ride['to_place'] as String?;
    if (ride['mode'] == 'train' && ride['train_no'] != null) {
      final t = await _train(ride['train_no']);
      final halts = [
        for (final h in t['halts'] as List) h as Map<String, dynamic>
      ];
      final (a, b) = trainSegment(
          [for (final h in halts) (name: '${h['name']}', code: '${h['code']}')],
          from,
          to);
      final stops = <_Stop>[
        for (final h in halts.sublist(a, b + 1))
          if (h['lat'] != null && h['lng'] != null)
            (
              name: '${h['name']}',
              detail: [
                if (h['arrival'] != null) 'arrives ${h['arrival']}',
                if (h['departure'] != null) 'leaves ${h['departure']}',
                'day ${h['day']}',
              ].join(', '),
              at: (
                lat: (h['lat'] as num).toDouble(),
                lng: (h['lng'] as num).toDouble()
              ),
              arrival: h['arrival'] as String?,
              departure: h['departure'] as String?,
              day: (h['day'] as num?)?.toInt() ?? 1,
            ),
      ];
      return (
        stops: stops,
        route: true,
        note: '${t['name']}. Timetable route, not live running.'
      );
    }
    final a = await _place(from), b = await _place(to);
    final missing = [
      if (from != null && a == null) from,
      if (to != null && b == null) to
    ];
    return (
      stops: [
        if (a != null)
          (name: from!, detail: null, at: a, arrival: null, departure: null, day: 1),
        if (b != null) (name: to!, detail: null, at: b, arrival: null, departure: null, day: 1),
      ],
      route: false,
      note: missing.isEmpty
          ? null
          : 'Could not find ${missing.join(' or ')} on the map.',
    );
  }

  Future<void> _setLeg(String leg) async {
    try {
      final rows = await db
          .from('expenses')
          .update({'leg': leg})
          .eq('id', ride['id'])
          .select();
      if (rows.isEmpty) throw const FormatException('Ride not found');
      setState(() => ride = {...ride, 'leg': leg});
      await widget.store.load();
    } catch (e) {
      if (mounted) toast(context, failMessage('Not changed', e));
    }
  }

  /// The wake-me alarm for this train: on, or a button to set it.
  Widget _wakePanel(List<_Stop> stops) => ValueListenableBuilder(
        valueListenable: wakeOn,
        builder: (context, w, _) => Panel(
          color: w != null && w.train == '${ride['train_no']}'
              ? C.sky
              : Colors.white,
          child:
              Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Row(children: [
              const Icon(Icons.alarm, color: C.blue),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                    w == null
                        ? 'Wake-me alarm'
                        : 'Alarm on: before ${w.station}',
                    style: const TextStyle(fontWeight: FontWeight.w600)),
              ),
            ]),
            const SizedBox(height: 4),
            Text(
              w == null
                  ? 'Sleep on the train. Safar rings before your station, by GPS and by the timetable.'
                  : '${wakeSummary(w)}${w.train == '${ride['train_no']}' ? '' : ' (train ${w.train})'}',
              style: const TextStyle(color: C.muted),
            ),
            const SizedBox(height: 8),
            Align(
              alignment: Alignment.centerLeft,
              child: w == null
                  ? FilledButton.icon(
                      onPressed: () => _setWake(stops),
                      icon: const Icon(Icons.alarm_add),
                      label: const Text('Set alarm'))
                  : OutlinedButton.icon(
                      onPressed: () async {
                        await stopWake();
                        if (mounted) toast(this.context, 'Alarm turned off.');
                      },
                      icon: const Icon(Icons.alarm_off),
                      label: const Text('Turn off alarm')),
            ),
          ]),
        ),
      );

  Future<void> _setWake(List<_Stop> stops) async {
    var target = stops.length - 1, lead = 30;
    var leaves = ride['ride_start'] != null
        ? DateTime.parse(ride['ride_start'])
        : DateUtils.dateOnly(DateTime.now());
    final ok = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      builder: (context) => StatefulBuilder(builder: (context, set) {
        final arrives = arrivalAt(
            leaves, stops.first.day, stops[target].day, stops[target].arrival);
        final rings = arrives?.subtract(Duration(minutes: lead));
        String hm(DateTime d) =>
            '${d.hour.toString().padLeft(2, '0')}:${d.minute.toString().padLeft(2, '0')}';
        return SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 20, 16, 16),
            child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text('Wake me before', style: numerals(20)),
                  DropdownButton<int>(
                    isExpanded: true,
                    value: target,
                    items: [
                      for (var i = 1; i < stops.length; i++)
                        DropdownMenuItem(
                            value: i,
                            child: Text(
                                '${stops[i].name}${stops[i].arrival == null ? '' : ', ${stops[i].arrival}'}')),
                    ],
                    onChanged: (v) => set(() => target = v!),
                  ),
                  const SizedBox(height: 8),
                  Wrap(spacing: 6, children: [
                    for (final m in const [15, 30, 45, 60])
                      ChoiceChip(
                          label: Text('$m min'),
                          selected: lead == m,
                          showCheckmark: false,
                          onSelected: (_) => set(() => lead = m)),
                  ]),
                  const SizedBox(height: 8),
                  Align(
                    alignment: Alignment.centerLeft,
                    child: ActionChip(
                      avatar: const Icon(Icons.event, size: 18),
                      label: Text(
                          'Leaves ${stops.first.name} on ${shortDate(leaves)}'),
                      onPressed: () async {
                        final d = await showDatePicker(
                            context: context,
                            initialDate: leaves,
                            firstDate: DateTime(2020),
                            lastDate: DateTime(2035),
                            helpText: 'Train leaves on');
                        if (d != null) set(() => leaves = d);
                      },
                    ),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    rings == null
                        ? 'No timetable time for this station, so only GPS will ring.'
                        : rings.isBefore(DateTime.now())
                            ? 'That time has passed, so only GPS will ring. Check the date the train leaves.'
                            : 'Timetable alarm at ${hm(rings)} on ${shortDate(rings)}. GPS rings too, when the station is about $lead min away, and keeps running while the app is open or in the background.',
                    style: const TextStyle(color: C.muted),
                  ),
                  const SizedBox(height: 12),
                  FilledButton(
                      onPressed: () => Navigator.pop(context, true),
                      child: const Text('Turn on alarm')),
                ]),
          ),
        );
      }),
    );
    if (ok != true || !mounted) return;
    final problem = await startWake(Wake(
      station: stops[target].name,
      train: '${ride['train_no']}',
      stops: [for (final s in stops) s.at],
      target: target,
      arrives: arrivalAt(
          leaves, stops.first.day, stops[target].day, stops[target].arrival),
      lead: Duration(minutes: lead),
      sched: timetable(leaves, [
        for (final st in stops) (at: st.at, day: st.day, arrival: st.arrival, departure: st.departure),
      ]),
    ));
    if (mounted) {
      toast(context, problem ?? 'Alarm on. Keep the phone charged and location on.');
    }
  }

  Widget _map(List<_Stop> stops, bool route) {
    final pts = [for (final s in stops) LatLng(s.at.lat, s.at.lng)];
    return SizedBox(
      height: 320,
      child: FlutterMap(
        options: MapOptions(
          initialCenter: pts.first,
          initialZoom: 11,
          initialCameraFit: pts.length > 1
              ? CameraFit.coordinates(
                  coordinates: pts, padding: const EdgeInsets.all(36))
              : null,
          interactionOptions: const InteractionOptions(
              flags: InteractiveFlag.all & ~InteractiveFlag.rotate),
        ),
        children: [
          TileLayer(
              urlTemplate: 'https://tile.openstreetmap.org/{z}/{x}/{y}.png',
              userAgentPackageName: 'io.safar.safar'),
          if (pts.length > 1)
            PolylineLayer(polylines: [
              Polyline(
                points: pts,
                strokeWidth: route ? 3 : 2.5,
                color: C.ink,
                // A dashed line says "straight line between places, not the road".
                pattern: route
                    ? const StrokePattern.solid()
                    : StrokePattern.dashed(segments: const [10, 8]),
              ),
            ]),
          MarkerLayer(markers: [
            for (final (i, s) in stops.indexed)
              Marker(
                point: LatLng(s.at.lat, s.at.lng),
                width: i == 0 || i == stops.length - 1 ? 18 : 10,
                height: i == 0 || i == stops.length - 1 ? 18 : 10,
                child: Container(
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: i == 0
                        ? C.blue
                        : (i == stops.length - 1 ? C.signal : Colors.white),
                    border: Border.all(
                        color: i == 0 || i == stops.length - 1
                            ? Colors.white
                            : C.ink,
                        width: 2),
                  ),
                ),
              ),
          ]),
          SimpleAttributionLayer.singleLink(
            text: '© OpenStreetMap contributors',
            onTap: () =>
                launchUrl(Uri.parse('https://www.openstreetmap.org/copyright')),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(
            title: Text(rideTitle(ride),
                maxLines: 1, overflow: TextOverflow.ellipsis)),
        body: FutureBuilder(
          future: found,
          builder: (context, snap) {
            final f = snap.data;
            final km = f == null || f.stops.length < 2
                ? null
                : [
                    for (var i = 1; i < f.stops.length; i++)
                      kmBetween(f.stops[i - 1].at, f.stops[i].at)
                  ].fold(0.0, (a, v) => a + v);
            return ListView(children: [
              if (snap.connectionState != ConnectionState.done)
                const SizedBox(
                    height: 320,
                    child: Center(child: CircularProgressIndicator()))
              else if (snap.hasError)
                SizedBox(
                  height: 160,
                  child: Center(
                    child: Padding(
                      padding: const EdgeInsets.all(24),
                      child: Text(failMessage('Map not loaded', snap.error!),
                          textAlign: TextAlign.center),
                    ),
                  ),
                )
              else if (f!.stops.isEmpty)
                SizedBox(
                  height: 120,
                  child: Center(
                    child: Text(
                        f.note ??
                            'Add where the ride went from and to, to see it on a map.',
                        textAlign: TextAlign.center),
                  ),
                )
              else
                _map(f.stops, f.route),
              Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(children: [
                        Icon(modeIcon(ride['mode']), color: C.blue),
                        const SizedBox(width: 8),
                        Expanded(
                            child: Text(rideDates(ride), style: numerals(18))),
                        Text(rupees(ride['amount_paise']), style: numerals(22)),
                      ]),
                      if (km != null)
                        Text(
                            f!.route
                                ? 'About ${km.round()} km between these stations'
                                : 'About ${km.round()} km in a straight line',
                            style: const TextStyle(color: C.muted)),
                      if (f?.note != null && f!.stops.isNotEmpty)
                        Text(f.note!, style: const TextStyle(color: C.muted)),
                      if (ride['ride_start'] != null &&
                          ride['ride_start'] != ride['spent_on'])
                        Text(
                            'Paid on ${shortDate(DateTime.parse(ride['spent_on']))}',
                            style: const TextStyle(color: C.muted)),
                      const SizedBox(height: 12),
                      const Text('Part of the trip',
                          style: TextStyle(fontWeight: FontWeight.w600)),
                      const SizedBox(height: 6),
                      SegmentedButton<String>(
                        segments: [
                          for (final l in legs.entries)
                            ButtonSegment(
                                value: l.key,
                                label:
                                    Text(l.value, textAlign: TextAlign.center))
                        ],
                        selected: {ride['leg'] ?? 'local'},
                        showSelectedIcon: false,
                        onSelectionChanged: (v) => _setLeg(v.first),
                      ),
                      if (f != null && f.route && f.stops.length >= 2)
                        _wakePanel(f.stops),
                      if (f != null && f.route && f.stops.length > 2) ...[
                        const SizedBox(height: 16),
                        const Text('Stops',
                            style: TextStyle(fontWeight: FontWeight.w600)),
                        for (final s in f.stops)
                          ListTile(
                              dense: true,
                              contentPadding: EdgeInsets.zero,
                              title: Text(s.name),
                              subtitle: Text(s.detail ?? '')),
                      ],
                    ]),
              ),
            ]);
          },
        ),
      );
}
