'use strict';
// The platform serves Cabadbaran City: "today" and deadlines are evaluated in Philippine time.
const TZ = 'Asia/Manila';
const fmt = new Intl.DateTimeFormat('en-CA', { timeZone: TZ, year: 'numeric', month: '2-digit', day: '2-digit' });

/** 'YYYY-MM-DD' for today (or today + days) in Philippine time. */
function phDate(days = 0) {
  return fmt.format(new Date(Date.now() + days * 86_400_000));
}

module.exports = { phDate, TZ };
