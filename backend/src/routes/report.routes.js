'use strict';
const { Router } = require('express');
const v = require('../validators/report.validators');
const svc = require('../services/report.service');
const { validate } = require('../middleware/validate');
const { authenticate, requirePermission } = require('../middleware/auth');

const PREVIEW_ROWS = 500;
const router = Router();
router.use(authenticate, requirePermission('reports.export'));

router.get('/', (_req, res) => res.json({ data: Object.entries(svc.CATALOG).map(([type, d]) => ({ type, ...d })) }));

router.get('/:type', validate({ params: v.typeParam, query: v.reportQuery }), async (req, res) => {
  const { format, ...params } = req.validatedQuery;
  const report = await svc.generate(req.user, req.validatedParams.type, params, format, req);
  res.set('Cache-Control', 'no-store');
  if (format !== 'json') {
    const name = `${report.type}_${report.period ? `${report.period.from}_to_${report.period.to}` : report.generatedAt.slice(0, 10)}.${format}`;
    res.set('Content-Type', format === 'csv' ? 'text/csv; charset=utf-8' : 'text/html; charset=utf-8');
    res.set('Content-Disposition', `attachment; filename="${name}"`);
    return res.send(format === 'csv' ? svc.toCsv(report) : svc.toHtml(report));
  }
  // The on-screen preview / print view is capped; the CSV always has every row.
  const truncated = report.rows.length > PREVIEW_ROWS;
  res.json({ ...report, totalRows: report.rows.length, truncated, rows: truncated ? report.rows.slice(0, PREVIEW_ROWS) : report.rows });
});

module.exports = router;
