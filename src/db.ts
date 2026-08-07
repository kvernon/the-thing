import { Pool } from 'pg'

const connectionString = process.env.DATABASE_URL

if (!connectionString) {
  throw new Error(
    'DATABASE_URL is not set.\n' +
      'Start the local database with `npm run db:up`, then put the connection\n' +
      'string in a .env file at the repo root. With the docker-compose defaults\n' +
      'the user, password, and database name are all "marina" on localhost:5432.',
  )
}

export const pool = new Pool({ connectionString })
