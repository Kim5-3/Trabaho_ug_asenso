'use strict';
/**
 * Allowed status transitions, defined once and used by services and tests.
 * Any status not listed as a key is final.
 */
const JOB_APPLICATION = {
  // Transitions an employer may make.
  employer: {
    submitted: ['under_review', 'not_selected'],
    under_review: ['shortlisted', 'not_selected'],
    shortlisted: ['interview', 'not_selected'],
    interview: ['hired', 'not_selected'],
  },
  // A resident may withdraw before a final decision.
  withdrawableFrom: ['submitted', 'under_review', 'shortlisted', 'interview'],
  final: ['hired', 'not_selected', 'withdrawn'],
};

const TRAINING_ENROLLMENT = {
  // Transitions the training provider may make.
  provider: {
    applied: ['under_review', 'waitlisted', 'accepted', 'rejected'],
    under_review: ['waitlisted', 'accepted', 'rejected'],
    // When a slot opens, the provider accepts from the waiting list (normally the first in line).
    waitlisted: ['accepted', 'rejected'],
    accepted: ['enrolled', 'dropped'],
    enrolled: ['completed', 'dropped'],
  },
  // A resident may withdraw before being accepted (also from the waiting list).
  withdrawableFrom: ['applied', 'under_review', 'waitlisted'],
  // Statuses that occupy a slot.
  occupiesSlot: ['accepted', 'enrolled', 'completed'],
  final: ['rejected', 'completed', 'dropped', 'withdrawn'],
};

const LIVELIHOOD_APPLICATION = {
  // Transitions a PESO livelihood officer may record. 'referred' = sent to the provider agency, whose decision is then recorded.
  officer: {
    submitted: ['under_review', 'rejected'],
    under_review: ['eligibility_assessment', 'referred', 'approved', 'rejected'],
    eligibility_assessment: ['referred', 'approved', 'rejected'],
    referred: ['approved', 'rejected'],
    approved: ['assistance_received'],
    assistance_received: ['completed'],
  },
  withdrawableFrom: ['submitted', 'under_review', 'eligibility_assessment', 'referred'],
  occupiesSlot: ['approved', 'assistance_received', 'completed'],
  final: ['rejected', 'completed', 'withdrawn'],
};

const REFERRAL = {
  // Changes PESO / the referring staff member may record by hand.
  staff: {
    open: ['acknowledged', 'in_progress', 'closed_success', 'closed_unsuccessful', 'cancelled'],
    acknowledged: ['in_progress', 'closed_success', 'closed_unsuccessful', 'cancelled'],
    in_progress: ['closed_success', 'closed_unsuccessful', 'cancelled'],
  },
  active: ['open', 'acknowledged', 'in_progress'],
  final: ['closed_success', 'closed_unsuccessful', 'cancelled'],
  // Statuses of a linked application that close the referral automatically.
  closesOn: {
    job: { hired: 'closed_success', not_selected: 'closed_unsuccessful', withdrawn: 'closed_unsuccessful' },
    training: { completed: 'closed_success', rejected: 'closed_unsuccessful', dropped: 'closed_unsuccessful', withdrawn: 'closed_unsuccessful' },
    livelihood: { assistance_received: 'closed_success', rejected: 'closed_unsuccessful', withdrawn: 'closed_unsuccessful' },
  },
};

function canTransition(map, from, to) {
  return (map[from] || []).includes(to);
}

module.exports = { JOB_APPLICATION, TRAINING_ENROLLMENT, LIVELIHOOD_APPLICATION, REFERRAL, canTransition };
