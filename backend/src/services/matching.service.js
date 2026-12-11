'use strict';
const crypto = require('node:crypto');
const { query, withTransaction } = require('../db/pool');
const { audit } = require('./audit.service');
const { PUBLIC_VISIBLE } = require('./vacancy.service');
const { staffBarangayScope } = require('./resident.service');
const { phDate } = require('../utils/dates');
const { notFound, unprocessable } = require('../utils/errors');
const engine = require('./matching/engine');

/** Only the top results of a run are stored (enough for evaluation; avoids unbounded growth). */
const MAX_STORED_RESULTS = 50;
const MAX_CANDIDATES = 50;

// ---------------------------------------------------------------- settings

async function getSettings() {
  const { rows } = await query(
    `SELECT key, value, updated_at FROM system_settings WHERE key IN ('matching.weights', 'matching.min_score_to_recommend')`
  );
  const byKey = Object.fromEntries(rows.map((r) => [r.key, r]));
  let weights;
  try {
    weights = engine.normaliseWeights(byKey['matching.weights']?.value);
  } catch {
    weights = { ...engine.DEFAULT_WEIGHTS }; // a broken stored value never breaks matching; the admin page shows the defaults
  }
  const rawMin = Number(byKey['matching.min_score_to_recommend']?.value);
  return {
    weights,
    minScore: Number.isFinite(rawMin) && rawMin >= 0 && rawMin <= 1 ? rawMin : 0.3,
    algorithm: 'weighted',
    version: engine.ENGINE_VERSION,
    updatedAt: byKey['matching.weights']?.updated_at ?? null,
  };
}

async function updateSettings(user, { weights, minScore }, req) {
  let w;
  try {
    w = engine.normaliseWeights(weights);
  } catch (e) {
    throw unprocessable(e.message);
  }
  const before = await getSettings();
  await withTransaction(async (client) => {
    await client.query(
      `INSERT INTO system_settings (key, value, updated_by, updated_at) VALUES ('matching.weights', $1, $2, now())
       ON CONFLICT (key) DO UPDATE SET value = EXCLUDED.value, updated_by = EXCLUDED.updated_by, updated_at = now()`,
      [JSON.stringify(w), user.id]
    );
    await client.query(
      `INSERT INTO system_settings (key, value, updated_by, updated_at) VALUES ('matching.min_score_to_recommend', $1, $2, now())
       ON CONFLICT (key) DO UPDATE SET value = EXCLUDED.value, updated_by = EXCLUDED.updated_by, updated_at = now()`,
      [JSON.stringify(minScore), user.id]
    );
    await audit({
      actorId: user.id, action: 'matching.settings_update', entityType: 'system_settings', entityId: 'matching',
      details: { before: { weights: before.weights, minScore: before.minScore }, after: { weights: w, minScore } }, req,
    }, client);
  });
  return getSettings();
}

// ---------------------------------------------------------------- loading features

const RESIDENT_FEATURES = `
  SELECT rp.user_id, rp.first_name, rp.last_name, rp.barangay_id, bg.name AS barangay_name, bg.city AS municipality,
         rp.employment_status, rp.preferred_location, rp.expected_salary_min, rp.work_arrangement, rp.preferred_employment_types,
         GREATEST(el.rank, (SELECT max(el2.rank) FROM educational_background eb JOIN education_levels el2 ON el2.id = eb.education_level_id
                             WHERE eb.resident_id = rp.user_id AND eb.is_completed)) AS education_rank,
         COALESCE((SELECT json_agg(json_build_object('skill_id', rs.skill_id, 'proficiency', rs.proficiency))
                     FROM resident_skills rs WHERE rs.resident_id = rp.user_id), '[]') AS skills,
         COALESCE((SELECT json_agg(json_build_object('category_id', we.category_id, 'start_date', we.start_date,
                                                      'end_date', we.end_date, 'is_current', we.is_current))
                     FROM work_experiences we WHERE we.resident_id = rp.user_id), '[]') AS experiences,
         COALESCE((SELECT array_agg(pc.category_id) FROM resident_preferred_categories pc WHERE pc.resident_id = rp.user_id), '{}') AS preferred_category_ids
    FROM resident_profiles rp
    JOIN users u ON u.id = rp.user_id
    LEFT JOIN barangays bg ON bg.id = rp.barangay_id
    LEFT JOIN education_levels el ON el.id = rp.education_level_id`;

function toResidentFeatures(r) {
  return {
    id: r.user_id,
    barangayId: r.barangay_id,
    municipality: r.municipality || 'Cabadbaran City',
    educationRank: r.education_rank,
    skills: new Map(r.skills.map((s) => [s.skill_id, { proficiency: s.proficiency }])),
    experiences: r.experiences.map((x) => ({ categoryId: x.category_id, startDate: x.start_date, endDate: x.end_date, isCurrent: x.is_current })),
    preferredCategoryIds: r.preferred_category_ids,
    preferredEmploymentTypes: r.preferred_employment_types,
    workArrangement: r.work_arrangement,
    preferredLocation: r.preferred_location,
    expectedSalaryMin: r.expected_salary_min,
  };
}

const VACANCY_FEATURES = `
  SELECT v.id, v.title, v.category_id, jc.name AS category_name, v.employment_type, v.work_arrangement,
         v.salary_min, v.salary_max, v.salary_period, v.application_deadline, v.openings,
         v.barangay_id, bg.name AS barangay_name, v.municipality,
         v.min_experience_months, v.experience_mandatory, v.education_mandatory,
         el.rank AS min_education_rank, el.name AS min_education_name,
         b.name AS business_name, b.trade_name AS business_trade_name,
         COALESCE((SELECT json_agg(json_build_object('skill_id', s.id, 'name', s.name, 'is_mandatory', vs.is_mandatory,
                                                      'min_proficiency', vs.min_proficiency) ORDER BY vs.is_mandatory DESC, s.name)
                     FROM job_vacancy_skills vs JOIN skills s ON s.id = vs.skill_id WHERE vs.vacancy_id = v.id), '[]') AS skills
    FROM job_vacancies v
    JOIN businesses b ON b.id = v.business_id
    JOIN job_categories jc ON jc.id = v.category_id
    LEFT JOIN barangays bg ON bg.id = v.barangay_id
    LEFT JOIN education_levels el ON el.id = v.min_education_level_id`;

function toVacancyFeatures(v) {
  return {
    id: v.id,
    categoryId: v.category_id,
    minEducationRank: v.min_education_rank,
    minEducationName: v.min_education_name,
    educationMandatory: v.education_mandatory,
    minExperienceMonths: v.min_experience_months,
    experienceMandatory: v.experience_mandatory,
    skills: v.skills.map((s) => ({ skillId: s.skill_id, name: s.name, isMandatory: s.is_mandatory, minProficiency: s.min_proficiency })),
    barangayId: v.barangay_id,
    barangayName: v.barangay_name,
    municipality: v.municipality,
    workArrangement: v.work_arrangement,
    employmentType: v.employment_type,
    salaryMin: v.salary_min,
    salaryMax: v.salary_max,
    salaryPeriod: v.salary_period,
  };
}

/** Public-safe vacancy summary returned alongside a match. */
const vacancySummary = (v) => ({
  id: v.id, title: v.title, business_name: v.business_name, business_trade_name: v.business_trade_name,
  category_id: v.category_id, category_name: v.category_name, employment_type: v.employment_type, work_arrangement: v.work_arrangement,
  salary_min: v.salary_min, salary_max: v.salary_max, salary_period: v.salary_period,
  barangay_name: v.barangay_name, municipality: v.municipality, application_deadline: v.application_deadline, openings: v.openings,
});

async function loadOwnResident(userId) {
  const { rows } = await query(`${RESIDENT_FEATURES} WHERE rp.user_id = $1`, [userId]);
  if (!rows.length) throw notFound('Resident profile not found');
  return toResidentFeatures(rows[0]);
}

/** What the resident could add to improve matching (shown as hints, not as a score penalty explanation). */
function profileHints(r) {
  const hints = [];
  if (!r.skills.size) hints.push('Add your skills — they count the most in matching.');
  if (r.educationRank == null) hints.push('Add your highest education.');
  if (!r.experiences.length) hints.push('Add work experience, including informal or part-time work.');
  if (!r.preferredCategoryIds.length && !r.preferredEmploymentTypes.length) hints.push('Add the kinds of jobs you prefer.');
  return hints;
}

// ---------------------------------------------------------------- resident recommendations

/**
 * Score every open public vacancy the resident has not applied to, store the run, and return ranked results
 * at or above the configured minimum score. Identical consecutive runs are not stored twice.
 */
async function recommendForResident(userId, { limit = 20 } = {}) {
  const settings = await getSettings();
  const resident = await loadOwnResident(userId);
  const { rows: vacancies } = await query(
    `${VACANCY_FEATURES}
      WHERE ${PUBLIC_VISIBLE}
        AND NOT EXISTS (SELECT 1 FROM job_applications a WHERE a.vacancy_id = v.id AND a.resident_id = $1 AND a.status <> 'withdrawn')`,
    [userId]
  );
  const today = new Date(phDate(0));
  const scored = vacancies
    .map((v) => ({ v, m: engine.matchOne(resident, toVacancyFeatures(v), settings.weights, today) }))
    .filter(({ m }) => m.score >= settings.minScore)
    .sort((a, b) => engine.compareMatches(a.m, b.m));

  const stored = scored.slice(0, MAX_STORED_RESULTS);
  const resultHash = crypto.createHash('sha256')
    .update(JSON.stringify([settings.weights, settings.minScore, engine.ENGINE_VERSION, stored.map(({ v, m }) => [v.id, m.score, m.meetsMandatory])]))
    .digest('hex');

  const recommendationId = await withTransaction(async (client) => {
    const { rows: last } = await client.query(
      `SELECT id, parameters->>'resultHash' AS hash FROM recommendations
        WHERE resident_id = $1 AND algorithm = 'weighted' ORDER BY created_at DESC LIMIT 1`,
      [userId]
    );
    if (last[0]?.hash === resultHash) return last[0].id;
    const { rows } = await client.query(
      `INSERT INTO recommendations (resident_id, algorithm, algorithm_version, parameters, candidate_count)
       VALUES ($1, 'weighted', $2, $3, $4) RETURNING id`,
      [userId, engine.ENGINE_VERSION, { weights: settings.weights, minScore: settings.minScore, resultHash }, vacancies.length]
    );
    const id = rows[0].id;
    for (const [i, { v, m }] of stored.entries()) {
      await client.query(
        `INSERT INTO matching_results (recommendation_id, vacancy_id, rank, score, skills_score, education_score, experience_score,
                                       location_score, preference_score, explanation, meets_mandatory)
         VALUES ($1, $2, $3, $4, $5, $6, $7, $8, $9, $10, $11)`,
        [id, v.id, i + 1, m.score, m.components.skills, m.components.education, m.components.experience,
          m.components.location, m.components.preference, m.explanation, m.meetsMandatory]
      );
    }
    return id;
  });

  return {
    recommendationId,
    algorithm: 'weighted',
    version: engine.ENGINE_VERSION,
    weights: settings.weights,
    minScore: settings.minScore,
    openVacancies: vacancies.length,
    totalMatches: scored.length,
    hints: profileHints(resident),
    results: scored.slice(0, limit).map(({ v, m }) => ({ vacancy: vacancySummary(v), ...m })),
  };
}

/** "How do I match this job?" for one public vacancy (not stored). */
async function matchVacancyForResident(userId, vacancyId) {
  const settings = await getSettings();
  const resident = await loadOwnResident(userId);
  const { rows } = await query(`${VACANCY_FEATURES} WHERE v.id = $1 AND ${PUBLIC_VISIBLE}`, [vacancyId]);
  if (!rows.length) throw notFound('Vacancy not found');
  const m = engine.matchOne(resident, toVacancyFeatures(rows[0]), settings.weights, new Date(phDate(0)));
  return { vacancyId, weights: settings.weights, minScore: settings.minScore, version: engine.ENGINE_VERSION, hints: profileHints(resident), ...m };
}

// ---------------------------------------------------------------- staff: matching residents for a vacancy

/**
 * PESO / barangay personnel: residents who are open to work and fit an open vacancy, to support referrals.
 * Barangay personnel only see residents of their assigned barangays. Returns minimal fields; every view is audit-logged.
 * Employers never get this list.
 */
async function candidatesForVacancy(user, vacancyId, req) {
  const settings = await getSettings();
  const { rows: vrows } = await query(`${VACANCY_FEATURES} WHERE v.id = $1 AND ${PUBLIC_VISIBLE}`, [vacancyId]);
  if (!vrows.length) throw notFound('Vacancy not found or not open');
  const vacancy = toVacancyFeatures(vrows[0]);

  const scope = await staffBarangayScope(user);
  const params = [vacancyId];
  let scopeSql = '';
  if (scope !== null) {
    params.push(scope);
    scopeSql = `AND rp.barangay_id = ANY($${params.length}::int[])`;
  }
  const { rows } = await query(
    `SELECT * FROM (${RESIDENT_FEATURES}
       WHERE u.deleted_at IS NULL AND u.status = 'active' AND rp.open_to_work ${scopeSql}) r,
       LATERAL (SELECT EXISTS (SELECT 1 FROM job_applications a WHERE a.vacancy_id = $1 AND a.resident_id = r.user_id
                                AND a.status <> 'withdrawn') AS has_applied) x`,
    params
  );
  const today = new Date(phDate(0));
  const scored = rows
    .map((r) => ({ r, m: engine.matchOne(toResidentFeatures(r), vacancy, settings.weights, today) }))
    .filter(({ m }) => m.score >= settings.minScore)
    .sort((a, b) => engine.compareMatches(a.m, b.m))
    .slice(0, MAX_CANDIDATES);

  await audit({
    actorId: user.id, action: 'matching.candidates_view', entityType: 'job_vacancy', entityId: vacancyId,
    details: { residentsScored: rows.length, shown: scored.length, scoped: scope !== null }, req,
  });

  return {
    vacancy: vacancySummary(vrows[0]),
    weights: settings.weights,
    minScore: settings.minScore,
    version: engine.ENGINE_VERSION,
    residentsConsidered: rows.length,
    data: scored.map(({ r, m }) => ({
      resident_id: r.user_id,
      first_name: r.first_name,
      last_name: r.last_name,
      barangay_name: r.barangay_name,
      employment_status: r.employment_status,
      has_applied: r.has_applied,
      score: m.score,
      components: m.components,
      meetsMandatory: m.meetsMandatory,
      explanation: {
        matchedSkills: m.explanation.matchedSkills,
        partialSkills: m.explanation.partialSkills,
        missingSkills: m.explanation.missingSkills,
        unmetMandatory: m.explanation.unmetMandatory,
      },
    })),
  };
}

// ---------------------------------------------------------------- experimental KNN comparison (admin)

const knnClient = require('./matching/knn.client');

const knnStatus = () => knnClient.status();

/** Pseudonymous ML features: opaque key + ids/levels only. */
function toKnnResident(key, r) {
  return {
    key,
    skills: r.skills.map((s) => ({ skillId: s.skill_id, level: s.proficiency })),
    educationRank: r.education_rank,
    categoryIds: [...new Set([...r.preferred_category_ids, ...r.experiences.map((x) => x.category_id).filter((c) => c != null)])],
    employmentTypes: r.preferred_employment_types,
    workArrangement: r.work_arrangement,
  };
}
const toKnnVacancy = (key, v) => ({
  key,
  skills: v.skills.map((s) => ({ skillId: s.skill_id, level: s.min_proficiency, mandatory: s.is_mandatory })),
  educationRank: v.min_education_rank,
  categoryId: v.category_id,
  employmentType: v.employment_type,
  workArrangement: v.work_arrangement,
});

const mean = (xs) => (xs.length ? xs.reduce((a, b) => a + b, 0) / xs.length : null);
const r4 = (x) => (x == null ? null : Math.round(x * 10000) / 10000);

/**
 * Compare the weighted engine with the experimental KNN over all active residents and open vacancies.
 * Returns aggregate metrics only — no per-resident data leaves this function. Audit-logged.
 */
async function evaluateMethods(user, { k }, req) {
  const settings = await getSettings();
  const { rows: vacancies } = await query(`${VACANCY_FEATURES} WHERE ${PUBLIC_VISIBLE}`);
  const { rows: residents } = await query(`${RESIDENT_FEATURES} WHERE u.deleted_at IS NULL AND u.status = 'active'`);
  const { rows: outcomeRows } = await query(`SELECT count(*)::int AS n FROM employment_outcomes WHERE outcome_type = 'hired' AND review_status = 'confirmed'`);
  const base = {
    k, openVacancies: vacancies.length, residents: residents.length, hiringOutcomesRecorded: outcomeRows[0].n,
    weightedVersion: engine.ENGINE_VERSION,
  };
  if (!vacancies.length || !residents.length) {
    return { ...base, evaluated: 0, note: 'Nothing to compare yet: there must be at least one open vacancy and one resident.' };
  }

  const vKeys = vacancies.map((_, i) => `v${i}`);
  const started = Date.now();
  const knn = await knnClient.recommend({
    k,
    vacancies: vacancies.map((v, i) => toKnnVacancy(vKeys[i], v)),
    residents: residents.map((r, i) => toKnnResident(`r${i}`, r)),
  });
  const knnMs = Date.now() - started;

  const today = new Date(phDate(0));
  const vFeatures = vacancies.map(toVacancyFeatures);
  const kEff = Math.min(k, vacancies.length);
  const overlap = [], top1 = [], wTopScore = [], kTopScore = [], wMandatory = [], kMandatory = [], similarity = [];
  residents.forEach((r, i) => {
    const neighbours = knn.results[`r${i}`];
    if (!neighbours) return; // skipped by the KNN for lack of profile signal
    const rf = toResidentFeatures(r);
    const matches = vFeatures.map((vf, j) => ({ j, ...engine.matchOne(rf, vf, settings.weights, today) }));
    const weightedTop = [...matches].sort(engine.compareMatches).slice(0, kEff);
    const knnTop = neighbours.map((n) => matches[vKeys.indexOf(n.vacancyKey)]);
    const wSet = new Set(weightedTop.map((m) => m.j));
    overlap.push(knnTop.filter((m) => wSet.has(m.j)).length / kEff);
    top1.push(knnTop[0].j === weightedTop[0].j ? 1 : 0);
    wTopScore.push(mean(weightedTop.map((m) => m.score)));
    kTopScore.push(mean(knnTop.map((m) => m.score)));
    wMandatory.push(mean(weightedTop.map((m) => (m.meetsMandatory ? 1 : 0))));
    kMandatory.push(mean(knnTop.map((m) => (m.meetsMandatory ? 1 : 0))));
    similarity.push(mean(neighbours.map((n) => n.similarity)));
  });

  const result = {
    ...base,
    knnAlgorithm: knn.algorithm,
    knnVersion: knn.version,
    knnFeatureCount: knn.featureCount,
    knnLatencyMs: knnMs,
    evaluated: overlap.length,
    skippedInsufficientProfile: knn.skipped.length,
    metrics: {
      overlapAtK: r4(mean(overlap)),
      top1Agreement: r4(mean(top1)),
      meanWeightedScoreOfWeightedTopK: r4(mean(wTopScore)),
      meanWeightedScoreOfKnnTopK: r4(mean(kTopScore)),
      mandatoryMetRateWeightedTopK: r4(mean(wMandatory)),
      mandatoryMetRateKnnTopK: r4(mean(kMandatory)),
      meanKnnSimilarity: r4(mean(similarity)),
    },
    note: [
      overlap.length < 30 ? 'Fewer than 30 residents were compared — too few to draw conclusions.' : null,
      base.hiringOutcomesRecorded === 0 ? 'No confirmed hiring outcomes yet, so neither method can be checked against real hires.' : null,
      'Agreement only shows how similar the two methods are, not which one is better.',
    ].filter(Boolean).join(' '),
  };
  await audit({
    actorId: user.id, action: 'matching.evaluate', entityType: 'matching', entityId: 'knn-comparison',
    details: { k, evaluated: result.evaluated, metrics: result.metrics }, req,
  });
  return result;
}

module.exports = {
  getSettings, updateSettings, recommendForResident, matchVacancyForResident, candidatesForVacancy, knnStatus, evaluateMethods,
  // shared with the skills-gap service
  RESIDENT_FEATURES, VACANCY_FEATURES, toResidentFeatures, toVacancyFeatures, vacancySummary, loadOwnResident, profileHints,
};
