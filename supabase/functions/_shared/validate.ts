// Pure checks on the model's JSON. The model reads; this code does the maths.
export const CATEGORIES = ["food", "travel", "stay", "shopping", "tickets", "other"];

export const MODES = ["bus", "taxi", "auto", "train", "flight", "metro", "car", "bike", "boat", "other"];
export const LEGS = ["going", "return", "local"];

export interface Member { id: string; name: string }
export interface Existing {
  id: string; label: string; amount_paise: number; spent_on: string;
  /** What is paid so far: less than amount_paise while a due is open. */
  paid_paise?: number;
}

/** Words that say a cost is shared or someone else is involved. */
const SHARE_WORDS = /\b(split|share|shared|sharing|both|all of us|everyone|everybody|together|each|between|for us|with (him|her|them)|sab|sabka|sab ka|sabke|milke|dono|hum|ame|amara)\b/;
/** Words that say something was bought before the trip. */
const BEFORE_WORDS = /\b(before the trip|before trip|before leaving|trip se pehle|jane se pehle|pehle hi|already (booked|bought|paid)|booked (earlier|in advance|ahead))\b/;

/** How a ride went, from clear words in its label, when the reader left it out. */
const MODE_WORDS: [RegExp, string][] = [
  [/\b(rapido bike|bike taxi|scooty|bike)\b/, "bike"],
  [/\b(e-?rickshaw|rickshaw|toto|tuk ?tuk|auto)\b/, "auto"],
  [/\b(cab|taxi|ola|uber|sumo|shared jeep)\b/, "taxi"],
  [/\b(bus|volvo|redbus)\b/, "bus"],
  [/\b(train|irctc|rajdhani|shatabdi|vande bharat)\b/, "train"],
  [/\b(flight|indigo|air india|akasa|spicejet)\b/, "flight"],
  [/\bmetro\b/, "metro"],
  [/\b(boat|ferry|shikara)\b/, "boat"],
];
export function guessMode(label: string): string | undefined {
  const l = label.toLowerCase();
  return MODE_WORDS.find(([re]) => re.test(l))?.[1];
}
export interface Item {
  action: "add" | "update";
  expense_id?: string;
  label: string;
  category: string;
  amount_paise: number;
  paid_paise: number;
  due_date: string | null;
  /** Day it was bought, when not today (e.g. tickets bought before the trip). */
  spent_on?: string;
  payer_id?: string;
  split_ids?: string[];
  possible_duplicate?: string;
  /** A ride: how, from where to where, and which part of the trip. */
  mode?: string;
  leg?: string;
  from_place?: string;
  to_place?: string;
  train_no?: string;
  /** When the ride happens (and arrives, over more than one day), if not the day bought. */
  ride_start?: string;
  ride_end?: string;
  /** Travellers named on a ticket, matched to trip members where the name fits. */
  passengers?: Passenger[];
  /** PNR or booking ID. */
  booking_ref?: string;
  /** The split came from the travellers named on the ticket, not from the message. */
  split_from_ticket?: boolean;
}

export interface Passenger { name: string; seat?: string; member_id?: string }

const TITLES = new Set(["mr", "mrs", "ms", "miss", "master", "mstr", "dr", "shri", "sri", "smt", "kumari", "kum", "mx", "prof"]);

/** A name as words: lower case, no accents, no titles or punctuation. Indian scripts are kept. */
export function nameWords(s: string): string[] {
  return s.toLowerCase().normalize("NFKD").replace(/[\u0300-\u036f]/g, "")
    .replace(/[^a-z\u0900-\u0dff\s]/g, " ").split(/\s+/).filter((w) => w && !TITLES.has(w));
}

/** Edit distance, stopping early once it passes [max]. */
function near(a: string, b: string, max: number): boolean {
  if (Math.abs(a.length - b.length) > max) return false;
  let prev = Array.from({ length: b.length + 1 }, (_, i) => i);
  for (let i = 1; i <= a.length; i++) {
    const row = [i];
    for (let j = 1; j <= b.length; j++) {
      row[j] = Math.min(prev[j] + 1, row[j - 1] + 1, prev[j - 1] + (a[i - 1] === b[j - 1] ? 0 : 1));
    }
    if (Math.min(...row) > max) return false;
    prev = row;
  }
  return prev[b.length] <= max;
}

/** One word of a ticket name against one word of a known name: the same, an initial of it
 *  ("R" for Rudra), cut short by the booking site (at least 3 letters at the end of the name,
 *  4 elsewhere), or one letter off in a longer name (Samantray, Samantaray). */
function wordFits(t: string, k: string, lastOnTicket: boolean): boolean {
  if (t === k) return true;
  if (t.length === 1 || k.length === 1) return t[0] === k[0];
  const short = t.length < k.length ? t : k, long = t.length < k.length ? k : t;
  if (long.startsWith(short) && short.length >= (lastOnTicket && short === t ? 3 : 4)) return true;
  return short.length >= 5 && near(t, k, 1);
}

/** How well a name on a ticket fits a known name. 0: not them. 2: the first name fits and the
 *  known name has no more to check. 3: first and last names fit. 4: every known word fits.
 *  A one-word known name that is only a surname on the ticket scores 1, too weak to use. */
export function nameScore(ticket: string, known: string): number {
  const t = nameWords(ticket), k = nameWords(known);
  if (!t.length || !k.length || k.every((w) => w.length === 1)) return 0;
  const used = new Set<number>();
  const fit = (w: string, from = 0) => {
    for (let i = from; i < t.length; i++) {
      if (!used.has(i) && wordFits(t[i], w, i === t.length - 1)) {
        used.add(i);
        return true;
      }
    }
    return false;
  };
  // The first name must lead the ticket name; IRCTC and airlines print it first.
  if (!wordFits(t[0], k[0], t.length === 1)) return k.length === 1 && fit(k[0], 1) ? 1 : 0;
  used.add(0);
  if (k.length === 1) return t[0].length === 1 ? 0 : 2; // "R" alone is not enough for "Rudra"
  const last = k[k.length - 1];
  if (last.length === 1 || !fit(last, 1)) return 0; // a surname is never just an initial
  const middle = k.slice(1, -1);
  return middle.every((w) => fit(w, 1)) ? 4 : 3;
}

/** A person named in a message: a member's name, "I"/"me" (also Hindi and Odia), your own
 *  first name if no one else on the trip has it, or a name close enough to exactly one person
 *  ("Kiran Das" for Kiran). Undefined when nobody, or more than one, fits. */
export function resolvePerson(n: unknown, members: Member[], meId?: string, meName?: string): string | undefined {
  const s = String(n ?? "").trim().toLowerCase().replace(/\s+/g, " ");
  if (!s) return undefined;
  if (meId && ["i", "me", "myself", "main", "mai", "mu", "mo"].includes(s)) return meId;
  const exact = members.find((m) => m.name.trim().toLowerCase() === s);
  if (exact) return exact.id;
  const w = nameWords(s), first = meName ? nameWords(meName)[0] : undefined;
  if (meId && first && w.length === 1 && w[0] === first &&
      !members.some((m) => m.id !== meId && nameWords(m.name)[0] === first)) return meId;
  return matchPassenger(s, members, meId, meName);
}

/** The member a ticket name belongs to: the best-scoring one, at 2 or more, and only if no
 *  other member scores as well. The recorder ("Me") is known by [meName], the profile name. */
export function matchPassenger(name: string, members: Member[], meId?: string, meName?: string): string | undefined {
  const scored = members
    .filter((m) => m.id !== meId)
    .map((m) => ({ id: m.id, s: nameScore(name, m.name) }));
  if (meId && meName) scored.push({ id: meId, s: nameScore(name, meName) });
  const best = Math.max(0, ...scored.map((x) => x.s));
  const top = scored.filter((x) => x.s === best);
  return best >= 2 && top.length === 1 ? top[0].id : undefined; // two fit as well: do not guess
}

/** The part of the trip a ride belongs to, when the message does not say: rides before the
 *  trip or on its first day are the journey there, rides on its last day the journey back. */
export function guessLeg(spentOn: string, tripStart?: string, tripEnd?: string): string {
  if (tripStart && spentOn <= tripStart) return "going";
  if (tripEnd && spentOn >= tripEnd) return "return";
  return "local";
}

const paise = (rupees: unknown): number | null =>
  typeof rupees === "number" && Number.isFinite(rupees) && rupees >= 0 && rupees <= 10_000_000
    ? Math.round(rupees * 100)
    : null;

const addDays = (day: string, n: number) =>
  new Date(Date.parse(day) + n * 86_400_000).toISOString().slice(0, 10);

const isDate = (s: unknown): s is string =>
  typeof s === "string" && /^\d{4}-\d{2}-\d{2}$/.test(s) && !Number.isNaN(Date.parse(s)) &&
  new Date(s).toISOString().startsWith(s);

export function validate(
  raw: any,
  members: Member[],
  existing: Existing[],
  today: string,
  tripStart?: string,
  /** The traveller's own categories, offered alongside the built-in ones. */
  ownCategories: string[] = [],
  tripEnd?: string,
  opts: {
    /** The member who records the trip ("Me"). */
    meId?: string;
    /** How the traveller filed things before, by label in lower case: the same label keeps its category. */
    past?: Record<string, string>;
    /** The recorder's own name (profile), to know them on a ticket. */
    meName?: string;
    /** The typed message, when there is no file: what the reader says must be in it. */
    text?: string;
  } = {},
): { items: Item[]; questions: string[] } {
  const { meId, past = {}, meName, text } = opts;
  // In a typed message, people and splits must come from its words: a member's name or a
  // word for sharing. Otherwise a split or payer from the reader is dropped (never assumed).
  const said = text === undefined ? undefined : text.toLowerCase();
  const peopleSaid = said === undefined || SHARE_WORDS.test(said) ||
    members.some((m) => m.id !== meId && nameWords(m.name).some((w) => w.length > 1 && new RegExp(`\\b${w}`).test(said))) ||
    (!!meName && nameWords(meName).some((w) => w.length > 1 && new RegExp(`\\b${w}`).test(said)));
  const beforeSaid = said !== undefined && BEFORE_WORDS.test(said);
  const allowed = new Set([...CATEGORIES, ...ownCategories]);
  const questions: string[] = Array.isArray(raw?.questions)
    ? raw.questions.filter((q: unknown) => typeof q === "string").slice(0, 5)
    : [];
  const items: Item[] = [];
  const who = (n: unknown) => resolvePerson(n, members, meId, meName);

  for (let r of Array.isArray(raw?.items) ? raw.items.slice(0, 50) : []) {
    const label = typeof r?.label === "string" ? r.label.trim().slice(0, 80) : "";
    const amount = paise(r?.total_rupees);
    if (!label || !amount) {
      questions.push(`How much was ${label || "that expense"}?`);
      continue;
    }
    const update = typeof r.expense_id === "string" && r.expense_id !== "";
    if (update && !existing.some((e) => e.id === r.expense_id)) {
      questions.push(`I could not find the entry to change for ${label}. Which one is it?`);
      continue;
    }
    let paid = r.paid_rupees === undefined || r.paid_rupees === null ? amount : paise(r.paid_rupees);
    // A correction of a fully paid entry ("the auto was 120, not 150") may carry the old total
    // as what was paid. It was paid in full, so it still is.
    const prev = update ? existing.find((e) => e.id === r.expense_id) : undefined;
    if (prev && paid !== null && paid > amount && (prev.paid_paise ?? prev.amount_paise) >= prev.amount_paise &&
        paid === prev.amount_paise) paid = amount;
    if (paid === null || paid > amount) {
      questions.push(`How much have you already paid for ${label}?`);
      continue;
    }
    const item: Item = {
      action: update ? "update" : "add",
      label,
      category: typeof r.category === "string" && allowed.has(r.category.trim().toLowerCase())
        ? r.category.trim().toLowerCase()
        : "other",
      amount_paise: amount,
      paid_paise: paid,
      due_date: isDate(r.due_date) ? r.due_date : null,
    };
    if (update) item.expense_id = r.expense_id;
    // Consistency: a label filed before keeps that category on a new entry, if it still exists.
    const before = past[label.toLowerCase()];
    if (!update && before && allowed.has(before)) item.category = before;

    // A purchase date: never in the future, at most a year back. "Before the trip" with no
    // date means the day before the trip starts (or today, if that is still earlier).
    if (isDate(r.spent_on) && r.spent_on <= today && r.spent_on >= addDays(today, -366)) {
      item.spent_on = r.spent_on;
    } else if ((r.before_trip === true || (beforeSaid && !update)) && tripStart && isDate(tripStart)) {
      const dayBefore = addDays(tripStart, -1);
      item.spent_on = dayBefore < today ? dayBefore : today;
    }

    const place = (v: unknown) => typeof v === "string" && v.trim() ? v.trim().slice(0, 60) : undefined;
    // A new travel entry with no mode: take it from the label when the words are clear.
    if (!update && !(typeof r.mode === "string" && MODES.includes(r.mode)) && item.category === "travel") {
      const m = guessMode(label);
      if (m) r = { ...r, mode: m };
    }
    if (typeof r.mode === "string" && MODES.includes(r.mode)) {
      item.mode = r.mode;
      // Travel dates: within a year either side of today, arrival not before departure.
      const near = (d: unknown) => isDate(d) && d >= addDays(today, -366) && d <= addDays(today, 366);
      if (near(r.travel_date)) {
        item.ride_start = r.travel_date;
        if (near(r.arrive_date) && r.arrive_date > r.travel_date) item.ride_end = r.arrive_date;
      }
      item.leg = LEGS.includes(r.leg) ? r.leg : guessLeg(item.ride_start ?? item.spent_on ?? today, tripStart, tripEnd);
      const from = place(r.from_place), to = place(r.to_place);
      if (from) item.from_place = from;
      if (to) item.to_place = to;
      if (r.mode === "train" && /^\d{5}$/.test(String(r.train_no ?? ""))) item.train_no = String(r.train_no);
      item.category = "travel";
    }

    // Ticket details. Only a name and a seat per traveller: no ages, IDs or phone numbers.
    let travellers: string[] | undefined; // members the ticket is for, when every one is known
    if (Array.isArray(r.passengers)) {
      const seen = new Set<string>();
      const list: Passenger[] = [];
      for (const p of r.passengers.slice(0, 12)) {
        const name = typeof p?.name === "string" ? p.name.trim().replace(/\s+/g, " ").slice(0, 40) : "";
        if (!name || seen.has(name.toLowerCase())) continue;
        seen.add(name.toLowerCase());
        const seat = typeof p?.seat === "string" && p.seat.trim() ? p.seat.trim().slice(0, 12) : undefined;
        const id = matchPassenger(name, members, meId, meName);
        list.push({ name, ...(seat ? { seat } : {}), ...(id ? { member_id: id } : {}) });
      }
      // Two travellers taken for the same person: neither is certain.
      const count = new Map<string, number>();
      for (const p of list) if (p.member_id) count.set(p.member_id, (count.get(p.member_id) ?? 0) + 1);
      for (const p of list) if (p.member_id && count.get(p.member_id)! > 1) delete p.member_id;
      if (list.length) item.passengers = list;
      const unknown = list.filter((p) => !p.member_id).map((p) => p.name);
      if (list.length > 1 && !unknown.length) travellers = list.map((p) => p.member_id!);
      else if (list.length > 1 && !update) {
        questions.push(`${label}: ${unknown.join(", ")} ${unknown.length === 1 ? "is" : "are"} on the ticket but not ` +
          `matched to anyone on this trip. Add them in Group and resend, or tell me who shares it.` +
          (meId && !meName ? " If one is you, add your name in Profile so I can find you on tickets." : ""));
      }
    }
    const ref = String(r.booking_ref ?? "").replace(/[\s-]/g, "").toUpperCase();
    if (/^[A-Z0-9]{4,20}$/.test(ref)) item.booking_ref = ref;

    if (typeof r.payer === "string" && r.payer && !peopleSaid && who(r.payer) !== meId) {
      r = { ...r, payer: undefined }; // a payer the message never named
    }
    if (!peopleSaid && Array.isArray(r.split_between) && r.split_between.length) {
      r = { ...r, split_between: undefined }; // a split the message never stated
    }
    if (typeof r.payer === "string" && r.payer) {
      const id = who(r.payer);
      if (id) item.payer_id = id;
      else questions.push(`${r.payer} is not in this trip. Add them in Group, then resend.`);
    }
    const named: string[] = Array.isArray(r.split_between) ? r.split_between : [];
    const ids = [...new Set(named.map(who).filter(Boolean) as string[])];
    if (ids.length !== new Set(named.map((n) => String(n).trim().toLowerCase())).size) {
      questions.push(`Who should ${label} be split between?`);
    }
    // Only a split that was stated. The message can say it; a group ticket says it by naming
    // its travellers, so it is split between them when every one is someone on the trip.
    // Without either the expense is the payer's own: dues are never assumed. Updates keep
    // their split unless one is named.
    if (ids.length) item.split_ids = ids;
    else if (!update && travellers) {
      item.split_ids = [...new Set(travellers)];
      item.split_from_ticket = true;
    } else if (!update && item.payer_id && item.payer_id !== meId) {
      questions.push(`${r.payer} paid for ${label}. Who shares it? Until you say, nobody owes anything for it.`);
    }

    if (!update) {
      const day = Date.parse(item.spent_on ?? today);
      const dup = existing.find((e) =>
        e.amount_paise === amount && Math.abs(Date.parse(e.spent_on) - day) <= 86_400_000
      );
      if (dup) item.possible_duplicate = dup.label;
    }
    items.push(item);
  }
  return { items, questions };
}

export interface DayPlan {
  day_no: number;
  /** What the day may spend. Absent: the day shares what is left of the budget by weight. */
  amount_paise?: number;
  /** 1 light, 2 normal, 3 heavy. Absent: keep the saved weight (normal for a new day). */
  weight?: number;
  note: string;
}

const EFFORT: Record<string, number> = { light: 1, normal: 2, heavy: 3 };

/** Checks the model's day plans against the trip's dates. Days come as a number or a date. */
export function validatePlans(
  raw: any,
  tripStart: string,
  tripEnd: string,
): { plans: DayPlan[]; questions: string[] } {
  const plans = new Map<number, DayPlan>();
  const questions: string[] = [];
  if (!isDate(tripStart) || !isDate(tripEnd)) return { plans: [], questions };
  const days = Math.round((Date.parse(tripEnd) - Date.parse(tripStart)) / 86_400_000) + 1;
  for (const p of Array.isArray(raw?.day_plans) ? raw.day_plans.slice(0, 400) : []) {
    let day = Number.isInteger(p?.day) ? p.day : NaN;
    if (isDate(p?.date)) day = Math.round((Date.parse(p.date) - Date.parse(tripStart)) / 86_400_000) + 1;
    if (!(day >= 1 && day <= days)) {
      questions.push(`The trip has ${days} days. Which day did you mean for "${String(p?.note ?? "").slice(0, 40)}"?`);
      continue;
    }
    const plan: DayPlan = { day_no: day, note: typeof p?.note === "string" ? p.note.trim().slice(0, 120) : "" };
    if (p?.estimate_rupees !== undefined && p?.estimate_rupees !== null) {
      const amount = paise(p.estimate_rupees);
      if (amount === null) {
        questions.push(`How much do you expect to spend on day ${day}?`);
        continue;
      }
      plan.amount_paise = amount;
    }
    if (typeof p?.effort === "string" && EFFORT[p.effort]) plan.weight = EFFORT[p.effort];
    plans.set(day, plan); // a later mention of the same day wins
  }
  return { plans: [...plans.values()].sort((a, b) => a.day_no - b.day_no), questions };
}

export interface Money {
  from_member: string;
  to_member: string;
  amount_paise: number;
  /** settle: from paid to back. gave: from gave or lent to. owes: to owes from. */
  kind: "settle" | "gave" | "owes";
  note?: string;
}

/** Money between people from the model: {kind: gave|owes|paid_back, who, whom, amount_rupees}.
 *  "who gave whom", "who owes whom", "who paid whom back". Names must be trip members. */
export function validateMoney(raw: any, members: Member[], meId?: string, meName?: string): { money: Money[]; questions: string[] } {
  const money: Money[] = [];
  const questions: string[] = [];
  const id = (n: unknown) => resolvePerson(n, members, meId, meName);
  for (const r of Array.isArray(raw?.money) ? raw.money.slice(0, 20) : []) {
    const who = id(r?.who), whom = id(r?.whom);
    const amount = paise(r?.amount_rupees);
    const names = `${r?.who ?? "someone"} and ${r?.whom ?? "someone"}`;
    if (!who || !whom) {
      const missing = [r?.who, r?.whom].filter((n) => n && !id(n)).join(" and ");
      questions.push(missing ? `${missing} is not in this trip. Add them in Group, then resend.` : `Who was the money between?`);
      continue;
    }
    if (who === whom) {
      questions.push(`Who was the other person in the money between ${names}?`);
      continue;
    }
    if (!amount) {
      questions.push(`How much was the money between ${names}?`);
      continue;
    }
    const note = typeof r?.note === "string" && r.note.trim() ? r.note.trim().slice(0, 80) : undefined;
    const base = { amount_paise: amount, ...(note ? { note } : {}) };
    if (r?.kind === "gave") money.push({ ...base, kind: "gave", from_member: who, to_member: whom });
    else if (r?.kind === "paid_back") money.push({ ...base, kind: "settle", from_member: who, to_member: whom });
    // "who owes whom": whom is owed, so it is as if whom had given who the money.
    else if (r?.kind === "owes") money.push({ ...base, kind: "owes", from_member: whom, to_member: who });
    else questions.push(`Was that money given, owed or paid back?`);
  }
  return { money, questions };
}

/** How the traveller files each label: the category used most often for it, the newest
 *  breaking a tie, so one odd filing does not change it. [rows] are newest first. Up to [max]
 *  labels, the most recently used first. */
export function pastCategories(rows: { label: unknown; category: unknown }[], max = 60): Record<string, string> {
  const counts = new Map<string, Map<string, number>>(); // label -> category -> uses, newest first
  for (const r of rows) {
    const k = String(r.label ?? "").trim().toLowerCase();
    const c = String(r.category ?? "");
    if (!k || !c) continue;
    if (!counts.has(k)) {
      if (counts.size >= max) continue;
      counts.set(k, new Map());
    }
    const m = counts.get(k)!;
    m.set(c, (m.get(c) ?? 0) + 1);
  }
  const out: Record<string, string> = {};
  for (const [k, m] of counts) {
    let best = "", n = 0;
    for (const [c, uses] of m) if (uses > n) [best, n] = [c, uses]; // Map keeps first-seen (newest) order
    out[k] = best;
  }
  return out;
}
