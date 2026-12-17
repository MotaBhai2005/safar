import { admin, json, serve } from "../_shared/http.ts";

// Finds a place name on OpenStreetMap (Nominatim) for the ride map. Nominatim's policy:
// at most one request a second, an identifying User-Agent, and cache the results. Each name
// is looked up once and kept for 180 days; misses are kept too, so they are not retried.
const FRESH = 180 * 86_400_000;
const LIMITS = { per_minute: 40, per_month: 20000, per_user_day: 200 };

serve(async (req, _db, userId) => {
  const { place } = await req.json();
  const name = String(place ?? "").trim().replace(/\s+/g, " ");
  if (!name || name.length > 60) return json({ error: "Name a place." }, 400);
  const key = name.toLowerCase();

  const db = admin();
  const { data: hit } = await db.from("place_cache").select().eq("query", key).maybeSingle();
  const answer = (h: any) => h.lat === null ? json({ found: false }) : json({ found: true, lat: h.lat, lng: h.lng, label: h.label });
  if (hit && Date.now() - Date.parse(hit.fetched_at) < FRESH) return answer(hit);

  const { data: allowed, error } = await db.rpc("take_quota", { p_provider: "nominatim", p_user: userId, ...LIMITS });
  if (error) console.error("take_quota", error);
  if (!allowed) return hit ? answer(hit) : json({ error: "Map lookups are paused for now. Try again later." }, 429);

  const url = new URL("https://nominatim.openstreetmap.org/search");
  url.search = new URLSearchParams({ q: name, format: "jsonv2", limit: "1", countrycodes: "in" }).toString();
  const res = await fetch(url, { headers: { "User-Agent": "Safar-travel-expenses/1.0 (Supabase Edge Function)" } });
  if (!res.ok) {
    console.error("nominatim", res.status);
    return hit ? answer(hit) : json({ error: "The map service is unavailable." }, 502);
  }
  const [first] = await res.json();
  const row = {
    query: key,
    lat: first ? Number(first.lat) : null,
    lng: first ? Number(first.lon) : null,
    label: first ? String(first.display_name).split(",").slice(0, 3).join(",") : null,
    fetched_at: new Date().toISOString(),
  };
  await db.from("place_cache").upsert(row);
  return answer(row);
});
