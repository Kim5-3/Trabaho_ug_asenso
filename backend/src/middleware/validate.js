'use strict';
const { badRequest } = require('../utils/errors');

/**
 * Validate and coerce req.body / req.query / req.params with zod schemas.
 * Parsed values replace the originals (query is exposed as req.validatedQuery because
 * Express 5 makes req.query a read-only getter).
 */
function validate({ body, query, params } = {}) {
  return (req, _res, next) => {
    const issues = [];
    const run = (schema, value, where, assign) => {
      if (!schema) return;
      const result = schema.safeParse(value ?? {});
      if (result.success) assign(result.data);
      else {
        for (const i of result.error.issues) {
          issues.push({ location: where, path: i.path.join('.'), message: i.message });
        }
      }
    };
    run(body, req.body, 'body', (v) => { req.body = v; });
    run(query, req.query, 'query', (v) => { req.validatedQuery = v; });
    run(params, req.params, 'params', (v) => { req.validatedParams = v; });
    if (issues.length) return next(badRequest('Some fields are invalid', issues));
    next();
  };
}

module.exports = { validate };
