'use strict';
/**
 * Analytics for PESO (city-wide) and barangay staff (their assigned barangays). Every figure is counted from the database
 * at request time; nothing is estimated or stored. Only live records count: demo and test records are excluded (and the
 * number of excluded residents is reported).
 *
 * Privacy: figures about residents are suppressed (returned as null) when they fall between 1 and the small-count threshold
 * — always in breakdowns, and for headline figures whenever the view is narrowed to barangays. City-wide headline totals
 * are shown exactly to holders of analytics.view_citywide.
 */
const { query } = require('../db/pool');
const { staffBarangayScope } = require('./resident.service');
const { smallCountThreshold } = require('./skillsGap.service');
const { PUBLIC_VISIBLE: VACANCY_PUBLIC } = require('./vacancy.service');
const { PUBLIC_VISIBLE: TRAINING_PUBLIC } = require('./trainingProgram.service');
const { PUBLIC_VISIBLE: LIVELIHOOD_PUBLIC } = require('./livelihood.service');
const { forbidden } = require('../utils/errors');

const PH_DAY = (col) => `(${col} AT TIME ZONE 'Asia/Manila')::date`;
const EMPLOYMENT_STATUSES = ['unemployed', 'underemployed', 'employed', 'self_employed', 'student', 'out_of_school_youth', 'farmer', 'fisherfolk', 'livelihood_seeker'];

/** Resolves the barangays a request may cover: null = whole city. */
async function resolveScope(user, barangayId) {
  const scope = user.permissions.has('analytics.view_citywide') ? null : await staffBarangayScope(user);
  if (barangayId != null && scope !== null && !scope.includes(barangayId)) throw forbidden('That barangay is outside your assigned area');
  return barangayId != null ? [barangayId] : scope;
}

/**
 * SQL builder sharing one parameter list. `brgy(expr)` limits a query to the scope (or is 'true' city-wide).
 * Residents are live, active accounts.
 */
function builder(barangays) {
  const params = [];
  const p = (v) => {
    params.push(v);
    return `$${params.length}`;
  };
  const scopeParam = barangays === null ? null : p(barangays);
  const brgy = (expr) => (scopeParam ? `${expr} = ANY(${scopeParam}::int[])` : 'true');
  const liveResident = (alias = 'rp', user = 'ru') =>
    `JOIN users ${user} ON ${user}.id = ${alias}.user_id AND ${user}.data_origin = 'live' AND ${user}.deleted_at IS NULL`;
  return { params, p, brgy, liveResident };
}

async function overview(user, { from, to, barangayId }) {
  const barangays = await resolveScope(user, barangayId);
  const threshold = await smallCountThreshold();
  if (barangays !== null && !barangays.length) {
    return { scope: 'barangays', barangays: [], threshold, note: 'You have no assigned barangays yet. Ask an administrator to assign them.' };
  }
  const narrowed = barangays !== null;
  const small = (n) => n > 0 && n < threshold;
  const head = (n) => (narrowed && small(n) ? null : n); // headline resident figures
  const cell = (n) => (small(n) ? null : n); // breakdown cells

  const b = builder(barangays);
  const F = b.p(from);
  const T = b.p(to);
  const inPeriod = (col) => `${PH_DAY(col)} BETWEEN ${F}::date AND ${T}::date`;
  const RES = `FROM resident_profiles rp ${b.liveResident()} WHERE ${b.brgy('rp.barangay_id')}`;

  const sql = `SELECT
    (SELECT count(*) ${RES} AND ru.status = 'active')::int AS residents,
    (SELECT count(*) ${RES} AND ru.status = 'active' AND rp.open_to_work)::int AS jobseekers,
    (SELECT count(*) ${RES} AND ${inPeriod('ru.created_at')})::int AS new_residents,
    (SELECT count(*) FROM resident_profiles rp JOIN users ru ON ru.id = rp.user_id
      WHERE ru.data_origin <> 'live' AND ru.deleted_at IS NULL AND ${b.brgy('rp.barangay_id')})::int AS excluded_non_live,

    (SELECT count(*) FROM job_vacancies v JOIN businesses b ON b.id = v.business_id
      WHERE ${VACANCY_PUBLIC} AND v.data_origin = 'live' AND ${b.brgy('COALESCE(v.barangay_id, b.barangay_id)')})::int AS open_vacancies,
    (SELECT COALESCE(sum(v.openings), 0) FROM job_vacancies v JOIN businesses b ON b.id = v.business_id
      WHERE ${VACANCY_PUBLIC} AND v.data_origin = 'live' AND ${b.brgy('COALESCE(v.barangay_id, b.barangay_id)')})::int AS openings,
    (SELECT count(*) FROM job_vacancies v JOIN businesses b ON b.id = v.business_id
      WHERE v.data_origin = 'live' AND v.published_at IS NOT NULL AND ${inPeriod('v.published_at')}
        AND ${b.brgy('COALESCE(v.barangay_id, b.barangay_id)')})::int AS vacancies_published,
    (SELECT count(*) FROM businesses b WHERE b.verification_status = 'verified' AND b.deleted_at IS NULL AND b.data_origin = 'live'
        AND ${b.brgy('b.barangay_id')})::int AS verified_employers,

    (SELECT count(*) FROM job_applications a JOIN resident_profiles rp ON rp.user_id = a.resident_id ${b.liveResident()}
      WHERE ${b.brgy('rp.barangay_id')} AND ${inPeriod('a.submitted_at')})::int AS job_applications,
    (SELECT count(DISTINCT h.application_id) FROM application_status_history h
       JOIN job_applications a ON a.id = h.application_id JOIN resident_profiles rp ON rp.user_id = a.resident_id ${b.liveResident()}
      WHERE h.application_type = 'job' AND h.to_status = 'hired' AND ${b.brgy('rp.barangay_id')} AND ${inPeriod('h.changed_at')})::int AS hires_reported,

    (SELECT count(*) FROM training_programs tp JOIN training_providers pr ON pr.id = tp.provider_id
      WHERE ${TRAINING_PUBLIC} AND tp.data_origin = 'live' AND ${b.brgy('COALESCE(tp.barangay_id, pr.barangay_id)')})::int AS open_training,
    (SELECT count(*) FROM training_enrollments e JOIN resident_profiles rp ON rp.user_id = e.resident_id ${b.liveResident()}
      WHERE ${b.brgy('rp.barangay_id')} AND ${inPeriod('e.applied_at')})::int AS training_applications,
    (SELECT count(*) FROM training_enrollments e JOIN resident_profiles rp ON rp.user_id = e.resident_id ${b.liveResident()}
      WHERE e.status = 'completed' AND ${b.brgy('rp.barangay_id')} AND e.completed_at BETWEEN ${F}::date AND ${T}::date)::int AS training_completions,

    (SELECT count(*) FROM livelihood_programs lp JOIN livelihood_providers pv ON pv.id = lp.provider_id
      WHERE ${LIVELIHOOD_PUBLIC} AND lp.data_origin = 'live')::int AS open_livelihood,
    (SELECT count(*) FROM livelihood_applications la JOIN resident_profiles rp ON rp.user_id = la.resident_id ${b.liveResident()}
      WHERE ${b.brgy('rp.barangay_id')} AND ${inPeriod('la.submitted_at')})::int AS livelihood_applications,
    (SELECT count(DISTINCT h.application_id) FROM application_status_history h
       JOIN livelihood_applications la ON la.id = h.application_id JOIN resident_profiles rp ON rp.user_id = la.resident_id ${b.liveResident()}
      WHERE h.application_type = 'livelihood' AND h.to_status = 'assistance_received' AND ${b.brgy('rp.barangay_id')}
        AND ${inPeriod('h.changed_at')})::int AS livelihood_assisted,

    (SELECT count(*) FROM referrals r JOIN resident_profiles rp ON rp.user_id = r.resident_id ${b.liveResident()}
      WHERE ${b.brgy('rp.barangay_id')} AND ${inPeriod('r.created_at')})::int AS referrals_created,
    (SELECT count(*) FROM referrals r JOIN resident_profiles rp ON rp.user_id = r.resident_id ${b.liveResident()}
      WHERE ${b.brgy('rp.barangay_id')} AND r.status IN ('open', 'acknowledged', 'in_progress'))::int AS referrals_active,
    (SELECT count(*) FROM referrals r JOIN resident_profiles rp ON rp.user_id = r.resident_id ${b.liveResident()}
      WHERE ${b.brgy('rp.barangay_id')} AND r.status = 'closed_success' AND ${inPeriod('r.closed_at')})::int AS referrals_success,
    (SELECT count(*) FROM referrals r JOIN resident_profiles rp ON rp.user_id = r.resident_id ${b.liveResident()}
      WHERE ${b.brgy('rp.barangay_id')} AND r.status = 'closed_unsuccessful' AND ${inPeriod('r.closed_at')})::int AS referrals_unsuccessful,

    (SELECT count(*) FROM employment_outcomes eo JOIN resident_profiles rp ON rp.user_id = eo.resident_id ${b.liveResident()}
      WHERE ${b.brgy('rp.barangay_id')} AND eo.review_status = 'pending')::int AS outcomes_pending`;
  const { rows } = await query(sql, b.params);
  const r = rows[0];

  // Breakdowns.
  const { rows: byStatus } = await query(
    `SELECT rp.employment_status AS key, count(*)::int AS n ${RES} AND ru.status = 'active' GROUP BY rp.employment_status`,
    b.params.slice(0, barangays === null ? 0 : 1)
  );
  const b2 = builder(barangays);
  const F2 = b2.p(from);
  const T2 = b2.p(to);
  const { rows: byOutcome } = await query(
    `SELECT eo.outcome_type AS key, count(*)::int AS n
       FROM employment_outcomes eo JOIN resident_profiles rp ON rp.user_id = eo.resident_id ${b2.liveResident()}
      WHERE eo.review_status = 'confirmed' AND ${b2.brgy('rp.barangay_id')}
        AND ${PH_DAY('eo.confirmed_at')} BETWEEN ${F2}::date AND ${T2}::date
      GROUP BY eo.outcome_type`,
    b2.params
  );
  const statusMap = new Map(byStatus.map((x) => [x.key, x.n]));
  const outcomeMap = new Map(byOutcome.map((x) => [x.key, x.n]));
  const closed = r.referrals_success + r.referrals_unsuccessful;

  return {
    scope: narrowed ? 'barangays' : 'citywide',
    barangays: barangays ?? 'all',
    period: { from, to },
    threshold,
    residents: {
      registered: head(r.residents),
      jobseekers: head(r.jobseekers),
      newInPeriod: head(r.new_residents),
      byEmploymentStatus: EMPLOYMENT_STATUSES.map((k) => ({ key: k, count: cell(statusMap.get(k) ?? 0) })),
      excludedNonLive: r.excluded_non_live,
    },
    jobs: {
      openVacancies: r.open_vacancies,
      openings: r.openings,
      verifiedEmployers: r.verified_employers,
      vacanciesPublished: r.vacancies_published,
      applications: head(r.job_applications),
      hiresReported: head(r.hires_reported),
    },
    training: { openProgrammes: r.open_training, applications: head(r.training_applications), completions: head(r.training_completions) },
    livelihood: { openProgrammes: r.open_livelihood, applications: head(r.livelihood_applications), assisted: head(r.livelihood_assisted) },
    referrals: {
      created: head(r.referrals_created),
      active: head(r.referrals_active),
      closedSuccess: head(r.referrals_success),
      closedUnsuccessful: head(r.referrals_unsuccessful),
      // A rate over fewer closed referrals than the threshold would say little and could identify people.
      successRate: closed >= threshold ? Math.round((r.referrals_success / closed) * 1000) / 1000 : null,
      closedInPeriod: head(closed),
    },
    outcomes: {
      confirmedByType: ['hired', 'self_employed', 'livelihood_started', 'training_completed', 'other'].map((k) => ({ key: k, count: cell(outcomeMap.get(k) ?? 0) })),
      confirmedTotal: head([...outcomeMap.values()].reduce((a, n) => a + n, 0)),
      pendingReview: head(r.outcomes_pending),
    },
  };
}

/** Monthly counts (Philippine time) for the last `months` months, including the current one. */
async function trends(user, { months, barangayId }) {
  const barangays = await resolveScope(user, barangayId);
  const threshold = await smallCountThreshold();
  if (barangays !== null && !barangays.length) return { scope: 'barangays', barangays: [], threshold, months: [], series: {} };
  const narrowed = barangays !== null;
  const b = builder(barangays);
  const M = b.p(months);
  const monthOf = (col) => `date_trunc('month', ${col} AT TIME ZONE 'Asia/Manila')::date`;
  const residentSeries = (from, col, extra = '') => `(SELECT ${monthOf(col)} AS m, count(*)::int AS n ${from}
      JOIN resident_profiles rp ON rp.user_id = x.resident_id ${b.liveResident()}
     WHERE ${b.brgy('rp.barangay_id')} ${extra} GROUP BY 1)`;
  const { rows } = await query(
    `WITH months AS (
       SELECT generate_series(date_trunc('month', now() AT TIME ZONE 'Asia/Manila')::date - make_interval(months => ${M}::int - 1),
                              date_trunc('month', now() AT TIME ZONE 'Asia/Manila')::date, interval '1 month')::date AS m),
     reg AS (SELECT ${monthOf('ru.created_at')} AS m, count(*)::int AS n FROM resident_profiles rp ${b.liveResident()}
              WHERE ${b.brgy('rp.barangay_id')} GROUP BY 1),
     apps AS ${residentSeries('FROM job_applications x', 'x.submitted_at')},
     hires AS ${residentSeries(`FROM application_status_history h JOIN job_applications x ON x.id = h.application_id`, 'h.changed_at',
       `AND h.application_type = 'job' AND h.to_status = 'hired'`)},
     refs AS ${residentSeries('FROM referrals x', 'x.created_at')},
     outs AS ${residentSeries('FROM employment_outcomes x', 'x.confirmed_at', `AND x.review_status = 'confirmed'`)},
     vacs AS (SELECT ${monthOf('v.published_at')} AS m, count(*)::int AS n FROM job_vacancies v JOIN businesses b ON b.id = v.business_id
               WHERE v.data_origin = 'live' AND v.published_at IS NOT NULL AND ${b.brgy('COALESCE(v.barangay_id, b.barangay_id)')} GROUP BY 1)
     SELECT to_char(months.m, 'YYYY-MM') AS month,
            COALESCE(reg.n, 0) AS registrations, COALESCE(apps.n, 0) AS applications, COALESCE(hires.n, 0) AS hires,
            COALESCE(refs.n, 0) AS referrals, COALESCE(outs.n, 0) AS confirmed_outcomes, COALESCE(vacs.n, 0) AS vacancies_published
       FROM months
       LEFT JOIN reg ON reg.m = months.m LEFT JOIN apps ON apps.m = months.m LEFT JOIN hires ON hires.m = months.m
       LEFT JOIN refs ON refs.m = months.m LEFT JOIN outs ON outs.m = months.m LEFT JOIN vacs ON vacs.m = months.m
      ORDER BY months.m`,
    b.params
  );
  const residentKeys = ['registrations', 'applications', 'hires', 'referrals', 'confirmed_outcomes'];
  const hide = (n) => (narrowed && n > 0 && n < threshold ? null : n);
  const series = {};
  for (const k of [...residentKeys, 'vacancies_published']) {
    series[k] = rows.map((row) => (residentKeys.includes(k) ? hide(row[k]) : row[k]));
  }
  return { scope: narrowed ? 'barangays' : 'citywide', barangays: barangays ?? 'all', threshold, months: rows.map((x) => x.month), series };
}

module.exports = { overview, trends };
