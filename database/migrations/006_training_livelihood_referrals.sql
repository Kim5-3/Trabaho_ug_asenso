-- 006: Training programmes & enrollments, livelihood programmes & applications, referrals

CREATE TABLE training_programs (
  id                    uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  provider_id           uuid NOT NULL REFERENCES training_providers(id),
  created_by            uuid NOT NULL REFERENCES users(id),
  title                 varchar(200) NOT NULL,
  description           text NOT NULL,
  category_id           int NOT NULL REFERENCES program_categories(id),
  eligibility           text,
  min_education_level_id smallint REFERENCES education_levels(id),
  duration_hours        smallint CHECK (duration_hours > 0),
  schedule_text         varchar(255),
  start_date            date,
  end_date              date,
  delivery_mode         varchar(20) NOT NULL DEFAULT 'in_person' CHECK (delivery_mode IN ('in_person', 'online', 'blended')),
  address               varchar(255),
  barangay_id           int REFERENCES barangays(id),
  location              geography(Point, 4326),
  location_verified     boolean NOT NULL DEFAULT false,
  slots                 smallint NOT NULL CHECK (slots > 0),
  fee                   numeric(10,2) NOT NULL DEFAULT 0 CHECK (fee >= 0),
  application_deadline  date NOT NULL,
  status                listing_status NOT NULL DEFAULT 'draft',
  review_notes          text,
  reviewed_by           uuid REFERENCES users(id) ON DELETE SET NULL,
  reviewed_at           timestamptz,
  data_origin           data_origin NOT NULL DEFAULT 'live',
  created_at            timestamptz NOT NULL DEFAULT now(),
  updated_at            timestamptz NOT NULL DEFAULT now(),
  deleted_at            timestamptz,
  CHECK (end_date IS NULL OR start_date IS NULL OR end_date >= start_date)
);
CREATE INDEX training_programs_public_idx ON training_programs (status, application_deadline) WHERE deleted_at IS NULL;
CREATE INDEX training_programs_provider_idx ON training_programs (provider_id);
CREATE INDEX training_programs_location_gix ON training_programs USING gist (location);
CREATE TRIGGER training_programs_updated BEFORE UPDATE ON training_programs FOR EACH ROW EXECUTE FUNCTION set_updated_at();

-- Skills a programme teaches; used to recommend training for missing skills.
CREATE TABLE training_program_skills (
  program_id  uuid NOT NULL REFERENCES training_programs(id) ON DELETE CASCADE,
  skill_id    int  NOT NULL REFERENCES skills(id),
  PRIMARY KEY (program_id, skill_id)
);
CREATE INDEX training_program_skills_skill_idx ON training_program_skills (skill_id);

CREATE TABLE training_enrollments (
  id               uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  program_id       uuid NOT NULL REFERENCES training_programs(id),
  resident_id      uuid NOT NULL REFERENCES resident_profiles(user_id),
  status           varchar(20) NOT NULL DEFAULT 'applied' CHECK (status IN (
                     'applied', 'under_review', 'accepted', 'rejected', 'enrolled', 'completed', 'dropped', 'withdrawn')),
  motivation       text,
  completed_at     date,
  certificate_file_id uuid REFERENCES files(id) ON DELETE SET NULL,
  referral_id      uuid,
  applied_at       timestamptz NOT NULL DEFAULT now(),
  updated_at       timestamptz NOT NULL DEFAULT now(),
  UNIQUE (program_id, resident_id)
);
CREATE INDEX training_enrollments_resident_idx ON training_enrollments (resident_id);
CREATE TRIGGER training_enrollments_updated BEFORE UPDATE ON training_enrollments FOR EACH ROW EXECUTE FUNCTION set_updated_at();

CREATE TABLE livelihood_programs (
  id                    uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  provider_id           uuid NOT NULL REFERENCES livelihood_providers(id),
  created_by            uuid NOT NULL REFERENCES users(id),
  title                 varchar(200) NOT NULL,
  description           text NOT NULL,
  category_id           int NOT NULL REFERENCES program_categories(id),
  assistance_type       varchar(40) NOT NULL CHECK (assistance_type IN (
                          'starter_kit', 'grant', 'loan', 'training', 'equipment', 'market_access', 'mentoring', 'other')),
  eligibility           text NOT NULL,
  required_documents    text[] NOT NULL DEFAULT '{}'::text[],
  target_beneficiaries  text[] NOT NULL DEFAULT '{}'::text[],   -- e.g. {'farmer','fisherfolk','out_of_school_youth'}
  application_deadline  date,
  slots                 smallint CHECK (slots > 0),
  status                listing_status NOT NULL DEFAULT 'draft',
  review_notes          text,
  reviewed_by           uuid REFERENCES users(id) ON DELETE SET NULL,
  reviewed_at           timestamptz,
  data_origin           data_origin NOT NULL DEFAULT 'live',
  created_at            timestamptz NOT NULL DEFAULT now(),
  updated_at            timestamptz NOT NULL DEFAULT now(),
  deleted_at            timestamptz
);
CREATE INDEX livelihood_programs_public_idx ON livelihood_programs (status, application_deadline) WHERE deleted_at IS NULL;
CREATE TRIGGER livelihood_programs_updated BEFORE UPDATE ON livelihood_programs FOR EACH ROW EXECUTE FUNCTION set_updated_at();

CREATE TABLE livelihood_applications (
  id                 uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  program_id         uuid NOT NULL REFERENCES livelihood_programs(id),
  resident_id        uuid NOT NULL REFERENCES resident_profiles(user_id),
  status             varchar(30) NOT NULL DEFAULT 'submitted' CHECK (status IN (
                       'submitted', 'under_review', 'eligibility_assessment', 'referred', 'approved',
                       'rejected', 'assistance_received', 'completed', 'withdrawn')),
  business_idea      text,
  assessment_notes   text,          -- visible to officers only
  decided_by_provider boolean NOT NULL DEFAULT false,  -- approval/rejection recorded from the responsible provider
  assistance_details text,
  referral_id        uuid,
  submitted_at       timestamptz NOT NULL DEFAULT now(),
  updated_at         timestamptz NOT NULL DEFAULT now(),
  UNIQUE (program_id, resident_id)
);
CREATE INDEX livelihood_applications_resident_idx ON livelihood_applications (resident_id);
CREATE TRIGGER livelihood_applications_updated BEFORE UPDATE ON livelihood_applications FOR EACH ROW EXECUTE FUNCTION set_updated_at();

-- Referral of a resident to an opportunity or service, by PESO or barangay personnel.
CREATE TABLE referrals (
  id                     uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  resident_id            uuid NOT NULL REFERENCES resident_profiles(user_id),
  referred_by            uuid NOT NULL REFERENCES users(id),
  referral_type          varchar(20) NOT NULL CHECK (referral_type IN ('job', 'training', 'livelihood', 'service')),
  vacancy_id             uuid REFERENCES job_vacancies(id),
  training_program_id    uuid REFERENCES training_programs(id),
  livelihood_program_id  uuid REFERENCES livelihood_programs(id),
  service_location_id    uuid REFERENCES service_locations(id),
  reason                 text NOT NULL,
  status                 varchar(20) NOT NULL DEFAULT 'open' CHECK (status IN ('open', 'acknowledged', 'in_progress', 'closed_success', 'closed_unsuccessful', 'cancelled')),
  outcome_notes          text,
  created_at             timestamptz NOT NULL DEFAULT now(),
  updated_at             timestamptz NOT NULL DEFAULT now(),
  CHECK (
    (referral_type = 'job'        AND vacancy_id IS NOT NULL) OR
    (referral_type = 'training'   AND training_program_id IS NOT NULL) OR
    (referral_type = 'livelihood' AND livelihood_program_id IS NOT NULL) OR
    (referral_type = 'service')
  )
);
CREATE INDEX referrals_resident_idx ON referrals (resident_id);
CREATE INDEX referrals_referred_by_idx ON referrals (referred_by);
CREATE TRIGGER referrals_updated BEFORE UPDATE ON referrals FOR EACH ROW EXECUTE FUNCTION set_updated_at();

ALTER TABLE job_applications        ADD CONSTRAINT job_applications_referral_fk        FOREIGN KEY (referral_id) REFERENCES referrals(id) ON DELETE SET NULL;
ALTER TABLE training_enrollments    ADD CONSTRAINT training_enrollments_referral_fk    FOREIGN KEY (referral_id) REFERENCES referrals(id) ON DELETE SET NULL;
ALTER TABLE livelihood_applications ADD CONSTRAINT livelihood_applications_referral_fk FOREIGN KEY (referral_id) REFERENCES referrals(id) ON DELETE SET NULL;
