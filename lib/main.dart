import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'config.dart';
import 'reminders.dart';
import 'screens/login.dart';
import 'screens/trips.dart';
import 'theme.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  if (supabaseUrl.isEmpty || supabaseAnonKey.isEmpty) {
    runApp(const MaterialApp(home: Scaffold(body: Center(child: Padding(
        padding: EdgeInsets.all(24),
        child: Text('Missing keys. Run with --dart-define-from-file=env.json'))))));
    return;
  }
  await Supabase.initialize(url: supabaseUrl, anonKey: supabaseAnonKey);
  try {
    await initReminders();
  } catch (e) {
    debugPrint('reminders off: $e');
  }
  runApp(const Safar());
}

class Safar extends StatelessWidget {
  const Safar({super.key});

  @override
  Widget build(BuildContext context) => MaterialApp(
        title: 'Travel Buddy',
        theme: appTheme(),
        home: StreamBuilder<AuthState>(
          stream: Supabase.instance.client.auth.onAuthStateChange,
          builder: (context, _) => Supabase.instance.client.auth.currentSession == null
              ? const LoginScreen()
              : const TripsScreen(),
        ),
        // Signing out must also close any screens opened on top.
        navigatorKey: navigatorKey,
      );
}

final navigatorKey = GlobalKey<NavigatorState>();
