'use strict';
const { z, id } = require('./common');
const { phDate } = require('../utils/dates');

const isoDate = z.iso.date('Use the format YYYY-MM-DD');

// Default period: the last 30 days (Philippine time). At most 3 years in one view.
const overview = z
  .object({
    from: isoDate.default(() => phDate(-29)),
    to: isoDate.default(() => phDate(0)),
    barangayId: id.optional(),
  })
  .refine((v) => v.from <= v.to, { message: 'The start date must be on or before the end date', path: ['from'] })
  .refine((v) => (Date.parse(v.to) - Date.parse(v.from)) / 86_400_000 <= 1096, { message: 'Choose a period of at most 3 years', path: ['from'] });

const trends = z.object({ months: z.coerce.number().int().min(1).max(36).default(12), barangayId: id.optional() });

module.exports = { overview, trends };
