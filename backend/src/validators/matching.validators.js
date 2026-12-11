'use strict';
const { z } = require('./common');

const weight = z.number().min(0, 'Weights cannot be negative').max(1, 'Weights cannot exceed 1');

const settings = z
  .object({
    weights: z
      .object({ skills: weight, education: weight, experience: weight, location: weight, preference: weight })
      .strict()
      .refine((w) => Math.abs(Object.values(w).reduce((s, x) => s + x, 0) - 1) <= 0.001, { message: 'Weights must add up to 1 (100%)' }),
    minScore: z.number().min(0).max(1),
  })
  .strict();

const recommendationsQuery = z.object({ limit: z.coerce.number().int().min(1).max(50).default(20) });

const evaluate = z.object({ k: z.number().int().min(1).max(20).default(5) }).strict();

module.exports = { settings, recommendationsQuery, evaluate };
