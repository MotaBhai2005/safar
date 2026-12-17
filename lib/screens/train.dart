import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:geolocator/geolocator.dart';
import 'package:latlong2/latlong.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:url_launcher/url_launcher.dart';

import '../data.dart';
import '../geo.dart';
import '../theme.dart';

class TrainScreen extends StatefulWidget {
  const TrainScreen({super.key});
  @override
  State<TrainScreen> createState() => _TrainState();
}

class _TrainState extends State<TrainScreen> {
  final number = TextEditingController();
  final map = MapController();
  Json? train;
  bool loading = false;

  // Live position. Stays on the phone: nothing here is sent to the server.
  StreamSubscription<Position>? follow;
  Point? me;
  String? locationProblem;

  @override
  void initState() {
    super.initState();
    SharedPreferences.getInstance().then((p) {
      final saved = p.getString('last_train');
      if (saved != null && mounted) setState(() => train = jsonDecode(saved));
    });
  }

  @override
  void dispose() {
    follow?.cancel();
    number.dispose();
    super.dispose();
  }

  Future<void> _find() async {
    FocusScope.of(context).unfocus();
    setState(() => loading = true);
    try {
      final res = await callFunction('train', {'number': number.text.trim()});
      (await SharedPreferences.getInstance()).setString('last_train', jsonEncode(res));
      if (mounted) setState(() => train = res);
    } catch (e) {
      if (mounted) toast(context, e is ServerError ? e.message : failMessage('Train not found', e));
    } finally {
      if (mounted) setState(() => loading = false);
    }
  }

  List<Json> get _halts => [for (final h in (train?['halts'] as List?) ?? const []) h as Json];

  /// Stops that have coordinates, with their index in the halt list.
  List<(int, Point)> get _mapped => [
        for (final (i, h) in _halts.indexed)
          if (h['lat'] != null && h['lng'] != null)
            (i, (lat: (h['lat'] as num).toDouble(), lng: (h['lng'] as num).toDouble())),
      ];

  Future<void> _toggleFollow() async {
    if (follow != null) {
      await follow!.cancel();
      setState(() => follow = null);
      return;
    }
    setState(() => locationProblem = null);
    if (!await Geolocator.isLocationServiceEnabled()) {
      setState(() => locationProblem = 'Location is off on this phone. Turn it on, then try again.');
      return;
    }
    var perm = await Geolocator.checkPermission();
    if (perm == LocationPermission.denied) perm = await Geolocator.requestPermission();
    if (perm == LocationPermission.denied) {
      setState(() => locationProblem = 'Safar needs your location to show where you are on the route.');
      return;
    }
    if (perm == LocationPermission.deniedForever) {
      setState(() => locationProblem = 'Location is blocked for Safar. Allow it in Settings, then try again.');
      return;
    }
    follow = Geolocator.getPositionStream(
      locationSettings: const LocationSettings(accuracy: LocationAccuracy.high, distanceFilter: 200),
    ).listen(
      (p) {
        if (!mounted) return;
        final first = me == null;
        setState(() => me = (lat: p.latitude, lng: p.longitude));
        if (first) map.move(LatLng(p.latitude, p.longitude), 9);
      },
      onError: (Object e) {
        if (mounted) setState(() => locationProblem = 'Could not read your location: $e');
      },
    );
    setState(() {});
  }

  Widget _whereAmI() {
    final stops = _mapped;
    final spot = me == null ? null : locateOnRoute([for (final s in stops) s.$2], me!);
    final String text;
    if (locationProblem != null) {
      text = locationProblem!;
    } else if (follow == null) {
      text = 'See where you are on this route and how far the next stop is.';
    } else if (me == null) {
      text = 'Finding you…';
    } else if (spot == null) {
      text = 'This train has no station locations to compare with.';
    } else if (!spot.onRoute) {
      text = 'You are ${spot.kmOffRoute.round()} km from this train\'s route. Check the train number.';
    } else if (spot.next >= stops.length) {
      text = 'You have reached the end of this train\'s route.';
    } else {
      final h = _halts[stops[spot.next].$1];
      final at = h['arrival'] == null ? '' : ' Due ${h['arrival']}, day ${h['day']}.';
      text = 'Next stop: ${h['name']}, ${spot.kmToNext.round()} km away.$at';
    }
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 4, 12, 8),
      child: Row(children: [
        Expanded(child: Text(text, style: const TextStyle(color: C.ink))),
        const SizedBox(width: 8),
        if (locationProblem != null && locationProblem!.contains('Settings'))
          TextButton(onPressed: Geolocator.openAppSettings, child: const Text('Open settings'))
        else
          FilledButton.tonalIcon(
            onPressed: _toggleFollow,
            icon: Icon(follow == null ? Icons.my_location : Icons.location_disabled, size: 18),
            label: Text(follow == null ? 'Where am I' : 'Stop'),
          ),
      ]),
    );
  }

  Widget _map() {
    final stops = _mapped;
    if (stops.length < 2) return const SizedBox.shrink();
    final pts = [for (final s in stops) LatLng(s.$2.lat, s.$2.lng)];
    final spot = me == null ? null : locateOnRoute([for (final s in stops) s.$2], me!);
    return SizedBox(
      height: 240,
      child: FlutterMap(
        mapController: map,
        options: MapOptions(
          initialCameraFit: CameraFit.coordinates(coordinates: pts, padding: const EdgeInsets.all(24)),
          interactionOptions: const InteractionOptions(flags: InteractiveFlag.all & ~InteractiveFlag.rotate),
        ),
        children: [
          TileLayer(
            urlTemplate: 'https://tile.openstreetmap.org/{z}/{x}/{y}.png',
            userAgentPackageName: 'io.safar.safar',
          ),
          PolylineLayer(polylines: [Polyline(points: pts, strokeWidth: 3, color: C.ink)]),
          MarkerLayer(markers: [
            for (final (k, s) in stops.indexed)
              Marker(
                point: LatLng(s.$2.lat, s.$2.lng),
                width: 14,
                height: 14,
                child: Container(
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: spot != null && spot.onRoute && spot.next == k ? C.signal : Colors.white,
                    border: Border.all(color: C.ink, width: 2),
                  ),
                ),
              ),
            if (me != null)
              Marker(
                point: LatLng(me!.lat, me!.lng),
                width: 22,
                height: 22,
                child: Container(
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: C.blue,
                    border: Border.all(color: Colors.white, width: 3),
                  ),
                ),
              ),
          ]),
          SimpleAttributionLayer.singleLink(
            text: '© OpenStreetMap contributors',
            onTap: () => launchUrl(Uri.parse('https://www.openstreetmap.org/copyright')),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final stops = _mapped;
    final spot = me == null ? null : locateOnRoute([for (final s in stops) s.$2], me!);
    final nextHalt = spot != null && spot.onRoute && spot.next < stops.length ? stops[spot.next].$1 : null;
    return Column(children: [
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
      else
        Expanded(
          child: ListView(children: [
            Padding(
                padding: const EdgeInsets.all(8),
                child: Text('${train!['number']} ${train!['name']}', style: numerals(22))),
            _map(),
            _whereAmI(),
            for (final (i, h) in _halts.indexed)
              ListTile(
                dense: true,
                selected: i == nextHalt,
                selectedTileColor: C.sky,
                title: Text('${h['name']} (${h['code']})',
                    style: TextStyle(fontWeight: i == nextHalt ? FontWeight.w700 : FontWeight.w400)),
                subtitle: Text('${i == nextHalt ? 'Next stop. ' : ''}'
                    'Day ${h['day']}, arrives ${h['arrival'] ?? 'starts here'}'),
                trailing: h['halt_minutes'] == null
                    ? null
                    : Chip(
                        label: Text('${h['halt_minutes']} min'),
                        // Five minutes or more is enough to buy food.
                        avatar: h['halt_minutes'] >= 5 ? const Icon(Icons.restaurant, size: 16) : null,
                        backgroundColor: h['halt_minutes'] >= 5 ? C.sky : null,
                      ),
              ),
          ]),
        ),
    ]);
  }
}
