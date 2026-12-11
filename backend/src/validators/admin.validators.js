'use strict';
const { z, id, reqText, optText, pagination } = require('./common');
const { phDate } = require('../utils/dates');

const isoDate = z.iso.date('Use the format YYYY-MM-DD');
const ROLES = ['resident', 'employer', 'training_provider', 'peso_officer', 'barangay_staff', 'super_admin'];
const STATUSES = ['pending', 'active', 'suspended', 'deactivated'];

const userParam = z.object({ id: z.uuid('Invalid id') });
const userList = z.object({
  q: z.string().trim().max(100).optional(),
  role: z.enum(ROLES).optional(),
  status: z.enum(STATUSES).optional(),
  ...pagination,
});
const createStaff = z.object({
  email: z.string().trim().toLowerCase().pipe(z.email('Enter a valid e-mail address')),
  displayName: reqText('Name', 160),
  role: z.enum(['peso_officer', 'barangay_staff', 'super_admin']),
  barangayIds: z.array(id).max(50).optional(),
});
const setStatus = z.object({ status: z.enum(['active', 'suspended', 'deactivated']), reason: optText(300) });
const setRole = z.object({ role: z.enum(['peso_officer', 'barangay_staff', 'super_admin']), reason: optText(300) });
const setBarangays = z.object({ barangayIds: z.array(id).max(50) });
const erase = z.object({
  reason: reqText('Reason', 300),
  confirm: z.literal('ERASE', { message: 'Type ERASE to confirm' }),
});

const auditList = z
  .object({
    from: isoDate.default(() => phDate(-6)),
    to: isoDate.default(() => phDate(0)),
    action: z.string().trim().max(80).optional(),
    actor: z.string().trim().max(100).optional(),
    entityType: z.string().trim().max(60).optional(),
    entityId: z.string().trim().max(100).optional(),
    page: z.coerce.number().int().min(1).default(1),
    pageSize: z.coerce.number().int().min(1).max(200).default(50),
  })
  .refine((v) => v.from <= v.to, { message: 'The start date must be on or before the end date', path: ['from'] });

const settingParam = z.object({ key: z.string().max(100) });
const settingBody = z.object({ value: z.union([z.number(), z.string()]) });

const eraseOwn = z.object({
  password: z.string().min(1, 'Enter your password').max(200),
  confirm: z.literal('DELETE', { message: 'Type DELETE to confirm' }),
});

module.exports = { userParam, userList, createStaff, setStatus, setRole, setBarangays, erase, auditList, settingParam, settingBody, eraseOwn };
