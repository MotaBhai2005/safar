-- The trip's card colour on the trip list, chosen by its owner. Null is the default yellow.
-- Row security on trips already limits reading and changing it to the owner.
alter table trips add column color text check (color ~ '^#[0-9A-F]{6}$');
