-- F3 — Client & vessel registry
--
-- Who owns what. Customers do not authenticate (docs/basic.txt:41), so `client`
-- holds contact details only — no password, no session. Accounts and logins are
-- a separate concern, deferred to F13.

create table client (
  id         bigint      generated always as identity primary key,
  marina_id  bigint      not null references marina (id),
  name       text        not null,
  email      text,
  phone      text,
  address    text,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),

  constraint client_name_not_blank check (btrim(name) <> ''),

  -- Email and phone are individually optional — a walk-in may give only one —
  -- but a client the front desk cannot reach is not a usable record.
  constraint client_reachable
    check (btrim(coalesce(email, '')) <> '' or btrim(coalesce(phone, '')) <> ''),

  -- Deliberately NOT unique on email: spouses and co-owners routinely share an
  -- address, and a hard uniqueness rule would block a legitimate second record.
  -- Duplicate detection belongs in the front-desk UI, not the constraint layer.

  -- Redundant against the PK, but required so client_vessel can reference
  -- (marina_id, id) as a pair. See the composite FKs below.
  constraint client_id_marina_unique unique (marina_id, id)
);

create index client_marina_name_idx on client (marina_id, name);

create table vessel (
  id                bigint       generated always as identity primary key,
  marina_id         bigint       not null references marina (id),
  name              text         not null,

  -- Actual measurements, compared against slip.max_* / slip.water_depth_ft.
  length_ft         numeric(6,2) not null,
  beam_ft           numeric(6,2) not null,
  draft_ft          numeric(6,2) not null,

  -- What the boat draws. 0/0 means it never plugs in, which makes every slip a
  -- power match rather than none.
  shore_power_amps  int          not null default 0,
  shore_power_volts int          not null default 0,

  created_at        timestamptz  not null default now(),
  updated_at        timestamptz  not null default now(),

  constraint vessel_name_not_blank check (btrim(name) <> ''),

  -- Guards the fit rule at the source: a zero or negative draft would make a
  -- boat match every slip in the marina, including ones it cannot enter.
  constraint vessel_dimensions_positive
    check (length_ft > 0 and beam_ft > 0 and draft_ft > 0),
  constraint vessel_shore_power_non_negative
    check (shore_power_amps >= 0 and shore_power_volts >= 0),

  -- No uniqueness on name. "Serenity" is one of the most common boat names in
  -- North America; two of them in one marina is normal, not a data error.

  constraint vessel_id_marina_unique unique (marina_id, id)
);

create index vessel_marina_name_idx on vessel (marina_id, name);

-- Many-to-many: a vessel can be co-owned, and a client can own several boats.
create table client_vessel (
  id         bigint      generated always as identity primary key,
  marina_id  bigint      not null,
  client_id  bigint      not null,
  vessel_id  bigint      not null,

  -- Which owner is billed and contacted. At most one per vessel, enforced by
  -- the partial unique index below.
  is_primary boolean     not null default false,

  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),

  -- Composite FKs, not plain ones. A plain client_id/vessel_id pair would let a
  -- client at Marina A be linked to a vessel at Marina B: both rows exist, both
  -- FKs pass, and the tenant boundary is breached with valid-looking data.
  -- Referencing (marina_id, id) forces both sides into the same marina.
  constraint client_vessel_client_fk
    foreign key (marina_id, client_id) references client (marina_id, id),
  constraint client_vessel_vessel_fk
    foreign key (marina_id, vessel_id) references vessel (marina_id, id),

  constraint client_vessel_unique unique (client_id, vessel_id)
);

-- The unique constraint leads with client_id and so indexes that FK column;
-- this covers the vessel side and the tenant-scoped "who owns this boat" query.
create index client_vessel_marina_vessel_idx on client_vessel (marina_id, vessel_id);

-- Without this, two rows can both claim to be primary and billing becomes
-- non-deterministic — the exact ambiguity the flag exists to remove. A plain
-- unique index cannot express it: many rows are legitimately is_primary = false,
-- so the uniqueness has to apply only where the flag is true.
create unique index client_vessel_one_primary_per_vessel
  on client_vessel (vessel_id)
  where is_primary;

create trigger client_set_updated_at
  before update on client
  for each row execute function set_updated_at();

create trigger vessel_set_updated_at
  before update on vessel
  for each row execute function set_updated_at();

create trigger client_vessel_set_updated_at
  before update on client_vessel
  for each row execute function set_updated_at();
