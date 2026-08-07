-- F2 — Slip registry
--
-- The marina's physical inventory. Column names deviate from the scratch
-- schema (docs/basic.txt:103) to make the comparison direction unambiguous:
-- a slip's `length` is a maximum it can accept, a vessel's is an actual
-- measurement. Same word, opposite meaning, so the slip side says `max_`.

create type slip_status as enum ('active', 'out_of_service');

create table slip (
  id                bigint generated always as identity primary key,
  marina_id         bigint       not null references marina (id),
  name              text         not null,
  dock              text         not null,

  -- Capacity, not dimensions. A vessel fits when its measurement is <= these.
  max_length_ft     numeric(6,2) not null,
  max_beam_ft       numeric(6,2) not null,

  -- The scratch schema called this `draft`, which is a vessel property. On the
  -- slip side the quantity is water depth, compared as vessel.draft <= this.
  water_depth_ft    numeric(6,2) not null,

  -- Scratch had a single `amplification decimal` (read as a typo for amperage).
  -- Split into amps + volts because one number cannot express "slip has 30A,
  -- boat needs 50A" — a 50A/250V boat on a 30A/125V pedestal is a fire risk,
  -- not a rounding difference. 0/0 means the slip has no shore power at all,
  -- which keeps the F6 comparison a plain >= with no null handling.
  shore_power_amps  int          not null,
  shore_power_volts int          not null,

  status            slip_status  not null default 'active',
  created_at        timestamptz  not null default now(),
  updated_at        timestamptz  not null default now(),

  constraint slip_name_not_blank check (btrim(name) <> ''),
  constraint slip_dock_not_blank check (btrim(dock) <> ''),
  constraint slip_dimensions_positive
    check (max_length_ft > 0 and max_beam_ft > 0 and water_depth_ft > 0),
  constraint slip_shore_power_non_negative
    check (shore_power_amps >= 0 and shore_power_volts >= 0),

  -- Slip names are posted on the dock, so they are unique per marina but not
  -- globally: two marinas both have an "A-1".
  constraint slip_name_unique_per_marina unique (marina_id, name)
);

-- The unique constraint above leads with marina_id, so it already serves as the
-- index on the marina_id FK. No separate one is created.

-- Serves "show me the slips I can actually rent" — the common listing filter.
create index slip_marina_status_idx on slip (marina_id, status);

create trigger slip_set_updated_at
  before update on slip
  for each row execute function set_updated_at();
