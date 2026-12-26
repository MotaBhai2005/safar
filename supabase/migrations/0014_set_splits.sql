-- Who shares many expenses at once: removing wrong splits in bulk, and undoing that.
-- p_items: [{expense: uuid, members: [uuid]}]. Each expense's splits are replaced; no members
-- makes it the payer's own. Row security applies (security invoker), so only your trip's rows
-- change; an expense from another trip raises.
create function set_splits(p_trip uuid, p_items jsonb)
returns int language plpgsql security invoker set search_path = public as $$
declare it jsonb; e uuid; n int := 0;
begin
  if not owns_trip(p_trip) then raise exception 'not your trip'; end if;
  for it in select * from jsonb_array_elements(p_items) loop
    e := (it->>'expense')::uuid;
    if not exists (select 1 from expenses where id = e and trip_id = p_trip) then
      raise exception 'expense not found';
    end if;
    delete from splits where expense_id = e;
    insert into splits (trip_id, expense_id, member_id)
      select p_trip, e, m::uuid from jsonb_array_elements_text(coalesce(it->'members', '[]'::jsonb)) as m
    on conflict do nothing;
    n := n + 1;
  end loop;
  return n;
end $$;
revoke execute on function set_splits(uuid, jsonb) from public;
grant execute on function set_splits(uuid, jsonb) to authenticated;
