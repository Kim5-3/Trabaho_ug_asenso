'use strict';
const { z, optText, reqText, id, coordinates, bothOrNeither, pagination } = require('./common');

const LAYERS = ['jobs', 'training', 'livelihood', 'services'];
const PIN_ENTITY_TYPES = ['business', 'training_provider', 'livelihood_provider', 'vacancy', 'training_program', 'service_location'];
const LOCATION_TYPES = ['peso_office', 'barangay_hall', 'livelihood_office', 'training_center', 'government_office', 'other'];

const num = z.coerce.number().finite();
const features = z.object({
  layers: z.string().trim().default(LAYERS.join(','))
    .transform((s) => s.split(',').map((x) => x.trim()).filter(Boolean))
    .pipe(z.array(z.enum(LAYERS)).min(1)),
  // minLng,minLat,maxLng,maxLat
  bbox: z.string().trim()
    .transform((s) => s.split(',').map(Number))
    .pipe(z.tuple([num.min(-180).max(180), num.min(-90).max(90), num.min(-180).max(180), num.min(-90).max(90)]))
    .optional(),
});

const pinDecision = z.object({
  entityType: z.enum(PIN_ENTITY_TYPES),
  id: z.uuid(),
  decision: z.enum(['verify', 'clear']), // clear = remove a wrong pin
  note: optText(500),
}).strict();

const pendingPins = z.object({ entityType: z.enum(PIN_ENTITY_TYPES).optional(), ...pagination });

const serviceLocation = z.object({
  name: reqText('Name', 200),
  locationType: z.enum(LOCATION_TYPES),
  address: optText(255),
  barangayId: id.nullish(),
  contactInfo: optText(255),
  officeHours: optText(255),
  isActive: z.boolean().default(true),
  ...coordinates,
}).strict().refine(bothOrNeither, { message: 'Enter both latitude and longitude, or neither', path: ['longitude'] });

const barangayQuery = z.object({ barangayId: id.optional() });

const centroid = z.object({
  latitude: z.number().min(4.5).max(21.5).nullable(),
  longitude: z.number().min(116).max(127).nullable(),
  source: reqText('Source', 300), // e.g. "PSA PSGC 2024 shapefile" — kept in the audit log
}).strict().refine(bothOrNeither, { message: 'Enter both latitude and longitude, or neither', path: ['longitude'] });

module.exports = { features, pinDecision, pendingPins, serviceLocation, barangayQuery, centroid, LAYERS, PIN_ENTITY_TYPES, LOCATION_TYPES };
