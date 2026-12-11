'use strict';
/**
 * Skills gap analysis.
 *  - Resident: which skills stand between them and the open vacancies they are interested in, ranked by how many vacancies
 *    each skill would "unlock" (the only strict requirement left), then by demand. Suggests approved open training programmes
 *    that teach the skill (programmes come from Module 7; none are invented).
 *  - Staff: city / barangay demand (open vacancies, openings) vs supply (open-to-work residents with the skill at the lowest
 *    level any vacancy asks for). Resident counts below the small-count threshold are suppressed.
 */
const { query } = require('../db/pool');
const { PUBLIC_VISIBLE, PH_TODAY } = require('./vacancy.service');
const { staffBarangayScope } = require('./resident.service');
const matching = require('./matching.service');
const engine = require('./matching/engine');
const { phDate } = require('../utils/dates');
const { notFound, forbidden } = require('../utils/errors');

const MAX_SKILLS = 25;
const MAX_TRAINING_PER_SKILL = 3;

/** Approved, open programmes of verified providers that teach any of the given skills. */
async function trainingForSkills(skillIds) {
  if (!skillIds.length) return { bySkill: new Map(), counts: new Map() };
  const { rows } = await query(
    `SELECT ps.skill_id, p.id, p.title, tp.name AS provider_name, p.start_date, p.delivery_mode, p.fee, p.application_deadline,
            bg.name AS barangay_name
       FROM training_program_skills ps
       JOIN training_programs p ON p.id = ps.program_id
       JOIN training_providers tp ON tp.id = p.provider_id
       LEFT JOIN barangays bg ON bg.id = p.barangay_id
      WHERE ps.skill_id = ANY($1::int[]) AND p.deleted_at IS NULL AND p.status = 'approved'
        AND p.application_deadline >= ${PH_TODAY} AND tp.verification_status = 'verified' AND tp.deleted_at IS NULL
      ORDER BY p.application_deadline, p.title`,
    [skillIds]
  );
  const bySkill = new Map();
  const counts = new Map(); // full count per skill (suggestion lists are capped)
  for (const r of rows) {
    counts.set(r.skill_id, (counts.get(r.skill_id) || 0) + 1);
    const list = bySkill.get(r.skill_id) || [];
    if (list.length < MAX_TRAINING_PER_SKILL) {
      const { skill_id: _s, ...programme } = r;
      list.push(programme);
    }
    bySkill.set(r.skill_id, list);
  }
  return { bySkill, counts };
}

// ---------------------------------------------------------------- resident

async function residentGap(userId, { vacancyId } = {}) {
  const settings = await matching.getSettings();
  const resident = await matching.loadOwnResident(userId);

  let basis, vacancies;
  if (vacancyId) {
    ({ rows: vacancies } = await query(`${matching.VACANCY_FEATURES} WHERE v.id = $1 AND ${PUBLIC_VISIBLE}`, [vacancyId]));
    if (!vacancies.length) throw notFound('Vacancy not found');
    basis = 'vacancy';
  } else {
    const { rows } = await query(
      `${matching.VACANCY_FEATURES}
        WHERE ${PUBLIC_VISIBLE}
          AND NOT EXISTS (SELECT 1 FROM job_applications a WHERE a.vacancy_id = v.id AND a.resident_id = $1 AND a.status <> 'withdrawn')`,
      [userId]
    );
    const interests = new Set([...resident.preferredCategoryIds, ...resident.experiences.map((x) => x.categoryId).filter((c) => c != null)]);
    const inInterests = rows.filter((v) => interests.has(v.category_id));
    if (inInterests.length) {
      basis = 'interests';
      vacancies = inInterests;
    } else {
      basis = 'all_open';
      vacancies = rows;
    }
  }

  const today = new Date(phDate(0));
  const gaps = new Map(); // skillId → aggregate
  const strengths = new Map();
  let ready = 0, eduAbove = 0, eduBlocking = 0, expMore = 0, expBlocking = 0;

  for (const v of vacancies) {
    const vf = matching.toVacancyFeatures(v);
    const m = engine.matchOne(resident, vf, settings.weights, today);
    if (m.meetsMandatory) ready++;
    if (m.components.education < 1) eduAbove++;
    if (m.explanation.unmetMandatoryKeys.includes('education')) eduBlocking++;
    if (m.components.experience < 1) expMore++;
    if (m.explanation.unmetMandatoryKeys.includes('experience')) expBlocking++;
    const onlyBlocker = !m.meetsMandatory && m.explanation.unmetMandatoryKeys.length === 1 ? m.explanation.unmetMandatoryKeys[0] : null;

    for (const s of vf.skills) {
      const have = resident.skills.get(s.skillId)?.proficiency ?? 0;
      if (have >= s.minProficiency) {
        const st = strengths.get(s.skillId) || { skillId: s.skillId, name: s.name, level: have, demandCount: 0 };
        st.demandCount++;
        strengths.set(s.skillId, st);
        continue;
      }
      const g = gaps.get(s.skillId) || {
        skillId: s.skillId, name: s.name, currentLevel: have || null, suggestedLevel: 0,
        demandCount: 0, mandatoryCount: 0, unlocks: 0, openings: 0,
      };
      g.demandCount++;
      g.openings += v.openings;
      if (s.isMandatory) g.mandatoryCount++;
      g.suggestedLevel = Math.max(g.suggestedLevel, s.minProficiency);
      if (onlyBlocker === `skill:${s.skillId}`) g.unlocks++;
      gaps.set(s.skillId, g);
    }
  }

  const ranked = [...gaps.values()]
    .sort((a, b) => b.unlocks - a.unlocks || b.mandatoryCount - a.mandatoryCount || b.demandCount - a.demandCount || a.name.localeCompare(b.name))
    .slice(0, MAX_SKILLS);
  const { bySkill: training } = await trainingForSkills(ranked.map((g) => g.skillId));
  const { rows: anyTraining } = await query(
    `SELECT EXISTS (SELECT 1 FROM training_programs p WHERE p.deleted_at IS NULL AND p.status = 'approved'
                     AND p.application_deadline >= ${PH_TODAY}) AS any`
  );

  return {
    basis,
    vacancy: basis === 'vacancy' ? matching.vacancySummary(vacancies[0]) : null,
    targetCount: vacancies.length,
    readyCount: ready,
    skills: ranked.map((g) => ({ ...g, training: training.get(g.skillId) || [] })),
    strengths: [...strengths.values()].sort((a, b) => b.demandCount - a.demandCount || a.name.localeCompare(b.name)).slice(0, 8),
    education: { targetsAboveYourLevel: eduAbove, blocking: eduBlocking },
    experience: { targetsNeedingMore: expMore, blocking: expBlocking },
    trainingProgrammesOpen: anyTraining[0].any,
    hints: matching.profileHints(resident),
  };
}

// ---------------------------------------------------------------- staff overview

async function smallCountThreshold() {
  const { rows } = await query(`SELECT value FROM system_settings WHERE key = 'analytics.small_count_threshold'`);
  const n = Number(rows[0]?.value);
  return Number.isInteger(n) && n >= 1 ? n : 5;
}

async function overview(user, { barangayId } = {}) {
  const scope = await staffBarangayScope(user);
  if (barangayId != null && scope !== null && !scope.includes(barangayId)) throw forbidden('That barangay is outside your assigned area');
  const barangays = barangayId != null ? [barangayId] : scope; // null = whole city
  const threshold = await smallCountThreshold();

  if (barangays !== null && !barangays.length) {
    return { barangays: [], threshold, totalJobseekers: 0, openVacancies: 0, rows: [], note: 'You have no assigned barangays yet. Ask an administrator to assign them.' };
  }

  // Demand: skills required by open public vacancies (city-wide; jobs are not limited to the residents' barangay).
  const { rows: demand } = await query(
    `SELECT s.id AS skill_id, s.name, count(DISTINCT v.id)::int AS vacancies,
            count(DISTINCT v.id) FILTER (WHERE vs.is_mandatory)::int AS mandatory_vacancies,
            COALESCE(sum(v.openings), 0)::int AS openings, min(vs.min_proficiency)::int AS min_level
       FROM job_vacancy_skills vs
       JOIN job_vacancies v ON v.id = vs.vacancy_id
       JOIN businesses b ON b.id = v.business_id
       JOIN skills s ON s.id = vs.skill_id
      WHERE ${PUBLIC_VISIBLE}
      GROUP BY s.id, s.name`
  );
  const { rows: vac } = await query(
    `SELECT count(*)::int AS n FROM job_vacancies v JOIN businesses b ON b.id = v.business_id WHERE ${PUBLIC_VISIBLE}`
  );

  const residentFilter = `u.deleted_at IS NULL AND u.status = 'active' AND rp.open_to_work
                          ${barangays !== null ? 'AND rp.barangay_id = ANY($1::int[])' : ''}`;
  const params = barangays !== null ? [barangays] : [];
  const { rows: seekers } = await query(
    `SELECT count(*)::int AS n FROM resident_profiles rp JOIN users u ON u.id = rp.user_id WHERE ${residentFilter}`, params
  );

  // Supply: residents with each demanded skill at or above the lowest level any open vacancy asks for.
  const skillIds = demand.map((d) => d.skill_id);
  const minLevels = demand.map((d) => d.min_level);
  const { rows: supply } = skillIds.length
    ? await query(
        `WITH need AS (SELECT * FROM unnest($${params.length + 1}::int[], $${params.length + 2}::int[]) AS t(skill_id, min_level))
         SELECT n.skill_id, count(rs.resident_id)::int AS qualified
           FROM need n
           LEFT JOIN resident_skills rs ON rs.skill_id = n.skill_id AND rs.proficiency >= n.min_level
                AND rs.resident_id IN (SELECT rp.user_id FROM resident_profiles rp JOIN users u ON u.id = rp.user_id WHERE ${residentFilter})
          GROUP BY n.skill_id`,
        [...params, skillIds, minLevels]
      )
    : { rows: [] };
  const qualifiedBySkill = new Map(supply.map((r) => [r.skill_id, r.qualified]));
  const { counts: trainingCounts } = await trainingForSkills(skillIds);

  const suppress = (n) => (n > 0 && n < threshold ? null : n);
  const rows = demand
    .map((d) => {
      const q = qualifiedBySkill.get(d.skill_id) ?? 0;
      return {
        skillId: d.skill_id,
        name: d.name,
        vacancies: d.vacancies,
        mandatoryVacancies: d.mandatory_vacancies,
        openings: d.openings,
        minLevel: d.min_level,
        qualifiedResidents: suppress(q),
        qualifiedSuppressed: suppress(q) === null,
        trainingProgrammes: trainingCounts.get(d.skill_id) || 0,
        _sort: d.openings - (suppress(q) ?? 0),
      };
    })
    .sort((a, b) => b._sort - a._sort || b.mandatoryVacancies - a.mandatoryVacancies || a.name.localeCompare(b.name))
    .map(({ _sort, ...r }) => r);

  return {
    barangays: barangays ?? 'all',
    threshold,
    totalJobseekers: suppress(seekers[0].n),
    totalJobseekersSuppressed: suppress(seekers[0].n) === null,
    openVacancies: vac[0].n,
    rows,
  };
}

module.exports = { residentGap, overview, smallCountThreshold };
