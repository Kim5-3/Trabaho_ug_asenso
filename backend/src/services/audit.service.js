'use strict';
const { query } = require('../db/pool');
const logger = require('../utils/logger');

/**
 * Record an auditable action. Accepts an optional transaction client so the audit
 * row commits/rolls back together with the action it describes.
 */
async function audit({ actorId = null, action, entityType = null, entityId = null, details = {}, req = null }, client = null) {
  const runner = client || { query };
  try {
    await runner.query(
      `INSERT INTO audit_logs (actor_user_id, action, entity_type, entity_id, details, ip, user_agent)
       VALUES ($1, $2, $3, $4, $5, $6, $7)`,
      [
        actorId,
        action,
        entityType,
        entityId == null ? null : String(entityId),
        details,
        req ? req.ip : null,
        req ? String(req.headers['user-agent'] || '').slice(0, 300) : null,
      ]
    );
  } catch (err) {
    // Inside a transaction, failure must propagate so the action is rolled back.
    if (client) throw err;
    logger.error({ err, action }, 'Failed to write audit log');
  }
}

module.exports = { audit };
