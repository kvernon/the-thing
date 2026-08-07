import { readdir, readFile } from 'node:fs/promises'
import path from 'node:path'
import type { PoolClient } from 'pg'
import { pool } from './db'

// Migrations are recorded in a ledger and applied once. Seeds are written to be
// idempotent and re-run every time, so they are not tracked.
const MODES = {
  migrate: { dir: 'db/migrations', track: true },
  seed: { dir: 'db/seed', track: false },
} as const

type Mode = keyof typeof MODES

function parseMode(arg: string | undefined): Mode {
  if (arg === 'migrate' || arg === 'seed') return arg
  throw new Error(`usage: node dist/migrate.js <${Object.keys(MODES).join('|')}>`)
}

// Files are discovered rather than listed, so a new feature can add
// 002_slip.sql without editing package.json.
async function sqlFiles(dir: string): Promise<string[]> {
  const entries = await readdir(dir)
  return entries.filter((name) => name.endsWith('.sql')).sort()
}

async function appliedFiles(client: PoolClient): Promise<Set<string>> {
  const result = await client.query<{ filename: string }>(
    'select filename from schema_migrations',
  )
  return new Set(result.rows.map((row) => row.filename))
}

// Each file runs in its own transaction so a failure leaves the schema and the
// ledger agreeing with each other.
async function runFile(
  client: PoolClient,
  dir: string,
  filename: string,
  track: boolean,
): Promise<void> {
  const sql = await readFile(path.join(dir, filename), 'utf8')

  await client.query('begin')
  try {
    await client.query(sql)
    if (track) {
      await client.query('insert into schema_migrations (filename) values ($1)', [
        filename,
      ])
    }
    await client.query('commit')
  } catch (error) {
    await client.query('rollback')
    throw error
  }
}

async function main(): Promise<void> {
  const mode = parseMode(process.argv[2])
  const { dir, track } = MODES[mode]
  const client = await pool.connect()

  try {
    if (track) {
      await client.query(`
        create table if not exists schema_migrations (
          filename   text primary key,
          applied_at timestamptz not null default now()
        )
      `)
    }

    const applied = track ? await appliedFiles(client) : new Set<string>()
    const pending = (await sqlFiles(dir)).filter((name) => !applied.has(name))

    if (pending.length === 0) {
      console.log(`${mode}: nothing to do`)
      return
    }

    for (const filename of pending) {
      await runFile(client, dir, filename, track)
      console.log(`${mode}: applied ${filename}`)
    }
  } finally {
    client.release()
    await pool.end()
  }
}

main().catch((error: unknown) => {
  console.error(error instanceof Error ? error.message : error)
  process.exit(1)
})
