'use strict';
const { z, optText, reqText, id, pagination } = require('./common');
const { phDate } = require('../utils/dates');

const REFERRAL_TYPES = ['job', 'training', 'livelihood', 'service'];
const REFERRAL_STATUSES = ['open', 'acknowledged', 'in_progress', 'closed_success', 'closed_unsuccessful', 'cancelled'];
const OUTCOME_TYPES = ['hired', 'self_employed', 'livelihood_started', 'training_completed', 'other'];
const SELF_REPORT_TYPES = ['hired', 'self_employed', 'other'];
const isoDate = z.iso.date('Use the format YYYY-MM-DD');

const createReferral = z
  .object({
    residentId: z.uuid('Choose a resident'),
    referralType: z.enum(REFERRAL_TYPES),
    targetId: z.uuid().nullish(),
    reason: reqText('Reason for the referral', 2000),
    slipNote: optText(1000),
  })
  .strict()
  .refine((v) => v.referralType === 'service' || v.targetId, { message: 'Choose what the resident is referred to', path: ['targetId'] })
  .refine((v) => v.referralType !== 'service' || v.targetId || v.slipNote, {
    message: 'For a referral to an office not listed, describe where the resident should go in the slip note', path: ['slipNote'],
  });

const referralStatus = z
  .object({ status: z.enum(['acknowledged', 'in_progress', 'closed_success', 'closed_unsuccessful', 'cancelled']), note: optText(2000) })
  .strict()
  .refine((v) => !['closed_success', 'closed_unsuccessful', 'cancelled'].includes(v.status) || v.note, {
    message: 'Add a note describing the result', path: ['note'],
  });

const referralList = z.object({
  status: z.enum(REFERRAL_STATUSES).optional(),
  active: z.enum(['true', 'false']).transform((v) => v === 'true').optional(),
  referralType: z.enum(REFERRAL_TYPES).optional(),
  barangayId: id.optional(),
  q: z.string().trim().max(100).optional(),
  mine: z.enum(['true', 'false']).transform((v) => v === 'true').optional(),
  ...pagination,
});

const myReferrals = z.object({ status: z.enum(REFERRAL_STATUSES).optional(), ...pagination });

// Slip codes are 10 characters; dashes/spaces typed by the user are ignored.
const referenceParam = z.object({
  ref: z.string().trim().toUpperCase().transform((v) => v.replace(/[\s-]/g, '')).pipe(z.string().regex(/^[A-Z0-9]{10}$/, 'Invalid reference')),
});

const notFuture = (days) => (v) => v == null || v <= phDate(days);
const startDate = isoDate.nullish().refine(notFuture(90), 'Start date cannot be more than 90 days ahead')
  .refine((v) => v == null || v >= '1950-01-01', 'Enter a valid start date');

const selfReport = z
  .object({
    outcomeType: z.enum(SELF_REPORT_TYPES),
    positionTitle: optText(160),
    employerName: optText(200),
    startDate,
    notes: optText(1000),
  })
  .strict()
  .refine((v) => v.outcomeType !== 'hired' || v.positionTitle, { message: 'Enter the job title', path: ['positionTitle'] });

const recordOutcome = z
  .object({
    residentId: z.uuid('Choose a resident'),
    outcomeType: z.enum(['hired', 'self_employed', 'other']),
    positionTitle: optText(160),
    employerName: optText(200),
    startDate,
    notes: optText(1000),
    referralId: z.uuid().nullish(),
  })
  .strict()
  .refine((v) => v.outcomeType !== 'hired' || v.positionTitle, { message: 'Enter the job title', path: ['positionTitle'] });

const reviewOutcome = z
  .object({ decision: z.enum(['confirmed', 'rejected']), note: optText(1000) })
  .strict()
  .refine((v) => v.decision !== 'rejected' || v.note, { message: 'Explain why the outcome is not confirmed', path: ['note'] });

const outcomeList = z.object({
  reviewStatus: z.enum(['pending', 'confirmed', 'rejected']).optional(),
  outcomeType: z.enum(OUTCOME_TYPES).optional(),
  barangayId: id.optional(),
  q: z.string().trim().max(100).optional(),
  ...pagination,
});

module.exports = {
  createReferral, referralStatus, referralList, myReferrals, referenceParam, selfReport, recordOutcome, reviewOutcome, outcomeList,
  REFERRAL_TYPES, OUTCOME_TYPES,
};
