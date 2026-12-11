'use strict';
const jwt = require('jsonwebtoken');
const config = require('../config');
const { query } = require('../db/pool');
const { unauthorized, forbidden } = require('../utils/errors');

// Role → permission codes, cached briefly so permission changes take effect within a minute.
let permissionCache = { loadedAt: 0, byRole: new Map() };
const CACHE_MS = 60_000;

async function permissionsForRole(roleCode) {
  if (Date.now() - permissionCache.loadedAt > CACHE_MS) {
    const { rows } = await query(
      `SELECT r.code AS role, p.code AS perm
         FROM role_permissions rp
         JOIN roles r ON r.id = rp.role_id
         JOIN permissions p ON p.id = rp.permission_id`
    );
    const byRole = new Map();
    for (const { role, perm } of rows) {
      if (!byRole.has(role)) byRole.set(role, new Set());
      byRole.get(role).add(perm);
    }
    permissionCache = { loadedAt: Date.now(), byRole };
  }
  return permissionCache.byRole.get(roleCode) || new Set();
}

function clearPermissionCache() {
  permissionCache = { loadedAt: 0, byRole: new Map() };
}

async function resolveUser(token) {
  let payload;
  try {
    payload = jwt.verify(token, config.jwt.accessSecret, { algorithms: ['HS256'] });
  } catch {
    throw unauthorized('Session expired or invalid. Please sign in again.');
  }
  // Re-check account status on every request so suspensions take effect immediately.
  const { rows } = await query(
    `SELECT u.id, u.email, u.display_name, u.status, r.code AS role
       FROM users u JOIN roles r ON r.id = u.role_id
      WHERE u.id = $1 AND u.deleted_at IS NULL`,
    [payload.sub]
  );
  const user = rows[0];
  if (!user || user.status !== 'active') throw unauthorized('Account is not active');
  user.permissions = await permissionsForRole(user.role);
  return user;
}

function bearerToken(req) {
  const header = req.headers.authorization || '';
  return header.startsWith('Bearer ') ? header.slice(7) : null;
}

/** Require a valid access token; sets req.user = { id, email, role, permissions:Set }. */
async function authenticate(req, _res, next) {
  const token = bearerToken(req);
  if (!token) return next(unauthorized());
  try {
    req.user = await resolveUser(token);
    next();
  } catch (err) {
    next(err);
  }
}

/** Attach req.user if a valid token is present; continue anonymously otherwise. */
async function optionalAuth(req, _res, next) {
  const token = bearerToken(req);
  if (!token) return next();
  try {
    req.user = await resolveUser(token);
  } catch {
    req.user = undefined;
  }
  next();
}

/** Require at least one of the given permission codes. Use after authenticate. */
function requirePermission(...codes) {
  return (req, _res, next) => {
    if (!req.user) return next(unauthorized());
    if (codes.some((c) => req.user.permissions.has(c))) return next();
    next(forbidden());
  };
}

/** Require one of the given role codes (for features tied to an account type, e.g. a resident's own profile). */
function requireRole(...roles) {
  return (req, _res, next) => {
    if (!req.user) return next(unauthorized());
    if (roles.includes(req.user.role)) return next();
    next(forbidden('This feature is not available for your account type'));
  };
}

module.exports = { authenticate, optionalAuth, requirePermission, requireRole, clearPermissionCache };
