'use strict';
const { z, optText, reqText, id, pagination } = require('./common');

const AUDIENCES = ['all', 'residents', 'employers', 'training_providers', 'staff'];

const inbox = z.object({ unread: z.enum(['true', 'false']).transform((v) => v === 'true').optional(), ...pagination });

const settings = z.object({ emailEnabled: z.boolean() }).strict();

// In-app paths only (e.g. /jobs or /livelihood/<id>), never external addresses.
const inAppLink = optText(255).refine((v) => v == null || /^\/(?!\/)[A-Za-z0-9\-._~/?=&%]*$/.test(v), 'Use a page of this site, starting with "/" (e.g. /jobs)');

const audience = {
  audience: z.enum(AUDIENCES),
  barangayId: id.nullish(),
};
const onlyResidentsByBarangay = (v) => v.barangayId == null || v.audience === 'residents';
const brgyMessage = { message: 'A barangay can only be chosen for residents', path: ['barangayId'] };

const announcement = z
  .object({ title: reqText('Title', 200), body: reqText('Message', 2000), link: inAppLink, ...audience })
  .strict()
  .refine(onlyResidentsByBarangay, brgyMessage);

const audienceQuery = z.object(audience).refine(onlyResidentsByBarangay, brgyMessage);

module.exports = { inbox, settings, announcement, audienceQuery, list: z.object({ ...pagination }), AUDIENCES };
