// Run: cd tests && npm install && npm test
import { test } from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { PGlite } from "@electric-sql/pglite";
import { guessMode, matchPassenger, pastCategories, nameScore, validate, validateMoney, validatePlans } from "../supabase/functions/_shared/validate.ts";
import { toHalts } from "../supabase/functions/_shared/train.ts";

const sql = (f) => readFileSync(new URL(`../supabase/migrations/${f}`, import.meta.url), "utf8");
const A = "00000000-0000-0000-0000-00000000000a";
const B = "00000000-0000-0000-0000-00000000000b";

async function database() {
  const db = new PGlite();
  // Minimal stand-ins for what Supabase provides.
  await db.exec(`
    create role authenticated; create role anon; create role service_role;
    create schema auth; create schema storage;
    create table auth.users (id uuid primary key);
    create function auth.uid() returns uuid language sql stable as
      $$ select nullif(current_setting('test.uid', true), '')::uuid $$;
    create table storage.buckets (id text primary key, name text, public boolean,
      file_size_limit bigint, allowed_mime_types text[]);
    create table storage.objects (bucket_id text, name text, created_at timestamptz default now());
    create function storage.foldername(n text) returns text[] language sql as $$ select string_to_array(n,'/') $$;
    alter default privileges in schema public grant all on tables to authenticated;
    grant usage on schema public, auth to authenticated;
    insert into auth.users values ('${A}'), ('${B}');
  `);
  await db.exec(sql("0001_init.sql"));
  await db.exec(sql("0002_storage.sql"));
  await db.exec(sql("0003_provider_quota.sql"));
  await db.exec(sql("0004_spent_on.sql"));
  await db.exec(sql("0005_trip_color.sql"));
  await db.exec(sql("0006_categories.sql"));
  await db.exec(sql("0007_day_plans.sql"));
  await db.exec(sql("0008_rides_and_import.sql"));
  await db.exec(sql("0009_manual_money.sql"));
  await db.exec(sql("0010_money_from_chat.sql"));
  await db.exec(sql("0011_orphan_bills.sql"));
  await db.exec(sql("0013_passengers_and_wishlist.sql"));
  await db.exec(sql("0014_set_splits.sql"));
  // 0012 schedules the cleanup with pg_cron, pg_net and Vault, which PGlite does not have.
  return db;
}
const as = (db, uid) => db.exec(`reset role; set test.uid = '${uid}'; set role authenticated`);

test("save_items: dues, retries, corrections and privacy", async () => {
  const db = await database();
  await as(db, A);
  const trip = (await db.query(
    `insert into trips (name,start_date,end_date,budget_paise) values ('Puri','2026-12-20','2026-12-23',500000) returning id`,
  )).rows[0].id;
  const me = (await db.query(`select id from members`)).rows[0].id;
  const items = JSON.stringify([
    { action: "add", label: "chai", category: "food", amount_paise: 2000, paid_paise: 2000, split_ids: [me] },
    { action: "add", label: "hotel", category: "stay", amount_paise: 200000, paid_paise: 50000, due_date: "2026-12-22", split_ids: [me] },
  ]);
  const save = (k, j) => db.query(`select save_items($1,$2,$3::jsonb)`, [trip, k, j]);
  await save("k1", items);
  await save("k1", items); // retried offline message
  assert.equal((await db.query(`select * from expenses`)).rows.length, 2);
  assert.equal((await db.query(`select * from dues`)).rows.length, 1);

  const chai = (await db.query(`select id from expenses where label='chai'`)).rows[0].id;
  await save("k2", JSON.stringify([
    { action: "update", expense_id: chai, label: "chai", category: "food", amount_paise: 2500, paid_paise: 2500 },
  ]));
  assert.equal(Number((await db.query(`select amount_paise from expenses where id=$1`, [chai])).rows[0].amount_paise), 2500);
  assert.equal((await db.query(`select * from splits where expense_id=$1`, [chai])).rows.length, 1);

  await as(db, B);
  for (const t of ["trips", "members", "expenses", "dues", "splits"]) {
    assert.equal((await db.query(`select * from ${t}`)).rows.length, 0, t);
  }
  await assert.rejects(save("k3", items), /not your trip/);
});

test("validate converts rupees and refuses bad input", () => {
  const members = [{ id: "m1", name: "Me" }, { id: "m2", name: "Asha" }];
  const existing = [{ id: "e1", label: "dinner", amount_paise: 84000, spent_on: "2026-12-17" }];
  const out = validate({
    questions: [],
    items: [
      { label: "hotel", category: "stay", total_rupees: 2000, paid_rupees: 500, due_date: "2026-02-31" },
      { label: "dinner", category: "nonsense", total_rupees: 840 },
      { label: "auto", category: "travel" },
      { label: "x", category: "food", total_rupees: 10, expense_id: "not-mine" },
    ],
  }, members, existing, "2026-12-17");
  assert.equal(out.items.length, 2);
  assert.equal(out.items[0].paid_paise, 50000);
  assert.equal(out.items[0].due_date, null);
  assert.equal(out.items[0].split_ids, undefined); // no split was said, so nobody owes anything
  assert.equal(out.items[1].category, "other");
  assert.equal(out.items[1].possible_duplicate, "dinner");
  assert.equal(out.questions.length, 2);
});

test("validate dates purchases made before the trip", () => {
  const members = [{ id: "m1", name: "Me" }];
  const out = validate({
    questions: [],
    items: [
      { label: "train tickets", category: "tickets", total_rupees: 3000, spent_on: "2026-12-02" },
      { label: "jacket", category: "shopping", total_rupees: 2500, before_trip: true },
      { label: "future", category: "other", total_rupees: 10, spent_on: "2027-01-05" },
      { label: "ancient", category: "other", total_rupees: 10, spent_on: "2024-01-01" },
      { label: "chai", category: "food", total_rupees: 20 },
    ],
  }, members, [], "2026-12-17", "2026-12-20");
  assert.equal(out.items[0].spent_on, "2026-12-02");
  assert.equal(out.items[1].spent_on, "2026-12-17", "before the trip, no date: today, as the day before is still ahead");
  assert.equal(out.items[2].spent_on, undefined, "future dates are dropped");
  assert.equal(out.items[3].spent_on, undefined, "dates over a year back are dropped");
  assert.equal(out.items[4].spent_on, undefined);
  const later = validate({ questions: [], items: [{ label: "bag", category: "shopping", total_rupees: 900, before_trip: true }] },
    members, [], "2026-12-25", "2026-12-20");
  assert.equal(later.items[0].spent_on, "2026-12-19", "logged during the trip: day before it started");
});

test("halt length handles midnight", () => {
  const [h] = toHalts([{ isHalt: true, station: { code: "BBS", name: "Bhubaneswar" },
    arrival: "23:58", arrivalDay: 1, departure: "00:03", departureDay: 2 }]);
  assert.equal(h.halt_minutes, 5);
});

test("take_quota: minute, month and per-user limits; private table", async () => {
  const db = await database();
  await db.exec("reset role");
  const take = async (user, perMin = 2, perMonth = 3, perUser = 10) =>
    (await db.query(`select take_quota('railradar', $1, $2, $3, $4) ok`, [user, perMin, perMonth, perUser])).rows[0].ok;

  assert.equal(await take(A), true);
  assert.equal(await take(A), true);
  assert.equal(await take(B), false, "third call in a minute is refused");
  await db.exec(`update provider_calls set at = now() - interval '2 minutes'`);
  assert.equal(await take(B), true);
  assert.equal(await take(B), false, "monthly cap of 3 reached");
  await db.exec(`update provider_calls set at = now() - interval '32 days'`);
  assert.equal(await take(A, 10, 10, 1), true);
  assert.equal(await take(A, 10, 10, 1), false, "per-user daily cap");
  assert.equal(await take(B, 10, 10, 1), true, "other users unaffected");

  await as(db, A);
  assert.equal((await db.query(`select * from provider_calls`)).rows.length, 0, "users cannot read it");
  await assert.rejects(db.query(`select take_quota('railradar', $1, 99, 99, 99)`, [A]), /permission denied/);
});

test("deleting a trip removes everything in it, and only its owner can", async () => {
  const db = await database();
  await as(db, A);
  const trip = (await db.query(
    `insert into trips (name,start_date,end_date) values ('Puri','2026-12-20','2026-12-23') returning id`,
  )).rows[0].id;
  const me = (await db.query(`select id from members`)).rows[0].id;
  await db.query(`select save_items($1,'k',$2::jsonb)`, [trip, JSON.stringify([
    { action: "add", label: "hotel", category: "stay", amount_paise: 200000, paid_paise: 50000, split_ids: [me] },
  ])]);

  await as(db, B);
  assert.equal((await db.query(`delete from trips where id=$1 returning id`, [trip])).rows.length, 0);

  await as(db, A);
  assert.equal((await db.query(`delete from trips where id=$1 returning id`, [trip])).rows.length, 1);
  for (const t of ["members", "expenses", "splits", "dues"]) {
    assert.equal((await db.query(`select * from ${t}`)).rows.length, 0, t);
  }
});

test("editing a trip keeps everything in it, and only its owner can", async () => {
  const db = await database();
  await as(db, A);
  const trip = (await db.query(
    `insert into trips (name,start_date,end_date) values ('Puri','2026-12-20','2026-12-23') returning id`,
  )).rows[0].id;
  const me = (await db.query(`select id from members`)).rows[0].id;
  await db.query(`select save_items($1,'k',$2::jsonb)`, [trip, JSON.stringify([
    { action: "add", label: "hotel", category: "stay", amount_paise: 200000, paid_paise: 50000, split_ids: [me] },
  ])]);
  const edit = `update trips set name='Puri and Konark', start_date='2026-12-21', end_date='2026-12-26',
    budget_paise=900000 where id=$1 returning id`;

  await as(db, B);
  assert.equal((await db.query(edit, [trip])).rows.length, 0);

  await as(db, A);
  assert.equal((await db.query(edit, [trip])).rows.length, 1);
  const t = (await db.query(`select name, end_date::text from trips`)).rows[0];
  assert.deepEqual([t.name, t.end_date], ["Puri and Konark", "2026-12-26"]);
  for (const [table, n] of [["members", 1], ["expenses", 1], ["splits", 1], ["dues", 1]]) {
    assert.equal((await db.query(`select * from ${table}`)).rows.length, n, table);
  }
  await assert.rejects(db.query(`update trips set end_date='2026-12-01' where id=$1`, [trip]), /check/);
});

test("save_items keeps the day an item was bought", async () => {
  const db = await database();
  await as(db, A);
  const trip = (await db.query(
    `insert into trips (name,start_date,end_date) values ('Puri','2026-12-20','2026-12-23') returning id`,
  )).rows[0].id;
  await db.query(`select save_items($1,'k',$2::jsonb)`, [trip, JSON.stringify([
    { action: "add", label: "tickets", category: "tickets", amount_paise: 300000, spent_on: "2026-12-02" },
    { action: "add", label: "chai", category: "food", amount_paise: 2000 },
  ])]);
  const day = async (label) =>
    (await db.query(`select spent_on::text d from expenses where label=$1`, [label])).rows[0].d;
  assert.equal(await day("tickets"), "2026-12-02");
  const today = (await db.query(`select ((now() at time zone 'Asia/Kolkata')::date)::text d`)).rows[0].d;
  assert.equal(await day("chai"), today);

  const id = (await db.query(`select id from expenses where label='tickets'`)).rows[0].id;
  await db.query(`select save_items($1,'k2',$2::jsonb)`, [trip, JSON.stringify([
    { action: "update", expense_id: id, label: "tickets", category: "tickets", amount_paise: 320000 },
  ])]);
  assert.equal(await day("tickets"), "2026-12-02", "an update without a date keeps the old one");
});

test("a trip's card colour: owner only, and only #RRGGBB", async () => {
  const db = await database();
  await as(db, A);
  const trip = (await db.query(
    `insert into trips (name,start_date,end_date,color) values ('Goa','2026-12-20','2026-12-23','#1E4FB8') returning id`,
  )).rows[0].id;
  const paint = (c) => db.query(`update trips set color=$2 where id=$1 returning id`, [trip, c]);

  await as(db, B);
  assert.equal((await db.query(`select color from trips`)).rows.length, 0);
  assert.equal((await paint("#7A1E2C")).rows.length, 0);

  await as(db, A);
  assert.equal((await paint("#7A1E2C")).rows.length, 1);
  assert.equal((await paint(null)).rows.length, 1);
  for (const bad of ["red", "#7a1e2c", "#12345", "#1234567"]) {
    await assert.rejects(paint(bad), /check/, bad);
  }
});

test("own categories: private, renamable, deletable, usable on expenses", async () => {
  const db = await database();
  await as(db, A);
  const trip = (await db.query(
    `insert into trips (name,start_date,end_date) values ('Puri','2026-12-20','2026-12-23') returning id`,
  )).rows[0].id;
  const me = (await db.query(`select id from members`)).rows[0].id;
  await db.query(`insert into categories (name) values ('puja')`);
  await db.query(`select save_items($1,'k',$2::jsonb)`, [trip, JSON.stringify([
    { action: "add", label: "camphor", category: "puja", amount_paise: 27000, paid_paise: 27000, split_ids: [me] },
    { action: "add", label: "chai", category: "food", amount_paise: 2000, paid_paise: 2000, split_ids: [me] },
  ])]);
  const cats = async () => (await db.query(`select label, category from expenses order by label`)).rows
    .map((r) => `${r.label}:${r.category}`);

  // Another user sees none of it and cannot rename or delete it.
  await as(db, B);
  assert.equal((await db.query(`select * from categories`)).rows.length, 0);
  await assert.rejects(db.query(`select rename_category('puja','temple')`), /no such category/);
  await assert.rejects(db.query(`select delete_category('puja')`), /no such category/);
  assert.equal((await db.query(`update expenses set category='food' returning id`)).rows.length, 0);

  await as(db, A);
  assert.deepEqual(await cats(), ["camphor:puja", "chai:food"]);
  // Change an expense's category after saving.
  await db.query(`update expenses set category='other' where label='chai'`);
  await db.query(`update expenses set category='food' where label='chai'`);
  await db.query(`select rename_category('puja',' Temple ')`);
  assert.deepEqual(await cats(), ["camphor:temple", "chai:food"]);
  await assert.rejects(db.query(`select rename_category('temple','food')`), /built in/);
  await assert.rejects(db.query(`insert into categories (name) values ('temple')`), /unique|duplicate/);
  await assert.rejects(db.query(`insert into categories (name) values ('Bad')`), /check/);
  await assert.rejects(db.query(`update expenses set category='' where label='chai'`), /check/);
  await db.query(`select delete_category('temple')`);
  assert.deepEqual(await cats(), ["camphor:other", "chai:food"]);
});

test("validate keeps the traveller's own categories, and only those", () => {
  const members = [{ id: "m1", name: "Me" }];
  const raw = { items: [
    { label: "camphor", category: "Puja ", total_rupees: 270 },
    { label: "flowers", category: "temple", total_rupees: 50 },
    { label: "chai", category: "food", total_rupees: 20 },
  ], questions: [] };
  const cats = (own) => validate(raw, members, [], "2026-12-17", "2026-12-17", own).items.map((i) => i.category);
  assert.deepEqual(cats(["puja"]), ["puja", "other", "food"]);
  assert.deepEqual(cats(undefined), ["other", "other", "food"]);
});

test("day plans: owner only, checked, gone with the trip", async () => {
  const db = await database();
  await as(db, A);
  const trip = (await db.query(
    `insert into trips (name,start_date,end_date,budget_paise) values ('Harshil','2026-12-17','2026-12-27',1600000) returning id`,
  )).rows[0].id;
  const upsert = (day, amount, weight, note) => db.query(
    `insert into day_plans (trip_id,day_no,amount_paise,weight,note) values ($1,$2,$3,$4,$5)
     on conflict (trip_id,day_no) do update set amount_paise=excluded.amount_paise, weight=excluded.weight,
     note=excluded.note returning day_no`, [trip, day, amount, weight, note]);
  await upsert(1, 300000, 2, "Travel to Dehradun");
  await upsert(3, null, 3, "Trek to Gangotri");
  await upsert(3, null, 1, "Rest"); // a change replaces the day

  await as(db, B);
  assert.equal((await db.query(`select * from day_plans`)).rows.length, 0);
  await assert.rejects(upsert(2, null, 2, "x"), /row-level security/);
  assert.equal((await db.query(`update day_plans set note='mine' returning day_no`)).rows.length, 0);

  await as(db, A);
  const rows = (await db.query(`select day_no, amount_paise, weight, note from day_plans order by day_no`)).rows;
  assert.deepEqual(rows.map((r) => [r.day_no, r.amount_paise === null ? null : Number(r.amount_paise), r.weight, r.note]),
    [[1, 300000, 2, "Travel to Dehradun"], [3, null, 1, "Rest"]]);
  for (const [day, amount, weight, note] of [[0, null, 2, ""], [2, -1, 2, ""], [2, null, 4, ""], [2, null, 2, "x".repeat(121)]]) {
    await assert.rejects(upsert(day, amount, weight, note), /check/);
  }
  await db.query(`delete from trips where id=$1`, [trip]);
  assert.equal((await db.query(`select * from day_plans`)).rows.length, 0);
});

test("validatePlans: day numbers or dates, amounts in paise, within the trip", () => {
  const raw = { day_plans: [
    { day: 1, estimate_rupees: 3000, effort: "heavy", note: " Travel to Dehradun " },
    { date: "2026-12-19", effort: "light", note: "Rest" },
    { day: 12, note: "Beach" },
    { day: 4, estimate_rupees: -5, note: "Bad" },
    { day: 5, effort: "extreme", note: "Trek" },
    { day: 1, estimate_rupees: 2500, note: "Travel, cheaper" },
  ] };
  const { plans, questions } = validatePlans(raw, "2026-12-17", "2026-12-27");
  assert.deepEqual(plans, [
    { day_no: 1, amount_paise: 250000, note: "Travel, cheaper" },
    { day_no: 3, weight: 1, note: "Rest" },
    { day_no: 5, note: "Trek" },
  ]);
  assert.equal(questions.length, 2);
  assert.match(questions[0], /11 days/);
  assert.deepEqual(validatePlans({}, "2026-12-17", "2026-12-27"), { plans: [], questions: [] });
});

test("rides: mode, places and leg are saved, kept on updates, and checked", async () => {
  const db = await database();
  await as(db, A);
  const trip = (await db.query(
    `insert into trips (name,start_date,end_date) values ('Harshil','2026-12-17','2026-12-27') returning id`,
  )).rows[0].id;
  const me = (await db.query(`select id from members`)).rows[0].id;
  const save = (key, items, source = "chat") => db.query(`select save_items($1,$2,$3::jsonb,$4)`,
    [trip, key, JSON.stringify(items), source]);
  await save("k1", [{ action: "add", label: "bus", category: "travel", amount_paise: 45000, split_ids: [me],
    mode: "bus", leg: "going", from_place: "Dehradun", to_place: "Uttarkashi", spent_on: "2026-12-18" }]);
  await save("k2", [{ action: "add", label: "lunch", category: "food", amount_paise: 30000, split_ids: [me] }], "import");
  const ride = async () => (await db.query(
    `select id, label, amount_paise, mode, leg, from_place, to_place from expenses where label like 'bus%'`)).rows[0];
  const r = await ride();
  assert.deepEqual([r.mode, r.leg, r.from_place, r.to_place], ["bus", "going", "Dehradun", "Uttarkashi"]);
  assert.equal((await db.query(`select source from expenses where label='lunch'`)).rows[0].source, "import");

  // A correction that does not mention the ride keeps it; one that does, changes it.
  await save("k3", [{ action: "update", expense_id: r.id, label: "bus fare", category: "travel", amount_paise: 50000 }]);
  let after = await ride();
  assert.deepEqual([after.label, Number(after.amount_paise), after.mode, after.to_place], ["bus fare", 50000, "bus", "Uttarkashi"]);
  await save("k4", [{ action: "update", expense_id: r.id, label: "bus fare", category: "travel", amount_paise: 50000, leg: "return" }]);
  after = await ride();
  assert.equal(after.leg, "return");

  await save("k9", [{ action: "add", label: "Purushottam", category: "travel", amount_paise: 180000, mode: "train", train_no: "12801" }]);
  assert.equal((await db.query(`select train_no from expenses where label='Purushottam'`)).rows[0].train_no, "12801");
  await save("k11", [{ action: "add", label: "overnight train", category: "travel", amount_paise: 90000, mode: "train",
    spent_on: "2026-12-02", ride_start: "2026-12-17", ride_end: "2026-12-18" }]);
  const night = (await db.query(`select spent_on::text, ride_start::text, ride_end::text from expenses where label='overnight train'`)).rows[0];
  assert.deepEqual([night.spent_on, night.ride_start, night.ride_end], ["2026-12-02", "2026-12-17", "2026-12-18"]);
  await assert.rejects(save("k12", [{ action: "add", label: "x", category: "travel", amount_paise: 100, mode: "bus",
    ride_start: "2026-12-18", ride_end: "2026-12-17" }]), /ride_dates/);
  await assert.rejects(save("k10", [{ action: "add", label: "x", category: "travel", amount_paise: 100, mode: "train", train_no: "128" }]), /check/);
  // The place cache is for the server only.
  assert.equal((await db.query(`select * from place_cache`)).rows.length, 0);
  await assert.rejects(db.query(`insert into place_cache (query) values ('goa')`), /row-level security/);
  await assert.rejects(save("k5", [{ action: "add", label: "x", category: "travel", amount_paise: 100, mode: "rocket" }]), /check/);
  await assert.rejects(save("k6", [{ action: "add", label: "x", category: "travel", amount_paise: 100, leg: "sideways" }]), /check/);
  await assert.rejects(save("k7", [{ action: "add", label: "x", category: "food", amount_paise: 100 }], "fax"), /check/);

  // Another user can neither read the ride nor save into this trip.
  await as(db, B);
  assert.equal((await db.query(`select * from expenses`)).rows.length, 0);
  await assert.rejects(save("k8", [{ action: "add", label: "x", category: "food", amount_paise: 100 }]), /not your trip/);
});

test("validate rides: mode, places, and the leg from the message or the day", () => {
  const members = [{ id: "m1", name: "Me" }];
  const raw = { items: [
    { label: "train", category: "tickets", total_rupees: 1800, mode: "train", from_place: "Bhubaneswar", to_place: "Dehradun", spent_on: "2026-12-02" },
    { label: "bus", category: "travel", total_rupees: 450, mode: "bus", from_place: " Dehradun ", to_place: "Uttarkashi", spent_on: "2026-12-18" },
    { label: "taxi back", category: "travel", total_rupees: 2500, mode: "taxi", leg: "return", spent_on: "2026-12-20" },
    { label: "flight", category: "travel", total_rupees: 6000, mode: "flight", spent_on: "2026-12-27" },
    { label: "chai", category: "food", total_rupees: 20, mode: "rocket" },
  ], questions: [] };
  const v = validate(raw, members, [], "2026-12-27", "2026-12-17", [], "2026-12-27").items;
  assert.deepEqual(v.map((i) => [i.category, i.mode, i.leg, i.from_place, i.to_place]), [
    ["travel", "train", "going", "Bhubaneswar", "Dehradun"],
    ["travel", "bus", "local", "Dehradun", "Uttarkashi"],
    ["travel", "taxi", "return", undefined, undefined],
    ["travel", "flight", "return", undefined, undefined],
    ["food", undefined, undefined, undefined, undefined],
  ]);
});

test("validate ride dates: travel day apart from the day bought, arrival after it", () => {
  const raw = { items: [
    { label: "train", total_rupees: 1800, category: "travel", mode: "train", spent_on: "2026-12-02",
      travel_date: "2026-12-17", arrive_date: "2026-12-18", train_no: "12801" },
    { label: "bus", total_rupees: 900, category: "travel", mode: "bus", travel_date: "2026-12-27", arrive_date: "2026-12-26" },
    { label: "taxi", total_rupees: 300, category: "travel", mode: "taxi", travel_date: "2031-01-01" },
  ], questions: [] };
  const v = validate(raw, [{ id: "m1", name: "Me" }], [], "2026-12-10", "2026-12-17", [], "2026-12-27").items;
  assert.deepEqual(v.map((i) => [i.spent_on, i.ride_start, i.ride_end, i.leg, i.train_no]), [
    ["2026-12-02", "2026-12-17", "2026-12-18", "going", "12801"],
    [undefined, "2026-12-27", undefined, "return", undefined],
    [undefined, undefined, undefined, "going", undefined], // no usable date: today is before the trip
  ]);
});

test("manual money and set_split: kinds checked, owner only", async () => {
  const db = await database();
  await as(db, A);
  const trip = (await db.query(
    `insert into trips (name,start_date,end_date) values ('Puri','2026-12-20','2026-12-23') returning id`,
  )).rows[0].id;
  const me = (await db.query(`select id from members`)).rows[0].id;
  const kiran = (await db.query(`insert into members (trip_id,name) values ($1,'Kiran') returning id`, [trip])).rows[0].id;
  const money = (kind, from, to, note) => db.query(
    `insert into settlements (trip_id,from_member,to_member,amount_paise,kind,note) values ($1,$2,$3,50000,$4,$5)`,
    [trip, from, to, kind, note]);
  await money("gave", me, kiran, "cash at Puri");
  await money("owes", kiran, me, null);
  await assert.rejects(money("loan", me, kiran, null));
  await assert.rejects(money("gave", me, me, null)); // nobody owes themselves
  await assert.rejects(money("gave", me, kiran, "x".repeat(81)));
  assert.equal((await db.query(`select kind from settlements where kind='settle'`)).rows.length, 0);

  await db.query(`select save_items($1,'k',$2::jsonb)`, [trip, JSON.stringify([
    { action: "add", label: "bus tickets", category: "travel", amount_paise: 90000 },
  ])]);
  const bus = (await db.query(`select id from expenses`)).rows[0].id;
  assert.equal((await db.query(`select * from splits`)).rows.length, 0); // no split said: none made
  await db.query(`select set_split($1,$2,$3::uuid[])`, [bus, kiran, [me, kiran]]);
  assert.equal((await db.query(`select payer_id from expenses`)).rows[0].payer_id, kiran);
  assert.equal((await db.query(`select * from splits`)).rows.length, 2);
  await db.query(`select set_split($1,$2,$3::uuid[])`, [bus, me, []]);
  assert.equal((await db.query(`select * from splits`)).rows.length, 0);

  await as(db, B);
  assert.equal((await db.query(`select * from settlements`)).rows.length, 0);
  await assert.rejects(db.query(`select set_split($1,$2,$3::uuid[])`, [bus, kiran, [kiran]]), /expense not found/);
});

test("validate never assumes a split", () => {
  const members = [{ id: "m1", name: "Me" }, { id: "m2", name: "Kiran" }];
  const out = validate({
    questions: [],
    items: [
      { label: "hotel", category: "stay", total_rupees: 2000 },
      { label: "taxi", category: "travel", total_rupees: 300, payer: "Kiran" },
      { label: "bus", category: "travel", total_rupees: 900, payer: "Kiran", split_between: ["Me", "Kiran"] },
    ],
  }, members, [], "2026-12-17", undefined, [], undefined, { meId: "m1" });
  assert.equal(out.items[0].split_ids, undefined);
  assert.equal(out.items[1].split_ids, undefined);
  assert.deepEqual(out.items[2].split_ids, ["m1", "m2"]);
  assert.equal(out.questions.length, 1); // only Kiran's taxi: who shares it?
  assert.match(out.questions[0], /Kiran paid for taxi/);
});

test("validateMoney: who gave, owes or paid back whom; only members", () => {
  const members = [{ id: "m1", name: "Me" }, { id: "m2", name: "Kiran" }];
  const out = validateMoney({
    money: [
      { kind: "gave", who: "I", whom: "Kiran", amount_rupees: 500, note: "cash" },
      { kind: "owes", who: "Kiran", whom: "Me", amount_rupees: 300 },
      { kind: "paid_back", who: "kiran", whom: "Me", amount_rupees: 200 },
      { kind: "gave", who: "Me", whom: "Asha", amount_rupees: 100 },
      { kind: "gave", who: "Me", whom: "Me", amount_rupees: 100 },
      { kind: "owes", who: "Kiran", whom: "Me" },
      { kind: "borrowed", who: "Kiran", whom: "Me", amount_rupees: 50 },
    ],
  }, members, "m1");
  assert.deepEqual(out.money, [
    { kind: "gave", from_member: "m1", to_member: "m2", amount_paise: 50000, note: "cash" },
    { kind: "owes", from_member: "m1", to_member: "m2", amount_paise: 30000 },
    { kind: "settle", from_member: "m2", to_member: "m1", amount_paise: 20000 },
  ]);
  assert.equal(out.questions.length, 4);
  assert.match(out.questions[0], /Asha is not in this trip/);
});

test("validate keeps a label's past category on new entries", () => {
  const members = [{ id: "m1", name: "Me" }];
  const out = validate({
    questions: [],
    items: [
      { label: "Camphor", category: "shopping", total_rupees: 50 },
      { label: "flowers", category: "shopping", total_rupees: 40 },
      { label: "chai", category: "other", total_rupees: 20, expense_id: "e1" },
    ],
  }, members, [{ id: "e1", label: "chai", amount_paise: 2000, spent_on: "2026-12-17" }], "2026-12-17",
  undefined, ["puja"], undefined, { past: { camphor: "puja", flowers: "gone", chai: "food" } });
  assert.equal(out.items[0].category, "puja");
  assert.equal(out.items[1].category, "shopping"); // a deleted category is not brought back
  assert.equal(out.items[2].category, "other"); // a correction keeps what it says
});

test("save_money: saved once per key, owner only", async () => {
  const db = await database();
  await as(db, A);
  const trip = (await db.query(
    `insert into trips (name,start_date,end_date) values ('Puri','2026-12-20','2026-12-23') returning id`,
  )).rows[0].id;
  const me = (await db.query(`select id from members`)).rows[0].id;
  const kiran = (await db.query(`insert into members (trip_id,name) values ($1,'Kiran') returning id`, [trip])).rows[0].id;
  const items = JSON.stringify([
    { from_member: me, to_member: kiran, amount_paise: 50000, kind: "gave", note: "cash" },
    { from_member: me, to_member: kiran, amount_paise: 30000, kind: "owes" },
  ]);
  const save = (k) => db.query(`select save_money($1,$2,$3::jsonb)`, [trip, k, items]);
  await save("k1");
  await save("k1"); // Save tapped again after a dropped connection
  assert.equal((await db.query(`select * from settlements`)).rows.length, 2);
  await assert.rejects(db.query(`select save_money($1,'k2',$2::jsonb)`, [trip, JSON.stringify([
    { from_member: me, to_member: kiran, amount_paise: 100, kind: "loan" },
  ])]));
  await as(db, B);
  await assert.rejects(save("k3"), /not your trip/);
  assert.equal((await db.query(`select * from settlements`)).rows.length, 0);
});

test("orphan_bills: only old bills no expense points at, service role only", async () => {
  const db = await database();
  await as(db, A);
  const trip = (await db.query(
    `insert into trips (name,start_date,end_date) values ('Puri','2026-12-20','2026-12-23') returning id`,
  )).rows[0].id;
  await db.query(`select save_items($1,'k',$2::jsonb,'photo',$3)`, [trip, JSON.stringify([
    { action: "add", label: "hotel", category: "stay", amount_paise: 200000 },
  ]), `${A}/saved.jpg`]);
  await db.exec(`reset role;
    insert into storage.objects (bucket_id, name, created_at) values
      ('bills', '${A}/saved.jpg', now() - interval '30 days'),
      ('bills', '${A}/never-saved.jpg', now() - interval '8 days'),
      ('bills', '${A}/preview-open.jpg', now() - interval '12 hours'),
      ('other', '${A}/not-a-bill.jpg', now() - interval '30 days');`);
  await assert.rejects(as(db, A).then(() => db.query(`select * from orphan_bills(7)`)), /permission denied/);
  await db.exec(`reset role; set role service_role`);
  const rows = (await db.query(`select * from orphan_bills(7)`)).rows;
  assert.deepEqual(rows.map((r) => r.name), [`${A}/never-saved.jpg`]);
  assert.equal((await db.query(`select * from orphan_bills(0)`)).rows.length, 1); // never under a day
});

test("validate tickets: passengers matched to members, booking ref cleaned, nothing else kept", () => {
  const members = [{ id: "m1", name: "Me" }, { id: "m2", name: "Kiran" }, { id: "m3", name: "Asha" }];
  const out = validate({
    questions: [],
    items: [{
      label: "train Puri to Delhi", category: "travel", total_rupees: 3600, mode: "train",
      booking_ref: "425-1234 567",
      passengers: [
        { name: "RUDRA N SAMANTARAY", seat: "S4 32 LB", age: 21 },
        { name: "Kiran  Das", seat: "S4 33 MB" },
        { name: "Someone Else" },
        { name: "kiran das" },
        { name: "" },
      ],
    }],
  }, members, [], "2026-12-17", undefined, [], undefined, { meId: "m1", meName: "Rudra Samantaray" });
  const t = out.items[0];
  assert.equal(t.booking_ref, "4251234567");
  assert.deepEqual(t.passengers, [
    { name: "RUDRA N SAMANTARAY", seat: "S4 32 LB", member_id: "m1" }, // the profile name, with an initial
    { name: "Kiran Das", seat: "S4 33 MB", member_id: "m2" },
    { name: "Someone Else" },
  ]);
  assert.equal(t.split_ids, undefined); // someone on it is not on the trip: ask, do not split
  assert.match(out.questions[0], /Someone Else is on the ticket but not matched/);
});

test("a group ticket is split between its travellers when every one is on the trip", () => {
  const members = [{ id: "m1", name: "Me" }, { id: "m2", name: "Kiran" }, { id: "m3", name: "Asha Rao" }];
  const ticket = (passengers, extra = {}) => validate({
    questions: [],
    items: [{ label: "Train Puri to New Delhi", category: "travel", total_rupees: 5400, mode: "train", passengers, ...extra }],
  }, members, [], "2026-12-17", undefined, [], undefined, { meId: "m1", meName: "Rudranarayan Samantaray" });

  const all = ticket([{ name: "MR RUDRANARAYAN SAM" }, { name: "KIRAN KUMAR" }, { name: "MS ASHA RAO" }]);
  assert.deepEqual(all.items[0].split_ids, ["m1", "m2", "m3"]);
  assert.equal(all.items[0].split_from_ticket, true);
  assert.equal(all.questions.length, 0);

  // The message's own split wins over the ticket's travellers.
  const mine = ticket([{ name: "Rudranarayan Samantaray" }, { name: "Kiran" }], { split_between: ["Me"] });
  assert.deepEqual(mine.items[0].split_ids, ["m1"]);
  assert.equal(mine.items[0].split_from_ticket, undefined);

  // A ticket for one person is not a group ticket.
  assert.equal(ticket([{ name: "Kiran" }]).items[0].split_ids, undefined);

  // Without a profile name "Me" cannot be found, and the question says how to fix it.
  const noName = validate({ questions: [], items: [{ label: "Bus", category: "travel", total_rupees: 900, mode: "bus",
    passengers: [{ name: "Rudra Samantaray" }, { name: "Kiran" }] }] }, members, [], "2026-12-17", undefined, [], undefined, { meId: "m1" });
  assert.equal(noName.items[0].split_ids, undefined);
  assert.match(noName.questions[0], /add your name in Profile/);

  // Two travellers taken for the same member: neither is used.
  const twins = ticket([{ name: "Kiran Das" }, { name: "Kiran Rao" }]);
  assert.deepEqual(twins.items[0].passengers.map((p) => p.member_id), [undefined, undefined]);
});

test("names: initials, titles, cut-off names and one-letter spellings fit; guesses do not", () => {
  const s = nameScore;
  assert.equal(s("RUDRA N SAMANTARAY", "Rudra Narayan Samantaray"), 4);
  assert.equal(s("R N SAMANTARAY", "Rudra Samantaray"), 4);
  assert.equal(s("RUDRA SAMANTRAY", "Rudra Samantaray"), 4); // one letter off
  assert.equal(s("RUDRANARAYAN SAM", "Rudranarayan Samantaray"), 4); // IRCTC cut it short
  assert.equal(s("Mr. Kiran Das", "Kiran"), 2);
  assert.equal(s("SMT ASHA RAO", "Asha Rao"), 4);
  assert.equal(s("ASHA PATEL", "Asha Rao"), 0); // another Asha
  assert.equal(s("DAS KIRAN", "Kiran"), 1); // surname first: too weak to use
  assert.equal(s("R", "Rudra"), 0);
  assert.equal(s("Kiran", "K Das"), 0);
  assert.equal(s("RAVI SAMANTARAY", "Rudra Samantaray"), 0);
  const members = [{ id: "m1", name: "Me" }, { id: "m2", name: "Ravi Samantaray" }];
  assert.equal(matchPassenger("R SAMANTARAY", members, "m1", "Rudra Samantaray"), undefined); // Rudra or Ravi
  assert.equal(matchPassenger("RAVI SAMANTARAY", members, "m1", "Rudra Samantaray"), "m2");
});

test("names in a message resolve the same way: I, the profile name, a full name", () => {
  const members = [{ id: "m1", name: "Me" }, { id: "m2", name: "Kiran" }];
  const out = validate({ questions: [], items: [
    { label: "dinner", category: "food", total_rupees: 800, payer: "Kiran Das", split_between: ["Rudra", "kiran"] },
  ] }, members, [], "2026-12-17", undefined, [], undefined, { meId: "m1", meName: "Rudra Samantaray" });
  assert.equal(out.items[0].payer_id, "m2");
  assert.deepEqual(out.items[0].split_ids, ["m1", "m2"]);
  const money = validateMoney({ money: [{ kind: "gave", who: "main", whom: "Kiran Das", amount_rupees: 500 }] }, members, "m1");
  assert.deepEqual(money.money, [{ kind: "gave", from_member: "m1", to_member: "m2", amount_paise: 50000 }]);
});

test("save_items keeps passengers and booking ref; wishlist is the owner's only", async () => {
  const db = await database();
  await as(db, A);
  const trip = (await db.query(
    `insert into trips (name,start_date,end_date) values ('Puri','2026-12-20','2026-12-23') returning id`,
  )).rows[0].id;
  const save = (k, items) => db.query(`select save_items($1,$2,$3::jsonb)`, [trip, k, JSON.stringify(items)]);
  await save("k1", [{ action: "add", label: "train", category: "travel", amount_paise: 360000,
    passengers: [{ name: "Kiran Das", seat: "S4 33" }], booking_ref: "4251234567" }]);
  const row = (await db.query(`select id, passengers, booking_ref from expenses`)).rows[0];
  assert.deepEqual(row.passengers, [{ name: "Kiran Das", seat: "S4 33" }]);
  assert.equal(row.booking_ref, "4251234567");
  await save("k2", [{ action: "update", expense_id: row.id, label: "train", category: "travel", amount_paise: 370000 }]);
  assert.equal((await db.query(`select booking_ref from expenses`)).rows[0].booking_ref, "4251234567"); // kept
  await assert.rejects(save("k3", [{ action: "add", label: "x", category: "other", amount_paise: 100,
    passengers: Array.from({ length: 13 }, (_, i) => ({ name: `p${i}` })) }]));

  const wish = (label, extra = {}) => db.query(
    `insert into wishlist_items (trip_id,label,estimate_paise,expense_id) values ($1,$2,$3,$4) returning id`,
    [trip, label, extra.estimate ?? null, extra.expense ?? null]);
  const w = (await wish("rafting", { estimate: 150000, expense: row.id })).rows[0].id;
  await wish("peda");
  await assert.rejects(wish(""));
  await assert.rejects(wish("free", { estimate: 0 }));

  await as(db, B);
  assert.equal((await db.query(`select * from wishlist_items`)).rows.length, 0);
  assert.equal((await db.query(`update wishlist_items set done = true returning id`)).rows.length, 0);
  const other = (await db.query(
    `insert into trips (name,start_date,end_date) values ('Mine','2026-12-20','2026-12-23') returning id`,
  )).rows[0].id;
  await assert.rejects(db.query(`insert into wishlist_items (trip_id,label) values ($1,'x')`, [trip]));
  // Linking another trip's expense is refused.
  await assert.rejects(db.query(`insert into wishlist_items (trip_id,label,expense_id) values ($1,'x',$2)`, [other, row.id]));

  await as(db, A);
  await db.query(`delete from expenses where id=$1`, [row.id]);
  assert.equal((await db.query(`select expense_id from wishlist_items where id=$1`, [w])).rows[0].expense_id, null);
  await db.query(`delete from trips where id=$1`, [trip]);
  assert.equal((await db.query(`select * from wishlist_items`)).rows.length, 0);
});

test("found in the live run: corrections of paid entries, and rides with no mode", () => {
  const members = [{ id: "m1", name: "Me" }];
  const existing = [
    { id: "e1", label: "auto", amount_paise: 15000, spent_on: "2026-12-27", paid_paise: 15000 },
    { id: "e2", label: "hotel", amount_paise: 200000, spent_on: "2026-12-27", paid_paise: 50000 },
  ];
  const out = validate({ questions: [], items: [
    // The reader copied the old total as paid: it was paid in full, so it still is.
    { expense_id: "e1", label: "auto", category: "travel", total_rupees: 120, paid_rupees: 150 },
    // With a due still open, paying more than the new total is a real question.
    { expense_id: "e2", label: "hotel", category: "stay", total_rupees: 400, paid_rupees: 500 },
    { label: "cab", category: "travel", total_rupees: 400 },
    { label: "jeep safari", category: "tickets", total_rupees: 3000 },
    { label: "petrol", category: "travel", total_rupees: 500 },
  ] }, members, existing, "2026-12-27", undefined, [], undefined, { meId: "m1" });
  assert.deepEqual([out.items[0].amount_paise, out.items[0].paid_paise], [12000, 12000]);
  assert.equal(out.items.length, 4); // the hotel asks instead
  assert.match(out.questions[0], /already paid for hotel/);
  assert.equal(out.items[1].mode, "taxi");
  assert.equal(out.items[2].mode, undefined); // a safari is not a ride
  assert.equal(out.items[3].mode, undefined); // petrol: travel, but no ride words
  assert.equal(guessMode("Rapido bike to station"), "bike");
  assert.equal(guessMode("e-rickshaw"), "auto");
  assert.equal(guessMode("Ola to airport"), "taxi");
  assert.equal(guessMode("autograph book"), undefined);
});

test("past categories: the most used for a label wins, the newest breaks a tie", () => {
  const rows = [ // newest first
    { label: "Water bottle", category: "hygiene" },
    { label: "water bottle", category: "food" },
    { label: "Water Bottle ", category: "food" },
    { label: "chai", category: "other" },
    { label: "chai", category: "food" },
    { label: "", category: "food" },
  ];
  assert.deepEqual(pastCategories(rows), { "water bottle": "food", chai: "other" });
  assert.deepEqual(Object.keys(pastCategories(rows, 1)), ["water bottle"]);
});

test("typed messages: a split or payer the words never state is dropped; before the trip is kept", () => {
  const members = [{ id: "m1", name: "Me" }, { id: "m2", name: "Kiran" }, { id: "m3", name: "Asha Rao" }];
  const run = (text, item) => validate({ questions: [], items: [item] }, members, [], "2026-12-27",
    "2026-12-26", [], "2026-12-31", { meId: "m1", meName: "Rudra Samantaray", text });
  // Live run: the reader split this between everyone and lost "before the trip".
  const t = run("booked the train tickets before the trip for 3600", {
    label: "train tickets", category: "travel", total_rupees: 3600, mode: "train",
    payer: "Kiran", split_between: ["Me", "Kiran", "Asha Rao"],
  }).items[0];
  assert.equal(t.split_ids, undefined);
  assert.equal(t.payer_id, undefined);
  assert.equal(t.spent_on, "2026-12-25");
  // Said in words: kept.
  assert.deepEqual(run("dinner 840 split with Kiran", { label: "dinner", category: "food", total_rupees: 840,
    split_between: ["Me", "Kiran"] }).items[0].split_ids, ["m1", "m2"]);
  assert.deepEqual(run("momos 600 for all of us", { label: "momos", category: "food", total_rupees: 600,
    split_between: ["Me", "Kiran", "Asha Rao"] }).items[0].split_ids, ["m1", "m2", "m3"]);
  assert.equal(run("Asha paid 300 auto", { label: "auto", category: "travel", total_rupees: 300, payer: "Asha Rao" })
    .items[0].payer_id, "m3");
  // A bill or ticket (no typed text) keeps what the reader found on it.
  const bill = validate({ questions: [], items: [{ label: "dinner", category: "food", total_rupees: 900, split_between: ["Me", "Kiran"] }] },
    members, [], "2026-12-27", undefined, [], undefined, { meId: "m1" });
  assert.deepEqual(bill.items[0].split_ids, ["m1", "m2"]);
});

test("set_splits: many at once, undo restores, owner only", async () => {
  const db = await database();
  await as(db, A);
  const trip = (await db.query(
    `insert into trips (name,start_date,end_date) values ('Harshil','2026-12-17','2026-12-27') returning id`,
  )).rows[0].id;
  const me = (await db.query(`select id from members`)).rows[0].id;
  const raj = (await db.query(`insert into members (trip_id,name) values ($1,'Raj') returning id`, [trip])).rows[0].id;
  await db.query(`select save_items($1,'k',$2::jsonb)`, [trip, JSON.stringify([
    { action: "add", label: "taxi", category: "travel", amount_paise: 83500, split_ids: [me, raj] },
    { action: "add", label: "chai", category: "food", amount_paise: 3000, split_ids: [me, raj] },
  ])]);
  const ids = (await db.query(`select id from expenses order by label`)).rows.map((r) => r.id);
  const n = (await db.query(`select set_splits($1,$2::jsonb) n`, [trip, JSON.stringify(ids.map((e) => ({ expense: e, members: [] })))])).rows[0].n;
  assert.equal(n, 2);
  assert.equal((await db.query(`select * from splits`)).rows.length, 0);
  await db.query(`select set_splits($1,$2::jsonb)`, [trip, JSON.stringify([{ expense: ids[1], members: [me, raj] }])]);
  assert.equal((await db.query(`select * from splits where expense_id=$1`, [ids[1]])).rows.length, 2); // undo

  await as(db, B);
  await assert.rejects(db.query(`select set_splits($1,$2::jsonb)`, [trip, JSON.stringify([{ expense: ids[0], members: [] }])]), /not your trip/);
  const other = (await db.query(
    `insert into trips (name,start_date,end_date) values ('Mine','2026-12-17','2026-12-27') returning id`)).rows[0].id;
  await assert.rejects(db.query(`select set_splits($1,$2::jsonb)`, [other, JSON.stringify([{ expense: ids[1], members: [] }])]), /expense not found/);
  await as(db, A);
  assert.equal((await db.query(`select * from splits`)).rows.length, 2);
});
