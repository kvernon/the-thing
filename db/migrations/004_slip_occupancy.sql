-- F4 — Occupancy ledger with double-booking prevention
--
-- Replaces the scratch schema's Schedules and Client_Schedules tables
-- (docs/basic.txt:112, :131) with one table, and folds seasonal leases and
-- maintenance closures into it via a `kind` discriminator.
--
-- The reason for one table rather than three: reservations, leases, and
-- closures are all "this slip is busy." As separate tables no single constraint
-- can span them, so a transient booking could be written on top of a seasonal
-- lease with every table's own rules satisfied. Here that is physically
-- impossible — they compete for the same range on the same row set.

-- GiST indexes tstzrange natively but has no default operator class for bigint.
-- The exclusion constraint below needs both in one index, which is what this
-- extension supplies.
create extension if not exists btree_gist;

create type occupancy_kind as enum (
  'transient',       -- visiting boat, nightly/weekly
  'seasonal_lease',  -- long-term tenant
  'maintenance',     -- slip closed for work; no vessel, no client
  'hold'             -- front desk holding a slip pending confirmation
);

create type occupancy_status as enum (
  'pending',      -- blocks: see the exclusion predicate below
  'confirmed',    -- blocks
  'checked_in',   -- blocks
  'checked_out',  -- frees
  'cancelled',    -- frees
  'no_show'       -- frees
);

-- Needed so slip_occupancy can reference (marina_id, id) as a pair, matching
-- the composite-FK tenant guard established in 003_client_vessel.sql.
alter table slip add constraint slip_id_marina_unique unique (marina_id, id);

create table slip_occupancy (
  id         bigint           generated always as identity primary key,
  marina_id  bigint           not null,
  slip_id    bigint           not null,

  -- Null only for maintenance closures, enforced below. The scratch schema
  -- reached the boat through Client_Schedules -> Client -> Client_Vessel, which
  -- is ambiguous the moment a client owns two boats. It is a column here.
  vessel_id  bigint,
  client_id  bigint,

  kind       occupancy_kind   not null,
  status     occupancy_status not null default 'pending',
  period     tstzrange        not null,

  created_at timestamptz      not null default now(),
  updated_at timestamptz      not null default now(),

  -- Composite FKs for the same reason as client_vessel: a plain slip_id would
  -- allow booking another marina's slip. Note these use MATCH SIMPLE (the
  -- default), so a null vessel_id/client_id skips the check entirely — exactly
  -- the behaviour maintenance rows need.
  constraint slip_occupancy_slip_fk
    foreign key (marina_id, slip_id)   references slip   (marina_id, id),
  constraint slip_occupancy_vessel_fk
    foreign key (marina_id, vessel_id) references vessel (marina_id, id),
  constraint slip_occupancy_client_fk
    foreign key (marina_id, client_id) references client (marina_id, id),

  constraint slip_occupancy_period_not_empty check (not isempty(period)),

  -- The half-open convention, enforced rather than documented. tstzrange is a
  -- continuous type, so Postgres does NOT normalize '[]' to '[)' the way it
  -- does for int4range. One row inserted as '[]' would overlap the next
  -- arrival at the shared boundary and reject a legitimate booking.
  constraint slip_occupancy_period_half_open
    check (lower_inc(period) and not upper_inc(period)),

  constraint slip_occupancy_party_required
    check (kind = 'maintenance' or (vessel_id is not null and client_id is not null)),

  -- The dockmaster's hard rule (docs/basic.txt:28), as a database guarantee.
  --
  -- `pending` is inside the predicate deliberately: if holds did not block,
  -- two front-desk agents could create overlapping holds on the same slip at
  -- the same instant and both would succeed.
  --
  -- cancelled / no_show / checked_out fall outside the predicate, so those rows
  -- stay in the ledger as history while the slip becomes bookable again.
  constraint slip_occupancy_no_double_booking
    exclude using gist (slip_id with =, period with &&)
    where (status in ('pending', 'confirmed', 'checked_in'))
);

-- The exclusion constraint auto-creates a GiST index leading with slip_id, so
-- that FK is indexed and F6's NOT EXISTS check is served. These cover the other
-- two FKs and the "where is this boat / what does this client have" lookups.
create index slip_occupancy_marina_vessel_idx on slip_occupancy (marina_id, vessel_id);
create index slip_occupancy_marina_client_idx on slip_occupancy (marina_id, client_id);

create trigger slip_occupancy_set_updated_at
  before update on slip_occupancy
  for each row execute function set_updated_at();
