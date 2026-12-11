'use strict';
const { z, optText, reqText, id, phone, email, coordinates, bothOrNeither, pagination } = require('./common');
const { phDate } = require('../utils/dates');

const PROVIDER_TYPES = ['lgu_office', 'national_agency', 'ngo', 'cooperative', 'financial_institution', 'other'];
const ASSISTANCE_TYPES = ['starter_kit', 'grant', 'loan', 'training', 'equipment', 'market_access', 'mentoring', 'other'];
// Same codes as resident_profiles.employment_status, so targets can be matched to residents.
const BENEFICIARY_TYPES = [
  'unemployed', 'underemployed', 'employed', 'self_employed', 'student', 'out_of_school_youth', 'farmer', 'fisherfolk', 'livelihood_seeker',
];
const APPLICATION_STATUSES = [
  'submitted', 'under_review', 'eligibility_assessment', 'referred', 'approved', 'rejected', 'assistance_received', 'completed', 'withdrawn',
];
const isoDate = z.iso.date('Use the format YYYY-MM-DD');

const provider = z
  .object({
    name: reqText('Agency or organisation name', 200),
    providerType: z.enum(PROVIDER_TYPES),
    description: optText(3000),
    contactEmail: email,
    contactPhone: phone,
    address: optText(255),
    barangayId: id.nullish(),
    municipality: z.string().trim().min(1).max(120).default('Cabadbaran City'),
    ...coordinates,
  })
  .strict()
  .refine(bothOrNeither, { message: 'Enter both latitude and longitude, or neither', path: ['longitude'] });

const providerStatus = z
  .object({ status: z.enum(['verified', 'suspended']), locationVerified: z.boolean().default(false) })
  .strict();

const providerList = z.object({ status: z.enum(['pending', 'verified', 'rejected', 'suspended']).optional(), ...pagination });

const textList = (label, max) => z.array(z.string().trim().min(1).max(200)).max(max, `List up to ${max} ${label}`).default([]);

const programFields = {
  title: reqText('Programme title', 200),
  description: reqText('Description', 8000),
  categoryId: id,
  assistanceType: z.enum(ASSISTANCE_TYPES),
  eligibility: reqText('Eligibility', 3000),
  requiredDocuments: textList('documents', 20),
  targetBeneficiaries: z.array(z.enum(BENEFICIARY_TYPES)).max(BENEFICIARY_TYPES.length).default([])
    .refine((a) => new Set(a).size === a.length, 'Each group can only be listed once'),
  // Some programmes run year-round, so the deadline is optional; when given it must not be in the past.
  applicationDeadline: isoDate.refine((d) => d >= phDate(), 'The deadline cannot be in the past').nullish(),
  slots: z.coerce.number().int().min(1).max(10000).nullish(),
};

const createProgram = z.object({ providerId: z.uuid(), publish: z.boolean().default(false), ...programFields }).strict();
const updateProgram = z.object(programFields).strict();

const programSearch = z.object({
  q: z.string().trim().max(100).optional(),
  categoryId: id.optional(),
  assistanceType: z.enum(ASSISTANCE_TYPES).optional(),
  beneficiary: z.enum(BENEFICIARY_TYPES).optional(),
  sort: z.enum(['newest', 'deadline']).default('newest'),
  ...pagination,
});

const programStaffList = z.object({
  status: z.enum(['draft', 'approved', 'closed', 'expired']).optional(),
  providerId: z.uuid().optional(),
  ...pagination,
});

const apply = z.object({ businessIdea: optText(3000) }).strict();

const applicationStatus = z
  .object({
    status: z.enum(['under_review', 'eligibility_assessment', 'referred', 'approved', 'rejected', 'assistance_received', 'completed']),
    note: optText(1000), // shown to the resident
    assessmentNotes: optText(3000), // officers only
    assistanceDetails: optText(2000),
  })
  .strict()
  .refine((v) => v.status !== 'assistance_received' || v.assistanceDetails, {
    message: 'Describe the assistance given (e.g. starter kit items, amount released)', path: ['assistanceDetails'],
  })
  .refine((v) => v.status !== 'rejected' || v.note, { message: 'Tell the applicant the reason', path: ['note'] });

const applicationsQuery = z.object({ status: z.enum(APPLICATION_STATUSES).optional(), ...pagination });

module.exports = {
  provider, providerStatus, providerList, createProgram, updateProgram, programSearch, programStaffList,
  apply, applicationStatus, applicationsQuery, PROVIDER_TYPES, ASSISTANCE_TYPES, BENEFICIARY_TYPES,
};

const documentUpload = z.object({ label: z.string().trim().min(1, 'Say which document this is').max(120) });
const documentParams = z.object({ id: z.uuid('Invalid id'), docId: z.uuid('Invalid id') });
module.exports.documentUpload = documentUpload;
module.exports.documentParams = documentParams;
