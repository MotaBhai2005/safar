-- Categories the traveller makes, on top of the six built in. They belong to the account,
-- so every trip can use them. An expense's category is now any short name: the six built in
-- or one of these.
create table categories (
  id uuid primary key default gen_random_uuid(),
  owner uuid not null default auth.uid() references auth.users on delete cascade,
  name text not null check (length(name) between 1 and 24 and name = lower(btrim(name))),
  created_at timestamptz not null default now(),
  unique (owner, name)
);
alter table categories enable row level security;
create policy own_categories on categories using (owner = auth.uid()) with check (owner = auth.uid());

alter table expenses drop constraint expenses_category_check;
alter table expenses add constraint expenses_category_check
  check (length(category) between 1 and 24 and category = lower(btrim(category)));

create function builtin_category(n text) returns boolean language sql immutable
  as $$ select n in ('food','travel','stay','shopping','tickets','other') $$;

-- Rename one of your categories, and every expense in it, in one step.
create function rename_category(p_old text, p_new text) returns void
language plpgsql security invoker set search_path = public as $$
begin
  p_new := lower(btrim(p_new));
  if builtin_category(p_new) then raise exception 'that name is built in'; end if;
  update categories set name = p_new where owner = auth.uid() and name = p_old;
  if not found then raise exception 'no such category'; end if;
  -- Row security limits this to the caller's own trips.
  update expenses set category = p_new where category = p_old;
end $$;

-- Delete one of your categories; its expenses move to "other".
create function delete_category(p_name text) returns void
language plpgsql security invoker set search_path = public as $$
begin
  delete from categories where owner = auth.uid() and name = p_name;
  if not found then raise exception 'no such category'; end if;
  update expenses set category = 'other' where category = p_name;
end $$;

revoke execute on function rename_category(text, text), delete_category(text) from public;
grant execute on function rename_category(text, text), delete_category(text) to authenticated;
