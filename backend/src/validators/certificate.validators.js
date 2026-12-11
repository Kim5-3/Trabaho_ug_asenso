'use strict';
const { z, id, pagination } = require('./common');

const residentList = z.object({
  status: z.enum(['pending', 'verified', 'rejected']).default('pending'),
  q: z.string().trim().max(100).optional(),
  barangayId: id.optional(),
  // Query strings carry text: only "true" turns the filter on.
  withCopy: z.enum(['true', 'false']).optional().transform((v) => v === 'true'),
  ...pagination,
});

const trainingList = z.object({
  q: z.string().trim().max(100).optional(),
  barangayId: id.optional(),
  ...pagination,
});

module.exports = { residentList, trainingList };
