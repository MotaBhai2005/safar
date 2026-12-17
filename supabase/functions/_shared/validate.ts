// Pure checks on the model's JSON. The model reads; this code does the maths.
export const CATEGORIES = ["food", "travel", "stay", "shopping", "tickets", "other"];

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
  payer_id?: string;
  split_ids?: string[];
  possible_duplicate?: string;
}

const paise = (rupees: unknown): number | null =>
  typeof rupees === "number" && Number.isFinite(rupees) && rupees >= 0 && rupees <= 10_000_000
    ? Math.round(rupees * 100)
    : null;

const isDate = (s: unknown): s is string =>
  typeof s === "string" && /^\d{4}-\d{2}-\d{2}$/.test(s) && !Number.isNaN(Date.parse(s)) &&
  new Date(s).toISOString().startsWith(s);

export function validate(
  raw: any,
  members: Member[],
  existing: Existing[],
  today: string,
): { items: Item[]; questions: string[] } {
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
      category: CATEGORIES.includes(r.category) ? r.category : "other",
      amount_paise: amount,
      paid_paise: paid,
      due_date: isDate(r.due_date) ? r.due_date : null,
    };
    if (update) item.expense_id = r.expense_id;

    if (typeof r.payer === "string" && r.payer) {
      const id = byName.get(r.payer.toLowerCase());
      if (id) item.payer_id = id;
      else questions.push(`${r.payer} is not in this trip. Add them in Money, then resend.`);
    }
    const named: string[] = Array.isArray(r.split_between) ? r.split_between : [];
    const ids = named.map((n) => byName.get(String(n).toLowerCase())).filter(Boolean) as string[];
    if (ids.length !== named.length) questions.push(`Who should ${label} be split between?`);
    // New entries default to everyone; updates keep their split unless one is named.
    if (ids.length) item.split_ids = ids;
    else if (!update) item.split_ids = members.map((m) => m.id);

    if (!update) {
      const day = Date.parse(today);
      const dup = existing.find((e) =>
        e.amount_paise === amount && Math.abs(Date.parse(e.spent_on) - day) <= 86_400_000
      );
      if (dup) item.possible_duplicate = dup.label;
    }
    items.push(item);
  }
  return { items, questions };
}
