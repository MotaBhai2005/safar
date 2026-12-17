import 'dart:async';

import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'config.dart';
import 'alarm.dart';
import 'reminders.dart';
import 'screens/intro.dart';
import 'screens/login.dart';
import 'screens/trips.dart';
import 'theme.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  if (supabaseUrl.isEmpty || supabaseAnonKey.isEmpty) {
    runApp(const MaterialApp(
        home: Scaffold(
            body: Center(
                child: Padding(
                    padding: EdgeInsets.all(24),
                    child: Text(
                        'Missing keys. Run with --dart-define-from-file=env.json'))))));
    return;
  }
  await Supabase.initialize(url: supabaseUrl, publishableKey: supabaseAnonKey);
  try {
    await initReminders();
  } catch (e) {
    debugPrint('reminders off: $e');
  }
  // A wake-me alarm set before the app was closed picks up following the train.
  unawaited(resumeWake());
  runApp(const Safar());
}

class Safar extends StatefulWidget {
  const Safar({super.key});

  @override
  State<Safar> createState() => _SafarState();
}

class _SafarState extends State<Safar> {
  final auth = Supabase.instance.client.auth;
  late final StreamSubscription<AuthState> sub;
  var signedIn = false;
  var recovering =
      false; // opened a password reset link: must set a new password first
  var introDone = false;

  @override
  void initState() {
    super.initState();
    signedIn = auth.currentSession != null;
    sub = auth.onAuthStateChange.listen((s) {
      if (!mounted) return;
      setState(() {
        signedIn = s.session != null;
        if (s.event == AuthChangeEvent.passwordRecovery) recovering = true;
        if (s.event == AuthChangeEvent.signedOut) recovering = false;
      });
    }, onError: (Object e) {
      // A stale or already-used email link lands here.
      final m = navigatorKey.currentContext;
      if (m != null && m.mounted) {
        toast(m, 'That link has expired or was already used. Ask for a new one.');
      }
    });
  }

  @override
  void dispose() {
    sub.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => MaterialApp(
        title: 'Travel Buddy',
        theme: appTheme(),
        home: !signedIn
            ? const LoginScreen()
            : recovering
                ? SetPasswordScreen(
                    onDone: () => setState(() => recovering = false))
                : const TripsScreen(),
        // Signing out must also close any screens opened on top.
        navigatorKey: navigatorKey,
        // The opening animation plays over the app while it loads underneath.
        builder: (context, child) => Stack(children: [
          child!,
          if (!introDone)
            Positioned.fill(
                // Material gives the intro's text a style: without it Flutter underlines it in yellow.
                child: Material(
                    type: MaterialType.transparency,
                    child:
                        Intro(onDone: () => setState(() => introDone = true)))),
        ]),
      );
}

final navigatorKey = GlobalKey<NavigatorState>();
