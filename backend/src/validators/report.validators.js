'use strict';
const { z, id } = require('./common');
const { phDate } = require('../utils/dates');
const { CATALOG } = require('../services/report.service');

const isoDate = z.iso.date('Use the format YYYY-MM-DD');

const typeParam = z.object({ type: z.enum(Object.keys(CATALOG)) });

const reportQuery = z
  .object({
    from: isoDate.default(() => phDate(-29)),
    to: isoDate.default(() => phDate(0)),
    barangayId: id.optional(),
    format: z.enum(['json', 'csv', 'html']).default('json'),
  })
  .refine((v) => v.from <= v.to, { message: 'The start date must be on or before the end date', path: ['from'] })
  .refine((v) => (Date.parse(v.to) - Date.parse(v.from)) / 86_400_000 <= 1096, { message: 'Choose a period of at most 3 years', path: ['from'] });

module.exports = { typeParam, reportQuery };
