-- Items can carry the day they were bought (spent_on), e.g. tickets bought before the trip.
-- Same as 0001's save_items otherwise.
-- Saves a confirmed preview in one transaction. Safe to retry with the same key.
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
        payer_id = coalesce((it->>'payer_id')::uuid, payer_id), spent_on = coalesce(day, spent_on)
      where id = (it->>'expense_id')::uuid and trip_id = p_trip
      returning id into eid;
      if eid is null then raise exception 'expense not found'; end if;
      delete from dues where expense_id = eid;
      if it ? 'split_ids' then delete from splits where expense_id = eid; end if;
    else
      eid := null;
      insert into expenses (trip_id, label, category, amount_paise, payer_id, spent_on, source, file_path, client_key)
      values (p_trip, it->>'label', it->>'category', amt,
              coalesce((it->>'payer_id')::uuid, me),
              coalesce(day, (now() at time zone 'Asia/Kolkata')::date),
              p_source, p_file, p_key || ':' || i)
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
