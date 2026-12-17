import { admin, json, serve } from "../_shared/http.ts";

serve(async (_req, _db, userId) => {
  const db = admin();
  // Files first: they are not removed by database cascades.
  while (true) {
    const { data: files, error } = await db.storage.from("bills").list(userId, { limit: 100 });
    if (error) throw error;
    if (!files.length) break;
    const { error: gone } = await db.storage.from("bills").remove(files.map((f) => `${userId}/${f.name}`));
    if (gone) throw gone;
  }
  const { error } = await db.auth.admin.deleteUser(userId);
  if (error) throw error;
  return json({ deleted: true });
});
