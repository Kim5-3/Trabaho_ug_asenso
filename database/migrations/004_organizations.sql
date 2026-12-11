-- 004: Businesses (employers), training providers, livelihood providers, service locations

CREATE TABLE businesses (
  id                    uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  owner_user_id         uuid NOT NULL REFERENCES users(id),
  name                  varchar(200) NOT NULL,
  trade_name            varchar(200),
  business_type         varchar(40) NOT NULL CHECK (business_type IN (
                          'sole_proprietorship', 'partnership', 'corporation', 'cooperative',
                          'government', 'ngo', 'other')),
  industry              varchar(120),
  registration_number   varchar(80),           -- DTI / SEC / CDA number as declared; confirmed during verification
  description           text,
  contact_email         citext,
  contact_phone         varchar(20),
  website               varchar(255),
  address               varchar(255) NOT NULL,
  barangay_id           int REFERENCES barangays(id),
  municipality          varchar(120) NOT NULL DEFAULT 'Cabadbaran City',
  location              geography(Point, 4326),
  location_verified     boolean NOT NULL DEFAULT false,
  verification_status   verification_status NOT NULL DEFAULT 'pending',
  verification_notes    text,
  verified_by           uuid REFERENCES users(id) ON DELETE SET NULL,
  verified_at           timestamptz,
  data_origin           data_origin NOT NULL DEFAULT 'live',
  created_at            timestamptz NOT NULL DEFAULT now(),
  updated_at            timestamptz NOT NULL DEFAULT now(),
  deleted_at            timestamptz
);
CREATE INDEX businesses_status_idx ON businesses (verification_status) WHERE deleted_at IS NULL;
CREATE INDEX businesses_location_gix ON businesses USING gist (location);
CREATE INDEX businesses_barangay_idx ON businesses (barangay_id);
CREATE TRIGGER businesses_updated BEFORE UPDATE ON businesses FOR EACH ROW EXECUTE FUNCTION set_updated_at();

-- Employer user accounts that may act for a business (the owner plus HR staff).
CREATE TABLE employer_members (
  business_id  uuid NOT NULL REFERENCES businesses(id) ON DELETE CASCADE,
  user_id      uuid NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  position     varchar(120),
  is_owner     boolean NOT NULL DEFAULT false,
  created_at   timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY (business_id, user_id)
);
CREATE INDEX employer_members_user_idx ON employer_members (user_id);

CREATE TABLE training_providers (
  id                    uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  owner_user_id         uuid NOT NULL REFERENCES users(id),
  name                  varchar(200) NOT NULL,
  provider_type         varchar(40) NOT NULL CHECK (provider_type IN (
                          'tvi_private', 'tvi_public', 'school', 'university', 'government_agency',
                          'ngo', 'enterprise_based', 'other')),
  accreditation_claim   text,       -- as declared by provider; NOT shown as accreditation until verified
  description           text,
  contact_email         citext,
  contact_phone         varchar(20),
  address               varchar(255) NOT NULL,
  barangay_id           int REFERENCES barangays(id),
  municipality          varchar(120) NOT NULL DEFAULT 'Cabadbaran City',
  location              geography(Point, 4326),
  location_verified     boolean NOT NULL DEFAULT false,
  verification_status   verification_status NOT NULL DEFAULT 'pending',
  verification_notes    text,
  verified_by           uuid REFERENCES users(id) ON DELETE SET NULL,
  verified_at           timestamptz,
  data_origin           data_origin NOT NULL DEFAULT 'live',
  created_at            timestamptz NOT NULL DEFAULT now(),
  updated_at            timestamptz NOT NULL DEFAULT now(),
  deleted_at            timestamptz
);
CREATE INDEX training_providers_location_gix ON training_providers USING gist (location);
CREATE INDEX training_providers_owner_idx ON training_providers (owner_user_id);
CREATE TRIGGER training_providers_updated BEFORE UPDATE ON training_providers FOR EACH ROW EXECUTE FUNCTION set_updated_at();

-- Livelihood providers are typically agencies (e.g. city livelihood office, DOLE, DTI, DA, BFAR, NGOs, cooperatives).
-- They are encoded and maintained by PESO / admin; they may optionally have a user account.
CREATE TABLE livelihood_providers (
  id                    uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  name                  varchar(200) NOT NULL,
  provider_type         varchar(40) NOT NULL CHECK (provider_type IN (
                          'lgu_office', 'national_agency', 'ngo', 'cooperative', 'financial_institution', 'other')),
  description           text,
  contact_email         citext,
  contact_phone         varchar(20),
  address               varchar(255),
  barangay_id           int REFERENCES barangays(id),
  municipality          varchar(120) NOT NULL DEFAULT 'Cabadbaran City',
  location              geography(Point, 4326),
  location_verified     boolean NOT NULL DEFAULT false,
  verification_status   verification_status NOT NULL DEFAULT 'pending',
  verified_by           uuid REFERENCES users(id) ON DELETE SET NULL,
  verified_at           timestamptz,
  managed_by_user_id    uuid REFERENCES users(id) ON DELETE SET NULL,
  data_origin           data_origin NOT NULL DEFAULT 'live',
  created_at            timestamptz NOT NULL DEFAULT now(),
  updated_at            timestamptz NOT NULL DEFAULT now(),
  deleted_at            timestamptz
);
CREATE INDEX livelihood_providers_location_gix ON livelihood_providers USING gist (location);
CREATE TRIGGER livelihood_providers_updated BEFORE UPDATE ON livelihood_providers FOR EACH ROW EXECUTE FUNCTION set_updated_at();

-- Employment service offices and other public service points (PESO office, barangay halls, etc.).
CREATE TABLE service_locations (
  id                 uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  name               varchar(200) NOT NULL,
  location_type      varchar(40) NOT NULL CHECK (location_type IN (
                       'peso_office', 'barangay_hall', 'livelihood_office', 'training_center', 'government_office', 'other')),
  address            varchar(255),
  barangay_id        int REFERENCES barangays(id),
  location           geography(Point, 4326),
  location_verified  boolean NOT NULL DEFAULT false,
  contact_info       varchar(255),
  office_hours       varchar(255),
  is_active          boolean NOT NULL DEFAULT true,
  data_origin        data_origin NOT NULL DEFAULT 'live',
  created_by         uuid REFERENCES users(id) ON DELETE SET NULL,
  created_at         timestamptz NOT NULL DEFAULT now(),
  updated_at         timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX service_locations_location_gix ON service_locations USING gist (location);
CREATE TRIGGER service_locations_updated BEFORE UPDATE ON service_locations FOR EACH ROW EXECUTE FUNCTION set_updated_at();

-- Documents submitted for verification of a business or training provider.
CREATE TABLE verification_documents (
  id            uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  business_id   uuid REFERENCES businesses(id) ON DELETE CASCADE,
  training_provider_id uuid REFERENCES training_providers(id) ON DELETE CASCADE,
  file_id       uuid NOT NULL REFERENCES files(id) ON DELETE CASCADE,
  document_type varchar(60) NOT NULL,      -- e.g. 'dti_registration', 'mayors_permit', 'bir_registration', 'tesda_registration'
  review_status verification_status NOT NULL DEFAULT 'pending',
  reviewed_by   uuid REFERENCES users(id) ON DELETE SET NULL,
  reviewed_at   timestamptz,
  created_at    timestamptz NOT NULL DEFAULT now(),
  CHECK (num_nonnulls(business_id, training_provider_id) = 1)
);
