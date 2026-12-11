'use strict';
const { z } = require('zod');

/** Trimmed optional text: '' and undefined become null. */
const optText = (max) => z.string().trim().max(max).nullish().transform((v) => (v === '' || v === undefined ? null : v));
const reqText = (label, max) => z.string().trim().min(1, `${label} is required`).max(max);
const id = z.coerce.number().int().positive();
const uuidParam = z.object({ id: z.uuid('Invalid id') });
const phone = z.string().trim().regex(/^(\+63|0)\d{9,10}$/, 'Use a PH number like 09171234567 or 0853xxxxxxx').nullish()
  .or(z.literal('').transform(() => null));
const email = z.string().trim().toLowerCase().pipe(z.email('Enter a valid e-mail address')).nullish()
  .or(z.literal('').transform(() => null));

/** Optional coordinate pair; both or neither. Bounded to the Philippines to catch swapped lat/lng. */
const coordinates = {
  latitude: z.coerce.number().min(4.5, 'Latitude must be within the Philippines').max(21.5, 'Latitude must be within the Philippines').nullish(),
  longitude: z.coerce.number().min(116, 'Longitude must be within the Philippines').max(127, 'Longitude must be within the Philippines').nullish(),
};
const bothOrNeither = (v) => (v.latitude == null) === (v.longitude == null);

const pagination = {
  page: z.coerce.number().int().min(1).default(1),
  pageSize: z.coerce.number().int().min(1).max(100).default(20),
};

module.exports = { z, optText, reqText, id, uuidParam, phone, email, coordinates, bothOrNeither, pagination };
