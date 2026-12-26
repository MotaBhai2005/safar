// Nightly: removes bills no expense points at, over a week old (see migration 0011). Called by
// pg_cron (migration 0012), not by the app. JWT checks are off for it; the shared secret is
// the lock instead.
import { admin, json } from "../_shared/http.ts";

const DAYS = 7;

/** Same length and every character equal, without stopping at the first difference. */
const same = (a: string, b: string) => {
  if (a.length !== b.length) return false;
  let d = 0;
  for (let i = 0; i < a.length; i++) d |= a.charCodeAt(i) ^ b.charCodeAt(i);
  return d === 0;
};

Deno.serve(async (req) => {
  const secret = Deno.env.get("CLEANUP_SECRET") ?? "";
  if (secret.length < 32 || !same(req.headers.get("x-cron-secret") ?? "", secret)) {
    return json({ error: "Not allowed." }, 401);
  }
  const db = admin();
  const { data, error } = await db.rpc("orphan_bills", { p_days: DAYS });
  if (error) {
    console.error("orphan_bills", error);
    return json({ error: "Could not list bills." }, 500);
  }
  const paths = (data ?? []).map((r: { name: string }) => r.name);
  let removed = 0;
  for (let i = 0; i < paths.length; i += 100) {
    const batch = paths.slice(i, i + 100);
    const { error: gone } = await db.storage.from("bills").remove(batch);
    if (gone) console.error("remove", gone);
    else removed += batch.length;
  }
  console.log(`cleanup-bills: ${removed} of ${paths.length} removed`);
  return json({ found: paths.length, removed });
});
