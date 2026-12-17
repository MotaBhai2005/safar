// Run: cd tests && npm install && npm test
import { test } from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { PGlite } from "@electric-sql/pglite";
import { validate } from "../supabase/functions/_shared/validate.ts";
import { toHalts } from "../supabase/functions/_shared/train.ts";

const sql = (f) => readFileSync(new URL(`../supabase/migrations/${f}`, import.meta.url), "utf8");
const A = "00000000-0000-0000-0000-00000000000a";
const B = "00000000-0000-0000-0000-00000000000b";

async function database() {
  const db = new PGlite();
  // Minimal stand-ins for what Supabase provides.
  await db.exec(`
    create role authenticated; create schema auth; create schema storage;
    create table auth.users (id uuid primary key);
    create function auth.uid() returns uuid language sql stable as
      $$ select nullif(current_setting('test.uid', true), '')::uuid $$;
    create table storage.buckets (id text primary key, name text, public boolean,
      file_size_limit bigint, allowed_mime_types text[]);
    create table storage.objects (bucket_id text, name text);
    create function storage.foldername(n text) returns text[] language sql as $$ select string_to_array(n,'/') $$;
    alter default privileges in schema public grant all on tables to authenticated;
    grant usage on schema public, auth to authenticated;
    insert into auth.users values ('${A}'), ('${B}');
  `);
  await db.exec(sql("0001_init.sql"));
  await db.exec(sql("0002_storage.sql"));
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
  assert.deepEqual(out.items[0].split_ids, ["m1", "m2"]);
  assert.equal(out.items[1].category, "other");
  assert.equal(out.items[1].possible_duplicate, "dinner");
  assert.equal(out.questions.length, 2);
});

test("halt length handles midnight", () => {
  const [h] = toHalts([{ isHalt: true, station: { code: "BBS", name: "Bhubaneswar" },
    arrival: "23:58", arrivalDay: 1, departure: "00:03", departureDay: 2 }]);
  assert.equal(h.halt_minutes, 5);
});
