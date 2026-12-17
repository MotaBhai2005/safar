import 'package:flutter/foundation.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:timezone/data/latest.dart' as tzdata;
import 'package:timezone/timezone.dart' as tz;

import 'money.dart';

final _plugin = FlutterLocalNotificationsPlugin();

Future<void> initReminders() async {
  tzdata.initializeTimeZones();
  tz.setLocalLocation(tz.getLocation('Asia/Kolkata'));
  await _plugin.initialize(const InitializationSettings(
      android: AndroidInitializationSettings('@mipmap/ic_launcher')));
  await _plugin
      .resolvePlatformSpecificImplementation<AndroidFlutterLocalNotificationsPlugin>()
      ?.requestNotificationsPermission();
}

/// Stable id from the expense's UUID, so rescheduling replaces the old reminder.
int _id(String uuid) => int.parse(uuid.substring(0, 7), radix: 16);

/// 9 AM on the due date for every unpaid due.
Future<void> scheduleDueReminders(List<Map<String, dynamic>> expenses) async {
  try {
    for (final e in expenses) {
      final raw = e['dues'];
      final due = raw is List ? (raw.isEmpty ? null : raw.first) : raw;
      await _plugin.cancel(_id(e['id']));
      if (due == null || due['settled'] == true || due['due_date'] == null) continue;
      final d = DateTime.parse(due['due_date']);
      final at = tz.TZDateTime(tz.local, d.year, d.month, d.day, 9);
      if (at.isBefore(tz.TZDateTime.now(tz.local))) continue;
      await _plugin.zonedSchedule(
        _id(e['id']),
        'Payment due today',
        '${e['label']}: ${rupees(due['total_paise'] - due['advance_paise'])}',
        at,
        const NotificationDetails(android: AndroidNotificationDetails('dues', 'Payment reminders')),
        androidScheduleMode: AndroidScheduleMode.inexactAllowWhileIdle,
        uiLocalNotificationDateInterpretation: UILocalNotificationDateInterpretation.absoluteTime,
      );
    }
  } catch (e) {
    debugPrint('reminders: $e');
  }
}
