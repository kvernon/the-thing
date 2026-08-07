-- F6 — Availability search: supporting index
--
-- Covers the dimensional filter in findAvailableSlips(). Postgres uses
-- marina_id (equality) and max_length_ft (range) as actual index bounds; the
-- trailing two columns cannot narrow the scan further, since a btree can only
-- range-scan on one column. They still earn their place by being checked
-- in-index, so non-matching slips are rejected without a heap fetch.
--
-- No index is added for the NOT EXISTS check against slip_occupancy: the
-- exclusion constraint in 004 already created a GiST index on
-- (slip_id, period), which is exactly the lookup that subquery performs.
create index slip_capacity_idx
  on slip (marina_id, max_length_ft, max_beam_ft, water_depth_ft);
