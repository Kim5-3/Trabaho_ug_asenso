'use strict';
const { z, optText, reqText, id, coordinates, bothOrNeither, pagination } = require('./common');

const EMPLOYMENT_TYPES = ['full_time', 'part_time', 'contract', 'seasonal', 'internship'];
const ARRANGEMENTS = ['onsite', 'remote', 'hybrid'];
const isoDate = z.iso.date('Use the format YYYY-MM-DD');
const { phDate } = require('../utils/dates');
const today = () => phDate();
const plusDays = (n) => phDate(n);
const MAX_DEADLINE_DAYS = 180;

const vacancyFields = {
  title: reqText('Job title', 160),
  description: reqText('Job description', 8000),
  categoryId: id,
  minEducationLevelId: id.nullish(),
  educationMandatory: z.boolean().default(false),
  minExperienceMonths: z.coerce.number().int().min(0).max(600).default(0),
  experienceMandatory: z.boolean().default(false),
  salaryMin: z.coerce.number().min(0).max(10_000_000).nullish(),
  salaryMax: z.coerce.number().min(0).max(10_000_000).nullish(),
  salaryPeriod: z.enum(['hourly', 'daily', 'monthly', 'project']).default('monthly'),
  employmentType: z.enum(EMPLOYMENT_TYPES),
  workArrangement: z.enum(ARRANGEMENTS).default('onsite'),
  address: optText(255),
  barangayId: id.nullish(),
  municipality: z.string().trim().min(1).max(120).default('Cabadbaran City'),
  openings: z.coerce.number().int().min(1).max(500).default(1),
  applicationDeadline: isoDate
    .refine((d) => d >= today(), 'The deadline cannot be in the past')
    .refine((d) => d <= plusDays(MAX_DEADLINE_DAYS), `The deadline can be at most ${MAX_DEADLINE_DAYS} days from today`),
  skills: z
    .array(z.object({
      skillId: id,
      isMandatory: z.boolean().default(false),
      minProficiency: z.coerce.number().int().min(1).max(4).default(1),
    }))
    .max(20, 'List up to 20 skills')
    .refine((a) => new Set(a.map((s) => s.skillId)).size === a.length, 'Each skill can only be listed once')
    .default([]),
  ...coordinates,
};

const refineVacancy = (schema) => schema
  .refine(bothOrNeither, { message: 'Enter both latitude and longitude, or neither', path: ['longitude'] })
  .refine((v) => v.salaryMin == null || v.salaryMax == null || v.salaryMax >= v.salaryMin, {
    message: 'Maximum salary cannot be lower than minimum salary', path: ['salaryMax'],
  });

const createVacancy = refineVacancy(z.object({ businessId: z.uuid(), submit: z.boolean().default(false), ...vacancyFields }).strict());
const updateVacancy = refineVacancy(z.object(vacancyFields).strict());

const review = z
  .object({
    decision: z.enum(['approved', 'rejected']),
    notes: optText(2000),
    locationVerified: z.boolean().default(false),
  })
  .strict()
  .refine((v) => v.decision === 'approved' || v.notes, { message: 'Explain what the employer should fix', path: ['notes'] });

const publicSearch = z.object({
  q: z.string().trim().max(100).optional(),
  categoryId: id.optional(),
  employmentType: z.enum(EMPLOYMENT_TYPES).optional(),
  workArrangement: z.enum(ARRANGEMENTS).optional(),
  barangayId: id.optional(),
  municipality: z.string().trim().max(120).optional(),
  minSalary: z.coerce.number().min(0).optional(),
  sort: z.enum(['newest', 'deadline', 'salary']).default('newest'),
  ...pagination,
});

const mineQuery = z.object({
  status: z.enum(['draft', 'pending_approval', 'approved', 'rejected', 'closed', 'expired']).optional(),
  ...pagination,
});

const reviewQueue = z.object({
  status: z.enum(['pending_approval', 'approved', 'rejected', 'closed', 'expired']).default('pending_approval'),
  q: z.string().trim().max(100).optional(),
  ...pagination,
});

const apply = z.object({ coverNote: optText(2000) }).strict();

const applicationStatus = z.object({
  status: z.enum(['under_review', 'shortlisted', 'interview', 'hired', 'not_selected']),
  note: optText(1000),
}).strict();

const applicationsQuery = z.object({
  status: z.enum(['submitted', 'under_review', 'shortlisted', 'interview', 'hired', 'not_selected', 'withdrawn']).optional(),
  ...pagination,
});

module.exports = {
  createVacancy, updateVacancy, review, publicSearch, mineQuery, reviewQueue, apply, applicationStatus, applicationsQuery,
  MAX_DEADLINE_DAYS,
};
