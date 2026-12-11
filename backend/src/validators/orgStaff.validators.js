'use strict';
const { z, optText, reqText } = require('./common');

const invite = z.object({
  displayName: reqText('Name', 160),
  email: z.string().trim().toLowerCase().pipe(z.email('Enter a valid e-mail address')).pipe(z.string().max(254)),
  position: optText(120),
});

const memberParams = z.object({ id: z.uuid('Invalid id'), userId: z.uuid('Invalid id') });

module.exports = { invite, memberParams };
