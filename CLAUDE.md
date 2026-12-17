# Safar: context for Claude

Android travel app: log expenses and bills by chatting, track advances and dues, split
group costs, see train halts. Built by Rudra. The user dislikes forms; keep input in chat.
Full requirements (R1-R19) and tasks (T01-T33) are in `docs/SPEC.md`.

## State of the code (be accurate about this)

- The Dart code has **never been compiled or run**. It was written without a Flutter SDK.
- SQL migrations, `validate.ts` and `train.ts` pass the tests in `tests/`.
- The three Edge Function entry points have never been run or type-checked.
- No call to Gemini or RailRadar has been made. Verify model name, request and response
  shapes against their current docs.
- Package versions in `pubspec.yaml` are not verified against pub.dev.

## First job

1. Follow `README.md` setup and `docs/ANDROID.md`.
2. Run `flutter analyze` and `flutter test`; fix every error before adding features.
3. Run the app on a real phone and walk through: sign in, new trip, type
   "chai 20, hotel 2000 paid 500 rest Sunday", Save, check Dues and Money.

## Layout

- `lib/money.dart`: all money maths, pure Dart. Change it only with a test.
- `lib/data.dart`: Supabase access and the per-trip store.
- `lib/queue.dart`: offline message queue.
- `lib/screens/`: login, trips, home, dashboard, chat, dues, money_view, train, group.
- `supabase/migrations/`: schema, row security, `save_items` RPC.
- `supabase/functions/`: `parse` (Gemini), `train` (RailRadar), `delete-account`.

## Rules

- Money is integer paise. The model returns rupees; `validate.ts` converts. Code does maths.
- Nothing parsed is saved until the user taps Save.
- API keys live in Supabase secrets, never in the app.
- ID copies never leave the phone and never go to the model.
- Every new table gets row security and a test that another user cannot read it.
- Add a new migration for schema changes; do not edit applied ones.

## Design

Based on Rudra's mockup: pale blue background, white rounded `Panel` cards, navy
"safe to spend" card first, blue #0F6BFF for actions, orange-red #B83A0E only for money
owed or over budget. Plus Jakarta Sans. Tabs: Home, Money, Chat, Journey, Group.
No grey lighter than #4A5878 for text. Label "Free to spend" means budget minus paid and
unpaid. The mockup's photo art (temple, train) is not included; add only licensed assets.
Copy is plain, sentence case, and buttons say what they do.

## Choices that differ from the spec

- One person records each trip; group members are names, not accounts (R9).
- PDFs and photos go straight to Gemini. No on-phone PDF text extraction.
- Password-protected PDFs are not handled yet (part of R5).
- R2 trips have budget and dates, but no edit or delete screen yet.

## Not built yet

R13 wake-me alarm, R14 ticket wallet, R15 booking reminders, R16 checklist, R17 nearby
finder, R18 SOS, PDF export. Tables `bookings`, `reminders`, `checklist_items` and
`profiles.emergency_contacts` exist for them.

## Known gaps to fix

- An unsaved preview is lost if the trip screen or app is closed. Persist it.
- A message read later is dated the day it is saved, not the day it was typed.
- Parsing needs the 30 sample messages from T13.
- Mark-paid on dues and splits needs a connection.
- A bill that fails to parse stays in storage; add cleanup.
