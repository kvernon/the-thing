import { pool } from './db'
import { findAvailableSlips, requiredClearance, loadVessel } from './slips'

// Sept 1-8 2026, midnight to midnight at the marina (America/New_York, EDT).
// The offset is explicit because a bare '2026-09-01' would be read in the
// machine's local zone, which is not necessarily the marina's.
const PERIOD = {
  start: new Date('2026-09-01T00:00:00-04:00'),
  end: new Date('2026-09-08T00:00:00-04:00'),
}

async function main(): Promise<void> {
  const { rows } = await pool.query<{ id: number }>(
    'select id from vessel order by length_ft desc',
  )

  console.log(
    `Availability for ${PERIOD.start.toISOString().slice(0, 10)} -> ` +
      `${PERIOD.end.toISOString().slice(0, 10)}\n`,
  )

  for (const { id } of rows) {
    const vessel = await loadVessel(id)
    const clearance = requiredClearance(vessel)
    const slips = await findAvailableSlips(id, PERIOD)

    console.log(
      `${vessel.name} — ${vessel.lengthFt}' x ${vessel.beamFt}' beam, ` +
        `${vessel.draftFt}' draft, ${vessel.shorePowerAmps}A/${vessel.shorePowerVolts}V`,
    )
    console.log(
      `  needs a slip >= ${clearance.minLengthFt}' x ${clearance.minBeamFt}' ` +
        `with >= ${clearance.minWaterDepthFt}' of water`,
    )
    console.log(
      slips.length === 0
        ? '  no slips available — waitlist candidate (F10)'
        : `  ${slips.length} available: ${slips.map((s) => s.name).join(', ')}`,
    )
    console.log()
  }

  await pool.end()
}

main().catch((error: unknown) => {
  console.error(error instanceof Error ? error.message : error)
  process.exit(1)
})
