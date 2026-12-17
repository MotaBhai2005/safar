-- All money is stored in paise (bigint). One person records each trip in v1.

create table profiles (
  id uuid primary key references auth.users on delete cascade,
  emergency_contacts jsonb not null default '[]'
);

create table trips (
  id uuid primary key default gen_random_uuid(),
  owner uuid not null default auth.uid() references auth.users on delete cascade,
  name text not null check (length(name) between 1 and 80),
  start_date date not null,
  end_date date not null,
  budget_paise bigint not null default 0 check (budget_paise >= 0),
  created_at timestamptz not null default now(),
  check (end_date >= start_date)
);

create table members (
  id uuid primary key default gen_random_uuid(),
  trip_id uuid not null references trips on delete cascade,
  user_id uuid references auth.users on delete set null,
  name text not null,
  upi_id text,
  unique (trip_id, id),
  unique (trip_id, name)
);

create table expenses (
  id uuid primary key default gen_random_uuid(),
  trip_id uuid not null references trips on delete cascade,
  label text not null,
  category text not null check (category in ('food','travel','stay','shopping','tickets','other')),
  amount_paise bigint not null check (amount_paise > 0),
  payer_id uuid not null,
  spent_on date not null default (now() at time zone 'Asia/Kolkata')::date,
  source text not null default 'chat' check (source in ('chat','photo','pdf')),
  file_path text,
  client_key text not null,
  created_at timestamptz not null default now(),
  unique (trip_id, id),
  unique (trip_id, client_key),
  foreign key (trip_id, payer_id) references members (trip_id, id)
);

create table splits (
  trip_id uuid not null,
  expense_id uuid not null,
  member_id uuid not null,
  primary key (expense_id, member_id),
  foreign key (trip_id, expense_id) references expenses (trip_id, id) on delete cascade,
  foreign key (trip_id, member_id) references members (trip_id, id) on delete cascade
);

create table dues (
  id uuid primary key default gen_random_uuid(),
  trip_id uuid not null,
  expense_id uuid not null unique,
  total_paise bigint not null,
  advance_paise bigint not null check (advance_paise >= 0),
  due_date date,
  settled boolean not null default false,
  check (advance_paise < total_paise),
  foreign key (trip_id, expense_id) references expenses (trip_id, id) on delete cascade
);

create table settlements (
  id uuid primary key default gen_random_uuid(),
  trip_id uuid not null references trips on delete cascade,
  from_member uuid not null,
  to_member uuid not null,
  amount_paise bigint not null check (amount_paise > 0),
  paid_on date not null default (now() at time zone 'Asia/Kolkata')::date,
  foreign key (trip_id, from_member) references members (trip_id, id) on delete cascade,
  foreign key (trip_id, to_member) references members (trip_id, id) on delete cascade
);

-- Phase 2 and 3 tables
create table bookings (
  id uuid primary key default gen_random_uuid(),
  trip_id uuid not null references trips on delete cascade,
  type text not null, pnr text, seat text,
  starts_at timestamptz, checkout_at timestamptz
);
create table reminders (
  id uuid primary key default gen_random_uuid(),
  trip_id uuid not null references trips on delete cascade,
  at timestamptz not null, text text not null, done boolean not null default false
);
create table checklist_items (
  id uuid primary key default gen_random_uuid(),
  trip_id uuid not null references trips on delete cascade,
  label text not null, done boolean not null default false
);

-- Server-only tables: RLS on with no policy, so only the service role reaches them.
create table train_cache (
  number text primary key, data jsonb not null, fetched_at timestamptz not null default now()
);
create table api_usage (
  user_id uuid not null references auth.users on delete cascade,
  day date not null default (now() at time zone 'Asia/Kolkata')::date,
  calls int not null default 0,
  primary key (user_id, day)
);

create function owns_trip(t uuid) returns boolean
language sql stable security definer set search_path = public as
$$ select exists (select 1 from trips where id = t and owner = auth.uid()) $$;

alter table profiles enable row level security;
alter table trips enable row level security;
alter table train_cache enable row level security;
alter table api_usage enable row level security;
create policy own_profile on profiles using (id = auth.uid()) with check (id = auth.uid());
create policy own_trips on trips using (owner = auth.uid()) with check (owner = auth.uid());

do $$
declare t text;
begin
  foreach t in array array['members','expenses','splits','dues','settlements','bookings','reminders','checklist_items']
  loop
    execute format('alter table %I enable row level security', t);
    execute format('create policy via_trip on %I using (owns_trip(trip_id)) with check (owns_trip(trip_id))', t);
  end loop;
end $$;

create function add_owner_member() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  insert into members (trip_id, user_id, name) values (new.id, new.owner, 'Me');
  return new;
end $$;
create trigger trip_owner_member after insert on trips
  for each row execute function add_owner_member();

-- Daily cap on LLM calls, so a bug or abuse cannot run up a bill.
create function bump_usage(max_calls int default 200) returns boolean
language plpgsql security definer set search_path = public as $$
declare n int;
begin
  if auth.uid() is null then return false; end if;
  insert into api_usage (user_id, calls) values (auth.uid(), 1)
  on conflict (user_id, day) do update set calls = api_usage.calls + 1
  returning calls into n;
  return n <= least(max_calls, 200);
end $$;
revoke execute on function bump_usage(int) from public;
grant execute on function bump_usage(int) to authenticated;

-- Saves a confirmed preview in one transaction. Safe to retry with the same key.
create function save_items(p_trip uuid, p_key text, p_items jsonb, p_source text default 'chat', p_file text default null)
returns void language plpgsql security invoker set search_path = public as $$
declare
  it jsonb; i int := 0; eid uuid; amt bigint; paid bigint; me uuid; m text;
begin
  if not owns_trip(p_trip) then raise exception 'not your trip'; end if;
  select id into me from members where trip_id = p_trip and user_id = auth.uid();

  for it in select * from jsonb_array_elements(p_items) loop
    i := i + 1;
    amt := (it->>'amount_paise')::bigint;
    paid := coalesce((it->>'paid_paise')::bigint, amt);

    if it->>'action' = 'update' then
      update expenses set label = it->>'label', category = it->>'category', amount_paise = amt,
        payer_id = coalesce((it->>'payer_id')::uuid, payer_id)
      where id = (it->>'expense_id')::uuid and trip_id = p_trip
      returning id into eid;
      if eid is null then raise exception 'expense not found'; end if;
      delete from dues where expense_id = eid;
      if it ? 'split_ids' then delete from splits where expense_id = eid; end if;
    else
      eid := null;
      insert into expenses (trip_id, label, category, amount_paise, payer_id, source, file_path, client_key)
      values (p_trip, it->>'label', it->>'category', amt,
              coalesce((it->>'payer_id')::uuid, me), p_source, p_file, p_key || ':' || i)
      on conflict (trip_id, client_key) do nothing
      returning id into eid;
      if eid is null then continue; end if;
    end if;

    for m in select jsonb_array_elements_text(coalesce(it->'split_ids', '[]'::jsonb)) loop
      insert into splits (trip_id, expense_id, member_id) values (p_trip, eid, m::uuid)
      on conflict do nothing;
    end loop;

    if paid < amt then
      insert into dues (trip_id, expense_id, total_paise, advance_paise, due_date)
      values (p_trip, eid, amt, paid, (it->>'due_date')::date);
    end if;
  end loop;
end $$;
