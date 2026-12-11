-- Waiting list for full training programmes: the provider moves applicants to 'waitlisted'; they are numbered by
-- when they were added (waitlisted_at) and accepted from there when a slot opens.

ALTER TABLE training_enrollments DROP CONSTRAINT training_enrollments_status_check;
ALTER TABLE training_enrollments ADD CONSTRAINT training_enrollments_status_check CHECK (status IN (
  'applied', 'under_review', 'waitlisted', 'accepted', 'rejected', 'enrolled', 'completed', 'dropped', 'withdrawn'));

ALTER TABLE training_enrollments ADD COLUMN waitlisted_at timestamptz;
COMMENT ON COLUMN training_enrollments.waitlisted_at IS 'When the applicant was put on the waiting list (orders the list); cleared when they leave it.';

CREATE INDEX training_enrollments_waitlist_idx ON training_enrollments (program_id, waitlisted_at) WHERE status = 'waitlisted';
