-- Money between people read from chat, saved when the traveller taps Save. The key makes a
-- retried Save add nothing.
alter table settlements add column client_key text, add unique (trip_id, client_key);

-- p_items: [{from_member, to_member, amount_paise, kind, note}] as checked by validate.ts.
create function save_money(p_trip uuid, p_key text, p_items jsonb)
returns void language plpgsql security invoker set search_path = public as $$
declare it jsonb; i int := 0;
begin
  if not owns_trip(p_trip) then raise exception 'not your trip'; end if;
  for it in select * from jsonb_array_elements(p_items) loop
    i := i + 1;
    insert into settlements (trip_id, from_member, to_member, amount_paise, kind, note, client_key)
    values (p_trip, (it->>'from_member')::uuid, (it->>'to_member')::uuid, (it->>'amount_paise')::bigint,
            it->>'kind', nullif(it->>'note', ''), p_key || ':' || i)
    on conflict (trip_id, client_key) do nothing;
  end loop;
end $$;
revoke execute on function save_money(uuid, text, jsonb) from public;
grant execute on function save_money(uuid, text, jsonb) to authenticated;
