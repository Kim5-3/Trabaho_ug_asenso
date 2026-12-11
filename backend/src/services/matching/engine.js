'use strict';
/**
 * Explainable weighted matching engine (baseline).
 *
 *   Match = w.skills·Skills + w.education·Education + w.experience·Experience + w.location·Location + w.preference·Preference
 *
 * Pure functions only — no I/O — so every rule is unit-testable. Each component is in [0, 1] and comes with
 * plain-language reasons. Weights are configurable (system_settings `matching.weights`) and are initial values,
 * not proven optimal. Scores support a human decision; they never decide hiring, eligibility or assistance.
 */

const ENGINE_VERSION = 'weighted-1.0';
const COMPONENTS = ['skills', 'education', 'experience', 'location', 'preference'];
const DEFAULT_WEIGHTS = { skills: 0.4, education: 0.2, experience: 0.15, location: 0.15, preference: 0.1 };
const PROFICIENCY = { 1: 'Basic', 2: 'Intermediate', 3: 'Advanced', 4: 'Expert' };
const DAYS_PER_MONTH = 30.4375;
/** Mandatory skills count double towards the skills score; preferred skills count once. */
const MANDATORY_SKILL_WEIGHT = 2;

const round4 = (x) => Math.round(x * 10000) / 10000;
const clamp01 = (x) => Math.max(0, Math.min(1, x));

/** Validate and normalise weights (must be 0–1 each and sum to 1 within 0.001). Throws on invalid input. */
function normaliseWeights(w) {
  const out = {};
  for (const k of COMPONENTS) {
    const v = Number(w?.[k]);
    if (!Number.isFinite(v) || v < 0 || v > 1) throw new Error(`Invalid weight for ${k}`);
    out[k] = v;
  }
  const sum = COMPONENTS.reduce((s, k) => s + out[k], 0);
  if (Math.abs(sum - 1) > 0.001) throw new Error('Weights must add up to 1');
  return out;
}

// ---------------------------------------------------------------- components

function scoreSkills(resident, vacancy) {
  const reqs = vacancy.skills || [];
  const matched = [], partial = [], missing = [];
  if (!reqs.length) {
    return { score: 1, matched, partial, missing, unmet: [], unmetKeys: [], reasons: ['The employer did not list specific skills.'] };
  }
  let earned = 0, total = 0;
  const unmet = [], unmetKeys = [];
  for (const r of reqs) {
    const w = r.isMandatory ? MANDATORY_SKILL_WEIGHT : 1;
    const need = r.minProficiency || 1;
    const have = resident.skills.get(r.skillId)?.proficiency ?? 0;
    const entry = { skillId: r.skillId, name: r.name, mandatory: !!r.isMandatory, required: need, have: have || null };
    total += w;
    if (have >= need) { earned += w; matched.push(entry); }
    else if (have > 0) { earned += w * (have / need); partial.push(entry); }
    else missing.push(entry);
    if (r.isMandatory && have < need) {
      unmet.push(`Skill: ${r.name} (${PROFICIENCY[need]}${need > 1 ? ' or higher' : ''})`);
      unmetKeys.push(`skill:${r.skillId}`);
    }
  }
  const reasons = [`You have ${matched.length} of ${reqs.length} listed skills at the required level.`];
  if (partial.length) reasons.push(`${partial.length} more at a lower level than requested.`);
  return { score: clamp01(earned / total), matched, partial, missing, unmet, unmetKeys, reasons };
}

function scoreEducation(resident, vacancy) {
  if (vacancy.minEducationRank == null) {
    return { score: 1, unmet: [], reasons: ['No minimum education is required.'] };
  }
  const need = vacancy.minEducationRank;
  const have = resident.educationRank;
  const label = vacancy.minEducationName || 'the required level';
  if (have == null) {
    return {
      score: 0,
      unmet: vacancy.educationMandatory ? [`Education: ${label}`] : [],
      reasons: [`Requires ${label}. Add your education to your profile.`],
    };
  }
  const gap = need - have;
  // At or above the requirement: full credit. One level below: half. Two or more below: none.
  const score = gap <= 0 ? 1 : gap === 1 ? 0.5 : 0;
  return {
    score,
    unmet: gap > 0 && vacancy.educationMandatory ? [`Education: ${label}`] : [],
    reasons: [gap <= 0 ? `Meets the education requirement (${label}).` : `Requires ${label}; your recorded education is lower.`],
  };
}

/** Total months covered by date intervals, counting overlapping periods once. */
function monthsCovered(intervals) {
  const sorted = intervals
    .map(({ start, end }) => [start.getTime(), end.getTime()])
    .filter(([s, e]) => e > s)
    .sort((a, b) => a[0] - b[0]);
  let total = 0, curS = null, curE = null;
  for (const [s, e] of sorted) {
    if (curE == null || s > curE) {
      if (curE != null) total += curE - curS;
      curS = s; curE = e;
    } else curE = Math.max(curE, e);
  }
  if (curE != null) total += curE - curS;
  return total / 86400000 / DAYS_PER_MONTH;
}

/**
 * Experience in the vacancy's job category counts in full; experience in other categories counts half
 * (transferable work habits). Informal work is included because residents record it as experience.
 */
function scoreExperience(resident, vacancy, today) {
  const toInterval = (x) => ({ start: new Date(x.startDate), end: x.isCurrent || !x.endDate ? today : new Date(x.endDate) });
  const all = resident.experiences.map(toInterval);
  const same = resident.experiences.filter((x) => x.categoryId === vacancy.categoryId).map(toInterval);
  const totalMonths = monthsCovered(all);
  const sameMonths = monthsCovered(same);
  const relevantMonths = Math.min(totalMonths, sameMonths + 0.5 * (totalMonths - sameMonths));
  const need = vacancy.minExperienceMonths || 0;
  const fmt = (m) => (m >= 12 ? `${(m / 12).toFixed(1).replace(/\.0$/, '')} yr` : `${Math.floor(m)} mo`);
  if (need === 0) {
    return {
      score: 1, unmet: [], totalMonths: round4(totalMonths), relevantMonths: round4(relevantMonths),
      reasons: ['No minimum experience is required.'],
    };
  }
  const score = clamp01(relevantMonths / need);
  return {
    score,
    unmet: vacancy.experienceMandatory && totalMonths < need ? [`Experience: at least ${fmt(need)}`] : [],
    totalMonths: round4(totalMonths),
    relevantMonths: round4(relevantMonths),
    reasons: [`Requires ${fmt(need)}; your relevant experience is about ${fmt(relevantMonths)}.`],
  };
}

/**
 * Administrative-area proximity. Barangay centroids are not yet verified, so distances are not used;
 * this will switch to PostGIS distance once verified centroids exist (Module 9). Resident home locations are never used.
 */
function scoreLocation(resident, vacancy) {
  if (vacancy.workArrangement === 'remote') return { score: 1, reasons: ['Remote work — location does not matter.'] };
  const sameCity = (vacancy.municipality || '').toLowerCase() === (resident.municipality || '').toLowerCase();
  const pref = resident.preferredLocation || 'within_city';
  if (vacancy.barangayId != null && vacancy.barangayId === resident.barangayId) {
    return { score: 1, reasons: ['The workplace is in your barangay.'] };
  }
  if (sameCity) {
    const score = pref === 'own_barangay' ? 0.5 : 0.8;
    return {
      score,
      reasons: [vacancy.barangayName ? `The workplace is in ${vacancy.barangayName}, within your city.` : 'The workplace is within your city.'],
    };
  }
  const score = { own_barangay: 0.1, within_city: 0.2, within_province: 0.5, within_region: 0.5, anywhere: 0.7 }[pref] ?? 0.3;
  return { score, reasons: [`The workplace is in ${vacancy.municipality}, outside your city.`] };
}

/**
 * Fit with the resident's stated preferences. Only preferences the resident actually stated are checked;
 * with none stated the component is neutral (0.5) and the resident is prompted to add preferences.
 */
function scorePreference(resident, vacancy) {
  const checks = [];
  if (resident.preferredCategoryIds.length) {
    const ok = resident.preferredCategoryIds.includes(vacancy.categoryId);
    checks.push({ key: 'category', score: ok ? 1 : 0, note: ok ? 'In a job category you prefer.' : 'Not in your preferred job categories.' });
  }
  if (resident.preferredEmploymentTypes.length) {
    const ok = resident.preferredEmploymentTypes.includes(vacancy.employmentType);
    checks.push({ key: 'employment_type', score: ok ? 1 : 0, note: ok ? 'Matches your preferred employment type.' : 'Not your preferred employment type.' });
  }
  if (resident.workArrangement && resident.workArrangement !== 'any') {
    const s = resident.workArrangement === vacancy.workArrangement ? 1 : vacancy.workArrangement === 'hybrid' || resident.workArrangement === 'hybrid' ? 0.5 : 0;
    checks.push({ key: 'arrangement', score: s, note: s === 1 ? 'Matches your preferred work arrangement.' : 'Different work arrangement than you prefer.' });
  }
  // Salary is compared only for monthly pay, to avoid guessing working days/hours.
  if (resident.expectedSalaryMin != null && vacancy.salaryPeriod === 'monthly' && (vacancy.salaryMax ?? vacancy.salaryMin) != null) {
    const top = vacancy.salaryMax ?? vacancy.salaryMin;
    const s = top >= resident.expectedSalaryMin ? 1 : clamp01(top / resident.expectedSalaryMin);
    checks.push({ key: 'salary', score: s, note: s === 1 ? 'Pay meets your expected salary.' : 'Pay is below your expected salary.' });
  }
  if (!checks.length) {
    return { score: 0.5, checks, reasons: ['Add your job preferences to your profile for better matches.'] };
  }
  return { score: checks.reduce((s, c) => s + c.score, 0) / checks.length, checks, reasons: checks.map((c) => c.note) };
}

// ---------------------------------------------------------------- combined

/**
 * @param resident {barangayId, municipality, educationRank, skills: Map<skillId,{proficiency}>, experiences: [{categoryId,startDate,endDate,isCurrent}],
 *                  preferredCategoryIds, preferredEmploymentTypes, workArrangement, preferredLocation, expectedSalaryMin}
 * @param vacancy  {categoryId, minEducationRank, minEducationName, educationMandatory, minExperienceMonths, experienceMandatory,
 *                  skills: [{skillId,name,isMandatory,minProficiency}], barangayId, barangayName, municipality, workArrangement,
 *                  employmentType, salaryMin, salaryMax, salaryPeriod}
 */
function matchOne(resident, vacancy, weights, today = new Date()) {
  const skills = scoreSkills(resident, vacancy);
  const education = scoreEducation(resident, vacancy);
  const experience = scoreExperience(resident, vacancy, today);
  const location = scoreLocation(resident, vacancy);
  const preference = scorePreference(resident, vacancy);
  const parts = { skills, education, experience, location, preference };
  const components = Object.fromEntries(COMPONENTS.map((k) => [k, round4(parts[k].score)]));
  const score = round4(clamp01(COMPONENTS.reduce((s, k) => s + weights[k] * parts[k].score, 0)));
  const unmetMandatory = [...skills.unmet, ...education.unmet, ...experience.unmet];
  // Machine-readable form of unmetMandatory: 'skill:<id>', 'education', 'experience'.
  const unmetMandatoryKeys = [
    ...skills.unmetKeys,
    ...(education.unmet.length ? ['education'] : []),
    ...(experience.unmet.length ? ['experience'] : []),
  ];
  return {
    score,
    components,
    meetsMandatory: unmetMandatory.length === 0,
    explanation: {
      matchedSkills: skills.matched,
      partialSkills: skills.partial,
      missingSkills: skills.missing,
      unmetMandatory,
      unmetMandatoryKeys,
      experienceMonths: { total: experience.totalMonths, relevant: experience.relevantMonths, required: vacancy.minExperienceMonths || 0 },
      reasons: Object.fromEntries(COMPONENTS.map((k) => [k, parts[k].reasons])),
    },
  };
}

/** Rank: candidates meeting all mandatory requirements first, then by score. */
function compareMatches(a, b) {
  if (a.meetsMandatory !== b.meetsMandatory) return a.meetsMandatory ? -1 : 1;
  return b.score - a.score;
}

module.exports = {
  ENGINE_VERSION, COMPONENTS, DEFAULT_WEIGHTS, MANDATORY_SKILL_WEIGHT,
  normaliseWeights, matchOne, compareMatches, monthsCovered,
  scoreSkills, scoreEducation, scoreExperience, scoreLocation, scorePreference,
};
