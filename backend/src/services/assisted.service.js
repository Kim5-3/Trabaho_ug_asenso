'use strict';
/**
 * Staff-assisted resident registration (permission resident.assist_encode: barangay personnel for their assigned
 * barangays, PESO city-wide).
 *
 * A resident without a phone, e-mail or internet can be registered by staff on their behalf. Such an account is
 * "staff-managed": it has no usable password (password_hash = '!assisted'), nobody can sign in to it, and staff in
 * scope may keep its profile up to date. Consent to the privacy notice is still required: staff record how it was
 * obtained (in person or on the signed paper form), and the notice version in force is stored with it.
 *
 * When the resident later gets an e-mail address, staff "give online access": the address is set and a one-time
 * link lets the resident choose their own password. From then on the resident manages the profile and staff can no
 * longer edit it (the normal staff view stays read-only).
 */
const crypto = require('node:crypto');
const { query, withTransaction } = require('../db/pool');
const { audit } = require('./audit.service');
const { sendMail } = require('./mailer.service');
const { issueSetupLink } = require('./admin.service');
const svc = require('./resident.service');
const { AppError, notFound, forbidden, conflict } = require('../utils/errors');

const MANAGED_HASH = '!assisted';
const placeholderEmail = () => `assisted-${crypto.randomUUID()}@no-email.invalid`;

async function assertBarangayInScope(actor, barangayId) {
  const scope = await svc.staffBarangayScope(actor);
  if (scope && !scope.includes(barangayId)) {
    throw forbidden('You can only register or move residents within your assigned barangays');
  }
}

async function mailSetupLink(email, displayName, link, hours) {
  const r = await sendMail({
    to: email,
    subject: 'Your Trabaho ug Asenso account',
    text: `Hello ${displayName},\n\nYour resident profile on Trabaho ug Asenso was registered with the help of `
      + `barangay or PESO staff. Choose your own password with this link (valid ${hours} hours):\n${link}\n\n`
      + 'After that you can sign in, apply to jobs and training, and update your profile yourself.\n',
  });
  return r.status;
}

/** Live, same-barangay residents with the same name (and birth date, when both are known). */
async function findPossibleDuplicates(client, { firstName, lastName, birthDate, barangayId }) {
  const { rows } = await client.query(
    `SELECT rp.user_id AS id, rp.first_name, rp.last_name, rp.birth_date
       FROM resident_profiles rp JOIN users u ON u.id = rp.user_id AND u.deleted_at IS NULL
      WHERE rp.barangay_id = $1 AND lower(rp.first_name) = lower($2) AND lower(rp.last_name) = lower($3)
        AND ($4::date IS NULL OR rp.birth_date IS NULL OR rp.birth_date = $4::date)
      LIMIT 5`,
    [barangayId, firstName, lastName, birthDate ?? null]
  );
  return rows;
}

async function registerAssisted(actor, input, req) {
  await assertBarangayInScope(actor, input.barangayId);
  const out = await withTransaction(async (client) => {
    if (input.email) {
      const exists = await client.query('SELECT 1 FROM users WHERE email = $1', [input.email]);
      if (exists.rowCount) throw conflict('An account with this e-mail already exists. The resident may already be registered.');
    }
    if (!input.allowDuplicate) {
      const dups = await findPossibleDuplicates(client, input);
      if (dups.length) {
        throw new AppError(409, 'POSSIBLE_DUPLICATE',
          'A resident with the same name is already registered in this barangay. Check that it is not the same person.',
          { matches: dups });
      }
    }
    const { rows: [notice] } = await client.query(`SELECT value FROM system_settings WHERE key = 'privacy.notice_version'`);
    const noticeVersion = String(notice?.value ?? 'unversioned'); // jsonb string, same as GET /api/reference/privacy-notice
    const displayName = `${input.firstName} ${input.lastName}`.trim();
    const { rows: [user] } = await client.query(
      `INSERT INTO users (email, phone, password_hash, role_id, display_name, status,
                          privacy_consent_at, privacy_consent_version, privacy_consent_method)
       VALUES ($1, $2, $3, (SELECT id FROM roles WHERE code = 'resident'), $4, 'active', now(), $5, $6)
       RETURNING id, email, display_name`,
      [input.email || placeholderEmail(), input.phone || null, MANAGED_HASH, displayName, noticeVersion, input.consentMethod]
    );
    await client.query(
      `INSERT INTO resident_profiles (user_id, first_name, middle_name, last_name, suffix, birth_date, sex,
                                      barangay_id, street_address, employment_status, assisted_by_user_id)
       VALUES ($1, $2, $3, $4, $5, $6, $7, $8, $9, $10, $11)`,
      [user.id, input.firstName, input.middleName ?? null, input.lastName, input.suffix ?? null, input.birthDate ?? null,
        input.sex ?? null, input.barangayId, input.streetAddress ?? null, input.employmentStatus, actor.id]
    );
    const setup = input.email ? await issueSetupLink(client, user, { purpose: 'setup' }) : null;
    await audit({ actorId: actor.id, action: 'resident.assisted_register', entityType: 'resident', entityId: user.id, req,
      details: { barangay_id: input.barangayId, consent_method: input.consentMethod, notice_version: noticeVersion,
        with_email: Boolean(input.email), duplicate_confirmed: Boolean(input.allowDuplicate) } }, client);
    return { user, setup };
  });
  const result = { id: out.user.id };
  if (out.setup) {
    result.setupLink = out.setup.link;
    result.expiresInHours = out.setup.expiresInHours;
    result.emailStatus = await mailSetupLink(out.user.email, out.user.display_name, out.setup.link, out.setup.expiresInHours);
  }
  return result;
}

/** The resident must exist, be in the actor's scope, and still be staff-managed. */
async function assertManaged(actor, residentId) {
  const { rows: [r] } = await query(
    `SELECT rp.barangay_id, u.password_hash = $2 AS managed
       FROM resident_profiles rp JOIN users u ON u.id = rp.user_id AND u.deleted_at IS NULL
      WHERE rp.user_id = $1`,
    [residentId, MANAGED_HASH]
  );
  if (!r) throw notFound('Resident not found');
  const scope = await svc.staffBarangayScope(actor);
  if (scope && !scope.includes(r.barangay_id)) throw notFound('Resident not found');
  if (!r.managed) throw forbidden('This resident manages their own profile online. Staff cannot change it.');
  return r;
}

const auditEdit = (actor, residentId, section, req) =>
  audit({ actorId: actor.id, action: 'resident.assisted_update', entityType: 'resident', entityId: residentId, details: { section }, req });

/** Runs one profile change on a staff-managed resident and records it. */
async function editManaged(actor, residentId, section, req, change) {
  await assertManaged(actor, residentId);
  const result = await change();
  await auditEdit(actor, residentId, section, req);
  return result;
}

async function updateManagedProfile(actor, residentId, data, req) {
  return editManaged(actor, residentId, 'basics', req, async () => {
    await assertBarangayInScope(actor, data.barangayId);
    return svc.updateProfile(residentId, data);
  });
}

async function giveOnlineAccess(actor, residentId, { email }, req) {
  await assertManaged(actor, residentId);
  const out = await withTransaction(async (client) => {
    const taken = await client.query('SELECT 1 FROM users WHERE email = $1 AND id <> $2', [email, residentId]);
    if (taken.rowCount) throw conflict('Another account already uses this e-mail address');
    const { rows: [user] } = await client.query(
      `UPDATE users SET email = $2, email_verified_at = NULL WHERE id = $1 AND password_hash = $3 RETURNING id, email, display_name`,
      [residentId, email, MANAGED_HASH]
    );
    if (!user) throw conflict('This resident already has online access');
    const setup = await issueSetupLink(client, user, { purpose: 'setup' });
    await audit({ actorId: actor.id, action: 'resident.online_access', entityType: 'resident', entityId: residentId, req }, client);
    return { user, setup };
  });
  const emailStatus = await mailSetupLink(out.user.email, out.user.display_name, out.setup.link, out.setup.expiresInHours);
  return { setupLink: out.setup.link, expiresInHours: out.setup.expiresInHours, emailStatus };
}

// ---------------------------------------------------------------- livelihood applications for staff-managed residents
// Residents without online access cannot apply themselves: staff who keep their profile apply for them, keep the
// application's documents up to date and can withdraw it. PESO's assessment notes are never included here.

const livelihood = require('./livelihoodApplication.service');

async function managedApplication(actor, residentId, appId) {
  await assertManaged(actor, residentId);
  const a = await livelihood.loadApplication(appId, { officer: false });
  if (!a || a.resident_id !== residentId) throw notFound('Application not found');
  return a;
}

async function listManagedLivelihood(actor, residentId, query) {
  await assertManaged(actor, residentId);
  return livelihood.listMine(residentId, query);
}

async function applyManagedLivelihood(actor, residentId, { programId, businessIdea }, req) {
  await assertManaged(actor, residentId);
  const id = await withTransaction(async (client) => {
    const appId = await livelihood.createApplication(client, { residentId, actorId: actor.id, programId, businessIdea, assisted: true });
    await audit({ actorId: actor.id, action: 'livelihood.apply_assisted', entityType: 'livelihood_application', entityId: appId, req,
      details: { resident_id: residentId, program_id: programId } }, client);
    return appId;
  });
  return managedApplication(actor, residentId, id);
}

const getManagedLivelihood = (actor, residentId, appId) => managedApplication(actor, residentId, appId);

async function withdrawManagedLivelihood(actor, residentId, appId, req) {
  await managedApplication(actor, residentId, appId);
  await livelihood.withdrawFor(residentId, actor.id, appId, 'Withdrawn by staff for the resident');
  await audit({ actorId: actor.id, action: 'livelihood.withdraw_assisted', entityType: 'livelihood_application', entityId: appId, req,
    details: { resident_id: residentId } });
  return managedApplication(actor, residentId, appId);
}

async function addManagedLivelihoodDocument(actor, residentId, appId, data, req) {
  await managedApplication(actor, residentId, appId);
  await livelihood.addDocumentFor(residentId, actor, appId, data, req);
  return managedApplication(actor, residentId, appId);
}

async function removeManagedLivelihoodDocument(actor, residentId, appId, docId, req) {
  await managedApplication(actor, residentId, appId);
  await livelihood.removeDocumentFor(residentId, actor, appId, docId, req);
  return managedApplication(actor, residentId, appId);
}

module.exports = {
  MANAGED_HASH, registerAssisted, assertManaged, editManaged, updateManagedProfile, giveOnlineAccess,
  listManagedLivelihood, applyManagedLivelihood, getManagedLivelihood, withdrawManagedLivelihood,
  addManagedLivelihoodDocument, removeManagedLivelihoodDocument,
};
