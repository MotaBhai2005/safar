import 'package:flutter/foundation.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:timezone/data/latest.dart' as tzdata;
import 'package:timezone/timezone.dart' as tz;

import 'money.dart';

final notifications = FlutterLocalNotificationsPlugin();

Future<void> initReminders() async {
  tzdata.initializeTimeZones();
  tz.setLocalLocation(tz.getLocation('Asia/Kolkata'));
  await notifications.initialize(
      settings: const InitializationSettings(
          android: AndroidInitializationSettings('@mipmap/ic_launcher')));
  await notifications
      .resolvePlatformSpecificImplementation<AndroidFlutterLocalNotificationsPlugin>()
      ?.requestNotificationsPermission();
}

/// Stable id from the expense's UUID, so rescheduling replaces the old reminder.
int _id(String uuid) => int.parse(uuid.substring(0, 7), radix: 16);

/// Drops the reminders of these expenses, e.g. when their trip is deleted.
Future<void> cancelReminders(Iterable<String> expenseIds) async {
  for (final id in expenseIds) {
    try {
      await notifications.cancel(id: _id(id));
    } catch (e) {
      debugPrint('reminders: $e');
    }
  }
}

/// 8 PM on a trip's last day: "your trip report is ready". Past trips get none.
Future<void> scheduleReportReminders(Iterable<({String id, String name, DateTime end})> trips) async {
  try {
    for (final t in trips) {
      final id = _id(t.id) + 0x10000000; // apart from the expense reminders' ids
      final at = tz.TZDateTime(tz.local, t.end.year, t.end.month, t.end.day, 20);
      await notifications.cancel(id: id);
      if (at.isBefore(tz.TZDateTime.now(tz.local))) continue;
      await notifications.zonedSchedule(
        id: id,
        title: '${t.name}: your trip report is ready',
        body: 'What it cost, the dearest day, and who owes whom. Open the trip to see it.',
        scheduledDate: at,
        notificationDetails:
            const NotificationDetails(android: AndroidNotificationDetails('report', 'Trip reports')),
        androidScheduleMode: AndroidScheduleMode.inexactAllowWhileIdle,
      );
    }
  } catch (e) {
    debugPrint('reminders: $e');
  }
}

/// 9 AM on the due date for every unpaid due.
Future<void> scheduleDueReminders(List<Map<String, dynamic>> expenses) async {
  try {
    for (final e in expenses) {
      final raw = e['dues'];
      final due = raw is List ? (raw.isEmpty ? null : raw.first) : raw;
      await notifications.cancel(id: _id(e['id']));
      if (due == null || due['settled'] == true || due['due_date'] == null) continue;
      final d = DateTime.parse(due['due_date']);
      final at = tz.TZDateTime(tz.local, d.year, d.month, d.day, 9);
      if (at.isBefore(tz.TZDateTime.now(tz.local))) continue;
      await notifications.zonedSchedule(
        id: _id(e['id']),
        title: 'Payment due today',
        body: '${e['label']}: ${rupees(due['total_paise'] - due['advance_paise'])}',
        scheduledDate: at,
        notificationDetails:
            const NotificationDetails(android: AndroidNotificationDetails('dues', 'Payment reminders')),
        androidScheduleMode: AndroidScheduleMode.inexactAllowWhileIdle,
      );
    }
  } catch (e) {
    debugPrint('reminders: $e');
  }
}
