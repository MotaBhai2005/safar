-- Rides: a travel expense can say how (mode), from where to where, and which part of the trip
-- it was: the journey there (going), the journey back (return), or getting around (local).
-- Expenses can also come from an imported file or be added by hand.
alter table expenses
  add column mode text check (mode in ('bus','taxi','auto','train','flight','metro','car','bike','boat','other')),
  add column leg text check (leg in ('going','return','local')),
  add column from_place text check (length(from_place) between 1 and 60),
  add column to_place text check (length(to_place) between 1 and 60),
  add column train_no text check (train_no ~ '^[0-9]{5}$'),
  -- When the ride happens, which can differ from when the ticket was bought (spent_on),
  -- and when it arrives, for rides over more than one day (overnight trains).
  add column ride_start date,
  add column ride_end date,
  add constraint ride_dates check (ride_end is null or (ride_start is not null and ride_end >= ride_start));

-- Places found on the map (OpenStreetMap), so each name is looked up once. Server only:
-- row security on and no policy, like train_cache.
create table place_cache (
  query text primary key,
  lat double precision,
  lng double precision,
  label text,
  fetched_at timestamptz not null default now()
);
alter table place_cache enable row level security;

alter table expenses drop constraint expenses_source_check;
alter table expenses add constraint expenses_source_check
  check (source in ('chat','photo','pdf','import','manual'));

-- As 0004, plus the ride fields. On update, a ride field the item does not mention is kept.
create or replace function save_items(p_trip uuid, p_key text, p_items jsonb, p_source text default 'chat', p_file text default null)
returns void language plpgsql security invoker set search_path = public as $$
declare
  it jsonb; i int := 0; eid uuid; amt bigint; paid bigint; me uuid; m text; day date;
begin
  if not owns_trip(p_trip) then raise exception 'not your trip'; end if;
  select id into me from members where trip_id = p_trip and user_id = auth.uid();

  for it in select * from jsonb_array_elements(p_items) loop
    i := i + 1;
    amt := (it->>'amount_paise')::bigint;
    paid := coalesce((it->>'paid_paise')::bigint, amt);
    day := (it->>'spent_on')::date; -- null means today for new items, unchanged for updates

    if it->>'action' = 'update' then
      update expenses set label = it->>'label', category = it->>'category', amount_paise = amt,
        payer_id = coalesce((it->>'payer_id')::uuid, payer_id), spent_on = coalesce(day, spent_on),
        mode = case when it ? 'mode' then it->>'mode' else mode end,
        leg = case when it ? 'leg' then it->>'leg' else leg end,
        from_place = case when it ? 'from_place' then it->>'from_place' else from_place end,
        to_place = case when it ? 'to_place' then it->>'to_place' else to_place end,
        train_no = case when it ? 'train_no' then it->>'train_no' else train_no end,
        ride_start = case when it ? 'ride_start' then (it->>'ride_start')::date else ride_start end,
        ride_end = case when it ? 'ride_end' then (it->>'ride_end')::date else ride_end end
      where id = (it->>'expense_id')::uuid and trip_id = p_trip
      returning id into eid;
      if eid is null then raise exception 'expense not found'; end if;
      delete from dues where expense_id = eid;
      if it ? 'split_ids' then delete from splits where expense_id = eid; end if;
    else
      eid := null;
      insert into expenses (trip_id, label, category, amount_paise, payer_id, spent_on, source, file_path,
                            client_key, mode, leg, from_place, to_place, train_no, ride_start, ride_end)
      values (p_trip, it->>'label', it->>'category', amt,
              coalesce((it->>'payer_id')::uuid, me),
              coalesce(day, (now() at time zone 'Asia/Kolkata')::date),
              p_source, p_file, p_key || ':' || i,
              it->>'mode', it->>'leg', it->>'from_place', it->>'to_place', it->>'train_no',
              (it->>'ride_start')::date, (it->>'ride_end')::date)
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
