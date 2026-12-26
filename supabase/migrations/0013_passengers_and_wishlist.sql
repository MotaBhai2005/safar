-- Ticket details read from a bill: who travels on it and its booking reference (PNR).
-- passengers: [{"name": "...", "seat": "...", "member_id": "..."}], checked by validate.ts.
alter table expenses
  add column passengers jsonb check (passengers is null or (jsonb_typeof(passengers) = 'array' and jsonb_array_length(passengers) <= 12)),
  add column booking_ref text check (char_length(booking_ref) <= 20);

-- Same as 0008's save_items, plus passengers and booking_ref.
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
        ride_end = case when it ? 'ride_end' then (it->>'ride_end')::date else ride_end end,
        passengers = case when it ? 'passengers' then it->'passengers' else passengers end,
        booking_ref = case when it ? 'booking_ref' then it->>'booking_ref' else booking_ref end
      where id = (it->>'expense_id')::uuid and trip_id = p_trip
      returning id into eid;
      if eid is null then raise exception 'expense not found'; end if;
      delete from dues where expense_id = eid;
      if it ? 'split_ids' then delete from splits where expense_id = eid; end if;
    else
      eid := null;
      insert into expenses (trip_id, label, category, amount_paise, payer_id, spent_on, source, file_path,
                            client_key, mode, leg, from_place, to_place, train_no, ride_start, ride_end,
                            passengers, booking_ref)
      values (p_trip, it->>'label', it->>'category', amt,
              coalesce((it->>'payer_id')::uuid, me),
              coalesce(day, (now() at time zone 'Asia/Kolkata')::date),
              p_source, p_file, p_key || ':' || i,
              it->>'mode', it->>'leg', it->>'from_place', it->>'to_place', it->>'train_no',
              (it->>'ride_start')::date, (it->>'ride_end')::date,
              it->'passengers', it->>'booking_ref')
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

-- Things to buy or do on a trip. Ticking one off can record it as an expense (expense_id).
create table wishlist_items (
  id uuid primary key default gen_random_uuid(),
  trip_id uuid not null references trips on delete cascade,
  label text not null check (char_length(label) between 1 and 80),
  note text check (char_length(note) <= 200),
  estimate_paise bigint check (estimate_paise > 0),
  done boolean not null default false,
  expense_id uuid,
  created_at timestamptz not null default now(),
  -- Only an expense of the same trip. If it is deleted the wish stays done: it was still bought.
  foreign key (trip_id, expense_id) references expenses (trip_id, id) on delete set null (expense_id)
);
create index on wishlist_items (trip_id, created_at);
alter table wishlist_items enable row level security;
create policy via_trip on wishlist_items using (owns_trip(trip_id)) with check (owns_trip(trip_id));
