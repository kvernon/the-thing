-- F4 seed — occupancy covering every status branch, plus a self-verifying
-- double-booking check.
--
-- Seeds re-run on every `npm run db:seed`, so each insert must be idempotent.
-- That matters more here than elsewhere: re-inserting an identical row would be
-- rejected by the exclusion constraint (a period always overlaps itself), so
-- the NOT EXISTS guard is load-bearing, not just tidy.
--
-- Local wall-clock times are converted through the marina's own timezone rather
-- than hardcoded with a UTC offset. This is what F1's `marina.timezone` column
-- is for: "September 1st, midnight" means midnight *at the marina*, and the
-- conversion picks up DST without anyone tracking whether the date falls in
-- EDT or EST.

insert into slip_occupancy (
  marina_id, slip_id, vessel_id, client_id, kind, status, period
)
select
  m.id, s.id, ve.id, c.id,
  v.kind::occupancy_kind,
  v.status::occupancy_status,
  tstzrange(
    v.starts_at at time zone m.timezone,
    v.ends_at   at time zone m.timezone,
    '[)'
  )
from marina m
cross join (values
  -- slip,  vessel,        client,                     kind,             status,      from,                             to
  ('B-2', 'Wanderlust',  'Ken Ito',                  'transient',      'confirmed', timestamp '2026-09-01 00:00', timestamp '2026-09-08 00:00'),
  ('A-1', 'Serenity',    'Marisol Ferrer',           'seasonal_lease', 'confirmed', timestamp '2026-06-01 00:00', timestamp '2026-10-01 00:00'),
  -- Maintenance: no vessel, no client. Only `kind = 'maintenance'` may do this.
  ('B-3', null,          null,                       'maintenance',    'confirmed', timestamp '2026-08-01 00:00', timestamp '2026-12-01 00:00'),
  -- Cancelled, so it must NOT block C-1 for these dates. Proves the exclusion
  -- constraint's WHERE predicate is doing its job.
  ('C-1', 'Deep Keel',   'Blue Harbor Charters LLC', 'transient',      'cancelled', timestamp '2026-09-01 00:00', timestamp '2026-09-08 00:00'),
  -- Two back-to-back stays on one slip, sharing the Sept 5 boundary. Both must
  -- succeed. If either the '[)' bounds or the half-open check regress, this
  -- pair starts failing and the seed stops.
  ('A-3', 'Dinghy Days', 'Blue Harbor Charters LLC', 'transient',      'confirmed', timestamp '2026-09-01 00:00', timestamp '2026-09-05 00:00'),
  ('A-3', 'Dinghy Days', 'Blue Harbor Charters LLC', 'transient',      'confirmed', timestamp '2026-09-05 00:00', timestamp '2026-09-08 00:00')
) as v(slip_name, vessel_name, client_name, kind, status, starts_at, ends_at)
join slip s        on s.marina_id  = m.id and s.name  = v.slip_name
left join vessel ve on ve.marina_id = m.id and ve.name = v.vessel_name
left join client c  on c.marina_id  = m.id and c.name  = v.client_name
where m.name = 'Harborview Marina'
  and not exists (
    select 1 from slip_occupancy o
    where o.slip_id = s.id
      and o.period = tstzrange(
        v.starts_at at time zone m.timezone,
        v.ends_at   at time zone m.timezone,
        '[)'
      )
  );

-- Double-booking check.
--
-- The plan called for a deliberate conflict row that the seed proves is
-- rejected. Written as a bare INSERT that would abort `npm run db:seed`, so it
-- is inverted here: the attempt is made inside a subtransaction, and the seed
-- succeeds only when the constraint rejects it. A silent pass now means the
-- guarantee holds; a *failed seed* means the guarantee is broken.
do $$
declare
  v_marina bigint;
  v_slip   bigint;
  v_vessel bigint;
  v_client bigint;
  v_period tstzrange;
begin
  select m.id, s.id, ve.id, c.id,
         tstzrange(
           timestamp '2026-09-03 00:00' at time zone m.timezone,
           timestamp '2026-09-05 00:00' at time zone m.timezone,
           '[)'
         )
    into v_marina, v_slip, v_vessel, v_client, v_period
  from marina m
  join slip s    on s.marina_id  = m.id and s.name  = 'B-2'
  join vessel ve on ve.marina_id = m.id and ve.name = 'Serenity'
  join client c  on c.marina_id  = m.id and c.name  = 'Marisol Ferrer'
  where m.name = 'Harborview Marina';

  begin
    -- Overlaps the confirmed Wanderlust stay on B-2, and is only a 'pending'
    -- hold — so this also proves that holds block rather than merely record.
    insert into slip_occupancy (
      marina_id, slip_id, vessel_id, client_id, kind, status, period
    )
    values (v_marina, v_slip, v_vessel, v_client, 'hold', 'pending', v_period);

    raise exception
      'double-booking check FAILED: an overlapping pending hold on slip B-2 was accepted. slip_occupancy_no_double_booking is not working.';
  exception
    when exclusion_violation then
      raise notice 'double-booking check passed: overlapping pending hold on B-2 was rejected';
  end;
end;
$$;
