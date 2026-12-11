'use strict';
const { Router } = require('express');
const { query } = require('../db/pool');
const { PUBLIC_VISIBLE: VACANCY_VISIBLE } = require('../services/vacancy.service');
const { PUBLIC_VISIBLE: TRAINING_VISIBLE } = require('../services/trainingProgram.service');
const { PUBLIC_VISIBLE: LIVELIHOOD_VISIBLE } = require('../services/livelihood.service');

const router = Router();

/**
 * Home-page figures for signed-out visitors: counts only, the same listings a signed-in account can browse.
 * No titles, names, places or anything about residents.
 */
router.get('/summary', async (_req, res) => {
  const { rows } = await query(`SELECT
      (SELECT count(*) FROM job_vacancies v JOIN businesses b ON b.id = v.business_id WHERE ${VACANCY_VISIBLE})::int AS vacancies,
      (SELECT COALESCE(sum(v.openings), 0) FROM job_vacancies v JOIN businesses b ON b.id = v.business_id WHERE ${VACANCY_VISIBLE})::int AS openings,
      (SELECT count(*) FROM training_programs tp JOIN training_providers pr ON pr.id = tp.provider_id WHERE ${TRAINING_VISIBLE})::int AS training_programs,
      (SELECT count(*) FROM livelihood_programs lp JOIN livelihood_providers pv ON pv.id = lp.provider_id WHERE ${LIVELIHOOD_VISIBLE})::int AS livelihood_programs,
      (SELECT count(*) FROM barangays WHERE is_active)::int AS barangays`);
  res.json(rows[0]);
});

module.exports = router;
