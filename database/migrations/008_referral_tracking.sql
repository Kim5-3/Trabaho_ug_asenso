-- 008: Referral slips and outcome confirmation (Module 10)

-- Referrals: a slip reference that can be checked by the receiving office, an optional note printed on the slip,
-- and when/by whom the referral was acknowledged or closed.
ALTER TABLE referrals
  ADD COLUMN reference_no     varchar(12),
  ADD COLUMN slip_note        text,
  ADD COLUMN acknowledged_at  timestamptz,
  ADD COLUMN closed_at        timestamptz,
  ADD COLUMN closed_by        uuid REFERENCES users(id) ON DELETE SET NULL;

UPDATE referrals SET reference_no = upper(substr(replace(gen_random_uuid()::text, '-', ''), 1, 10)) WHERE reference_no IS NULL;
ALTER TABLE referrals ALTER COLUMN reference_no SET NOT NULL;
CREATE UNIQUE INDEX referrals_reference_uq ON referrals (reference_no);
CREATE INDEX referrals_status_idx ON referrals (status, created_at DESC);

-- At most one active referral per resident and opportunity.
CREATE UNIQUE INDEX referrals_active_vacancy_uq ON referrals (resident_id, vacancy_id)
  WHERE vacancy_id IS NOT NULL AND status IN ('open', 'acknowledged', 'in_progress');
CREATE UNIQUE INDEX referrals_active_training_uq ON referrals (resident_id, training_program_id)
  WHERE training_program_id IS NOT NULL AND status IN ('open', 'acknowledged', 'in_progress');
CREATE UNIQUE INDEX referrals_active_livelihood_uq ON referrals (resident_id, livelihood_program_id)
  WHERE livelihood_program_id IS NOT NULL AND status IN ('open', 'acknowledged', 'in_progress');

-- Outcomes: reviewed by PESO. confirmed_by / confirmed_at record the reviewer and time of either decision.
ALTER TABLE employment_outcomes
  ADD COLUMN review_status  varchar(12) NOT NULL DEFAULT 'pending' CHECK (review_status IN ('pending', 'confirmed', 'rejected')),
  ADD COLUMN review_note    text,
  ADD COLUMN employer_name  varchar(200),   -- employer outside the system (self-reported or recorded by PESO)
  ADD COLUMN referral_id    uuid REFERENCES referrals(id) ON DELETE SET NULL;

-- Livelihood assistance is recorded by PESO itself, so those outcomes are already confirmed.
UPDATE employment_outcomes
   SET review_status = 'confirmed', confirmed_by = reported_by, confirmed_at = created_at
 WHERE outcome_type = 'livelihood_started' AND review_status = 'pending';

CREATE INDEX employment_outcomes_review_idx ON employment_outcomes (review_status, created_at DESC);
CREATE INDEX employment_outcomes_referral_idx ON employment_outcomes (referral_id) WHERE referral_id IS NOT NULL;
