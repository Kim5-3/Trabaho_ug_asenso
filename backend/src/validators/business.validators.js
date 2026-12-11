'use strict';
const { z, optText, reqText, id, phone, email, coordinates, bothOrNeither, pagination } = require('./common');

const BUSINESS_TYPES = ['sole_proprietorship', 'partnership', 'corporation', 'cooperative', 'government', 'ngo', 'other'];
const DOCUMENT_TYPES = ['dti_registration', 'sec_registration', 'cda_registration', 'mayors_permit', 'bir_registration', 'other'];

const business = z
  .object({
    name: reqText('Registered business name', 200),
    tradeName: optText(200),
    businessType: z.enum(BUSINESS_TYPES),
    industry: optText(120),
    registrationNumber: optText(80),
    description: optText(3000),
    contactEmail: email,
    contactPhone: phone,
    website: z.url({ protocol: /^https?$/, error: 'Enter a full web address starting with http:// or https://' }).max(255).nullish()
      .or(z.literal('').transform(() => null)),
    address: reqText('Business address', 255),
    barangayId: id.nullish(),
    municipality: z.string().trim().min(1).max(120).default('Cabadbaran City'),
    position: optText(120), // the submitting user's position in the business
    ...coordinates,
  })
  .strict()
  .refine(bothOrNeither, { message: 'Enter both latitude and longitude, or neither', path: ['longitude'] })
  .refine((v) => v.municipality !== 'Cabadbaran City' || v.barangayId, {
    message: 'Select the barangay for businesses in Cabadbaran City', path: ['barangayId'],
  });

const documentUpload = z.object({ documentType: z.enum(DOCUMENT_TYPES) });

const decision = z
  .object({
    decision: z.enum(['verified', 'rejected', 'suspended']),
    notes: optText(2000),
    locationVerified: z.boolean().default(false),
  })
  .strict()
  .refine((v) => v.decision === 'verified' || v.notes, {
    message: 'Explain the reason so the employer knows what to fix', path: ['notes'],
  });

const staffList = z.object({
  status: z.enum(['pending', 'verified', 'rejected', 'suspended']).optional(),
  q: z.string().trim().max(100).optional(),
  ...pagination,
});

const docParams = z.object({ id: z.uuid(), docId: z.uuid() });

module.exports = { business, documentUpload, decision, staffList, docParams, DOCUMENT_TYPES };
