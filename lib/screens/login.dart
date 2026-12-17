import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../config.dart';
import '../data.dart';
import '../theme.dart';

class LoginScreen extends StatelessWidget {
  const LoginScreen({super.key});

  Future<void> _signIn(BuildContext context) async {
    try {
      await db.auth.signInWithOAuth(OAuthProvider.google, redirectTo: authRedirect);
    } catch (e) {
      if (context.mounted) toast(context, 'Could not sign in. Check your connection.');
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        body: SafeArea(
          child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
            const StationBoard(value: 'Safar', caption: 'Say what you spent. We keep the count.'),
            const SizedBox(height: 24),
            FilledButton(onPressed: () => _signIn(context), child: const Text('Continue with Google')),
          ]),
        ),
      );
}
