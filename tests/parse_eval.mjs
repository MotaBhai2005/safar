// T13: runs the 30 sample messages in parse_samples.json through the LIVE parse function and
// checks what comes back. It signs in as you, makes a throwaway trip (members Kiran and
// Asha Rao), and deletes it at the end. Each message is one Gemini call (200 a day allowed).
//
//   SAFAR_EMAIL=you@example.com SAFAR_PASSWORD=... node parse_eval.mjs
//   node parse_eval.mjs 3 7      # only samples 3 to 7
//
// The URL and anon key come from ../env.json. Your password is only sent to Supabase.
import { readFileSync } from "node:fs";

const env = JSON.parse(readFileSync(new URL("../env.json", import.meta.url), "utf8"));
const { samples } = JSON.parse(readFileSync(new URL("./parse_samples.json", import.meta.url), "utf8"));
const URL_ = env.SUPABASE_URL, ANON = env.SUPABASE_ANON_KEY;
const [from = 1, to = samples.length] = process.argv.slice(2).map(Number);

const email = process.env.SAFAR_EMAIL, password = process.env.SAFAR_PASSWORD;
if (!email || !password) {
  console.error("Set SAFAR_EMAIL and SAFAR_PASSWORD.");
  process.exit(2);
}

async function call(path, { method = "GET", body, token, prefer } = {}) {
  const res = await fetch(`${URL_}${path}`, {
    method,
    headers: {
      apikey: ANON,
      "Content-Type": "application/json",
      Authorization: `Bearer ${token ?? ANON}`,
      ...(prefer ? { Prefer: prefer } : {}),
    },
    body: body === undefined ? undefined : JSON.stringify(body),
  });
  const text = await res.text();
  const data = text ? JSON.parse(text) : null;
  if (!res.ok) throw new Error(`${method} ${path}: ${res.status} ${text.slice(0, 300)}`);
  return data;
}

// Days from today in IST, as YYYY-MM-DD.
const istToday = new Date(Date.now() + 5.5 * 3600_000).toISOString().slice(0, 10);
const day = (n) => new Date(Date.parse(istToday) + n * 86_400_000).toISOString().slice(0, 10);
const months = ["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"];
const spoken = (n) => { const d = new Date(Date.parse(day(n))); return `${d.getUTCDate()} ${months[d.getUTCMonth()]}`; };
// The next Sunday after today.
const sunday = () => { const d = new Date(Date.parse(istToday)); return day(((7 - d.getUTCDay()) % 7) || 7); };

const { access_token: token } = await call("/auth/v1/token?grant_type=password", {
  method: "POST", body: { email, password },
});
const [trip] = await call("/rest/v1/trips?select=id", {
  method: "POST", token, prefer: "return=representation",
  body: { name: "Parse test (delete me)", start_date: day(-1), end_date: day(4), budget_paise: 2000000 },
});
const members = await call("/rest/v1/members?select=id,name", {
  method: "POST", token, prefer: "return=representation",
  body: [{ trip_id: trip.id, name: "Kiran" }, { trip_id: trip.id, name: "Asha Rao" }],
});
const all = await call(`/rest/v1/members?select=id,name&trip_id=eq.${trip.id}`, { token });
const nameOf = Object.fromEntries(all.map((m) => [m.id, m.name]));
void members;

const fails = [];
let passed = 0;
try {
  for (let n = from; n <= Math.min(to, samples.length); n++) {
    const s = samples[n - 1];
    const text = s.text.replace(/\{date:(-?\d+)\}/g, (_, k) => spoken(Number(k)));
    let out;
    try {
      out = await call("/functions/v1/parse", { method: "POST", token, body: { trip_id: trip.id, text } });
    } catch (e) {
      fails.push([n, text, [String(e.message)]]);
      console.log(`✖ ${n}. ${text}\n    ${e.message}`);
      continue;
    }
    const problems = check(s.expect, out);
    if (problems.length) {
      fails.push([n, text, problems]);
      console.log(`✖ ${n}. ${text}\n    ${problems.join("\n    ")}\n    got: ${JSON.stringify(out)}`);
    } else {
      passed++;
      console.log(`✔ ${n}. ${text}`);
    }
    if (s.save && out.items?.length) {
      await call("/rest/v1/rpc/save_items", {
        method: "POST", token,
        body: { p_trip: trip.id, p_key: `eval-${n}`, p_items: out.items, p_source: "chat", p_file: null },
      });
    }
  }
} finally {
  await call(`/rest/v1/trips?id=eq.${trip.id}`, { method: "DELETE", token });
}
const ran = Math.min(to, samples.length) - from + 1;
console.log(`\n${passed} of ${ran} passed.`);
process.exit(fails.length ? 1 : 0);

function check(want, got) {
  const p = [];
  const names = (ids) => (ids ?? []).map((id) => nameOf[id] ?? id).sort();
  const items = got.items ?? [];
  if (want.items) {
    if (items.length !== want.items.length) p.push(`${items.length} items, wanted ${want.items.length}`);
    want.items.forEach((w, i) => {
      const g = items[i];
      if (!g) return;
      const at = `item ${i + 1}`;
      if (w.amount !== undefined && g.amount_paise !== w.amount) p.push(`${at}: amount ${g.amount_paise}, wanted ${w.amount}`);
      if (w.paid !== undefined && g.paid_paise !== w.paid) p.push(`${at}: paid ${g.paid_paise}, wanted ${w.paid}`);
      if (w.category && g.category !== w.category) p.push(`${at}: category ${g.category}, wanted ${w.category}`);
      if (w.action && g.action !== w.action) p.push(`${at}: action ${g.action}, wanted ${w.action}`);
      if (w.mode && g.mode !== w.mode) p.push(`${at}: mode ${g.mode}, wanted ${w.mode}`);
      if (w.train_no && g.train_no !== w.train_no) p.push(`${at}: train ${g.train_no}, wanted ${w.train_no}`);
      if (w.from && !String(g.from_place ?? "").toLowerCase().includes(w.from.toLowerCase())) p.push(`${at}: from ${g.from_place}, wanted ${w.from}`);
      if (w.to && !String(g.to_place ?? "").toLowerCase().includes(w.to.toLowerCase())) p.push(`${at}: to ${g.to_place}, wanted ${w.to}`);
      if (w.spent_on !== undefined && (g.spent_on ?? istToday) !== day(w.spent_on)) p.push(`${at}: spent_on ${g.spent_on}, wanted ${day(w.spent_on)}`);
      if (w.due !== undefined) {
        const d = w.due === "sunday" ? sunday() : day(w.due);
        if (g.due_date !== d) p.push(`${at}: due ${g.due_date}, wanted ${d}`);
      }
      if (w.payer && nameOf[g.payer_id ?? ""] !== w.payer && !(w.payer === "Me" && !g.payer_id)) p.push(`${at}: payer ${nameOf[g.payer_id] ?? "(you)"}, wanted ${w.payer}`);
      if (w.split && JSON.stringify(names(g.split_ids)) !== JSON.stringify([...w.split].sort())) p.push(`${at}: split ${names(g.split_ids)}, wanted ${w.split}`);
    });
  }
  if (want.money) {
    const m = got.money ?? [];
    if (m.length !== want.money.length) p.push(`${m.length} money lines, wanted ${want.money.length}`);
    want.money.forEach((w, i) => {
      const g = m[i];
      if (g && (g.kind !== w.kind || nameOf[g.from_member] !== w.from || nameOf[g.to_member] !== w.to || g.amount_paise !== w.amount)) {
        p.push(`money ${i + 1}: ${g.kind} ${nameOf[g.from_member]}→${nameOf[g.to_member]} ${g.amount_paise}, wanted ${w.kind} ${w.from}→${w.to} ${w.amount}`);
      }
    });
  } else if ((got.money ?? []).length) p.push(`${got.money.length} money lines, wanted none`);
  if (want.plans) {
    const pl = got.day_plans ?? [];
    for (const w of want.plans) {
      const g = pl.find((x) => x.day_no === w.day);
      if (!g) p.push(`no plan for day ${w.day}`);
      else {
        if (w.weight !== undefined && g.weight !== w.weight) p.push(`day ${w.day}: weight ${g.weight}, wanted ${w.weight}`);
        if (w.amount !== undefined && g.amount_paise !== w.amount) p.push(`day ${w.day}: amount ${g.amount_paise}, wanted ${w.amount}`);
      }
    }
  }
  const q = (got.questions ?? []).length;
  if (want.questions === 0 && q) p.push(`asked "${got.questions.join(" / ")}", wanted no questions`);
  if (want.questions > 0 && q < want.questions) p.push(`asked nothing, wanted a question`);
  return p;
}
