'use strict';
const config = require('../config');
const logger = require('../utils/logger');
const { AppError } = require('../utils/errors');

// Map PostgreSQL constraint violations to client errors instead of 500s.
function fromPgError(err) {
  switch (err.code) {
    case '23505':
      return new AppError(409, 'CONFLICT', 'A record with the same details already exists', { constraint: err.constraint });
    case '23503':
      return new AppError(422, 'UNPROCESSABLE', 'A referenced record does not exist', { constraint: err.constraint });
    case '23514':
    case '23502':
    case '22P02':
      return new AppError(400, 'BAD_REQUEST', 'Some fields are invalid', { constraint: err.constraint });
    default:
      return null;
  }
}

function notFoundHandler(req, _res, next) {
  next(new AppError(404, 'NOT_FOUND', `Route ${req.method} ${req.path} not found`));
}

// eslint-disable-next-line no-unused-vars
function errorHandler(err, req, res, _next) {
  let appErr = err instanceof AppError ? err : fromPgError(err);

  if (!appErr && err.type === 'entity.parse.failed') {
    appErr = new AppError(400, 'BAD_REQUEST', 'Malformed JSON body');
  }
  if (!appErr && err.name === 'MulterError') {
    appErr = new AppError(400, 'BAD_REQUEST', err.code === 'LIMIT_FILE_SIZE' ? 'File is too large' : err.message);
  }

  if (!appErr) {
    (req.log || logger).error({ err }, 'Unhandled error');
    appErr = new AppError(500, 'INTERNAL', 'An unexpected error occurred. Please try again later.');
    if (!config.isProduction) appErr.details = { message: err.message };
  } else if (appErr.status >= 500) {
    (req.log || logger).error({ err }, 'Server error');
  }

  res.status(appErr.status).json({
    error: { code: appErr.code, message: appErr.message, ...(appErr.details ? { details: appErr.details } : {}) },
  });
}

module.exports = { errorHandler, notFoundHandler };
