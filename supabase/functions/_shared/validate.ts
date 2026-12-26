// Pure checks on the model's JSON. The model reads; this code does the maths.
export const CATEGORIES = ["food", "travel", "stay", "shopping", "tickets", "other"];

export const MODES = ["bus", "taxi", "auto", "train", "flight", "metro", "car", "bike", "boat", "other"];
export const LEGS = ["going", "return", "local"];

export interface Member { id: string; name: string }
export interface Existing {
  id: string; label: string; amount_paise: number; spent_on: string;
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
}

export interface Passenger { name: string; seat?: string; member_id?: string }

/** A ticket's name fits a member when it is the member's name, or starts with it as a word
 *  ("RUDRA N SAMANTARAY" fits "Rudra"). The recorder ("Me") fits by [meName]. */
export function matchPassenger(name: string, members: Member[], meId?: string, meName?: string): string | undefined {
  const n = name.trim().toLowerCase().replace(/\s+/g, " ");
  const fits = (m: string) => {
    const k = m.trim().toLowerCase().replace(/\s+/g, " ");
    return k.length > 1 && (n === k || n.startsWith(k + " "));
  };
  const hits = members.filter((m) => m.id !== meId && fits(m.name)).map((m) => m.id);
  if (meId && meName && fits(meName)) hits.push(meId);
  return hits.length === 1 ? hits[0] : undefined; // two members fit: do not guess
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
  } = {},
): { items: Item[]; questions: string[] } {
  const { meId, past = {}, meName } = opts;
  const allowed = new Set([...CATEGORIES, ...ownCategories]);
  const questions: string[] = Array.isArray(raw?.questions)
    ? raw.questions.filter((q: unknown) => typeof q === "string").slice(0, 5)
    : [];
  const items: Item[] = [];
  const byName = new Map(members.map((m) => [m.name.toLowerCase(), m.id]));

  for (const r of Array.isArray(raw?.items) ? raw.items.slice(0, 50) : []) {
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
    const paid = r.paid_rupees === undefined || r.paid_rupees === null ? amount : paise(r.paid_rupees);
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
    } else if (r.before_trip === true && tripStart && isDate(tripStart)) {
      const dayBefore = addDays(tripStart, -1);
      item.spent_on = dayBefore < today ? dayBefore : today;
    }

    const place = (v: unknown) => typeof v === "string" && v.trim() ? v.trim().slice(0, 60) : undefined;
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
      if (list.length) item.passengers = list;
    }
    const ref = String(r.booking_ref ?? "").replace(/[\s-]/g, "").toUpperCase();
    if (/^[A-Z0-9]{4,20}$/.test(ref)) item.booking_ref = ref;

    if (typeof r.payer === "string" && r.payer) {
      const id = byName.get(r.payer.toLowerCase());
      if (id) item.payer_id = id;
      else questions.push(`${r.payer} is not in this trip. Add them in Money, then resend.`);
    }
    const named: string[] = Array.isArray(r.split_between) ? r.split_between : [];
    const ids = named.map((n) => byName.get(String(n).toLowerCase())).filter(Boolean) as string[];
    if (ids.length !== named.length) questions.push(`Who should ${label} be split between?`);
    // Only a split the message names. Without one the expense is the payer's own and nobody
    // owes anything for it: dues are never assumed. Updates keep their split unless one is named.
    if (ids.length) item.split_ids = ids;
    else if (!update && item.payer_id && item.payer_id !== meId) {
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
export function validateMoney(raw: any, members: Member[], meId?: string): { money: Money[]; questions: string[] } {
  const money: Money[] = [];
  const questions: string[] = [];
  const byName = new Map(members.map((m) => [m.name.toLowerCase(), m.id]));
  const id = (n: unknown) => {
    const s = String(n ?? "").trim().toLowerCase();
    return (s === "i" || s === "me") && meId ? meId : byName.get(s);
  };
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
