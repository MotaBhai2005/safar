-- Bills no expense points at: uploads whose preview was never saved, where the phone could
-- not delete them (the connection dropped). Only those over p_days old, so a preview still
-- open is never touched. Read by the cleanup-bills function with the service role; the files
-- themselves are removed through the Storage API, which Supabase requires.
create function orphan_bills(p_days int default 7)
returns table (name text) language sql stable security definer set search_path = public, storage as $$
  select o.name from storage.objects o
  where o.bucket_id = 'bills'
    and o.created_at < now() - make_interval(days => greatest(p_days, 1))
    and not exists (select 1 from public.expenses e where e.file_path = o.name)
  order by o.created_at
  limit 1000
$$;
revoke execute on function orphan_bills(int) from public, anon, authenticated;
grant execute on function orphan_bills(int) to service_role;
