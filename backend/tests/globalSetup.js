'use strict';
// Prepares the dedicated test database (TEST_DATABASE_URL) before any test file runs.
module.exports = async () => {
  process.env.NODE_ENV = 'test';
  const config = require('../src/config');
  const { migrate } = require('../scripts/migrate');
  const { seed } = require('../scripts/seed');
  const quiet = () => {};
  await migrate(config.databaseUrl, { log: quiet });
  await seed(config.databaseUrl, { log: quiet });
};
