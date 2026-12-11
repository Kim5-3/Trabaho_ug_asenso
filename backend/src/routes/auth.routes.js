'use strict';
const { Router } = require('express');
const rateLimit = require('express-rate-limit');
const config = require('../config');
const v = require('../validators/auth.validators');
const c = require('../controllers/auth.controller');
const { validate } = require('../middleware/validate');
const { authenticate, optionalAuth } = require('../middleware/auth');

const router = Router();

// Stricter limits on credential endpoints (brute force / enumeration).
const credentialLimiter = rateLimit({
  windowMs: 15 * 60 * 1000,
  limit: config.isTest ? 1000 : 20,
  standardHeaders: 'draft-8',
  legacyHeaders: false,
  message: { error: { code: 'RATE_LIMITED', message: 'Too many attempts. Please wait a few minutes and try again.' } },
});

router.post('/register', credentialLimiter, validate({ body: v.register }), c.register);
router.post('/login', credentialLimiter, validate({ body: v.login }), c.login);
router.post('/refresh', c.refresh);
router.post('/logout', optionalAuth, c.logout);
router.get('/me', authenticate, c.me);
router.post('/forgot-password', credentialLimiter, validate({ body: v.forgotPassword }), c.forgotPassword);
router.post('/reset-password', credentialLimiter, validate({ body: v.resetPassword }), c.resetPassword);
router.post('/change-password', authenticate, validate({ body: v.changePassword }), c.changePassword);
router.post('/delete-account', authenticate, credentialLimiter, validate({ body: require('../validators/admin.validators').eraseOwn }), c.deleteAccount);
router.post('/verify-email', validate({ body: v.verifyEmail }), c.verifyEmail);
router.post('/resend-verification', authenticate, c.resendVerification);

module.exports = router;
