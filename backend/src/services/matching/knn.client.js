'use strict';
/**
 * Client for the optional Python ML service (experimental KNN).
 * The service is never required: callers get { available: false, reason } instead of an exception
 * from status(), and recommend() throws a 503 AppError the caller can report.
 * Only pseudonymous features are sent (opaque keys, ids, levels) — never names, contact details or locations.
 */
const config = require('../../config');
const logger = require('../../utils/logger');
const { AppError } = require('../../utils/errors');

const unavailable = (message) => new AppError(503, 'ML_SERVICE_UNAVAILABLE', message);

async function request(path, { method = 'GET', body, timeoutMs = config.mlService.timeoutMs } = {}) {
  if (!config.mlService.url) throw unavailable('The experimental ML service is not configured (ML_SERVICE_URL is empty).');
  let res;
  try {
    res = await fetch(config.mlService.url + path, {
      method,
      headers: {
        'Content-Type': 'application/json',
        ...(config.mlService.token ? { 'X-Service-Token': config.mlService.token } : {}),
      },
      body: body === undefined ? undefined : JSON.stringify(body),
      signal: AbortSignal.timeout(timeoutMs),
    });
  } catch (err) {
    logger.warn({ err: err.message }, 'ML service request failed');
    throw unavailable(err.name === 'TimeoutError' ? 'The ML service did not respond in time.' : 'The ML service is not reachable.');
  }
  if (!res.ok) {
    logger.warn({ status: res.status }, 'ML service returned an error');
    throw unavailable(`The ML service returned an error (HTTP ${res.status}).`);
  }
  return res.json();
}

async function status() {
  try {
    const body = await request('/health', { timeoutMs: Math.min(2000, config.mlService.timeoutMs) });
    return { available: true, configured: true, ...body };
  } catch (err) {
    return { available: false, configured: !!config.mlService.url, reason: err.message };
  }
}

/** @param payload {residents, vacancies, k} in the ML service's camelCase schema */
const recommend = (payload) => request('/knn/recommend', { method: 'POST', body: payload, timeoutMs: Math.max(config.mlService.timeoutMs, 30000) });

module.exports = { status, recommend };
