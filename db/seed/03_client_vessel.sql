-- F3 seed — clients, their boats, and one deliberately co-owned vessel.
-- Seeds re-run on every `npm run db:seed`, so each insert must be idempotent.
--
-- `client` and `vessel` have no unique business key (see 003_client_vessel.sql
-- for why), so idempotency here is a NOT EXISTS anti-join rather than
-- ON CONFLICT. That is a property of the seed, not a constraint on the tables.

insert into client (marina_id, name, email, phone, address)
select m.id, v.name, v.email, v.phone, v.address
from marina m
cross join (values
  ('Marisol Ferrer',           'marisol@example.com', '+1-555-0100', '12 Wharf St, Newport, RI'),
  ('Ken Ito',                  'ken.ito@example.com', '+1-555-0111', '88 Bay Rd, Newport, RI'),
  ('Blue Harbor Charters LLC', 'ops@example.com',     '+1-555-0122', '1 Commercial Pier, Newport, RI')
) as v(name, email, phone, address)
where m.name = 'Harborview Marina'
  and not exists (
    select 1 from client c where c.marina_id = m.id and c.name = v.name
  );

insert into vessel (
  marina_id, name, length_ft, beam_ft, draft_ft, shore_power_amps, shore_power_volts
)
select m.id, v.name, v.length_ft, v.beam_ft, v.draft_ft, v.amps, v.volts
from marina m
cross join (values
  -- name,          len,   beam,  draft, amps, volts
  ('Serenity',       32.00, 11.00,  4.00,  30, 125),  -- fits the A dock
  ('Wanderlust',     44.00, 14.50,  6.00,  50, 250),  -- needs 50A, so A dock is out
  ('Deep Keel',      38.00, 13.00,  9.00,  50, 250),  -- draft excludes everything but C-1 / T-1
  ('Dinghy Days',    14.00,  6.00,  1.50,   0,   0)   -- no power draw, fits anywhere
) as v(name, length_ft, beam_ft, draft_ft, amps, volts)
where m.name = 'Harborview Marina'
  and not exists (
    select 1 from vessel s where s.marina_id = m.id and s.name = v.name
  );

-- Wanderlust is co-owned: two ownership rows, exactly one flagged primary.
-- This is the case the M2M table exists for, and the case the partial unique
-- index has to survive.
insert into client_vessel (marina_id, client_id, vessel_id, is_primary)
select c.marina_id, c.id, s.id, v.is_primary
from (values
  ('Marisol Ferrer',           'Serenity',    true),
  ('Ken Ito',                  'Wanderlust',  true),
  ('Marisol Ferrer',           'Wanderlust',  false),
  ('Blue Harbor Charters LLC', 'Deep Keel',   true),
  ('Blue Harbor Charters LLC', 'Dinghy Days', true)
) as v(client_name, vessel_name, is_primary)
join client c on c.name = v.client_name
join vessel s on s.name = v.vessel_name and s.marina_id = c.marina_id
on conflict (client_id, vessel_id) do nothing;
