-- Every night at 03:30 IST (22:00 UTC), call cleanup-bills. The project URL and the shared
-- secret come from Vault, so neither is in this file. Set them once (see README.md, Setup):
--   select vault.create_secret('https://<ref>.supabase.co', 'project_url');
--   select vault.create_secret('<random secret>', 'cleanup_secret');
-- and the same secret as the function's CLEANUP_SECRET. Until then the call fails harmlessly.
-- Not run by tests/: PGlite has no pg_cron, pg_net or Vault.
create extension if not exists pg_cron;
create extension if not exists pg_net with schema extensions;

select cron.schedule('cleanup-bills', '0 22 * * *', $$
  select net.http_post(
    url := (select decrypted_secret from vault.decrypted_secrets where name = 'project_url') || '/functions/v1/cleanup-bills',
    headers := jsonb_build_object(
      'Content-Type', 'application/json',
      'x-cron-secret', (select decrypted_secret from vault.decrypted_secrets where name = 'cleanup_secret')),
    body := '{}'::jsonb,
    timeout_milliseconds := 30000)
$$);
