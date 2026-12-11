'use strict';
/**
 * One-time local bootstrap, run with PostgreSQL superuser credentials:
 *   - creates the application login role (least privilege, not a superuser)
 *   - creates the main and test databases owned by that role
 *   - installs the postgis and citext extensions (installing PostGIS requires superuser)
 *
 * Usage (PowerShell):
 *   $env:PGSUPERPASS = '<postgres password>'; node scripts/setup-database.js
 * Reads the app role name/password and database names from DATABASE_URL / TEST_DATABASE_URL in backend/.env.
 */
const path = require('node:path');
require('dotenv').config({ path: path.join(__dirname, '..', '.env'), quiet: true });
const { Client } = require('pg');

const superUser = process.env.PGSUPERUSER || 'postgres';
const superPass = process.env.PGSUPERPASS;
const host = process.env.PGHOST || 'localhost';
const port = Number(process.env.PGPORT) || 5432;

const ident = (s) => {
  if (!/^[a-z_][a-z0-9_]*$/.test(s)) throw new Error(`Unsafe identifier: ${s}`);
  return `"${s}"`;
};

async function asSuper(database, fn) {
  const client = new Client({ host, port, user: superUser, password: superPass, database });
  await client.connect();
  try {
    return await fn(client);
  } finally {
    await client.end();
  }
}

async function main() {
  if (!superPass) throw new Error('Set PGSUPERPASS to the PostgreSQL superuser password.');
  const app = new URL(process.env.DATABASE_URL);
  const test = process.env.TEST_DATABASE_URL ? new URL(process.env.TEST_DATABASE_URL) : null;
  const appUser = decodeURIComponent(app.username);
  const appPass = decodeURIComponent(app.password);
  const databases = [app.pathname.slice(1), ...(test ? [test.pathname.slice(1)] : [])];

  await asSuper('postgres', async (c) => {
    const exists = await c.query('SELECT 1 FROM pg_roles WHERE rolname = $1', [appUser]);
    const pwLiteral = (await c.query('SELECT quote_literal($1) AS q', [appPass])).rows[0].q;
    if (exists.rowCount) {
      await c.query(`ALTER ROLE ${ident(appUser)} WITH LOGIN PASSWORD ${pwLiteral}`);
      console.log(`Role ${appUser} exists; password updated.`);
    } else {
      await c.query(`CREATE ROLE ${ident(appUser)} WITH LOGIN NOSUPERUSER NOCREATEDB NOCREATEROLE PASSWORD ${pwLiteral}`);
      console.log(`Created role ${appUser}.`);
    }
    for (const db of databases) {
      const dbExists = await c.query('SELECT 1 FROM pg_database WHERE datname = $1', [db]);
      if (!dbExists.rowCount) {
        await c.query(`CREATE DATABASE ${ident(db)} OWNER ${ident(appUser)} ENCODING 'UTF8'`);
        console.log(`Created database ${db}.`);
      } else {
        console.log(`Database ${db} already exists.`);
      }
    }
  });

  for (const db of databases) {
    await asSuper(db, async (c) => {
      const available = await c.query(`SELECT 1 FROM pg_available_extensions WHERE name = 'postgis'`);
      if (!available.rowCount) {
        throw new Error('PostGIS is not installed on this PostgreSQL server. Install it with Stack Builder → Spatial Extensions, then re-run.');
      }
      await c.query('CREATE EXTENSION IF NOT EXISTS postgis');
      await c.query('CREATE EXTENSION IF NOT EXISTS citext');
      await c.query(`GRANT ALL ON SCHEMA public TO ${ident(appUser)}`);
      const v = await c.query('SELECT postgis_full_version() AS v');
      console.log(`${db}: extensions ready (${v.rows[0].v.split(' ').slice(0, 2).join(' ')}).`);
    });
  }
  console.log('Database bootstrap complete. Next: npm run db:setup');
}

main().catch((err) => {
  console.error(err.message);
  process.exit(1);
});
