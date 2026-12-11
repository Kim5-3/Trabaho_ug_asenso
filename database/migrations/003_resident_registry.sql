-- 003: Community Employment Registry (resident profiles)

CREATE TABLE resident_profiles (
  user_id               uuid PRIMARY KEY REFERENCES users(id) ON DELETE CASCADE,
  first_name            varchar(80)  NOT NULL,
  middle_name           varchar(80),
  last_name             varchar(80)  NOT NULL,
  suffix                varchar(10),
  birth_date            date CHECK (birth_date > DATE '1900-01-01'),
  sex                   varchar(20) CHECK (sex IN ('female', 'male', 'prefer_not_to_say')),
  barangay_id           int REFERENCES barangays(id),
  street_address        varchar(200),             -- private; never shown on maps or to employers
  employment_status     varchar(30) NOT NULL DEFAULT 'unemployed' CHECK (employment_status IN (
                          'unemployed', 'underemployed', 'employed', 'self_employed', 'student',
                          'out_of_school_youth', 'farmer', 'fisherfolk', 'livelihood_seeker')),
  education_level_id    smallint REFERENCES education_levels(id),
  headline              varchar(160),             -- short skills-based summary for residents without a resume
  preferred_location    varchar(20) NOT NULL DEFAULT 'within_city'
                        CHECK (preferred_location IN ('own_barangay', 'within_city', 'within_province', 'within_region', 'anywhere')),
  expected_salary_min   numeric(10,2) CHECK (expected_salary_min >= 0),
  work_arrangement      varchar(20) NOT NULL DEFAULT 'any' CHECK (work_arrangement IN ('onsite', 'remote', 'hybrid', 'any')),
  preferred_employment_types text[] NOT NULL DEFAULT '{}'::text[],
  open_to_work          boolean NOT NULL DEFAULT true,
  share_profile_with_employers boolean NOT NULL DEFAULT true,  -- shown only to employers of vacancies the resident applied to
  assisted_by_user_id   uuid REFERENCES users(id) ON DELETE SET NULL,  -- barangay staff who encoded on the resident's behalf
  created_at            timestamptz NOT NULL DEFAULT now(),
  updated_at            timestamptz NOT NULL DEFAULT now(),
  CHECK (preferred_employment_types <@ ARRAY['full_time','part_time','contract','seasonal','internship','self_employment']::text[])
);
CREATE INDEX resident_profiles_barangay_idx ON resident_profiles (barangay_id);
CREATE INDEX resident_profiles_status_idx ON resident_profiles (employment_status);
CREATE TRIGGER resident_profiles_updated BEFORE UPDATE ON resident_profiles FOR EACH ROW EXECUTE FUNCTION set_updated_at();

CREATE TABLE resident_preferred_categories (
  resident_id  uuid NOT NULL REFERENCES resident_profiles(user_id) ON DELETE CASCADE,
  category_id  int  NOT NULL REFERENCES job_categories(id) ON DELETE CASCADE,
  PRIMARY KEY (resident_id, category_id)
);

-- proficiency: 1 basic, 2 intermediate, 3 advanced, 4 expert
CREATE TABLE resident_skills (
  resident_id       uuid NOT NULL REFERENCES resident_profiles(user_id) ON DELETE CASCADE,
  skill_id          int  NOT NULL REFERENCES skills(id) ON DELETE CASCADE,
  proficiency       smallint NOT NULL DEFAULT 2 CHECK (proficiency BETWEEN 1 AND 4),
  years_experience  numeric(4,1) CHECK (years_experience >= 0),
  source            varchar(20) NOT NULL DEFAULT 'self_declared'
                    CHECK (source IN ('self_declared', 'training_completed', 'certified', 'work_experience')),
  created_at        timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY (resident_id, skill_id)
);
CREATE INDEX resident_skills_skill_idx ON resident_skills (skill_id);

CREATE TABLE educational_background (
  id                  uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  resident_id         uuid NOT NULL REFERENCES resident_profiles(user_id) ON DELETE CASCADE,
  education_level_id  smallint NOT NULL REFERENCES education_levels(id),
  school_name         varchar(200) NOT NULL,
  course              varchar(200),
  year_started        smallint CHECK (year_started BETWEEN 1940 AND 2100),
  year_ended          smallint CHECK (year_ended BETWEEN 1940 AND 2100),
  is_completed        boolean NOT NULL DEFAULT true,
  created_at          timestamptz NOT NULL DEFAULT now(),
  CHECK (year_ended IS NULL OR year_started IS NULL OR year_ended >= year_started)
);
CREATE INDEX educational_background_resident_idx ON educational_background (resident_id);

CREATE TABLE work_experiences (
  id             uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  resident_id    uuid NOT NULL REFERENCES resident_profiles(user_id) ON DELETE CASCADE,
  job_title      varchar(160) NOT NULL,
  employer_name  varchar(200),               -- free text; informal work allowed
  category_id    int REFERENCES job_categories(id),
  start_date     date NOT NULL,
  end_date       date,
  is_current     boolean NOT NULL DEFAULT false,
  description    text,
  created_at     timestamptz NOT NULL DEFAULT now(),
  CHECK (end_date IS NULL OR end_date >= start_date),
  CHECK (NOT (is_current AND end_date IS NOT NULL))
);
CREATE INDEX work_experiences_resident_idx ON work_experiences (resident_id);

CREATE TABLE certifications (
  id                   uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  resident_id          uuid NOT NULL REFERENCES resident_profiles(user_id) ON DELETE CASCADE,
  name                 varchar(200) NOT NULL,
  issuing_body         varchar(200),
  credential_number    varchar(100),
  issued_date          date,
  expiry_date          date,
  file_id              uuid REFERENCES files(id) ON DELETE SET NULL,
  verification_status  verification_status NOT NULL DEFAULT 'pending',
  verified_by          uuid REFERENCES users(id) ON DELETE SET NULL,
  verified_at          timestamptz,
  created_at           timestamptz NOT NULL DEFAULT now(),
  CHECK (expiry_date IS NULL OR issued_date IS NULL OR expiry_date >= issued_date)
);
CREATE INDEX certifications_resident_idx ON certifications (resident_id);
