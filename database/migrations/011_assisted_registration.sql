-- Staff-assisted resident registration (barangay personnel / PESO encode a resident who has no account of their own).
-- How the resident's RA 10173 consent to the privacy notice was obtained:
--   online      the person ticked the notice themselves when registering
--   in_person   staff read/showed the notice and the resident agreed in person
--   paper_form  the resident signed the paper consent form (kept by the office)
ALTER TABLE users
  ADD COLUMN privacy_consent_method varchar(20)
    CHECK (privacy_consent_method IN ('online', 'in_person', 'paper_form'));

UPDATE users SET privacy_consent_method = 'online' WHERE privacy_consent_at IS NOT NULL;

COMMENT ON COLUMN users.privacy_consent_method IS 'How privacy consent was obtained: online, in_person or paper_form (staff-assisted).';
