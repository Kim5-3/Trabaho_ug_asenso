'use strict';
const express = require('express');
const helmet = require('helmet');
const cors = require('cors');
const cookieParser = require('cookie-parser');
const rateLimit = require('express-rate-limit');
const pinoHttp = require('pino-http');
const config = require('./config');
const logger = require('./utils/logger');
const { errorHandler, notFoundHandler } = require('./middleware/errorHandler');

function createApp() {
  const app = express();

  app.set('trust proxy', 'loopback'); // correct req.ip behind a local reverse proxy
  app.disable('x-powered-by');

  app.use(helmet());
  app.use(
    cors({
      origin(origin, cb) {
        // Allow non-browser clients (no Origin) and the configured allow-list only.
        if (!origin || config.corsOrigins.includes(origin)) return cb(null, true);
        cb(null, false);
      },
      credentials: true,
      // Lets the web app read the server's file name on downloads (cross-origin by default hides it).
      exposedHeaders: ['Content-Disposition'],
    })
  );
  app.use(express.json({ limit: '200kb' }));
  app.use(cookieParser());
  if (!config.isTest) app.use(pinoHttp({ logger, autoLogging: { ignore: (req) => req.url === '/api/health' } }));

  app.use(
    '/api',
    rateLimit({
      windowMs: 60 * 1000,
      limit: config.isTest ? 10_000 : 300,
      standardHeaders: 'draft-8',
      legacyHeaders: false,
      message: { error: { code: 'RATE_LIMITED', message: 'Too many requests. Please slow down.' } },
    })
  );

  app.use('/api/health', require('./routes/health.routes'));
  app.use('/api/auth', require('./routes/auth.routes'));
  app.use('/api/reference', require('./routes/reference.routes'));
  app.use('/api/public', require('./routes/public.routes'));
  app.use('/api/residents', require('./routes/resident.routes'));
  app.use('/api/businesses', require('./routes/business.routes'));
  app.use('/api/files', require('./routes/file.routes'));
  app.use('/api/vacancies', require('./routes/vacancy.routes'));
  app.use('/api/applications', require('./routes/application.routes'));
  app.use('/api/matching', require('./routes/matching.routes'));
  app.use('/api/skills-gap', require('./routes/skillsGap.routes'));
  app.use('/api/training-providers', require('./routes/trainingProvider.routes'));
  app.use('/api/training-programs', require('./routes/trainingProgram.routes'));
  app.use('/api/enrollments', require('./routes/enrollment.routes'));
  app.use('/api/certificates', require('./routes/certificate.routes'));
  app.use('/api/livelihood', require('./routes/livelihood.routes'));
  app.use('/api/map', require('./routes/map.routes'));
  app.use('/api/referrals', require('./routes/referral.routes'));
  app.use('/api/outcomes', require('./routes/outcome.routes'));
  app.use('/api/notifications', require('./routes/notification.routes'));
  app.use('/api/analytics', require('./routes/analytics.routes'));
  app.use('/api/reports', require('./routes/report.routes'));
  app.use('/api/admin', require('./routes/admin.routes'));

  app.use(notFoundHandler);
  app.use(errorHandler);
  return app;
}

module.exports = { createApp };
