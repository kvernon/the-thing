-- F1 — Marina tenancy foundation
--
-- The tenant root. Every tenant-scoped table added later (slip, client, vessel,
-- slip_occupancy) carries marina_id referencing this table, and leads its
-- composite indexes with that column so tenant isolation is indexable rather
-- than a convention enforced in application code.

create table marina (
  id         bigint generated always as identity primary key,
  name       text        not null,
  timezone   text        not null,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),

  constraint marina_name_not_blank check (btrim(name) <> ''),

  -- AT TIME ZONE is immutable, so it is legal inside a check constraint
  -- (now() would not be). An unknown IANA zone is rejected here rather than
  -- reaching occupancy periods, where a wrong zone silently shifts every
  -- arrival and departure by hours.
  constraint marina_timezone_valid
    check ((timestamp '2000-01-01 00:00:00' at time zone timezone) is not null)
);

-- Shared by every table that follows the created_at/updated_at convention.
-- Without this trigger updated_at is set once at insert and then lies forever.
create or replace function set_updated_at() returns trigger
language plpgsql as $$
begin
  new.updated_at = now();
  return new;
end;
$$;

create trigger marina_set_updated_at
  before update on marina
  for each row execute function set_updated_at();
