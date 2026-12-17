import { admin, json, serve } from "../_shared/http.ts";
import { toHalts } from "../_shared/train.ts";

const WEEK = 7 * 86_400_000;

serve(async (req) => {
  const { number } = await req.json();
  if (!/^\d{5}$/.test(String(number))) return json({ error: "Train numbers have 5 digits." }, 400);

  const db = admin();
  const { data: hit } = await db.from("train_cache").select().eq("number", number).maybeSingle();
  if (hit && Date.now() - Date.parse(hit.fetched_at) < WEEK) return json(hit.data);

  const res = await fetch(`https://api.railradar.in/v1/trains/${number}`, {
    headers: { Authorization: `Bearer ${Deno.env.get("RAILRADAR_API_KEY")}` },
  });
  if (!res.ok) {
    if (hit) return json(hit.data);
    return json({ error: res.status === 404 ? "No train with that number." : "Train service is unavailable." }, 502);
  }
  const body = await res.json();
  const data = { number, name: body.data?.train?.name ?? number, halts: toHalts(body.data?.route) };
  if (data.halts.length) {
    await db.from("train_cache").upsert({ number, data, fetched_at: new Date().toISOString() });
  }
  return json(data);
});
