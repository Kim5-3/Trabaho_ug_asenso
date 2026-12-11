'use strict';
const path = require('node:path');
require('dotenv').config({ path: path.join(__dirname, '..', '..', '.env'), quiet: true });

const env = process.env.NODE_ENV || 'development';
const isTest = env === 'test';

function required(name) {
  const value = process.env[name];
  if (!value || value.startsWith('CHANGE_ME')) {
    throw new Error(`Missing required environment variable ${name}. See backend/.env.example.`);
  }
  return value;
}

const config = {
  env,
  isProduction: env === 'production',
  isTest,
  port: Number(process.env.PORT) || 4000,
  databaseUrl: isTest ? required('TEST_DATABASE_URL') : required('DATABASE_URL'),
  jwt: {
    accessSecret: required('JWT_ACCESS_SECRET'),
    accessTtl: process.env.ACCESS_TOKEN_TTL || '15m',
    refreshTtlDays: Number(process.env.REFRESH_TOKEN_TTL_DAYS) || 14,
  },
  corsOrigins: (process.env.CORS_ORIGINS || '')
    .split(',')
    .map((s) => s.trim())
    .filter(Boolean),
  appPublicUrl: process.env.APP_PUBLIC_URL || 'http://localhost:5173',
  uploads: {
    dir: path.resolve(__dirname, '..', '..', process.env.UPLOAD_DIR || './uploads'),
    maxBytes: (Number(process.env.UPLOAD_MAX_MB) || 5) * 1024 * 1024,
  },
  mlService: {
    url: (process.env.ML_SERVICE_URL || '').replace(/\/+$/, ''),
    token: process.env.ML_SERVICE_TOKEN || '',
    timeoutMs: Number(process.env.ML_SERVICE_TIMEOUT_MS) || 5000,
  },
  smtp: {
    host: process.env.SMTP_HOST || '',
    port: Number(process.env.SMTP_PORT) || 587,
    user: process.env.SMTP_USER || '',
    pass: process.env.SMTP_PASS || '',
    from: process.env.SMTP_FROM || '',
  },
  logLevel: process.env.LOG_LEVEL || (isTest ? 'silent' : 'info'),
  auth: {
    maxFailedLogins: 5,
    lockMinutes: 15,
    bcryptRounds: isTest ? 4 : 12,
  },
};

/**
 * Refuse to start in production with settings that would be unsafe there. Returns the list of problems (empty = fine);
 * exported for tests.
 */
function productionProblems(c) {
  const problems = [];
  if (c.jwt.accessSecret.length < 32) problems.push('JWT_ACCESS_SECRET must be at least 32 random characters');
  if (c.corsOrigins.length === 0) problems.push('CORS_ORIGINS must list the web app origin(s)');
  for (const o of c.corsOrigins) if (!o.startsWith('https://')) problems.push(`CORS origin ${o} must use https`);
  if (!c.appPublicUrl.startsWith('https://')) problems.push('APP_PUBLIC_URL must use https (links in e-mails and referral slips)');
  if (c.mlService.url && !c.mlService.token) problems.push('ML_SERVICE_TOKEN is required when ML_SERVICE_URL is set');
  return problems;
}

if (config.isProduction) {
  const problems = productionProblems(config);
  if (problems.length) throw new Error(`Unsafe production configuration:\n - ${problems.join('\n - ')}`);
}

module.exports = config;
module.exports.productionProblems = productionProblems;
