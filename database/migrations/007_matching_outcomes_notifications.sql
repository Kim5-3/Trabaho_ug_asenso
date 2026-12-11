-- 007: Recommendation runs and results, employment outcomes, notifications

-- One recommendation run for one resident with one algorithm and weight set.
CREATE TABLE recommendations (
  id            uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  resident_id   uuid NOT NULL REFERENCES resident_profiles(user_id) ON DELETE CASCADE,
  algorithm     varchar(20) NOT NULL CHECK (algorithm IN ('weighted', 'knn')),
  algorithm_version varchar(20) NOT NULL,
  parameters    jsonb NOT NULL DEFAULT '{}'::jsonb,   -- weights or k / feature config used
  candidate_count integer NOT NULL DEFAULT 0,
  created_at    timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX recommendations_resident_idx ON recommendations (resident_id, created_at DESC);

CREATE TABLE matching_results (
  recommendation_id  uuid NOT NULL REFERENCES recommendations(id) ON DELETE CASCADE,
  vacancy_id         uuid NOT NULL REFERENCES job_vacancies(id) ON DELETE CASCADE,
  rank               smallint NOT NULL CHECK (rank > 0),
  score              numeric(5,4) NOT NULL CHECK (score BETWEEN 0 AND 1),
  skills_score       numeric(5,4),
  education_score    numeric(5,4),
  experience_score   numeric(5,4),
  location_score     numeric(5,4),
  preference_score   numeric(5,4),
  explanation        jsonb NOT NULL DEFAULT '{}'::jsonb,  -- matched / partial / missing skills, unmet mandatory requirements
  meets_mandatory    boolean NOT NULL,
  PRIMARY KEY (recommendation_id, vacancy_id)
);
CREATE INDEX matching_results_vacancy_idx ON matching_results (vacancy_id);

CREATE TABLE employment_outcomes (
  id               uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  resident_id      uuid NOT NULL REFERENCES resident_profiles(user_id),
  outcome_type     varchar(30) NOT NULL CHECK (outcome_type IN ('hired', 'self_employed', 'livelihood_started', 'training_completed', 'other')),
  job_application_id uuid REFERENCES job_applications(id) ON DELETE SET NULL,
  business_id      uuid REFERENCES businesses(id) ON DELETE SET NULL,
  position_title   varchar(160),
  start_date       date,
  reported_by      uuid NOT NULL REFERENCES users(id),
  confirmed_by     uuid REFERENCES users(id) ON DELETE SET NULL,
  confirmed_at     timestamptz,
  notes            text,
  created_at       timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX employment_outcomes_resident_idx ON employment_outcomes (resident_id);
CREATE INDEX employment_outcomes_created_idx ON employment_outcomes (created_at);
CREATE UNIQUE INDEX employment_outcomes_application_uq ON employment_outcomes (job_application_id) WHERE job_application_id IS NOT NULL;

CREATE TABLE notifications (
  id          uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  user_id     uuid NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  type        varchar(40) NOT NULL,    -- e.g. 'application_status', 'new_recommendation', 'deadline_reminder', 'admin_alert'
  title       varchar(200) NOT NULL,
  body        text NOT NULL,
  link        varchar(255),            -- in-app route, e.g. '/applications/<id>'
  data        jsonb NOT NULL DEFAULT '{}'::jsonb,
  read_at     timestamptz,
  created_at  timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX notifications_user_unread_idx ON notifications (user_id, created_at DESC) WHERE read_at IS NULL;
CREATE INDEX notifications_user_idx ON notifications (user_id, created_at DESC);

-- External delivery attempts (email/SMS). Status reflects what the provider actually reported.
CREATE TABLE notification_deliveries (
  id                  bigserial PRIMARY KEY,
  notification_id     uuid NOT NULL REFERENCES notifications(id) ON DELETE CASCADE,
  channel             varchar(10) NOT NULL CHECK (channel IN ('email', 'sms')),
  status              varchar(20) NOT NULL CHECK (status IN ('queued', 'sent', 'failed', 'skipped_not_configured')),
  provider_message_id varchar(200),
  error               text,
  attempted_at        timestamptz NOT NULL DEFAULT now()
);
