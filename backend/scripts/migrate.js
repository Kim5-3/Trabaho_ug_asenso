'use strict';
/**
 * Applies database/migrations/*.sql in filename order, each in its own transaction.
 * Applied files are recorded (with a checksum) in schema_migrations; a changed checksum
 * of an already-applied file aborts the run, because applied migrations must never be edited.
 *
 * Usage: node scripts/migrate.js            (uses DATABASE_URL, or TEST_DATABASE_URL when NODE_ENV=test)
 */
const fs = require('node:fs');
const path = require('node:path');
const crypto = require('node:crypto');
const { Client } = require('pg');

async function migrate(connectionString, { log = console.log } = {}) {
  const dir = path.resolve(__dirname, '..', '..', 'database', 'migrations');
  const files = fs.readdirSync(dir).filter((f) => f.endsWith('.sql')).sort();
  const client = new Client({ connectionString });
  await client.connect();
  try {
    await client.query(`CREATE TABLE IF NOT EXISTS schema_migrations (
      filename varchar(200) PRIMARY KEY, checksum char(64) NOT NULL, applied_at timestamptz NOT NULL DEFAULT now())`);
    const { rows } = await client.query('SELECT filename, checksum FROM schema_migrations');
    const applied = new Map(rows.map((r) => [r.filename, r.checksum]));

    let count = 0;
    for (const file of files) {
      const sql = fs.readFileSync(path.join(dir, file), 'utf8');
      const checksum = crypto.createHash('sha256').update(sql).digest('hex');
      if (applied.has(file)) {
        if (applied.get(file) !== checksum) {
          throw new Error(`Migration ${file} was modified after being applied. Create a new migration instead.`);
        }
        continue;
      }
      log(`Applying ${file} ...`);
      await client.query('BEGIN');
      try {
        await client.query(sql);
        await client.query('INSERT INTO schema_migrations (filename, checksum) VALUES ($1, $2)', [file, checksum]);
        await client.query('COMMIT');
        count++;
      } catch (err) {
        await client.query('ROLLBACK');
        throw new Error(`Migration ${file} failed: ${err.message}`);
      }
    }
    log(count ? `Applied ${count} migration(s).` : 'Database schema is up to date.');
  } finally {
    await client.end();
  }
}

module.exports = { migrate };

if (require.main === module) {
  const config = require('../src/config');
  migrate(config.databaseUrl).catch((err) => {
    console.error(err.message);
    process.exit(1);
  });
}
