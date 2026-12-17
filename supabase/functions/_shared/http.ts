import { createClient } from "npm:@supabase/supabase-js@2";

const cors = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type",
};

export const json = (body: unknown, status = 200) =>
  new Response(JSON.stringify(body), {
    status,
    headers: { ...cors, "Content-Type": "application/json" },
  });

export const admin = () =>
  createClient(Deno.env.get("SUPABASE_URL")!, Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!);

/** Runs the handler with a client that obeys the caller's row security. */
export function serve(handler: (req: Request, db: any, userId: string) => Promise<Response>) {
  Deno.serve(async (req) => {
    if (req.method === "OPTIONS") return new Response("ok", { headers: cors });
    try {
      const db = createClient(Deno.env.get("SUPABASE_URL")!, Deno.env.get("SUPABASE_ANON_KEY")!, {
        global: { headers: { Authorization: req.headers.get("Authorization") ?? "" } },
      });
      const token = (req.headers.get("Authorization") ?? "").replace("Bearer ", "");
      const { data } = await db.auth.getUser(token);
      if (!data.user) return json({ error: "Sign in again." }, 401);
      return await handler(req, db, data.user.id);
    } catch (e) {
      console.error(e);
      return json({ error: "Something went wrong on the server. Try again." }, 500);
    }
  });
}
