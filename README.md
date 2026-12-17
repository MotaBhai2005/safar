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
   supabase functions deploy parse train delete-account
   ```
6. In the Supabase dashboard, enable the Google provider (it needs a Google Cloud OAuth
   client) and add `io.safar.app://login` to the redirect URLs.
7. Copy `env.example.json` to `env.json`, fill it in, and run:
   `flutter run --dart-define-from-file=env.json`

Keep API keys in Supabase secrets only. Never commit `env.json`.

## Tests

- Server and database: `cd tests && npm install && npm test`
- App maths: `flutter test`
