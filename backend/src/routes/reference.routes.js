'use strict';
const { Router } = require('express');
const { query } = require('../db/pool');

// Public, read-only reference data used by registration and search forms.
const router = Router();

router.get('/barangays', async (_req, res) => {
  const { rows } = await query(
    `SELECT id, name, city, province, psgc_code, reference_verified,
            CASE WHEN centroid IS NULL THEN NULL
                 ELSE json_build_object('lat', ST_Y(centroid::geometry), 'lng', ST_X(centroid::geometry)) END AS centroid
       FROM barangays WHERE is_active
      ORDER BY city, (substring(name from '^Poblacion (\\d+)$'))::int NULLS FIRST, name`
  );
  res.json({ data: rows });
});

router.get('/education-levels', async (_req, res) => {
  const { rows } = await query('SELECT id, code, name, rank FROM education_levels ORDER BY rank');
  res.json({ data: rows });
});

router.get('/job-categories', async (_req, res) => {
  const { rows } = await query('SELECT id, name FROM job_categories WHERE is_active ORDER BY name');
  res.json({ data: rows });
});

router.get('/program-categories', async (req, res) => {
  const domain = req.query.domain === 'livelihood' ? 'livelihood' : req.query.domain === 'training' ? 'training' : null;
  const { rows } = await query(
    `SELECT id, domain, name FROM program_categories WHERE is_active AND ($1::text IS NULL OR domain = $1) ORDER BY domain, name`,
    [domain]
  );
  res.json({ data: rows });
});

router.get('/skills', async (_req, res) => {
  const { rows } = await query(
    `SELECT s.id, s.name, sc.name AS category FROM skills s
       LEFT JOIN skill_categories sc ON sc.id = s.category_id
      WHERE s.is_active ORDER BY sc.name NULLS LAST, s.name`
  );
  res.json({ data: rows });
});

router.get('/privacy-notice', async (_req, res) => {
  const { rows } = await query(`SELECT value FROM system_settings WHERE key = 'privacy.notice_version'`);
  res.json({ version: rows[0]?.value ?? 'unversioned' });
});

module.exports = router;
