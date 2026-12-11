'use strict';
const config = require('../config');
const authService = require('../services/auth.service');

const REFRESH_COOKIE = 'tua_rt';

function setRefreshCookie(res, refresh) {
  res.cookie(REFRESH_COOKIE, refresh.raw, {
    httpOnly: true,
    secure: config.isProduction,
    sameSite: 'lax',
    path: '/api/auth',
    expires: refresh.expires,
  });
}

function clearRefreshCookie(res) {
  res.clearCookie(REFRESH_COOKIE, { httpOnly: true, secure: config.isProduction, sameSite: 'lax', path: '/api/auth' });
}

const sessionBody = ({ user, accessToken }) => ({ accessToken, user });

async function register(req, res) {
  const result = await authService.register(req.body, req);
  res.status(201).json({
    userId: result.userId,
    verificationEmail: result.verificationEmail, // 'sent' | 'failed' | 'skipped_not_configured'
    message: 'Account created. You can now sign in.',
  });
}

async function login(req, res) {
  const result = await authService.login(req.body, req);
  setRefreshCookie(res, result.refresh);
  res.json(sessionBody(result));
}

async function refresh(req, res) {
  try {
    const result = await authService.refresh(req.cookies[REFRESH_COOKIE], req);
    setRefreshCookie(res, result.refresh);
    res.json(sessionBody(result));
  } catch (err) {
    clearRefreshCookie(res);
    throw err;
  }
}

/** RA 10173: the signed-in resident / employer / provider erases their own account (password re-entered). */
async function deleteAccount(req, res) {
  const result = await require('../services/erasure.service').eraseOwn(req.user, req.body.password, req);
  clearRefreshCookie(res);
  res.json(result);
}

async function logout(req, res) {
  await authService.logout(req.cookies[REFRESH_COOKIE], req.user?.id, req);
  clearRefreshCookie(res);
  res.status(204).end();
}

async function me(req, res) {
  res.json({ user: await authService.loadSessionUser(req.user.id) });
}

async function forgotPassword(req, res) {
  await authService.requestPasswordReset(req.body.email, req);
  res.json({ message: 'If an account exists for that e-mail, password reset instructions have been sent.' });
}

async function resetPassword(req, res) {
  await authService.resetPassword(req.body, req);
  clearRefreshCookie(res);
  res.json({ message: 'Password updated. Please sign in with your new password.' });
}

async function changePassword(req, res) {
  await authService.changePassword(req.user.id, req.body, req);
  clearRefreshCookie(res);
  res.json({ message: 'Password changed. Please sign in again.' });
}

async function verifyEmail(req, res) {
  await authService.verifyEmail(req.body.token);
  res.json({ message: 'E-mail address verified.' });
}

async function resendVerification(req, res) {
  res.json(await authService.resendVerification(req.user.id));
}

module.exports = {
  register, login, refresh, logout, me, forgotPassword, resetPassword, changePassword,
  verifyEmail, resendVerification, REFRESH_COOKIE, deleteAccount };
