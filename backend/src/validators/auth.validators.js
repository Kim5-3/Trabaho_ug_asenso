'use strict';
const { z } = require('zod');

const email = z.string().trim().toLowerCase().pipe(z.email('Enter a valid e-mail address')).pipe(z.string().max(254));

const password = z
  .string()
  .min(8, 'Password must be at least 8 characters')
  .max(128, 'Password must be at most 128 characters')
  .regex(/[A-Za-z]/, 'Password must contain a letter')
  .regex(/[0-9]/, 'Password must contain a number');

const name = (label) => z.string().trim().min(1, `${label} is required`).max(80);

const register = z
  .object({
    role: z.enum(['resident', 'employer', 'training_provider']),
    email,
    password,
    firstName: name('First name'),
    lastName: name('Last name'),
    phone: z.string().trim().regex(/^(\+63|0)9\d{9}$/, 'Use a PH mobile number like 09171234567').optional().or(z.literal('').transform(() => undefined)),
    barangayId: z.coerce.number().int().positive().optional(),
    employmentStatus: z
      .enum(['unemployed', 'underemployed', 'employed', 'self_employed', 'student', 'out_of_school_youth', 'farmer', 'fisherfolk', 'livelihood_seeker'])
      .optional(),
    privacyConsent: z.literal(true, { error: 'You must agree to the privacy notice to register' }),
    privacyConsentVersion: z.string().trim().min(1).max(20),
  })
  .refine((v) => v.role !== 'resident' || v.barangayId, { message: 'Barangay is required for residents', path: ['barangayId'] });

const login = z.object({ email, password: z.string().min(1, 'Password is required').max(128) });
const forgotPassword = z.object({ email });
const resetPassword = z.object({ token: z.string().min(20).max(200), password });
const changePassword = z.object({ currentPassword: z.string().min(1).max(128), newPassword: password });
const verifyEmail = z.object({ token: z.string().min(20).max(200) });

module.exports = { register, login, forgotPassword, resetPassword, changePassword, verifyEmail };
