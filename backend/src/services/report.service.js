'use strict';
/**
 * PESO reports (reports.export). Each report is built from live records at request time and returned as columns + rows,
 * which the API serves as JSON (preview / print) or CSV. Reports with personal data list only what the report needs (name
 * and barangay — no contact details, birth date or address) and say so; every report generated is audit-logged.
 */
const { query } = require('../db/pool');
const { audit } = require('./audit.service');
const analytics = require('./analytics.service');
const skillsGap = require('./skillsGap.service');

const PH_DAY = (col) => `(${col} AT TIME ZONE 'Asia/Manila')::date`;

const OUTCOME_LABELS = { hired: 'Hired', self_employed: 'Self-employed', livelihood_started: 'Livelihood started', training_completed: 'Training completed', other: 'Other' };
const REFERRAL_STATUS = {
  open: 'Open', acknowledged: 'Acknowledged', in_progress: 'In progress', closed_success: 'Successful',
  closed_unsuccessful: 'Not successful', cancelled: 'Cancelled',
};
const REFERRAL_TYPE = { job: 'Job', training: 'Training', livelihood: 'Livelihood', service: 'Service office' };
const ROLE = { employer: 'Employer', training_provider: 'Training provider', peso_officer: 'PESO', super_admin: 'Administrator', barangay_staff: 'Barangay staff', resident: 'Resident' };

const CATALOG = {
  summary: {
    title: 'Period summary',
    description: 'Key counts for the period: residents, jobs, training, livelihood, referrals and outcomes (same figures as Analytics).',
    personalData: false,
  },
  outcomes: {
    title: 'Confirmed outcomes',
    description: 'Each outcome PESO confirmed in the period: type, job or business, employer, resident name and barangay.',
    personalData: true,
  },
  referrals: {
    title: 'Referral log',
    description: 'Referrals made in the period with their current status and result.',
    personalData: true,
  },
  vacancies: {
    title: 'Vacancies by employer',
    description: 'Per verified employer: vacancies published in the period, openings, applications received and hires reported.',
    personalData: false,
  },
  skills_demand: {
    title: 'Skills demand',
    description: 'Skills asked for by open vacancies, residents who have them, and training offered (current, not period-based).',
    personalData: false,
  },
};

const brgyFilter = (params, barangayId, expr) => {
  if (!barangayId) return '';
  params.push(barangayId);
  return ` AND ${expr} = $${params.length}`;
};

async function summary(user, { from, to, barangayId }) {
  const o = await analytics.overview(user, { from, to, barangayId });
  const t = o.threshold;
  const v = (n) => (n === null ? `fewer than ${t} (hidden)` : n);
  const rows = [
    ['Residents', 'Registered residents (live records)', v(o.residents.registered)],
    ['Residents', 'Open to work', v(o.residents.jobseekers)],
    ['Residents', 'New registrations in period', v(o.residents.newInPeriod)],
    ['Residents', 'Demo/test resident records excluded', o.residents.excludedNonLive],
    ['Jobs', 'Open vacancies (now)', o.jobs.openVacancies],
    ['Jobs', 'Openings in open vacancies (now)', o.jobs.openings],
    ['Jobs', 'Verified employers (now)', o.jobs.verifiedEmployers],
    ['Jobs', 'Vacancies published in period', o.jobs.vacanciesPublished],
    ['Jobs', 'Job applications in period', v(o.jobs.applications)],
    ['Jobs', 'Hires reported by employers in period', v(o.jobs.hiresReported)],
    ['Training', 'Open training programmes (now)', o.training.openProgrammes],
    ['Training', 'Training applications in period', v(o.training.applications)],
    ['Training', 'Courses completed in period', v(o.training.completions)],
    ['Livelihood', 'Open livelihood programmes (now, city-wide)', o.livelihood.openProgrammes],
    ['Livelihood', 'Livelihood applications in period', v(o.livelihood.applications)],
    ['Livelihood', 'Assistance received in period', v(o.livelihood.assisted)],
    ['Referrals', 'Referrals made in period', v(o.referrals.created)],
    ['Referrals', 'Active referrals (now)', v(o.referrals.active)],
    ['Referrals', 'Closed successful in period', v(o.referrals.closedSuccess)],
    ['Referrals', 'Closed not successful in period', v(o.referrals.closedUnsuccessful)],
    ['Referrals', 'Success rate', o.referrals.successRate === null ? `not shown (fewer than ${t} closed)` : `${Math.round(o.referrals.successRate * 100)}%`],
    ['Outcomes', 'Confirmed outcomes in period', v(o.outcomes.confirmedTotal)],
    ...o.outcomes.confirmedByType.map((x) => ['Outcomes', `— ${OUTCOME_LABELS[x.key]}`, v(x.count)]),
    ['Outcomes', 'Awaiting PESO review (now)', v(o.outcomes.pendingReview)],
    ...o.residents.byEmploymentStatus.map((x) => ['Residents by situation', x.key.replaceAll('_', ' '), v(x.count)]),
  ];
  return { columns: ['Area', 'Measure', 'Value'], rows };
}

async function outcomes(_user, { from, to, barangayId }) {
  const params = [from, to];
  const { rows } = await query(
    `SELECT ${PH_DAY('eo.confirmed_at')}::text AS confirmed_on, eo.outcome_type, eo.position_title,
            COALESCE(b.trade_name, b.name, eo.employer_name) AS employer, eo.start_date::text AS start_date,
            rp.first_name || ' ' || rp.last_name AS resident, br.name AS barangay, repr.code AS reported_by, ref.reference_no
       FROM employment_outcomes eo
       JOIN resident_profiles rp ON rp.user_id = eo.resident_id
       JOIN users ru ON ru.id = eo.resident_id AND ru.data_origin = 'live'
       LEFT JOIN barangays br ON br.id = rp.barangay_id
       LEFT JOIN businesses b ON b.id = eo.business_id
       JOIN users rep ON rep.id = eo.reported_by JOIN roles repr ON repr.id = rep.role_id
       LEFT JOIN referrals ref ON ref.id = eo.referral_id
      WHERE eo.review_status = 'confirmed' AND ${PH_DAY('eo.confirmed_at')} BETWEEN $1::date AND $2::date
            ${brgyFilter(params, barangayId, 'rp.barangay_id')}
      ORDER BY eo.confirmed_at, rp.last_name`,
    params
  );
  return {
    columns: ['Confirmed on', 'Outcome', 'Job / business', 'Employer', 'Start date', 'Resident', 'Barangay', 'Reported by', 'Referral slip'],
    rows: rows.map((r) => [r.confirmed_on, OUTCOME_LABELS[r.outcome_type], r.position_title, r.employer, r.start_date, r.resident, r.barangay,
      ROLE[r.reported_by] ?? r.reported_by, r.reference_no]),
  };
}

async function referrals(_user, { from, to, barangayId }) {
  const params = [from, to];
  const { rows } = await query(
    `SELECT ${PH_DAY('r.created_at')}::text AS made_on, r.reference_no, r.referral_type,
            COALESCE(v.title, tp.title, lp.title, sl.name, 'Office described on the slip') AS target,
            COALESCE(b.trade_name, b.name, pr.name, pv.name) AS org,
            rp.first_name || ' ' || rp.last_name AS resident, br.name AS barangay, rb.display_name AS referred_by,
            r.status, ${PH_DAY('r.closed_at')}::text AS closed_on, r.outcome_notes
       FROM referrals r
       JOIN resident_profiles rp ON rp.user_id = r.resident_id
       JOIN users ru ON ru.id = r.resident_id AND ru.data_origin = 'live'
       LEFT JOIN barangays br ON br.id = rp.barangay_id
       JOIN users rb ON rb.id = r.referred_by
       LEFT JOIN job_vacancies v ON v.id = r.vacancy_id LEFT JOIN businesses b ON b.id = v.business_id
       LEFT JOIN training_programs tp ON tp.id = r.training_program_id LEFT JOIN training_providers pr ON pr.id = tp.provider_id
       LEFT JOIN livelihood_programs lp ON lp.id = r.livelihood_program_id LEFT JOIN livelihood_providers pv ON pv.id = lp.provider_id
       LEFT JOIN service_locations sl ON sl.id = r.service_location_id
      WHERE ${PH_DAY('r.created_at')} BETWEEN $1::date AND $2::date ${brgyFilter(params, barangayId, 'rp.barangay_id')}
      ORDER BY r.created_at`,
    params
  );
  return {
    columns: ['Made on', 'Slip', 'Type', 'Referred to', 'Employer / provider', 'Resident', 'Barangay', 'Referred by', 'Status', 'Closed on', 'Result'],
    rows: rows.map((r) => [r.made_on, r.reference_no, REFERRAL_TYPE[r.referral_type], r.target, r.org, r.resident, r.barangay, r.referred_by,
      REFERRAL_STATUS[r.status], r.closed_on, r.outcome_notes]),
  };
}

async function vacancies(_user, { from, to, barangayId }) {
  const params = [from, to];
  const { rows } = await query(
    `SELECT COALESCE(b.trade_name, b.name) AS employer, br.name AS barangay,
            count(DISTINCT v.id) FILTER (WHERE ${PH_DAY('v.published_at')} BETWEEN $1::date AND $2::date)::int AS published,
            COALESCE(sum(v.openings) FILTER (WHERE ${PH_DAY('v.published_at')} BETWEEN $1::date AND $2::date), 0)::int AS openings,
            (SELECT count(*) FROM job_applications a JOIN job_vacancies x ON x.id = a.vacancy_id
               JOIN users au ON au.id = a.resident_id AND au.data_origin = 'live'
              WHERE x.business_id = b.id AND x.data_origin = 'live' AND ${PH_DAY('a.submitted_at')} BETWEEN $1::date AND $2::date)::int AS applications,
            (SELECT count(DISTINCT h.application_id) FROM application_status_history h
               JOIN job_applications a ON a.id = h.application_id JOIN job_vacancies x ON x.id = a.vacancy_id
               JOIN users au ON au.id = a.resident_id AND au.data_origin = 'live'
              WHERE x.business_id = b.id AND x.data_origin = 'live' AND h.application_type = 'job' AND h.to_status = 'hired'
                AND ${PH_DAY('h.changed_at')} BETWEEN $1::date AND $2::date)::int AS hires
       FROM businesses b
       LEFT JOIN barangays br ON br.id = b.barangay_id
       LEFT JOIN job_vacancies v ON v.business_id = b.id AND v.data_origin = 'live' AND v.published_at IS NOT NULL
      WHERE b.verification_status = 'verified' AND b.deleted_at IS NULL AND b.data_origin = 'live'
            ${brgyFilter(params, barangayId, 'b.barangay_id')}
      GROUP BY b.id, br.name
      ORDER BY published DESC, employer`,
    params
  );
  return {
    columns: ['Employer', 'Barangay', 'Vacancies published', 'Openings', 'Applications received', 'Hires reported'],
    rows: rows.map((r) => [r.employer, r.barangay, r.published, r.openings, r.applications, r.hires]),
  };
}

async function skillsDemand(user, { barangayId }) {
  const o = await skillsGap.overview(user, { barangayId });
  const t = o.threshold;
  return {
    columns: ['Skill', 'Open vacancies asking for it', 'Required (must-have) in', 'Openings', 'Residents with the skill', 'Training programmes'],
    rows: (o.rows ?? []).map((r) => [r.name, r.vacancies, r.mandatoryVacancies, r.openings,
      r.qualifiedResidents === null ? `fewer than ${t} (hidden)` : r.qualifiedResidents, r.trainingProgrammes]),
  };
}

const BUILDERS = { summary, outcomes, referrals, vacancies, skills_demand: skillsDemand };

async function generate(user, type, params, format, req) {
  const def = CATALOG[type];
  const { columns, rows } = await BUILDERS[type](user, params);
  await audit({ actorId: user.id, action: 'report.generate', entityType: 'report', entityId: type, req,
    details: { format, from: params.from, to: params.to, barangay_id: params.barangayId ?? null, rows: rows.length } });
  let barangayName = null;
  if (params.barangayId) {
    barangayName = (await query('SELECT name FROM barangays WHERE id = $1', [params.barangayId])).rows[0]?.name ?? null;
  }
  return {
    type, title: def.title, description: def.description, personalData: def.personalData,
    period: type === 'skills_demand' ? null : { from: params.from, to: params.to },
    barangay: barangayName,
    generatedAt: new Date().toISOString(),
    generatedBy: (await query('SELECT display_name FROM users WHERE id = $1', [user.id])).rows[0]?.display_name ?? null,
    note: 'Live records only (demo and test records excluded).' + (def.personalData
      ? ' Contains personal data (RA 10173): use only for PESO work, store securely and do not share outside the office.'
      : ''),
    columns, rows,
  };
}

/** CSV with a UTF-8 BOM (so Excel reads accents). Cells that could run as spreadsheet formulas are prefixed with '. */
function toCsv(report) {
  const esc = (v) => {
    if (v === null || v === undefined) return '';
    let s = String(v);
    if (/^[=+\-@\t\r]/.test(s)) s = `'${s}`;
    return /[",\r\n]/.test(s) ? `"${s.replaceAll('"', '""')}"` : s;
  };
  const head = [
    [report.title],
    [report.period ? `Period: ${report.period.from} to ${report.period.to}` : 'Current as of generation'],
    ...(report.barangay ? [[`Barangay: ${report.barangay}`]] : []),
    [`Generated: ${report.generatedAt}${report.generatedBy ? ` by ${report.generatedBy}` : ''}`],
    [report.note],
    [],
  ];
  const lines = [...head, report.columns, ...report.rows].map((r) => r.map(esc).join(','));
  return `﻿${lines.join('\r\n')}\r\n`;
}

const escHtml = (v) => (v === null || v === undefined ? '' : String(v))
  .replaceAll('&', '&amp;').replaceAll('<', '&lt;').replaceAll('>', '&gt;').replaceAll('"', '&quot;').replaceAll("'", '&#39;');

/** Self-contained printable page (no external assets); the table header repeats on every printed page. */
function toHtml(report) {
  const meta = [
    report.period ? `Period: ${report.period.from} to ${report.period.to}` : 'Current as of generation',
    report.barangay ? `Barangay: ${report.barangay}` : 'All barangays',
    `Generated: ${new Date(report.generatedAt).toLocaleString('en-PH', { timeZone: 'Asia/Manila' })}${report.generatedBy ? ` by ${report.generatedBy}` : ''}`,
  ];
  const numeric = report.columns.map((_, i) => report.rows.length > 0 && report.rows.every((r) => r[i] === null || typeof r[i] === 'number'));
  const cell = (v, i) => `<td${numeric[i] ? ' class="n"' : ''}>${escHtml(v)}</td>`;
  return `<!DOCTYPE html>
<html lang="en"><head><meta charset="utf-8"><title>${escHtml(report.title)}</title>
<style>
  body { font: 12px/1.4 Arial, Helvetica, sans-serif; color: #1a1a1a; margin: 24px; }
  h1 { font-size: 18px; margin: 0 0 2px; } .org { font-size: 12px; color: #555; margin: 0 0 8px; }
  .meta { margin: 0 0 4px; color: #333; } .note { border-left: 3px solid #999; padding: 4px 8px; margin: 8px 0 12px; color: #333; }
  table { border-collapse: collapse; width: 100%; } thead { display: table-header-group; } tr { page-break-inside: avoid; }
  th, td { border: 1px solid #bbb; padding: 4px 6px; text-align: left; vertical-align: top; } th { background: #f0f0f0; }
  td.n { text-align: right; font-variant-numeric: tabular-nums; } .empty { color: #555; font-style: italic; }
  .bar { margin-bottom: 12px; } @media print { .bar { display: none; } body { margin: 0; } }
  @page { margin: 14mm; }
</style></head><body>
<div class="bar"><button onclick="window.print()">Print</button></div>
<p class="org">Trabaho ug Asenso · Cabadbaran City Public Employment Service Office</p>
<h1>${escHtml(report.title)}</h1>
${meta.map((m) => `<p class="meta">${escHtml(m)}</p>`).join('')}
<p class="note">${escHtml(report.note)}</p>
${report.rows.length === 0 ? '<p class="empty">No records for this period.</p>' : `<table>
<thead><tr>${report.columns.map((c) => `<th>${escHtml(c)}</th>`).join('')}</tr></thead>
<tbody>
${report.rows.map((r) => `<tr>${r.map(cell).join('')}</tr>`).join('\n')}
</tbody></table>
<p class="meta">${report.rows.length} row${report.rows.length === 1 ? '' : 's'}</p>`}
</body></html>
`;
}

module.exports = { CATALOG, generate, toCsv, toHtml };
