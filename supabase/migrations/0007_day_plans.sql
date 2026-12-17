-- A plan for each trip day, set from chat. amount_paise fixes what the day may spend; without
-- it the day shares what is left of the budget by weight (1 light, 2 normal, 3 heavy).
-- The app does the sharing (lib/money.dart, dayBudgets). Days past the trip's end are ignored.
create table day_plans (
  trip_id uuid not null references trips on delete cascade,
  day_no int not null check (day_no between 1 and 366),
  amount_paise bigint check (amount_paise >= 0),
  weight smallint not null default 2 check (weight between 1 and 3),
  note text not null default '' check (length(note) <= 120),
  primary key (trip_id, day_no)
);
alter table day_plans enable row level security;
create policy via_trip on day_plans using (owns_trip(trip_id)) with check (owns_trip(trip_id));
