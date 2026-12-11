'use strict';
const { Router } = require('express');
const { query } = require('../db/pool');

const router = Router();

/** Liveness + database round-trip check. Reports PostGIS availability and applied migrations. */
router.get('/', async (_req, res) => {
  const started = Date.now();
  try {
    const { rows } = await query(
      `SELECT now() AS db_time,
              (SELECT extversion FROM pg_extension WHERE extname = 'postgis') AS postgis_version,
              (SELECT count(*)::int FROM schema_migrations) AS migrations_applied`
    );
    res.json({
      status: 'ok',
      api: 'trabaho-ug-asenso',
      database: { connected: true, latencyMs: Date.now() - started, ...rows[0] },
    });
  } catch (err) {
    res.status(503).json({ status: 'degraded', database: { connected: false, error: err.code || 'UNAVAILABLE' } });
  }
});

module.exports = router;
