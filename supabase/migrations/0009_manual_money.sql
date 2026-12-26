-- Money recorded by hand on the Group tab, apart from chat. A settlement row always means
-- "from_member is owed amount_paise more by to_member" in the balances:
--   settle: from paid to back a debt (the settle-up "Mark paid")
--   gave:   from gave or lent to money ("I gave Kiran 500")
--   owes:   to owes from, with no money moving now ("Kiran owes me 300 for lunch")
alter table settlements
  add column kind text not null default 'settle' check (kind in ('settle', 'gave', 'owes')),
  add column note text check (char_length(note) <= 80),
  add check (from_member <> to_member);

-- Changes who paid an expense and who shares it, in one transaction. An empty list means the
-- payer's own expense: nobody owes anything for it.
create function set_split(p_expense uuid, p_payer uuid, p_members uuid[])
returns void language plpgsql security invoker set search_path = public as $$
declare t uuid;
begin
  update expenses set payer_id = p_payer where id = p_expense returning trip_id into t;
  if t is null then raise exception 'expense not found'; end if;
  delete from splits where expense_id = p_expense;
  insert into splits (trip_id, expense_id, member_id)
    select t, p_expense, m from unnest(coalesce(p_members, '{}')) as m
  on conflict do nothing;
end $$;
revoke execute on function set_split(uuid, uuid, uuid[]) from public;
grant execute on function set_split(uuid, uuid, uuid[]) to authenticated;
