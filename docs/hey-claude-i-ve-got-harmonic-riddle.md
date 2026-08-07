# Marina Slip Assignment — Plan & As-Built

**State:** F0–F6 built and verified. The goal sentence runs end to end.
**Next:** nothing scheduled. F7–F14 are scoped below but unstarted.

## Context

`docs/basic.txt` sketches a multi-tenant marina system. The stated goal (`docs/basic.txt:3`):

> A marina has slips, and customers have vessels. Given a vessel, find the slips that can accommodate it.

The doc's "Table Scratch" section was a solid first draft with four gaps blocking that goal. All four are now closed:

| # | Gap in the scratch schema | Closed by |
|---|---|---|
| 1 | **No tenant.** "really multi tenant spec" (`docs/basic.txt:40`) but no `marina` table and nothing carrying `marina_id`. | F1, plus the composite-FK pattern in F3/F4 |
| 2 | **Double-booking not preventable.** `Schedules(start_date, end_date)` cannot express an overlap constraint, and had no `vessel_id`. | F4 |
| 3 | **Occupancy fragmented.** Reservations, leases, and closures are all "slip is busy," but as separate tables no constraint can span them. | F4 |
| 4 | **Comparison direction hidden.** `slips.length` vs `vessels.length` — same name, opposite meaning. `slips.draft` is really *water depth*. | F2 |

`docs/basic.txt` stays untouched — it is the original brief and the source this derives from.

## Locked decisions

| Decision | Choice |
|---|---|
| Database | Postgres 17 (`docker-compose.yml`) |
| Query layer | Thin TypeScript over `pg` — no ORM, no migration framework |
| First-pass scope | Core slice — fit + availability only |
| Occupancy modeling | One `slip_occupancy` table with a `kind` discriminator |
| Vessel ownership | Many-to-many (`client_vessel`) with `is_primary` |
| Tenant isolation | Composite FKs on `(marina_id, id)`, not application convention |
| Fit margins | Placeholder values — see *Known placeholders* |

---

# Feature status

| # | Feature | Status | Lands in |
|---|---|---|---|
| F0 | Documentation | **done** | this file |
| F1 | Marina tenancy foundation | **done** | `001_marina.sql`, `src/db.ts`, `src/migrate.ts` |
| F2 | Slip registry | **done** | `002_slip.sql` |
| F3 | Client & vessel registry | **done** | `003_client_vessel.sql` |
| F4 | Occupancy ledger | **done** | `004_slip_occupancy.sql` |
| F5 | Slip fit rule | **done** (placeholder policy) | `src/slips.ts` |
| F6 | Availability search | **done** | `src/slips.ts`, `005_slip_capacity_index.sql`, `src/index.ts` |
| F7–F14 | Backlog | not started | — |

---

# As-built

## File manifest

```
db/migrations/   001_marina.sql  002_slip.sql  003_client_vessel.sql
                 004_slip_occupancy.sql  005_slip_capacity_index.sql
db/seed/         01_marina.sql  02_slip.sql  03_client_vessel.sql  04_occupancy.sql
src/             db.ts  migrate.ts  slips.ts  index.ts
```

Next migration is `006_`, next seed is `05_`. Both directories are discovered at
runtime by `src/migrate.ts:22`, so adding a file is the whole wiring step.

## Tables

```
marina          id, name, timezone (IANA), timestamps
slip            id, marina_id, name, dock,
                max_length_ft, max_beam_ft, water_depth_ft,
                shore_power_amps, shore_power_volts,
                status slip_status (active | out_of_service), timestamps
client          id, marina_id, name, email, phone, address, timestamps
vessel          id, marina_id, name, length_ft, beam_ft, draft_ft,
                shore_power_amps, shore_power_volts, timestamps
client_vessel   id, marina_id, client_id, vessel_id, is_primary, timestamps
slip_occupancy  id, marina_id, slip_id, vessel_id?, client_id?,
                kind occupancy_kind, status occupancy_status,
                period tstzrange, timestamps
```

**Enums.** `occupancy_kind`: `transient | seasonal_lease | maintenance | hold`.
`occupancy_status`: `pending | confirmed | checked_in | checked_out | cancelled | no_show`.

**The status split matters more than the list.** `pending`, `confirmed`, and
`checked_in` *block* a slip; `checked_out`, `cancelled`, and `no_show` *free* it
while staying in the ledger as history. `pending` blocks deliberately — otherwise
two front-desk agents can create overlapping holds simultaneously and both succeed.

**⚠ Coupling to preserve.** That blocking list appears in exactly two places:
the `EXCLUDE` predicate (`004_slip_occupancy.sql`) and the `NOT EXISTS` filter in
`findAvailableSlips` (`src/slips.ts`). If they drift apart, the search offers a slip
that the constraint then refuses to book. Any feature touching `occupancy_status`
must change both.

## Constraints worth knowing before extending

| Constraint | Table | What it guarantees |
|---|---|---|
| `slip_occupancy_no_double_booking` | `slip_occupancy` | `EXCLUDE USING gist (slip_id WITH =, period WITH &&)` where status blocks. The dockmaster's hard rule (`docs/basic.txt:28`). |
| `slip_occupancy_period_half_open` | `slip_occupancy` | `lower_inc AND NOT upper_inc`. `tstzrange` is continuous, so Postgres does *not* normalize `[]` to `[)`; one bad insert would reject a legitimate back-to-back booking. Also forbids unbounded periods. |
| `slip_occupancy_party_required` | `slip_occupancy` | Only `kind = 'maintenance'` may have a null vessel/client. |
| `client_vessel_one_primary_per_vessel` | `client_vessel` | Partial unique index — at most one primary owner per vessel. Without it, billing goes non-deterministic. |
| `client_reachable` | `client` | Email *or* phone must be present. |
| `*_dimensions_positive` | `slip`, `vessel` | A zero draft would match every slip in the marina. |

## Deltas from the original plan

Reality diverged from the first draft in four places. Recorded so nobody
re-derives the earlier version:

1. **`client_vessel` gained `marina_id` and composite FKs.** As originally drawn,
   a client at Marina A could be linked to a vessel at Marina B — both rows exist,
   both plain FKs pass, and the tenant boundary breaks with valid-looking data.
2. **`004` adds `slip_id_marina_unique` to `slip` via `ALTER`.** Needed so
   `slip_occupancy` can reference `(marina_id, id)` as a pair. F2 did not
   anticipate it.
3. **The seed's conflict test is inverted.** The plan wanted a deliberate
   conflict row proven by the seed *failing*; that aborts `npm run db:seed` every
   run, since `src/migrate.ts` exits non-zero on error. `04_occupancy.sql` now
   attempts the conflict inside a subtransaction and raises only if it *succeeds*.
   **A clean seed run means the guarantee holds** — the opposite polarity from the
   original wording.
4. **`005` is a separate migration.** The plan folded the capacity index into F6
   prose; it needs its own file to be applied.

---

# Conventions

Applied by every feature. Deviations from the scratch schema, with reasoning.

| Scratch | Convention | Why |
|---|---|---|
| `uuid` PKs | `bigint generated always as identity` | UUIDv4 is random, so inserts scatter across the B-tree and fragment the index. Single-database app. If IDs get exposed publicly later, move to UUIDv7 (time-ordered) — not back to v4. |
| `varchar(50)` | `text` | No perf benefit in Postgres; 50 chars truncates real marina and vessel names. |
| `datetime` | `timestamptz` | Not a Postgres type. Marinas near a TZ boundary need offset-aware timestamps. |
| — | `created_at` / `updated_at` on every table | Only `Account` had them. Attach the shared `set_updated_at()` trigger from `001` — without the trigger, `updated_at` is set once at insert and then lies forever. |
| — | `marina_id` on every tenant-scoped table, leading each composite index | Tenant isolation must be indexable, not app-convention. |
| — | Explicit index on every FK column | Postgres does not index FKs automatically. Check first whether an existing unique or `EXCLUDE` index already leads with that column — several here do. |
| — | All periods use `[)` half-open bounds | A boat departing the 5th and one arriving the 5th must not conflict. Enforced by check constraint, not documentation. |

## The composite-FK tenancy pattern

The load-bearing pattern for anything referencing a tenant-scoped row.

```sql
-- On the parent (redundant against the PK, but required):
alter table parent add constraint parent_id_marina_unique unique (marina_id, id);

-- On the child:
constraint child_parent_fk
  foreign key (marina_id, parent_id) references parent (marina_id, id)
```

The illegal state is a *combination* — a real row plus the wrong marina — so the
constraint has to be over the combination. A rejection reads
`Key (marina_id, vessel_id)=(5, 1) is not present in table "vessel"` even though
vessel 1 and marina 5 both exist.

**Nullable child columns still work.** These use `MATCH SIMPLE` (the default), so
if any referencing column is null the check is skipped entirely — which is exactly
what `slip_occupancy`'s maintenance rows need.

Tables currently carrying `unique (marina_id, id)`: `slip`, `client`, `vessel`.
Add it to any table a future feature needs to reference this way.

## Seeds

Seeds re-run on every `npm run db:seed`, so every insert must be idempotent.
Two patterns, picked by what the schema gives you:

- **`ON CONFLICT DO NOTHING`** when a unique business key exists (`slip` has
  `unique (marina_id, name)`).
- **`NOT EXISTS` anti-join** when one does not. `client` and `vessel` deliberately
  have no unique key — two boats named *Serenity* is normal, not a data error.

Idempotency is load-bearing in `04_occupancy.sql`: re-inserting an identical row
would be rejected by the exclusion constraint, since a period always overlaps itself.

**Self-verifying checks.** To prove a constraint fires without aborting the seed,
attempt the violation inside a subtransaction and catch it:

```sql
begin
  insert into ... ;   -- expected to fail
  raise exception 'CHECK FAILED: ... was accepted';
exception
  when exclusion_violation then
    raise notice 'check passed: ... was rejected';
end;
```

**Timestamps in seeds** are local wall-clock converted through the marina's own
zone — `timestamp '2026-09-01 00:00' at time zone m.timezone`. This is what F1's
`marina.timezone` column is for: "September 1st, midnight" means midnight *at the
marina*, and the conversion handles DST without anyone tracking EDT vs EST.

## TypeScript

- **Parse `numeric` at the row boundary.** node-pg returns `numeric` as a *string*
  (it is arbitrary-precision; float64 would silently lose digits). Left unparsed,
  `maxLengthFt >= minLengthFt` becomes string comparison and `'9.00' >= '10.00'`
  is `true`. Boat dimensions are well inside float64's exact range, so `Number()`
  in the row mapper is safe and necessary.
- **Round to 2dp when comparing against `numeric(6,2)`.** `14 * 1.1` is
  `15.400000000000002`; comparing that to a 2dp column can reject an exact match.

## Adding a feature — checklist

1. New migration `db/migrations/00N_<name>.sql`; additive only.
2. Tenant-scoped table? `marina_id` column, composite FKs, `unique (marina_id, id)`
   if anything will reference it.
3. Timestamps + `set_updated_at()` trigger.
4. Index every FK column not already covered by an existing index.
5. Closed set of values → enum. Rule about a row → check constraint. Rule *across*
   rows → `EXCLUDE`.
6. Seed file `db/seed/0N_<name>.sql`, idempotent, with a self-verifying check for
   any new guarantee.
7. Touching `occupancy_status`? Update both the `EXCLUDE` predicate and
   `findAvailableSlips`.
8. `npm run db:migrate && npm run db:seed && node dist/index.js`.

---

# First pass — as built

## F1 — Marina tenancy foundation

`marina`: `id`, `name`, `timezone` (IANA), timestamps. Plus `src/db.ts` (`pg.Pool`
from `DATABASE_URL`), `src/migrate.ts` (ledger-tracked migrations, untracked
idempotent seeds), and the shared `set_updated_at()` trigger function.

A check constraint validates the IANA zone at write time — an unknown zone
rejected here rather than reaching occupancy periods, where a wrong zone silently
shifts every arrival and departure by hours.

## F2 — Slip registry

Schema fixes folded in from the scratch schema:

- `amplification` → `shore_power_amps` (read as a typo for *amperage*), and split
  into **amps + volts**. One decimal cannot express "slip has 30A, boat needs 50A."
  A 50A/250V boat on a 30A/125V pedestal is a fire risk, not a rounding difference.
  `0/0` means no shore power, which keeps the F6 comparison a plain `>=`.
- `length`/`beam` → `max_length_ft`/`max_beam_ft`. Capacity vs actual, self-documenting.
- `draft` → `water_depth_ft`. Compared as `vessel.draft_ft <= slip.water_depth_ft`.
- Added `status` — the scratch schema had no way to take a slip out of service.
- Added `dock` — a 45ft side-tie and a 45ft finger slip are not interchangeable.

## F3 — Client & vessel registry

`client` has **no login** — per `docs/basic.txt:41`, customers do not authenticate.
Accounts and sessions are F13.

Email is deliberately **not unique**: spouses and co-owners routinely share an
address, and a hard rule would block a legitimate second record. Duplicate
detection belongs in the front-desk UI, not the constraint layer.

## F4 — Occupancy ledger

Replaces `Schedules` **and** `Client_Schedules`, absorbing leases and closures.
`Client_Schedules` is dropped because a reservation has exactly one billable
client — a column, not an N:N join.

Requires `create extension if not exists btree_gist;`. GiST indexes ranges
natively but has no default operator class for `bigint`, and the exclusion
constraint needs both in one index. **This is the usual first-run failure.**

## F5 — Slip fit rule

`requiredClearance(vessel)` in `src/slips.ts` returns margin-adjusted minimum slip
dimensions, which F6 binds as its dimensional filter.

Length and beam are percentages because risk scales with the boat; beam gets the
larger percentage because clearance is consumed from both sides at once by fenders
and finger-pier width. Draft is a fixed buffer because the failure is asymmetric —
too little length clearance is awkward, too little depth grounds the boat — and a
percentage would shrink exactly where it is least affordable.

## F6 — Availability search

`findAvailableSlips(vesselId, period)` composes F5's clearance with F4's ledger.

- `order by max_length_ft asc` is a deliberate allocation policy: hand out the
  smallest slip that works, so large slips stay open for boats with no alternative.
- The `EXCLUDE` constraint's GiST index on `(slip_id, period)` serves the
  `NOT EXISTS` check — confirmed by `EXPLAIN`, no extra index needed.
- `005_slip_capacity_index.sql` covers the dimensional filter. Postgres uses
  `marina_id` (equality) and `max_length_ft` (range) as index bounds; a btree can
  only range-scan one column, so the trailing two are checked in-index instead.

---

# Backlog

None are needed to answer the goal question. Notes are from the review of the
scratch schema, updated with what the build revealed.

| # | Feature | Notes |
|---|---|---|
| F7 | Reservation lifecycle | Status transitions, check-in/check-out. The enum exists in F4; the workflow rules don't. Remember the blocking/freeing split and the two-place coupling above. |
| F8 | Maintenance closures | `kind='maintenance'` already reserved and its null-party rule enforced — needs a reason field and an authoring flow. |
| F9 | Seasonal leases | `kind='seasonal_lease'` reserved — needs renewal and auto-rollover rules. Note `slip_occupancy_period_half_open` forbids unbounded periods, so open-ended leases need a decision. |
| F10 | Waitlist | Front-desk story (`docs/basic.txt:31`) asks for it; the scratch schema has no table. **Now has evidence:** with current margins, *Deep Keel* (9ft draft) matches zero slips in the seed marina. |
| F11 | Rates & tiers | `Schedule_Type_Rates` is keyed per-slip — 200 slips × 3 types = 600 rows, backfilled on every new slip. Should key on a **slip class**, and needs `effective_from`/`effective_to` or changing a rate silently reprices historical invoices. |
| F12 | Invoicing & payments | `Bill(amount)` can't support invoices, deposits, discounts, taxes, payment status. Needs `invoice → invoice_line_item → payment`, total derived from lines, plus a currency column. |
| F13 | Auth: accounts, sessions, claims | `password` + `salt` as separate columns is a hand-rolled-crypto smell — bcrypt/argon2 embed the salt. `Session` has no token, expiry, or timestamps and cannot function as written. `Role/Claim` is global but must be per-marina (dockmaster at Marina A, nothing at Marina B), which needs an `account_marina` membership table. |
| F14 | Tidal depth | F5's `DRAFT_BUFFER_FT` is a static stand-in for real tide data. |

---

# Known placeholders

Things that work but were not decided from domain knowledge:

- **`LENGTH_MARGIN` / `BEAM_MARGIN` / `DRAFT_BUFFER_FT`** (`src/slips.ts`) — 1.10,
  1.15, +2.0ft. Reasonable defaults, not marina operating experience. The draft
  buffer is the consequential one: at +2.0ft, a 9ft-draft vessel needs 11ft of
  water and matches nothing in the seed marina. Revisit before real use.
- **No `.env` in the repo.** `DATABASE_URL` must be supplied; with the
  `docker-compose.yml` defaults it is
  `postgres://marina:marina@localhost:5432/marina`.

---

# Verification

Run from a clean database:

1. `npm run db:migrate` — `001`–`005` apply clean; confirms `btree_gist` is available.
2. `npm run db:seed` — must **succeed**. The self-verifying check in
   `04_occupancy.sql` raises `NOTICE: double-booking check passed`; a *failing*
   seed means the exclusion constraint is broken.
3. Re-run `npm run db:seed` — counts unchanged. Proves idempotency.
4. Double-book by hand: two `confirmed` rows, same slip, overlapping periods →
   rejected. Set the first `cancelled`, retry → succeeds. Proves the partial predicate.
5. Boundary: `[Sep 1, Sep 5)` then `[Sep 5, Sep 8)` on one slip → both succeed.
   Proves half-open bounds. The seed already contains this pair on A-3.
6. Cross-tenant: link a client to another marina's vessel → rejected by the
   composite FK.
7. `npm run build && node dist/index.js` — runs `findAvailableSlips` against seed data.
8. `EXPLAIN ANALYZE` the F6 query — expect `Index Only Scan using
   slip_occupancy_no_double_booking` for the `NOT EXISTS`. **Expect a seq scan on
   `slip`**: at 8 rows that is correct, and `slip_capacity_idx` only wins at volume
   (verify with `set enable_seqscan = off`).
