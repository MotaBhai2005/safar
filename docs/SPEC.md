# Safar spec

## Goal

An Android travel app where expenses and bills are logged by chatting, with no forms. It
tracks dues, splits group costs and helps during the train journey.

## Rules

- Input is chat, photo or PDF. Corrections are chat messages too.
- Nothing parsed is saved until the user confirms it.
- Code does all the maths. The LLM only reads input.
- Money is whole paise.
- ID copies never leave the phone. The LLM key stays on the server.

Not in this version: WhatsApp, voice, trip diary, iOS, payment gateway.

## Requirements

| ID | Feature | Done when |
| --- | --- | --- |
| R1 | Google login | One tap signs in; stays signed in offline |
| R2 | Trips | Each trip has its own budget, members and data |
| R3 | Chat logging | "chai 20, auto 150" previews two correct expenses |
| R4 | Chat correction | "auto was 120" updates that entry after confirmation |
| R5 | Bill photo and PDF | Merchant, date, total, category extracted; locked PDFs ask for a password |
| R6 | Duplicate check | A typed expense matching an uploaded bill raises a question |
| R7 | Dues | Advance, balance, due date saved, with a reminder |
| R8 | Budget guard | Per day = (budget - spent - unpaid dues) / days left |
| R9 | Group split | Who owes whom; UPI link opens; payment marked by hand |
| R10 | Dashboard | Spend by category and day, budget left, pending dues |
| R11 | Offline queue | Offline messages are parsed when the network returns |
| R12 | Train halts | Train number shows halts, arrival times, stop length |
| R13 | Wake-me alarm | Rings before the chosen station with the screen off |
| R14 | Ticket wallet | Opens offline, fingerprint lock, encrypted |
| R15 | Timeline reminders | Check-outs and due payments notify on time |
| R16 | Packing checklist | One message produces a tickable list |
| R17 | Nearby finder | ATMs, pharmacies, food near the user |
| R18 | SOS | One tap and a confirm sends location by SMS |
| R19 | Export and delete | CSV or PDF export; account and data can be deleted |

## Tasks

Phase 0: T01 app and repo, T02 Supabase and Google login, T03 API secrets.

Phase 1: T11 login and trips, T12 tables and row security, T13 parsing with 30 sample
messages, T14 chat and preview, T15 offline queue, T16 bills and duplicates, T17 dues and
budget, T18 split and UPI, T19 dashboard, export, delete.

Phase 2: T21 train halts, T22 wake alarm, T23 ticket wallet, T24 booking reminders.

Phase 3: T31 checklist, T32 nearby finder, T33 SOS.

## Open questions

- Trip date, and which phases must be ready by then?
- Do group members need their own accounts later?
- Play Store or APK only?
