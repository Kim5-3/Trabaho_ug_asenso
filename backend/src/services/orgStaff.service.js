'use strict';
/**
 * Staff accounts for organisations (businesses and training providers).
 *
 * The owner invites staff by name and e-mail: a new account with the organisation's role is created and the person
 * chooses their own password with a one-time link. Staff manage the organisation's listings and applicants; only the
 * owner edits the organisation's details and documents and manages staff. Ownership can be handed to a staff member,
 * and passes to the longest-serving staff member if the owner's account is erased.
 */
const { withTransaction } = require('../db/pool');
const { audit } = require('./audit.service');
const { sendMail } = require('./mailer.service');
const { notifyUsers } = require('./notification.service');
const { notFound, forbidden, conflict, unprocessable } = require('../utils/errors');

const MAX_MEMBERS = 20;

const KINDS = {
  business: {
    table: 'businesses', members: 'employer_members', fk: 'business_id', role: 'employer',
    noun: 'business', page: '/app/business', entityType: 'business', missing: 'Business not found',
  },
  training_provider: {
    table: 'training_providers', members: 'provider_members', fk: 'provider_id', role: 'training_provider',
    noun: 'institution', page: '/app/institution', entityType: 'training_provider', missing: 'Training provider not found',
  },
};

async function membership(runner, kind, orgId, userId) {
  const k = KINDS[kind];
  const { rows } = await runner.query(`SELECT is_owner FROM ${k.members} WHERE ${k.fk} = $1 AND user_id = $2`, [orgId, userId]);
  return rows[0] ?? null;
}

/** Throws 404 for non-members and 403 for staff: only the owner may do this. */
async function assertOwner(runner, kind, orgId, userId, what) {
  const m = await membership(runner, kind, orgId, userId);
  if (!m) throw notFound(KINDS[kind].missing);
  if (!m.is_owner) throw forbidden(`Only the owner of this ${KINDS[kind].noun} can ${what}.`);
}

const isMember = async (runner, kind, orgId, userId) => Boolean(await membership(runner, kind, orgId, userId));
const isOwnerMember = async (runner, kind, orgId, userId) => (await membership(runner, kind, orgId, userId))?.is_owner === true;

/** Everyone who acts for the organisation (for notifications). */
async function memberIds(runner, kind, orgId) {
  const k = KINDS[kind];
  return (await runner.query(`SELECT user_id FROM ${k.members} WHERE ${k.fk} = $1`, [orgId])).rows.map((r) => r.user_id);
}

/** Members with account details; `setup_pending` while the person has not chosen a password yet. */
async function listMembers(runner, kind, orgId) {
  const k = KINDS[kind];
  const { rows } = await runner.query(
    `SELECT u.id, u.display_name, CASE WHEN u.email LIKE '%.invalid' THEN NULL ELSE u.email END AS email, m.position, m.is_owner,
            m.created_at AS added_at, (u.password_hash = '!setup-pending') AS setup_pending, u.status
       FROM ${k.members} m JOIN users u ON u.id = m.user_id
      WHERE m.${k.fk} = $1 AND u.deleted_at IS NULL
      ORDER BY m.is_owner DESC, m.created_at`, [orgId]);
  return rows;
}

/** Locks the organisation and checks that the acting user is its owner (others: 404 for non-members, 403 for staff). */
async function lockAsOwner(client, kind, orgId, user) {
  const k = KINDS[kind];
  const { rows: [org] } = await client.query(
    `SELECT id, name, verification_status FROM ${k.table} WHERE id = $1 AND deleted_at IS NULL FOR UPDATE`, [orgId]);
  const m = org ? await membership(client, kind, orgId, user.id) : null;
  if (!m) throw notFound(k.missing);
  if (!m.is_owner) throw forbidden(`Only the owner of this ${k.noun} can manage its staff.`);
  return org;
}

async function lockMember(client, kind, orgId, memberId) {
  const k = KINDS[kind];
  const { rows: [m] } = await client.query(
    `SELECT m.is_owner, u.id, u.email, u.display_name, u.password_hash = '!setup-pending' AS setup_pending, u.invited_by
       FROM ${k.members} m JOIN users u ON u.id = m.user_id
      WHERE m.${k.fk} = $1 AND m.user_id = $2 AND u.deleted_at IS NULL FOR UPDATE OF m`, [orgId, memberId]);
  if (!m) throw notFound('Staff member not found');
  return m;
}

async function mailInvite(email, displayName, orgName, link, hours) {
  const r = await sendMail({
    to: email, subject: 'You were added as staff on Trabaho ug Asenso',
    text: `Hello ${displayName},\n\nYou were added as staff of ${orgName} on Trabaho ug Asenso, Cabadbaran City's employment system. `
      + `Choose your password with this link (valid ${hours} hours):\n${link}\n\nIf you did not expect this, ignore this e-mail.\n`,
  });
  return r.status;
}

async function invite(user, kind, orgId, { displayName, email, position }, req) {
  const k = KINDS[kind];
  const { issueSetupLink } = require('./admin.service'); // lazy: admin.service -> erasure.service -> this module
  const out = await withTransaction(async (client) => {
    const org = await lockAsOwner(client, kind, orgId, user);
    if (org.verification_status === 'suspended') throw forbidden(`This ${k.noun} is suspended. Please contact the PESO office.`);
    const { rows: [c] } = await client.query(`SELECT count(*)::int AS n FROM ${k.members} WHERE ${k.fk} = $1`, [orgId]);
    if (c.n >= MAX_MEMBERS) throw conflict(`A ${k.noun} can have up to ${MAX_MEMBERS} staff accounts.`);
    const exists = await client.query('SELECT 1 FROM users WHERE lower(email) = lower($1)', [email]);
    if (exists.rowCount) {
      throw conflict('This e-mail address already has an account. Use a different address for the staff account, such as their work e-mail.');
    }
    const { rows: [member] } = await client.query(
      `INSERT INTO users (email, password_hash, role_id, display_name, status, invited_by)
       VALUES ($1, '!setup-pending', (SELECT id FROM roles WHERE code = $2), $3, 'active', $4) RETURNING id, email, display_name`,
      [email, k.role, displayName, user.id]);
    await client.query(`INSERT INTO ${k.members} (${k.fk}, user_id, position, is_owner) VALUES ($1, $2, $3, false)`,
      [orgId, member.id, position ?? null]);
    const setup = await issueSetupLink(client, member, { purpose: 'setup' });
    await audit({ actorId: user.id, action: 'org.staff_invite', entityType: k.entityType, entityId: orgId, req,
      details: { member_id: member.id, position: position ?? null } }, client);
    return { org, member, setup };
  });
  const emailStatus = await mailInvite(out.member.email, out.member.display_name, out.org.name, out.setup.link, out.setup.expiresInHours);
  return { id: out.member.id, setupLink: out.setup.link, expiresInHours: out.setup.expiresInHours, emailStatus };
}

/** A new one-time link for a staff member who has not chosen a password yet (e.g. the first one expired). */
async function resendInvite(user, kind, orgId, memberId, req) {
  const k = KINDS[kind];
  const { issueSetupLink } = require('./admin.service');
  const out = await withTransaction(async (client) => {
    const org = await lockAsOwner(client, kind, orgId, user);
    const m = await lockMember(client, kind, orgId, memberId);
    if (!m.setup_pending) throw conflict('This person has already chosen a password. They can use "Forgot password?" on the sign-in page.');
    const setup = await issueSetupLink(client, m, { purpose: 'setup' });
    await audit({ actorId: user.id, action: 'org.staff_invite_resend', entityType: k.entityType, entityId: orgId, req,
      details: { member_id: memberId } }, client);
    return { org, m, setup };
  });
  const emailStatus = await mailInvite(out.m.email, out.m.display_name, out.org.name, out.setup.link, out.setup.expiresInHours);
  return { id: memberId, setupLink: out.setup.link, expiresInHours: out.setup.expiresInHours, emailStatus };
}

/** True when the account belongs to no organisation any more. */
async function hasNoOrganisation(client, userId) {
  const { rows: [r] } = await client.query(
    `SELECT (SELECT count(*) FROM employer_members WHERE user_id = $1) + (SELECT count(*) FROM provider_members WHERE user_id = $1) AS n`,
    [userId]);
  return Number(r.n) === 0;
}

/**
 * The owner removes a staff member. Their access ends at once (every check is by membership); an invited account that
 * now belongs to no organisation is deactivated and signed out. The owner cannot remove themselves.
 */
async function remove(user, kind, orgId, memberId, req) {
  const k = KINDS[kind];
  return withTransaction(async (client) => {
    await lockAsOwner(client, kind, orgId, user);
    const m = await lockMember(client, kind, orgId, memberId);
    if (m.is_owner) throw unprocessable('The owner cannot be removed. Make another staff member the owner first.');
    await client.query(`DELETE FROM ${k.members} WHERE ${k.fk} = $1 AND user_id = $2`, [orgId, memberId]);
    let deactivated = false;
    if (m.invited_by && (await hasNoOrganisation(client, memberId))) {
      await client.query(`UPDATE users SET status = 'deactivated' WHERE id = $1`, [memberId]);
      await client.query(`UPDATE auth_tokens SET revoked_at = now() WHERE user_id = $1 AND revoked_at IS NULL`, [memberId]);
      deactivated = true;
    }
    await audit({ actorId: user.id, action: 'org.staff_remove', entityType: k.entityType, entityId: orgId, req,
      details: { member_id: memberId, account_deactivated: deactivated } }, client);
    return { removed: true, accountDeactivated: deactivated };
  });
}

async function setOwner(client, kind, orgId, fromId, toId) {
  const k = KINDS[kind];
  await client.query(`UPDATE ${k.members} SET is_owner = false WHERE ${k.fk} = $1 AND user_id = $2`, [orgId, fromId]);
  await client.query(`UPDATE ${k.members} SET is_owner = true WHERE ${k.fk} = $1 AND user_id = $2`, [orgId, toId]);
  await client.query(`UPDATE ${k.table} SET owner_user_id = $2 WHERE id = $1`, [orgId, toId]);
}

/** The owner hands ownership to a staff member who has already set up their account; the old owner stays as staff. */
async function transferOwnership(user, kind, orgId, memberId, req) {
  const k = KINDS[kind];
  return withTransaction(async (client) => {
    const org = await lockAsOwner(client, kind, orgId, user);
    const m = await lockMember(client, kind, orgId, memberId);
    if (m.is_owner) throw unprocessable('This person is already the owner.');
    if (m.setup_pending) throw unprocessable('This person has not set up their account yet. Ownership can be handed over once they have signed in.');
    await setOwner(client, kind, orgId, user.id, memberId);
    await audit({ actorId: user.id, action: 'org.owner_transfer', entityType: k.entityType, entityId: orgId, req,
      details: { from: user.id, to: memberId } }, client);
    await notifyUsers([memberId], {
      type: 'org_staff', title: `You are now the owner of ${org.name}`,
      body: `${user.display_name ?? 'The previous owner'} made you the owner. You can now edit the ${k.noun}'s details and manage its staff.`,
      link: k.page, data: { [k.fk]: orgId },
    }, client);
    return { ownerId: memberId };
  });
}

/**
 * Account erasure of an owner: each organisation they own passes to its longest-serving remaining staff member
 * (notified), so the organisation keeps working. Returns the ids of organisations left without anyone (their open
 * listings are then closed by the caller).
 */
async function handOverOnErasure(client, userId) {
  const orphaned = { business: [], training_provider: [] };
  for (const [kind, k] of Object.entries(KINDS)) {
    const { rows: owned } = await client.query(
      `SELECT o.id, o.name FROM ${k.table} o WHERE o.owner_user_id = $1 AND o.deleted_at IS NULL`, [userId]);
    for (const org of owned) {
      const { rows: [next] } = await client.query(
        `SELECT m.user_id FROM ${k.members} m JOIN users u ON u.id = m.user_id
          WHERE m.${k.fk} = $1 AND m.user_id <> $2 AND u.deleted_at IS NULL AND u.status = 'active'
          ORDER BY (u.password_hash = '!setup-pending'), m.created_at LIMIT 1`, [org.id, userId]);
      if (!next) { orphaned[kind].push(org.id); continue; }
      await setOwner(client, kind, org.id, userId, next.user_id);
      await notifyUsers([next.user_id], {
        type: 'org_staff', title: `You are now the owner of ${org.name}`,
        body: `The previous owner's account was deleted, so ownership passed to you. You can now edit the ${k.noun}'s details and manage its staff.`,
        link: k.page, data: { [k.fk]: org.id },
      }, client);
    }
  }
  return orphaned;
}

module.exports = {
  KINDS, MAX_MEMBERS, assertOwner, isMember, isOwnerMember, memberIds, listMembers, invite, resendInvite, remove, transferOwnership,
  handOverOnErasure,
};
