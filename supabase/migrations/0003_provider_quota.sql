-- Shared quota for paid outside APIs (RailRadar: 30 calls a minute, 500 a month on our plan).
-- One row per real call. Server-only: RLS on with no policy.
create table provider_calls (
  provider text not null,
  user_id uuid references auth.users on delete set null,
  at timestamptz not null default now()
);
create index provider_calls_recent on provider_calls (provider, at desc);
alter table provider_calls enable row level security;

-- Records a call and returns true only if it fits every limit. The lock makes concurrent
-- callers queue, so two requests cannot both take the last slot. The 31-day window covers
-- any calendar month, whatever day the provider resets on.
create function take_quota(
  p_provider text, p_user uuid, per_minute int, per_month int, per_user_day int
) returns boolean
language plpgsql security definer set search_path = public as $$
begin
  perform pg_advisory_xact_lock(hashtext('quota:' || p_provider));
  if (select count(*) from provider_calls
      where provider = p_provider and at > now() - interval '1 minute') >= per_minute
  or (select count(*) from provider_calls
      where provider = p_provider and at > now() - interval '31 days') >= per_month
  or (p_user is not null and (select count(*) from provider_calls
      where provider = p_provider and user_id = p_user and at > now() - interval '1 day') >= per_user_day)
  then
    return false;
  end if;
  insert into provider_calls (provider, user_id) values (p_provider, p_user);
  return true;
end $$;
revoke execute on function take_quota(text, uuid, int, int, int) from public;
-- Only the service role (Edge Functions) may spend quota; it bypasses grants anyway.
revoke execute on function take_quota(text, uuid, int, int, int) from authenticated;
