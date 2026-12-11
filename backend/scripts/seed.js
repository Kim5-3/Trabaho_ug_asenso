'use strict';
/**
 * Runs the idempotent reference seeds (database/seeds/0xx_*.sql).
 * Demonstration data lives in database/seeds/demo/ and only runs with --demo;
 * every demo record is stored with data_origin = 'demo'.
 *
 * Usage: node scripts/seed.js [--demo]
 */
const fs = require('node:fs');
const path = require('node:path');
const { Client } = require('pg');

async function seed(connectionString, { demo = false, log = console.log } = {}) {
  const base = path.resolve(__dirname, '..', '..', 'database', 'seeds');
  const dirs = [base, ...(demo ? [path.join(base, 'demo')] : [])];
  const client = new Client({ connectionString });
  await client.connect();
  try {
    for (const dir of dirs) {
      if (!fs.existsSync(dir)) continue;
      for (const file of fs.readdirSync(dir).filter((f) => f.endsWith('.sql')).sort()) {
        log(`Seeding ${path.relative(base, path.join(dir, file))} ...`);
        await client.query('BEGIN');
        try {
          await client.query(fs.readFileSync(path.join(dir, file), 'utf8'));
          await client.query('COMMIT');
        } catch (err) {
          await client.query('ROLLBACK');
          throw new Error(`Seed ${file} failed: ${err.message}`);
        }
      }
    }
    log('Seeding complete.');
  } finally {
    await client.end();
  }
}

module.exports = { seed };

if (require.main === module) {
  const config = require('../src/config');
  seed(config.databaseUrl, { demo: process.argv.includes('--demo') }).catch((err) => {
    console.error(err.message);
    process.exit(1);
  });
}
