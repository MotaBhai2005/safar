import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../config.dart';
import '../data.dart';
import '../theme.dart';

/// Matches the minimum password length set in Supabase (Authentication > Providers > Email).
const minPasswordLength = 8;

enum _Mode { signIn, signUp, reset }

/// Turns Supabase auth errors into plain sentences. Never says whether an email has an account
/// except on sign-up, where Supabase already reveals it.
String authMessage(Object e) {
  if (e is AuthException) {
    switch (e.code) {
      case 'invalid_credentials':
        return 'Wrong email or password.';
      case 'email_not_confirmed':
        return 'Confirm your email first. The link is in your inbox.';
      case 'user_already_exists':
      case 'email_exists':
        return 'That email already has an account. Sign in instead.';
      case 'weak_password':
        return 'Choose a stronger password: at least $minPasswordLength characters, not a common one.';
      case 'over_email_send_rate_limit':
      case 'over_request_rate_limit':
        return 'Too many tries. Wait a few minutes and try again.';
      case 'same_password':
        return 'Choose a password you have not used here before.';
    }
    return e.message;
  }
  debugPrint('auth: ${e.runtimeType}: $e');
  return 'Could not reach the server. Check your connection.';
}

String? _checkEmail(String? v) {
  final s = v?.trim() ?? '';
  return RegExp(r'^[^@\s]+@[^@\s]+\.[^@\s]+$').hasMatch(s) ? null : 'Enter a valid email.';
}

String? checkPassword(String? v) =>
    (v ?? '').length < minPasswordLength ? 'Use at least $minPasswordLength characters.' : null;

class LoginScreen extends StatefulWidget {
  const LoginScreen({super.key});

  @override
  State<LoginScreen> createState() => _LoginScreenState();
}

class _LoginScreenState extends State<LoginScreen> {
  final form = GlobalKey<FormState>();
  final name = TextEditingController();
  final email = TextEditingController();
  final password = TextEditingController();
  var mode = _Mode.signIn;
  var busy = false;
  var hidden = true;
  String? notice; // shown after sign-up or reset: "check your email"
  String? error;
  var unconfirmed = false; // offer to resend the confirmation email

  @override
  void dispose() {
    name.dispose();
    email.dispose();
    password.dispose();
    super.dispose();
  }

  void _switch(_Mode m) => setState(() {
        mode = m;
        error = null;
        notice = null;
      });

  Future<void> _submit() async {
    if (busy || !form.currentState!.validate()) return;
    setState(() {
      busy = true;
      error = null;
      notice = null;
      unconfirmed = false;
    });
    final mail = email.text.trim();
    try {
      switch (mode) {
        case _Mode.signIn:
          await db.auth.signInWithPassword(email: mail, password: password.text);
        case _Mode.signUp:
          final r = await db.auth.signUp(
            email: mail,
            password: password.text,
            emailRedirectTo: authRedirect,
            data: {'full_name': name.text.trim()},
          );
          // With email confirmation on, there is no session until the link is tapped.
          if (r.session == null) {
            password.clear();
            notice = 'We sent a link to $mail. Tap it on this phone to finish, then sign in.';
            mode = _Mode.signIn;
          }
        case _Mode.reset:
          await db.auth.resetPasswordForEmail(mail, redirectTo: authRedirect);
          notice = 'If $mail has an account, a reset link is on its way. Open it on this phone.';
          mode = _Mode.signIn;
      }
    } catch (e) {
      error = authMessage(e);
      unconfirmed = e is AuthException && e.code == 'email_not_confirmed';
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> _resend() async {
    try {
      await db.auth.resend(type: OtpType.signup, email: email.text.trim(), emailRedirectTo: authRedirect);
      if (mounted) toast(context, 'Sent again. Check your inbox and spam folder.');
    } catch (e) {
      if (mounted) toast(context, authMessage(e));
    }
  }

  @override
  Widget build(BuildContext context) {
    final (title, action) = switch (mode) {
      _Mode.signIn => ('Sign in', 'Sign in'),
      _Mode.signUp => ('Create account', 'Create account'),
      _Mode.reset => ('Reset password', 'Send reset link'),
    };
    return Scaffold(
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: Form(
              key: form,
              child: AutofillGroup(
                child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                  const Icon(Icons.send_rounded, size: 56, color: C.blue),
                  Text('Travel Buddy', textAlign: TextAlign.center, style: numerals(30)),
                  const Padding(
                    padding: EdgeInsets.all(8),
                    child: Text('Say what you spent. We keep the count.', textAlign: TextAlign.center),
                  ),
                  const SizedBox(height: 16),
                  Text(title, style: numerals(20)),
                  const SizedBox(height: 12),
                  if (mode == _Mode.signUp) ...[
                    TextFormField(
                      controller: name,
                      decoration: const InputDecoration(labelText: 'Your name'),
                      textCapitalization: TextCapitalization.words,
                      textInputAction: TextInputAction.next,
                      autofillHints: const [AutofillHints.name],
                      validator: (v) => (v ?? '').trim().isEmpty ? 'Enter your name.' : null,
                    ),
                    const SizedBox(height: 12),
                  ],
                  TextFormField(
                    controller: email,
                    decoration: const InputDecoration(labelText: 'Email'),
                    keyboardType: TextInputType.emailAddress,
                    autocorrect: false,
                    textInputAction: mode == _Mode.reset ? TextInputAction.done : TextInputAction.next,
                    autofillHints: const [AutofillHints.email],
                    validator: _checkEmail,
                    onFieldSubmitted: mode == _Mode.reset ? (_) => _submit() : null,
                  ),
                  if (mode != _Mode.reset) ...[
                    const SizedBox(height: 12),
                    TextFormField(
                      controller: password,
                      obscureText: hidden,
                      autocorrect: false,
                      enableSuggestions: false,
                      textInputAction: TextInputAction.done,
                      autofillHints: [mode == _Mode.signUp ? AutofillHints.newPassword : AutofillHints.password],
                      decoration: InputDecoration(
                        labelText: 'Password',
                        helperText: mode == _Mode.signUp ? 'At least $minPasswordLength characters' : null,
                        suffixIcon: IconButton(
                          tooltip: hidden ? 'Show password' : 'Hide password',
                          icon: Icon(hidden ? Icons.visibility : Icons.visibility_off),
                          onPressed: () => setState(() => hidden = !hidden),
                        ),
                      ),
                      validator: mode == _Mode.signUp
                          ? checkPassword
                          : (v) => (v ?? '').isEmpty ? 'Enter your password.' : null,
                      onFieldSubmitted: (_) => _submit(),
                    ),
                  ],
                  if (error != null)
                    Padding(
                      padding: const EdgeInsets.only(top: 12),
                      child: Text(error!, style: const TextStyle(color: C.signal)),
                    ),
                  if (notice != null)
                    Padding(
                      padding: const EdgeInsets.only(top: 12),
                      child: Text(notice!, style: const TextStyle(color: C.clear)),
                    ),
                  const SizedBox(height: 16),
                  FilledButton(
                    onPressed: busy ? null : _submit,
                    child: busy
                        ? const SizedBox.square(dimension: 20, child: CircularProgressIndicator(strokeWidth: 2))
                        : Text(action),
                  ),
                  const SizedBox(height: 8),
                  if (mode == _Mode.signIn) ...[
                    TextButton(onPressed: () => _switch(_Mode.signUp), child: const Text('Create an account')),
                    TextButton(onPressed: () => _switch(_Mode.reset), child: const Text('Forgot password')),
                    if (unconfirmed)
                      TextButton(onPressed: _resend, child: const Text('Send confirmation email again')),
                  ] else
                    TextButton(onPressed: () => _switch(_Mode.signIn), child: const Text('Back to sign in')),
                ]),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Shown after the user opens a password reset link. They are signed in, but must set a new
/// password before using the app.
class SetPasswordScreen extends StatefulWidget {
  const SetPasswordScreen({super.key, required this.onDone});
  final VoidCallback onDone;

  @override
  State<SetPasswordScreen> createState() => _SetPasswordScreenState();
}

class _SetPasswordScreenState extends State<SetPasswordScreen> {
  final form = GlobalKey<FormState>();
  final password = TextEditingController();
  var busy = false;
  String? error;

  @override
  void dispose() {
    password.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (busy || !form.currentState!.validate()) return;
    setState(() {
      busy = true;
      error = null;
    });
    try {
      await db.auth.updateUser(UserAttributes(password: password.text));
      if (mounted) toast(context, 'Password changed.');
      widget.onDone();
    } catch (e) {
      if (mounted) setState(() => error = authMessage(e));
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('Set a new password')),
        body: Form(
          key: form,
          child: ListView(padding: const EdgeInsets.all(24), children: [
            TextFormField(
              controller: password,
              obscureText: true,
              autofillHints: const [AutofillHints.newPassword],
              decoration: const InputDecoration(
                  labelText: 'New password', helperText: 'At least $minPasswordLength characters'),
              validator: checkPassword,
              onFieldSubmitted: (_) => _save(),
            ),
            if (error != null)
              Padding(
                padding: const EdgeInsets.only(top: 12),
                child: Text(error!, style: const TextStyle(color: C.signal)),
              ),
            const SizedBox(height: 16),
            FilledButton(onPressed: busy ? null : _save, child: const Text('Save password')),
            TextButton(
              onPressed: () => db.auth.signOut(),
              child: const Text('Cancel and sign out'),
            ),
          ]),
        ),
      );
}
