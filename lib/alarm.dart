import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:geolocator/geolocator.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:timezone/timezone.dart' as tz;

import 'geo.dart';
import 'money.dart';
import 'reminders.dart';
import 'wake.dart';

/// The wake-me alarm (R13). Two ways to ring, so one failing still wakes you:
///  1. A timetable alarm, set with Android's alarm clock: rings at the scheduled arrival
///     minus the lead, even with the app closed or the phone restarted. A late train makes
///     it ring early, never late.
///  2. GPS: while the app is open or in the background, a foreground service (with its own
///     notification) follows the train and rings when the station is about [lead] away.
/// Neither needs RailRadar: the route came with the ride's map and is kept on the phone.
class Wake {
  const Wake({
    required this.station,
    required this.train,
    required this.stops,
    required this.target,
    required this.arrives,
    required this.lead,
  });
  final String station, train;
  final List<Point> stops; // from boarding to the end of the ride, in travel order
  final int target; // index in [stops] of the station to wake before
  final DateTime? arrives; // timetable arrival, if known
  final Duration lead;

  DateTime? get ringsAt => arrives?.subtract(lead);

  Map<String, dynamic> toJson() => {
        'station': station,
        'train': train,
        'stops': [for (final p in stops) [p.lat, p.lng]],
        'target': target,
        'arrives': arrives?.toIso8601String(),
        'lead': lead.inMinutes,
      };

  static Wake fromJson(Map<String, dynamic> j) => Wake(
        station: j['station'],
        train: j['train'],
        stops: [for (final p in j['stops'] as List) (lat: (p[0] as num).toDouble(), lng: (p[1] as num).toDouble())],
        target: j['target'],
        arrives: j['arrives'] == null ? null : DateTime.parse(j['arrives']),
        lead: Duration(minutes: j['lead']),
      );
}



const _id = 70001, _pref = 'wake_alarm';

/// The alarm that is on, if any. Screens listen to this.
final wakeOn = ValueNotifier<Wake?>(null);
StreamSubscription<Position>? _gps;

final _ring = AndroidNotificationDetails(
  'wake',
  'Wake-me alarm',
  channelDescription: 'Rings before your station',
  importance: Importance.max,
  priority: Priority.max,
  category: AndroidNotificationCategory.alarm,
  fullScreenIntent: true,
  audioAttributesUsage: AudioAttributesUsage.alarm,
  sound: const UriAndroidNotificationSound('content://settings/system/alarm_alert'),
  additionalFlags: Int32List.fromList([4]), // FLAG_INSISTENT: keeps ringing until answered
  autoCancel: false,
  ongoing: true,
  actions: const [AndroidNotificationAction('awake', "I'm awake", cancelNotification: true, showsUserInterface: true)],
);

String _hm(DateTime d) => '${d.hour.toString().padLeft(2, '0')}:${d.minute.toString().padLeft(2, '0')}';

/// What stands in the way of the alarm, in words, or null when it can run.
Future<String?> _permissions() async {
  final android = notifications.resolvePlatformSpecificImplementation<AndroidFlutterLocalNotificationsPlugin>();
  if (await android?.requestNotificationsPermission() == false) return 'Allow notifications for Safar, so the alarm can ring.';
  if (await android?.canScheduleExactNotifications() == false) await android?.requestExactAlarmsPermission();
  await android?.requestFullScreenIntentPermission();
  if (!await Geolocator.isLocationServiceEnabled()) return 'Turn on location, so the alarm can follow the train.';
  var p = await Geolocator.checkPermission();
  if (p == LocationPermission.denied) p = await Geolocator.requestPermission();
  if (p == LocationPermission.denied || p == LocationPermission.deniedForever) {
    return 'Allow location for Safar, so the alarm can follow the train.';
  }
  return null;
}

/// Turns the alarm on. Returns a problem to show, or null.
Future<String?> startWake(Wake w) async {
  final problem = await _permissions();
  if (problem != null) return problem;
  await stopWake();
  final at = w.ringsAt;
  if (at != null && at.isAfter(DateTime.now())) {
    final exact = await notifications
            .resolvePlatformSpecificImplementation<AndroidFlutterLocalNotificationsPlugin>()
            ?.canScheduleExactNotifications() ??
        false;
    await notifications.zonedSchedule(
      id: _id,
      title: 'Wake up: ${w.station} soon',
      body: 'Train ${w.train} is due at ${_hm(w.arrives!)} by the timetable.',
      scheduledDate: tz.TZDateTime.from(at, tz.local),
      notificationDetails: NotificationDetails(android: _ring),
      // Without the exact-alarm permission Android may ring some minutes late; GPS still runs.
      androidScheduleMode: exact ? AndroidScheduleMode.alarmClock : AndroidScheduleMode.inexactAllowWhileIdle,
    );
  }
  (await SharedPreferences.getInstance()).setString(_pref, jsonEncode(w.toJson()));
  wakeOn.value = w;
  _follow(w);
  return null;
}

void _follow(Wake w) {
  _gps = Geolocator.getPositionStream(
    locationSettings: AndroidSettings(
      accuracy: LocationAccuracy.high,
      distanceFilter: 300,
      intervalDuration: const Duration(seconds: 45),
      foregroundNotificationConfig: ForegroundNotificationConfig(
        notificationTitle: 'Wake-me alarm is on',
        notificationText: 'Rings about ${w.lead.inMinutes} min before ${w.station}',
        notificationChannelName: 'Wake-me alarm tracking',
        enableWakeLock: true,
        setOngoing: true,
      ),
    ),
  ).listen((p) async {
    final me = (lat: p.latitude, lng: p.longitude);
    final speed = p.speed > 0 ? p.speed * 3.6 : null;
    if (!shouldWake(w.stops, me, w.target, speed, w.lead)) return;
    final km = kmLeft(w.stops, me, w.target)!;
    await _gps?.cancel();
    _gps = null;
    await notifications.cancel(id: _id);
    await notifications.show(
      id: _id,
      title: 'Wake up: ${w.station} soon',
      body: km < 1 ? 'You are at ${w.station}.' : 'About ${km.round()} km to go.',
      notificationDetails: NotificationDetails(android: _ring),
    );
    await _forget();
  }, onError: (Object e) => debugPrint('wake gps: $e'));
}

Future<void> _forget() async {
  (await SharedPreferences.getInstance()).remove(_pref);
  wakeOn.value = null;
}

Future<void> stopWake() async {
  await _gps?.cancel();
  _gps = null;
  await notifications.cancel(id: _id);
  await _forget();
}

/// After the app restarts: an alarm still waiting picks up following the train again.
/// The timetable alarm was never lost; Android keeps it.
Future<void> resumeWake() async {
  try {
    final s = (await SharedPreferences.getInstance()).getString(_pref);
    if (s == null) return;
    final w = Wake.fromJson(jsonDecode(s));
    // Long past the arrival: the trip is over.
    if (w.arrives != null && DateTime.now().isAfter(w.arrives!.add(const Duration(hours: 6)))) return await _forget();
    wakeOn.value = w;
    if (await Geolocator.checkPermission() case LocationPermission.whileInUse || LocationPermission.always) _follow(w);
  } catch (e) {
    debugPrint('wake resume: $e');
  }
}

/// "Rings at 05:10 on 18 Dec, and earlier by GPS if the train runs early."
String wakeSummary(Wake w) {
  final at = w.ringsAt;
  return at == null
      ? 'Rings by GPS, about ${w.lead.inMinutes} min before ${w.station}.'
      : 'Rings at ${_hm(at)} on ${shortDate(at)} by the timetable, and by GPS when ${w.station} is about '
          '${w.lead.inMinutes} min away.';
}
