'use strict';
const { z, optText, reqText, id, phone, email, coordinates, bothOrNeither, pagination } = require('./common');
const { phDate } = require('../utils/dates');

const PROVIDER_TYPES = ['tvi_private', 'tvi_public', 'school', 'university', 'government_agency', 'ngo', 'enterprise_based', 'other'];
const PROVIDER_DOCUMENT_TYPES = [
  'tesda_registration', 'deped_ched_recognition', 'dti_registration', 'sec_registration', 'cda_registration',
  'mayors_permit', 'bir_registration', 'other',
];
const DELIVERY_MODES = ['in_person', 'online', 'blended'];
const MAX_DEADLINE_DAYS = 180;
const isoDate = z.iso.date('Use the format YYYY-MM-DD');

// ---------------------------------------------------------------- providers

const provider = z
  .object({
    name: reqText('Institution name', 200),
    providerType: z.enum(PROVIDER_TYPES),
    accreditationClaim: optText(1000), // e.g. "TESDA-registered programs: ..." — shown only after PESO verification
    description: optText(3000),
    contactEmail: email,
    contactPhone: phone,
    address: reqText('Address', 255),
    barangayId: id.nullish(),
    municipality: z.string().trim().min(1).max(120).default('Cabadbaran City'),
    ...coordinates,
  })
  .strict()
  .refine(bothOrNeither, { message: 'Enter both latitude and longitude, or neither', path: ['longitude'] })
  .refine((v) => v.municipality !== 'Cabadbaran City' || v.barangayId, {
    message: 'Select the barangay for institutions in Cabadbaran City', path: ['barangayId'],
  });

const providerDocument = z.object({ documentType: z.enum(PROVIDER_DOCUMENT_TYPES) });

const providerDecision = z
  .object({
    decision: z.enum(['verified', 'rejected', 'suspended']),
    notes: optText(2000),
    locationVerified: z.boolean().default(false),
  })
  .strict()
  .refine((v) => v.decision === 'verified' || v.notes, { message: 'Explain the reason so the provider knows what to fix', path: ['notes'] });

const providerList = z.object({
  status: z.enum(['pending', 'verified', 'rejected', 'suspended']).optional(),
  q: z.string().trim().max(100).optional(),
  ...pagination,
});

// ---------------------------------------------------------------- programmes

const programFields = {
  title: reqText('Programme title', 200),
  description: reqText('Description', 8000),
  categoryId: id,
  eligibility: optText(2000),
  minEducationLevelId: id.nullish(),
  durationHours: z.coerce.number().int().min(1).max(5000).nullish(),
  scheduleText: optText(255),
  startDate: isoDate.nullish(),
  endDate: isoDate.nullish(),
  deliveryMode: z.enum(DELIVERY_MODES).default('in_person'),
  address: optText(255),
  barangayId: id.nullish(),
  slots: z.coerce.number().int().min(1).max(1000),
  fee: z.coerce.number().min(0).max(1_000_000).default(0),
  applicationDeadline: isoDate
    .refine((d) => d >= phDate(), 'The deadline cannot be in the past')
    .refine((d) => d <= phDate(MAX_DEADLINE_DAYS), `The deadline can be at most ${MAX_DEADLINE_DAYS} days from today`),
  skills: z
    .array(id)
    .min(1, 'List at least one skill the programme teaches')
    .max(20, 'List up to 20 skills')
    .refine((a) => new Set(a).size === a.length, 'Each skill can only be listed once'),
  ...coordinates,
};

const refineProgram = (schema) => schema
  .refine(bothOrNeither, { message: 'Enter both latitude and longitude, or neither', path: ['longitude'] })
  .refine((v) => !v.startDate || !v.endDate || v.endDate >= v.startDate, { message: 'End date cannot be before the start date', path: ['endDate'] })
  .refine((v) => !v.startDate || v.startDate >= v.applicationDeadline, {
    message: 'The programme should start on or after the application deadline', path: ['startDate'],
  });

const createProgram = refineProgram(z.object({ providerId: z.uuid(), submit: z.boolean().default(false), ...programFields }).strict());
const updateProgram = refineProgram(z.object(programFields).strict());

const programReview = z
  .object({ decision: z.enum(['approved', 'rejected']), notes: optText(2000), locationVerified: z.boolean().default(false) })
  .strict()
  .refine((v) => v.decision === 'approved' || v.notes, { message: 'Explain what the provider should fix', path: ['notes'] });

const programSearch = z.object({
  q: z.string().trim().max(100).optional(),
  categoryId: id.optional(),
  skillId: id.optional(),
  deliveryMode: z.enum(DELIVERY_MODES).optional(),
  barangayId: id.optional(),
  freeOnly: z.enum(['true', 'false']).transform((v) => v === 'true').optional(),
  sort: z.enum(['newest', 'deadline', 'start']).default('newest'),
  ...pagination,
});

const programMine = z.object({
  status: z.enum(['draft', 'pending_approval', 'approved', 'rejected', 'closed', 'expired']).optional(),
  ...pagination,
});

const programQueue = z.object({
  status: z.enum(['pending_approval', 'approved', 'rejected', 'closed', 'expired']).default('pending_approval'),
  q: z.string().trim().max(100).optional(),
  ...pagination,
});

// ---------------------------------------------------------------- enrollments

const enroll = z.object({ motivation: optText(2000) }).strict();

const enrollmentStatus = z
  .object({ status: z.enum(['under_review', 'waitlisted', 'accepted', 'rejected', 'enrolled', 'completed', 'dropped']), note: optText(1000) })
  .strict();

const enrollmentsQuery = z.object({
  status: z.enum(['applied', 'under_review', 'waitlisted', 'accepted', 'rejected', 'enrolled', 'completed', 'dropped', 'withdrawn']).optional(),
  ...pagination,
});

module.exports = {
  provider, providerDocument, providerDecision, providerList,
  createProgram, updateProgram, programReview, programSearch, programMine, programQueue,
  enroll, enrollmentStatus, enrollmentsQuery,
  PROVIDER_TYPES, PROVIDER_DOCUMENT_TYPES,
};
