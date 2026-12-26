# Safar: context for Claude

Android travel app: log expenses and bills by chatting, track advances and dues, split
group costs, see train halts. Built by Rudra. The user dislikes forms; keep input in chat.
Full requirements (R1-R19) and tasks (T01-T33) are in `docs/SPEC.md`.

## State of the code (be accurate about this)

- The Dart code has **never been compiled or run**. It was written without a Flutter SDK.
- SQL migrations, `validate.ts` and `train.ts` pass the tests in `tests/`.
- The Edge Functions pass `deno check` (2026-12-26, `npx deno@2.5.6 check`); none has been run.
- `parse`'s model (`gemini-3.5-flash-lite`), `responseJsonSchema` and `thinkingLevel` match
  Gemini's docs (checked 2026-12-26). Verify RailRadar's shapes against its docs.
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
- `lib/export.dart`: all-trips CSV and Excel export. `lib/importer.dart`: CSV and Excel import.
- `lib/screens/`: login, trips, home, chat, dues, money_view, charts (ring and line, fl_chart), train.
  The trip's tabs: Home, Money, Chat, Journey, More (`more.dart`: Group, Journal, Wishlist, each
  with a one-line status).
- `supabase/migrations/`: schema, row security, `save_items` RPC.
- `supabase/functions/`: `parse` (Gemini), `train` (RailRadar), `geocode` (OpenStreetMap), `delete-account`,
  `cleanup-bills` (nightly, pg_cron, shared secret; no JWT).

## Rules

- Money is integer paise. The model returns rupees; `validate.ts` converts. Code does maths.
- Nothing parsed is saved until the user taps Save.
- API keys live in Supabase secrets, never in the app.
- ID copies never leave the phone and never go to the model.
- Every new table gets row security and a test that another user cannot read it.
- Add a new migration for schema changes; do not edit applied ones.

## Design

Indian railway station board: board yellow #F6C519, ink #14213D, platform grey #F4F6F8,
signal red #B3261E for money owed, green #1F7A4D for settled. Barlow Condensed for amounts
and headings, Hind for text. `StationBoard` is the only loud element; keep the rest quiet.
Copy is plain, sentence case, and buttons say what they do.

## Choices that differ from the spec

- Sign-in is email and password with email confirmation; Google sign-in is off for now.
- RailRadar allows 500 calls a month: `train` caches 30 days and `take_quota` caps calls.
- Spending before the trip (`spent_on` before the start date) counts against the budget and
  is shown as "before the trip". The model gives `spent_on` or `before_trip`; `validate.ts` dates it.
- One person records each trip; group members are names, not accounts (R9).
- PDFs and photos go straight to Gemini. No on-phone PDF text extraction.
- Password-protected PDFs are not handled yet (part of R5).
- R2 trips can be edited (name, budget, dates) and deleted from the trip list menu.
- Each trip has a card colour (`trips.color`, 12 swatches in `tripColors`; text is ink or
  white by contrast). Null is the default yellow.
- Categories: six built in, plus the user's own (`categories` table, per account). Any
  expense's category, name and amount can be changed after saving (Money tab, tap an entry;
  `editExpense` sends a `save_items` update, so dues follow) or in the preview. Renaming or deleting an
  own category moves its expenses (`rename_category`, `delete_category`). `parse` offers the
  model the user's own categories too.
- Entries on the Money tab are grouped: before the trip, each trip day, after the trip.
- Day plans (`day_plans`): chat sets a plan per trip day ("day 1 travel 3000, day 3 trek,
  day 4 rest"). The model gives an amount only when the message does, else an effort
  (light/normal/heavy). `dayBudgets` in money.dart fixes the given amounts and shares the rest
  of the budget (after spending before the trip) by weight 1:2:3. "Safe to spend today", the
  pace line and the Day by day panel follow it; with no plan it is an even split.
- Export: one trip as CSV (Money tab); all trips as Excel (Trips and All spending sheets) or
  CSV from the trip list (`lib/export.dart`, `excel` package).
- Import: CSV or .xlsx from the trip list (`lib/importer.dart`). Read on the phone, never sent
  to the model. Trips matched by name or created from the file's dates (Safar's Trips sheet
  gives dates and budgets). The save key is a hash of the file, so re-importing adds nothing.
- Rides: expenses can carry mode, leg (going/return/local), from_place, to_place, train_no,
  ride_start and ride_end (travel dates, apart from spent_on, the day paid). The Journey panel
  on Home shows cards; a card opens RideScreen with a map. Trains use the `train` function
  (RailRadar, 500 calls a month) only when a train card is opened, and the route is also kept
  on the phone for 30 days. Other rides use `geocode` (OpenStreetMap Nominatim, cached 180 days
  in `place_cache`, server only) and draw a dashed straight line, not the road.
- R13 wake-me alarm (`lib/wake.dart` maths, `lib/alarm.dart`): set from a train's ride map.
  Two ways to ring: an Android alarm-clock notification at timetable arrival minus the lead
  (survives the app closing; a late train makes it ring early), and GPS in a geolocator
  foreground service that rings when the station is about the lead away along the stored
  route. No RailRadar calls. `showWhenLocked` is deliberately off: it would expose the app
  on a locked phone.
- Running late (`lib/running.dart`): GPS and the clock against the timetable, on the phone.
  RailRadar gives only the static timetable; live status is deliberately not fetched (the
  user's choice). `DelayTracker` sets the figure on arriving at and leaving each station, and
  on stretches scheduled over 1.5 h every 15 min between them; otherwise it holds.
  `inferRun` picks which day's run you are on. The train lookup shows it with expected times
  per halt; the wake-me alarm moves its timetable alarm when the figure changes.
- Share to Safar: `MainActivity.kt` takes ACTION_SEND (images, PDF, text), copies the file to
  the cache, and `lib/share_in.dart` hands it to the trip list, which asks which trip and
  sends it to that trip's chat. `parse` has a rule for payment screenshots (failed or
  refunded payments are not expenses). SMS reading is not used (Play policy).
- Trip report (`tripReport`, `reportLines` in money.dart; `screens/report.dart`): on Home
  once a trip ends, and in the trip menu. Shares as a PNG of the card or as text. A
  notification at 8 PM on a trip's last day points to it.
- R14 documents wallet (`lib/wallet.dart`, `screens/wallet.dart`): on the phone only, never
  uploaded or sent to the model. Each file and the index are AES-256-GCM (`cryptography`)
  with a key in the Android Keystore (`flutter_secure_storage`), in `noBackupFilesDir`.
  Opens with fingerprint, face or screen lock (`local_auth`, so MainActivity is a
  FlutterFragmentActivity); locks when the app goes to the background; FLAG_SECURE blocks
  screenshots while open. PDFs are drawn by Android's PdfRenderer (decrypted to the cache
  only while drawing). IDs cannot be shared out; tickets can (a plain copy in the cache,
  removed next time the wallet opens). Deleting the account wipes it. LaunchTheme is not
  AppCompat, which local_auth wants only on Android 8 and below.
- Dues are never assumed. An expense is split only when the message (or the split editor on
  the Money tab, `set_split`) names who shares it; with no split it is the payer's own. Ride
  forms and imports make no split. `validate.ts` asks who shares one when someone else paid.
  Wrong splits come off in Group ("Check the N shared expenses": untick, save once, Undo) or
  per entry on the Money tab; `set_splits` (0014) replaces many in one call.
- Money by hand (Group tab, "Record money"): `settlements.kind` is settle (Mark paid), gave
  (from lent to) or owes (to owes from, nothing paid). All three make `to` owe `from` more.
  Each can be deleted.
- Carry-forward (`rollingBudgets`): days before today keep their plan; the budget left after
  spending before the trip and on those days is shared from today on by the plan. "Safe to
  spend today" is today's share less today's spending.
- Journal (`lib/journal.dart`, `screens/journal.dart`): free entries on a timeline per trip,
  grouped by trip day, newest first; writing (Lora serif), chosen photos (copied in), and an
  optional time, place and linked expense. A photos view shows them all. On the phone only,
  in noBackupFilesDir (photos would pass Android's 25 MB backup limit), never uploaded or sent
  to the model; goes with its trip or the account. Opens from Home and the trip menu.
- Tickets: `parse` reads passengers (name and seat only; never ages, IDs or phone numbers)
  and booking_ref (PNR) into `expenses.passengers` / `booking_ref` (0013). `nameScore`
  matches ticket names (initials, titles, IRCTC's cut-off names, one-letter spellings) to
  members, and to the profile name (`full_name`) for "Me"; `matchPassenger` takes the best
  only when no one else scores as well. A group ticket whose travellers are all on the trip
  is split between them (`split_from_ticket`; the preview says so and offers "Don't split");
  if anyone is unknown it asks instead. A split in the message wins. Names typed in messages
  resolve the same way (`resolvePerson`: "I", "main", "mu", your first name, full names).
  A ticket outside the trip offers to widen its dates (`suggestTripDates`, at most 30 days).
- Money tab filters (`SpendFilter`): day range, categories, leave out before the trip;
  combined. Totals, ring and entries follow them; the spending line always shows everything.
- Calendar (`screens/calendar.dart`, `calendarMonths`/`monthGrid`/`stepDay` in money.dart): a
  month grid on the Money tab with each day's spending, red over the day's carried-forward
  share. Tapping a day sets the date filter to it; arrows step to the next day with spending.
- Wishlist (`wishlist_items`, `screens/wishlist.dart`): per trip, one-line add ("rafting
  1500", `parseWish`). Ticking one off records it as today's expense (key `wish:<id>`,
  source manual) or just ticks it. Opens from Home and the trip menu.
- Main menu: a drawer on the trip list (trips, categories, documents, profile, sign out,
  delete account). `CategoriesScreen` manages categories for every trip. `ProfileScreen`:
  name (auth `full_name`, also used to find you on tickets), password, totals.
- Chat memory (`ChatMemory` in queue.dart): each trip's last 60 chat lines and its unsaved
  preview are kept on the phone (SharedPreferences `chat_<trip>`), restored when the chat
  opens, and sent as HISTORY. Removed with the trip or the account.
- Offline changes (`Outbox`, `applyOp` in queue.dart; `TripStore._change`): Mark paid, Record
  money, deleting it, splits, categories, amounts and deleting entries work offline. They show on the
  phone at once (money as "waiting to send"), wait per trip in order, and are sent on load and
  when the connection returns. Each is safe to resend (money by `save_money`'s key). One the
  server refuses is dropped and the user told. The trip bar shows how many wait.
- Close the loop, little friction: actions finish with Undo instead of "are you sure"
  (`toastUndo`): deleting an entry (sent once the bar goes), Mark paid on dues and in Group,
  Record money (`TripStore.undo`: a waiting change is dropped, a sent one reversed), buying a
  wish. Pay by UPI asks on return whether it went through and marks it paid. Unticking a
  bought wish offers to remove its spending.
- Unsaved bills: chat removes a bill's upload when it gives no preview, fails, or is
  discarded. Nightly, `cleanup-bills` removes any bill no expense points at after 7 days
  (`orphan_bills`), for uploads the phone could not delete.
- Chat tasks: `parse` returns items (new, or a SAVED entry by expense_id, including paying off
  its due), `money` between people (gave, owes, paid_back; `validateMoney`, saved by
  `save_money` with the preview's key), day_plans, or only questions. It gets the last 8 chat
  lines as HISTORY to resolve "that one", never as a source of items, and PAST: the traveller's
  last 60 labels and categories across trips. A new entry whose label was filed before keeps
  that category (`validate.ts`), so categories stay the same across trips.

## Not built yet

R15 booking reminders, R16 checklist, R17 nearby
finder, R18 SOS, PDF export. Tables `bookings`, `reminders`, `checklist_items` and
`profiles.emergency_contacts` exist for them.

## Known gaps to fix

- A message read later is dated the day it is saved, not the day it was typed.
- T13's 30 messages are in `tests/parse_samples.json`; `tests/parse_eval.mjs` runs them
  against the live `parse` (your login, a throwaway trip). 30 of 30 passed on 2026-12-27.
  Text only: add bills and tickets. In typed messages `validate.ts` drops a split or payer
  the words never name, and takes "before the trip" from the words too.
- The wishlist and adding people still need a connection.