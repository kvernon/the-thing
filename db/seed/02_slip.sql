-- F2 seed — a small marina with deliberately uneven inventory.
-- Seeds re-run on every `npm run db:seed`, so each insert must be idempotent.
--
-- The spread is chosen so F6's availability query has something to exclude:
-- shallow docks reject deep-draft boats, 30A pedestals reject 50A boats, D-1
-- has no shore power at all, and B-3 is out of service.

insert into slip (
  marina_id, name, dock,
  max_length_ft, max_beam_ft, water_depth_ft,
  shore_power_amps, shore_power_volts, status
)
select
  m.id, v.name, v.dock,
  v.max_length_ft, v.max_beam_ft, v.water_depth_ft,
  v.shore_power_amps, v.shore_power_volts, v.status::slip_status
from marina m
cross join (values
  -- name,  dock,        len,   beam,  depth, amps, volts, status
  ('A-1',   'A',         30.00, 12.00,  5.00,  30,  125, 'active'),
  ('A-2',   'A',         30.00, 12.00,  5.00,  30,  125, 'active'),
  ('A-3',   'A',         36.00, 13.00,  6.00,  30,  125, 'active'),
  ('B-1',   'B',         40.00, 14.00,  6.50,  50,  250, 'active'),
  ('B-2',   'B',         45.00, 15.00,  7.00,  50,  250, 'active'),
  ('B-3',   'B',         50.00, 16.00,  8.00,  50,  250, 'out_of_service'),
  ('C-1',   'C',         60.00, 18.00, 10.00, 100,  250, 'active'),
  ('T-1',   'T side-tie',80.00, 22.00, 12.00,   0,    0, 'active')
) as v(
  name, dock,
  max_length_ft, max_beam_ft, water_depth_ft,
  shore_power_amps, shore_power_volts, status
)
where m.name = 'Harborview Marina'
on conflict (marina_id, name) do nothing;
