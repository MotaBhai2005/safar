import { admin, json, serve } from "../_shared/http.ts";
import { toHalts } from "../_shared/train.ts";

// RailRadar plan: 30 calls a minute, 500 a month. Stay under both, with room for testing,
// and stop one user from spending the month. Timetables rarely change, so cache for 30 days
// and serve an older copy whenever the quota or the service is unavailable.
const FRESH = 30 * 86_400_000;
const LIMITS = { per_minute: 25, per_month: 450, per_user_day: 15 };

serve(async (req, _db, userId) => {
  const { number } = await req.json();
  if (!/^\d{5}$/.test(String(number))) return json({ error: "Train numbers have 5 digits." }, 400);
  const key = String(number);

  const db = admin();
  const { data: hit } = await db.from("train_cache").select().eq("number", key).maybeSingle();
  if (hit && Date.now() - Date.parse(hit.fetched_at) < FRESH) return json(hit.data);

  const { data: allowed, error } = await db.rpc("take_quota", {
    p_provider: "railradar", p_user: userId, ...LIMITS,
  });
  if (error) console.error("take_quota", error);
  if (!allowed) {
    if (hit) return json(hit.data);
    return json({ error: "Train lookups are paused for now. Try again later." }, 429);
  }

  const res = await fetch(`https://api.railradar.in/v1/trains/${key}`, {
    headers: { Authorization: `Bearer ${Deno.env.get("RAILRADAR_API_KEY")}` },
  });
  const left = res.headers.get("x-ratelimit-remaining-month");
  if (left !== null && Number(left) < 50) console.warn(`RailRadar: ${left} calls left this month`);
  if (!res.ok) {
    if (hit) return json(hit.data);
    if (res.status === 404) return json({ error: "No train with that number." }, 404);
    if (res.status === 429) return json({ error: "Train lookups are paused for now. Try again later." }, 429);
    return json({ error: "Train service is unavailable." }, 502);
  }
  const body = await res.json();
  const data = { number: key, name: body.data?.train?.name ?? key, halts: toHalts(body.data?.route) };
  if (data.halts.length) {
    await db.from("train_cache").upsert({ number: key, data, fetched_at: new Date().toISOString() });
  }
  return json(data);
});
