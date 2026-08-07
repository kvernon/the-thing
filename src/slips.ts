/**
 * F5 — Slip fit rule
 *
 * Turns a vessel's raw measurements into the minimum slip that may accept it.
 * F6's availability query binds the result directly as its dimensional filter,
 * so whatever this function returns *is* the marina's safety policy.
 */

import { pool } from './db'

// Postgres `numeric` arrives over the wire as a string — node-pg does not parse
// it to a JS number, because numeric is arbitrary-precision and float64 would
// silently lose digits. Boat dimensions are far inside float64's exact range,
// so parsing here is safe; the rows below are the parsed shape, not the raw one.
export type Vessel = {
  id: number
  marinaId: number
  name: string
  lengthFt: number
  beamFt: number
  draftFt: number
  shorePowerAmps: number
  shorePowerVolts: number
}

export type Slip = {
  id: number
  marinaId: number
  name: string
  dock: string
  maxLengthFt: number
  maxBeamFt: number
  waterDepthFt: number
  shorePowerAmps: number
  shorePowerVolts: number
  status: 'active' | 'out_of_service'
}

/**
 * The minimum slip capacity a vessel may be assigned to, after safety margin.
 * A slip qualifies when max_length_ft >= minLengthFt, max_beam_ft >= minBeamFt,
 * and water_depth_ft >= minWaterDepthFt.
 */
export type Clearance = {
  minLengthFt: number
  minBeamFt: number
  minWaterDepthFt: number
}

/**
 * PLACEHOLDER SAFETY POLICY — chosen as a reasonable default, not from marina
 * operating experience. Override these three numbers before this goes near a
 * real dock.
 *
 * Length and beam are percentages because the risk scales with the boat: a 10%
 * gap is about a fender's width on a 30-footer and about two on a 60-footer,
 * which is roughly how handling difficulty scales too. Beam gets the larger
 * percentage because the clearance is consumed from both sides at once by
 * fenders and finger-pier width, while length is only consumed fore and aft.
 *
 * Draft is a fixed buffer, not a percentage, because the failure is asymmetric:
 * too little length clearance is awkward, too little depth grounds the boat.
 * A percentage would also shrink exactly where it is least affordable — 10% of
 * a 3ft draft is 4 inches, which is inside normal tidal swing. F14 replaces
 * this constant with real tide data.
 */
const LENGTH_MARGIN = 1.1
const BEAM_MARGIN = 1.15
const DRAFT_BUFFER_FT = 2.0

// The slip columns are numeric(6,2). Rounding here keeps float64 artifacts
// (14 * 1.1 === 15.400000000000002) from rejecting an exact-match slip.
const round2 = (value: number): number => Math.round(value * 100) / 100

/**
 * Decide the margin-adjusted minimum slip dimensions for a vessel.
 */
export function requiredClearance(vessel: Vessel): Clearance {
  return {
    minLengthFt: round2(vessel.lengthFt * LENGTH_MARGIN),
    minBeamFt: round2(vessel.beamFt * BEAM_MARGIN),
    minWaterDepthFt: round2(vessel.draftFt + DRAFT_BUFFER_FT),
  }
}

/**
 * F6 — Availability search
 *
 * The goal sentence (docs/basic.txt:3), end to end: given a vessel, find the
 * slips that can accommodate it over a date range.
 */
export type Period = { start: Date; end: Date }

export async function loadVessel(vesselId: number): Promise<Vessel> {
  const { rows } = await pool.query(
    `select id, marina_id, name, length_ft, beam_ft, draft_ft,
            shore_power_amps, shore_power_volts
       from vessel
      where id = $1`,
    [vesselId],
  )

  const row = rows[0]
  if (!row) throw new Error(`no vessel with id ${vesselId}`)

  return {
    id: row.id,
    marinaId: row.marina_id,
    name: row.name,
    lengthFt: Number(row.length_ft),
    beamFt: Number(row.beam_ft),
    draftFt: Number(row.draft_ft),
    shorePowerAmps: row.shore_power_amps,
    shorePowerVolts: row.shore_power_volts,
  }
}

export async function findAvailableSlips(
  vesselId: number,
  period: Period,
): Promise<Slip[]> {
  const vessel = await loadVessel(vesselId)
  const clearance = requiredClearance(vessel)

  const { rows } = await pool.query(
    `select s.id, s.marina_id, s.name, s.dock,
            s.max_length_ft, s.max_beam_ft, s.water_depth_ft,
            s.shore_power_amps, s.shore_power_volts, s.status
       from slip s
      where s.marina_id = $1
        and s.status = 'active'
        and s.max_length_ft     >= $2
        and s.max_beam_ft       >= $3
        and s.water_depth_ft    >= $4
        and s.shore_power_amps  >= $5
        and s.shore_power_volts >= $6
        and not exists (
          select 1
            from slip_occupancy o
           where o.slip_id = s.id
             -- Same three statuses as the exclusion constraint's predicate.
             -- If these two lists ever drift apart, the search will offer a
             -- slip that the constraint then refuses to book.
             and o.status in ('pending', 'confirmed', 'checked_in')
             and o.period && tstzrange($7::timestamptz, $8::timestamptz, '[)')
        )
      -- Allocation policy: hand out the smallest slip that works, so large
      -- slips stay open for the boats that have no alternative.
      order by s.max_length_ft asc, s.name asc`,
    [
      vessel.marinaId,
      clearance.minLengthFt,
      clearance.minBeamFt,
      clearance.minWaterDepthFt,
      vessel.shorePowerAmps,
      vessel.shorePowerVolts,
      period.start,
      period.end,
    ],
  )

  return rows.map((row) => ({
    id: row.id,
    marinaId: row.marina_id,
    name: row.name,
    dock: row.dock,
    maxLengthFt: Number(row.max_length_ft),
    maxBeamFt: Number(row.max_beam_ft),
    waterDepthFt: Number(row.water_depth_ft),
    shorePowerAmps: row.shore_power_amps,
    shorePowerVolts: row.shore_power_volts,
    status: row.status,
  }))
}
