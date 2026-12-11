-- 005: Job vacancies, requirements, applications, status history

CREATE DOMAIN listing_status AS text
  CHECK (VALUE IN ('draft', 'pending_approval', 'approved', 'rejected', 'closed', 'expired'));

CREATE TABLE job_vacancies (
  id                      uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  business_id             uuid NOT NULL REFERENCES businesses(id),
  posted_by               uuid NOT NULL REFERENCES users(id),
  title                   varchar(160) NOT NULL,
  description             text NOT NULL,
  category_id             int NOT NULL REFERENCES job_categories(id),
  min_education_level_id  smallint REFERENCES education_levels(id),
  education_mandatory     boolean NOT NULL DEFAULT false,
  min_experience_months   smallint NOT NULL DEFAULT 0 CHECK (min_experience_months >= 0),
  experience_mandatory    boolean NOT NULL DEFAULT false,
  salary_min              numeric(10,2) CHECK (salary_min >= 0),
  salary_max              numeric(10,2) CHECK (salary_max >= 0),
  salary_period           varchar(10) NOT NULL DEFAULT 'monthly' CHECK (salary_period IN ('hourly', 'daily', 'monthly', 'project')),
  employment_type         varchar(20) NOT NULL CHECK (employment_type IN ('full_time', 'part_time', 'contract', 'seasonal', 'internship')),
  work_arrangement        varchar(20) NOT NULL DEFAULT 'onsite' CHECK (work_arrangement IN ('onsite', 'remote', 'hybrid')),
  address                 varchar(255),
  barangay_id             int REFERENCES barangays(id),
  municipality            varchar(120) NOT NULL DEFAULT 'Cabadbaran City',
  location                geography(Point, 4326),
  location_verified       boolean NOT NULL DEFAULT false,
  openings                smallint NOT NULL DEFAULT 1 CHECK (openings > 0),
  application_deadline    date NOT NULL,
  status                  listing_status NOT NULL DEFAULT 'draft',
  review_notes            text,
  reviewed_by             uuid REFERENCES users(id) ON DELETE SET NULL,
  reviewed_at             timestamptz,
  published_at            timestamptz,
  closed_at               timestamptz,
  data_origin             data_origin NOT NULL DEFAULT 'live',
  created_at              timestamptz NOT NULL DEFAULT now(),
  updated_at              timestamptz NOT NULL DEFAULT now(),
  deleted_at              timestamptz,
  CHECK (salary_max IS NULL OR salary_min IS NULL OR salary_max >= salary_min)
);
CREATE INDEX job_vacancies_public_idx ON job_vacancies (status, application_deadline) WHERE deleted_at IS NULL;
CREATE INDEX job_vacancies_business_idx ON job_vacancies (business_id);
CREATE INDEX job_vacancies_category_idx ON job_vacancies (category_id);
CREATE INDEX job_vacancies_location_gix ON job_vacancies USING gist (location);
CREATE INDEX job_vacancies_fts_idx ON job_vacancies USING gin (to_tsvector('simple', title || ' ' || description));
CREATE TRIGGER job_vacancies_updated BEFORE UPDATE ON job_vacancies FOR EACH ROW EXECUTE FUNCTION set_updated_at();

-- Skill requirements of a vacancy (the "job_requirements" of the spec).
CREATE TABLE job_vacancy_skills (
  vacancy_id       uuid NOT NULL REFERENCES job_vacancies(id) ON DELETE CASCADE,
  skill_id         int  NOT NULL REFERENCES skills(id),
  is_mandatory     boolean NOT NULL DEFAULT false,
  min_proficiency  smallint NOT NULL DEFAULT 1 CHECK (min_proficiency BETWEEN 1 AND 4),
  PRIMARY KEY (vacancy_id, skill_id)
);
CREATE INDEX job_vacancy_skills_skill_idx ON job_vacancy_skills (skill_id);

CREATE TABLE job_applications (
  id                   uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  vacancy_id           uuid NOT NULL REFERENCES job_vacancies(id),
  resident_id          uuid NOT NULL REFERENCES resident_profiles(user_id),
  status               varchar(20) NOT NULL DEFAULT 'submitted' CHECK (status IN (
                         'submitted', 'under_review', 'shortlisted', 'interview', 'hired', 'not_selected', 'withdrawn')),
  cover_note           text,
  match_score_at_apply numeric(5,4) CHECK (match_score_at_apply BETWEEN 0 AND 1),
  referral_id          uuid,   -- FK added in 006 once referrals exists
  submitted_at         timestamptz NOT NULL DEFAULT now(),
  updated_at           timestamptz NOT NULL DEFAULT now(),
  UNIQUE (vacancy_id, resident_id)
);
CREATE INDEX job_applications_resident_idx ON job_applications (resident_id);
CREATE INDEX job_applications_vacancy_status_idx ON job_applications (vacancy_id, status);
CREATE TRIGGER job_applications_updated BEFORE UPDATE ON job_applications FOR EACH ROW EXECUTE FUNCTION set_updated_at();

-- Timeline of status changes for job, training and livelihood applications.
CREATE TABLE application_status_history (
  id                bigserial PRIMARY KEY,
  application_type  varchar(20) NOT NULL CHECK (application_type IN ('job', 'training', 'livelihood')),
  application_id    uuid NOT NULL,
  from_status       varchar(30),
  to_status         varchar(30) NOT NULL,
  changed_by        uuid REFERENCES users(id) ON DELETE SET NULL,
  note              text,
  changed_at        timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX application_status_history_app_idx ON application_status_history (application_type, application_id, changed_at);
