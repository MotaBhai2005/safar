# Safar

Chat-first travel expense tracker. Flutter (Android) and Supabase.

## Setup

1. Install Flutter, the Supabase CLI and Node 22.
2. Generate the Android folder (it does not overwrite `lib/`):
   `flutter create --platforms=android --project-name safar --org io.safar .`
3. `flutter pub get`
4. Apply the changes in `docs/ANDROID.md`.
5. Create a Supabase project, then:
   ```
   supabase init
   supabase link --project-ref YOUR_REF
   supabase db push
   supabase secrets set GEMINI_API_KEY=... RAILRADAR_API_KEY=...
   supabase functions deploy parse train geocode delete-account
   supabase functions deploy cleanup-bills --no-verify-jwt
   ```
   Nightly cleanup of bills that were never saved (migration 0012). Make one random secret
   (`node -e "console.log(require('crypto').randomBytes(32).toString('hex'))"`), then
   `supabase secrets set CLEANUP_SECRET=<it>` and in the SQL editor:
   ```
   select vault.create_secret('https://YOUR_REF.supabase.co', 'project_url');
   select vault.create_secret('<it>', 'cleanup_secret');
   ```
6. Sign-in is email and password. In the Supabase dashboard:
   - Authentication > Providers > Email: on, "Confirm email" on, minimum password length 8.
   - Authentication > URL Configuration: add `io.safar.app://login` to the redirect URLs
     (confirmation and password reset links open the app through it).
   - The built-in email sender allows only a few emails an hour. Add your own SMTP
     (Authentication > Emails) before real users sign up.
7. Copy `env.example.json` to `env.json`, fill it in, and run:
   `flutter run --dart-define-from-file=env.json`

Keep API keys in Supabase secrets only. Never commit `env.json`.

## Tests

- Server and database: `cd tests && npm install && npm test`
- App maths: `flutter test`

Live parsing check (T13): 30 sample messages through the deployed `parse`, on a throwaway
trip that is deleted after. Uses 30 of the 200 Gemini calls a day.
```
cd tests
SAFAR_EMAIL=you@example.com SAFAR_PASSWORD=... node parse_eval.mjs
```
