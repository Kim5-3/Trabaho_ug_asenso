'use strict';
const { z } = require('zod');

const optText = (max) => z.string().trim().max(max).nullish().transform((v) => (v === '' ? null : v ?? null));
const reqText = (label, max) => z.string().trim().min(1, `${label} is required`).max(max);
const isoDate = z.iso.date('Use the format YYYY-MM-DD');
const optDate = isoDate.nullish().or(z.literal('').transform(() => null));
const year = z.coerce.number().int().min(1940).max(2100);
const id = z.coerce.number().int().positive();

const EMPLOYMENT_STATUSES = ['unemployed', 'underemployed', 'employed', 'self_employed', 'student',
  'out_of_school_youth', 'farmer', 'fisherfolk', 'livelihood_seeker'];
const EMPLOYMENT_TYPES = ['full_time', 'part_time', 'contract', 'seasonal', 'internship', 'self_employment'];

const today = () => new Date().toISOString().slice(0, 10);

const updateProfile = z
  .object({
    firstName: reqText('First name', 80),
    middleName: optText(80),
    lastName: reqText('Last name', 80),
    suffix: optText(10),
    birthDate: optDate.refine((d) => !d || d < today(), 'Birth date must be in the past'),
    sex: z.enum(['female', 'male', 'prefer_not_to_say']).nullish(),
    phone: z.string().trim().regex(/^(\+63|0)9\d{9}$/, 'Use a PH mobile number like 09171234567').nullish()
      .or(z.literal('').transform(() => null)),
    barangayId: id,
    streetAddress: optText(200),
    employmentStatus: z.enum(EMPLOYMENT_STATUSES),
    educationLevelId: id.nullish(),
    headline: optText(160),
    preferredLocation: z.enum(['own_barangay', 'within_city', 'within_province', 'within_region', 'anywhere']),
    expectedSalaryMin: z.coerce.number().min(0).max(10_000_000).nullish(),
    workArrangement: z.enum(['onsite', 'remote', 'hybrid', 'any']),
    preferredEmploymentTypes: z.array(z.enum(EMPLOYMENT_TYPES)).max(EMPLOYMENT_TYPES.length).default([]),
    openToWork: z.boolean(),
    shareProfileWithEmployers: z.boolean(),
  })
  .strict();

const skills = z.object({
  skills: z
    .array(
      z.object({
        skillId: id,
        proficiency: z.coerce.number().int().min(1).max(4),
        yearsExperience: z.coerce.number().min(0).max(60).nullish(),
      })
    )
    .max(50, 'You can list up to 50 skills')
    .refine((a) => new Set(a.map((s) => s.skillId)).size === a.length, 'Each skill can only be listed once'),
});

const preferredCategories = z.object({
  categoryIds: z.array(id).max(10, 'Choose up to 10 categories')
    .refine((a) => new Set(a).size === a.length, 'Duplicate categories'),
});

const education = z
  .object({
    educationLevelId: id,
    schoolName: reqText('School name', 200),
    course: optText(200),
    yearStarted: year.nullish(),
    yearEnded: year.nullish(),
    isCompleted: z.boolean().default(true),
  })
  .strict()
  .refine((v) => !v.yearStarted || !v.yearEnded || v.yearEnded >= v.yearStarted, {
    message: 'End year cannot be before start year', path: ['yearEnded'],
  });

const experience = z
  .object({
    jobTitle: reqText('Job title / type of work', 160),
    employerName: optText(200),
    categoryId: id.nullish(),
    startDate: isoDate,
    endDate: optDate,
    isCurrent: z.boolean().default(false),
    description: optText(2000),
  })
  .strict()
  .refine((v) => !(v.isCurrent && v.endDate), { message: 'Leave the end date empty for current work', path: ['endDate'] })
  .refine((v) => v.isCurrent || v.endDate, { message: 'Enter an end date, or mark it as current work', path: ['endDate'] })
  .refine((v) => !v.endDate || v.endDate >= v.startDate, { message: 'End date cannot be before start date', path: ['endDate'] })
  .refine((v) => v.startDate <= today(), { message: 'Start date cannot be in the future', path: ['startDate'] });

const certification = z
  .object({
    name: reqText('Certificate name', 200),
    issuingBody: optText(200),
    credentialNumber: optText(100),
    issuedDate: optDate,
    expiryDate: optDate,
  })
  .strict()
  .refine((v) => !v.issuedDate || !v.expiryDate || v.expiryDate >= v.issuedDate, {
    message: 'Expiry date cannot be before issue date', path: ['expiryDate'],
  });

const uuidParam = z.object({ id: z.uuid('Invalid id') });

const staffList = z.object({
  q: z.string().trim().max(100).optional(),
  barangayId: id.optional(),
  employmentStatus: z.enum(EMPLOYMENT_STATUSES).optional(),
  page: z.coerce.number().int().min(1).default(1),
  pageSize: z.coerce.number().int().min(1).max(100).default(20),
});

module.exports = { updateProfile, skills, preferredCategories, education, experience, certification, uuidParam, staffList };

// ---------- staff-assisted registration ----------
const realEmail = z.string().trim().toLowerCase().pipe(z.email('Enter a valid e-mail address')).pipe(z.string().max(254))
  .refine((e) => !e.endsWith('.invalid'), 'Enter a real e-mail address');

const assistedRegister = z
  .object({
    firstName: reqText('First name', 80),
    middleName: optText(80),
    lastName: reqText('Last name', 80),
    suffix: optText(10),
    birthDate: optDate.refine((d) => !d || d < today(), 'Birth date must be in the past'),
    sex: z.enum(['female', 'male', 'prefer_not_to_say']).nullish(),
    barangayId: id,
    streetAddress: optText(200),
    employmentStatus: z.enum(EMPLOYMENT_STATUSES),
    email: realEmail.nullish().or(z.literal('').transform(() => null)),
    phone: z.string().trim().regex(/^(\+63|0)9\d{9}$/, 'Use a PH mobile number like 09171234567').nullish()
      .or(z.literal('').transform(() => null)),
    consentMethod: z.enum(['in_person', 'paper_form'], 'Choose how the resident gave consent'),
    consentConfirmed: z.literal(true, 'Confirm that the resident agreed to the privacy notice'),
    allowDuplicate: z.boolean().default(false),
  })
  .strict();

const onlineAccess = z.object({ email: realEmail }).strict();

module.exports.assistedRegister = assistedRegister;
module.exports.onlineAccess = onlineAccess;
module.exports.EMPLOYMENT_STATUSES = EMPLOYMENT_STATUSES;

const certificateDecision = z.object({
  decision: z.enum(['verified', 'rejected'], 'Choose verified or not verified'),
  note: z.string().trim().max(300).nullish().transform((v) => v || null),
}).strict().refine((b) => b.decision === 'verified' || b.note, { message: 'Tell the resident why it could not be verified', path: ['note'] });
module.exports.certificateDecision = certificateDecision;
