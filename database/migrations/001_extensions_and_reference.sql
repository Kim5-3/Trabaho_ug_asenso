-- 001: Extensions, shared helpers, reference data
CREATE EXTENSION IF NOT EXISTS postgis;
CREATE EXTENSION IF NOT EXISTS citext;

-- Keeps updated_at current on every UPDATE.
CREATE OR REPLACE FUNCTION set_updated_at() RETURNS trigger AS $$
BEGIN
  NEW.updated_at := now();
  RETURN NEW;
END;
$$ LANGUAGE plpgsql;

-- Provenance of a record: real operational data, demonstration data, or automated test data.
CREATE DOMAIN data_origin AS text
  CHECK (VALUE IN ('live', 'demo', 'test'));

CREATE DOMAIN verification_status AS text
  CHECK (VALUE IN ('pending', 'verified', 'rejected', 'suspended'));

-- Barangays of Cabadbaran City (and, optionally, other LGUs for out-of-city listings).
CREATE TABLE barangays (
  id              serial PRIMARY KEY,
  psgc_code       varchar(10) UNIQUE,                 -- PSA Philippine Standard Geographic Code, once verified
  name            varchar(120) NOT NULL,
  city            varchar(120) NOT NULL DEFAULT 'Cabadbaran City',
  province        varchar(120) NOT NULL DEFAULT 'Agusan del Norte',
  centroid        geography(Point, 4326),             -- only set from a verified source
  boundary        geography(MultiPolygon, 4326),
  reference_verified boolean NOT NULL DEFAULT false,  -- name/code confirmed against PSGC
  is_active       boolean NOT NULL DEFAULT true,
  created_at      timestamptz NOT NULL DEFAULT now(),
  updated_at      timestamptz NOT NULL DEFAULT now(),
  UNIQUE (city, name)
);
CREATE INDEX barangays_centroid_gix ON barangays USING gist (centroid);
CREATE TRIGGER barangays_updated BEFORE UPDATE ON barangays FOR EACH ROW EXECUTE FUNCTION set_updated_at();

-- Ordered education levels; "rank" drives the education compatibility score.
CREATE TABLE education_levels (
  id    smallserial PRIMARY KEY,
  code  varchar(40) NOT NULL UNIQUE,
  name  varchar(120) NOT NULL,
  rank  smallint NOT NULL UNIQUE CHECK (rank >= 0)
);

CREATE TABLE job_categories (
  id         serial PRIMARY KEY,
  name       varchar(120) NOT NULL UNIQUE,
  is_active  boolean NOT NULL DEFAULT true,
  created_at timestamptz NOT NULL DEFAULT now()
);

CREATE TABLE skill_categories (
  id    serial PRIMARY KEY,
  name  varchar(120) NOT NULL UNIQUE
);

CREATE TABLE skills (
  id           serial PRIMARY KEY,
  name         citext NOT NULL UNIQUE,
  category_id  int REFERENCES skill_categories(id) ON DELETE SET NULL,
  description  text,
  is_active    boolean NOT NULL DEFAULT true,
  created_at   timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX skills_category_idx ON skills (category_id);

-- Training and livelihood programme categories share one table, distinguished by domain.
CREATE TABLE program_categories (
  id      serial PRIMARY KEY,
  domain  varchar(20) NOT NULL CHECK (domain IN ('training', 'livelihood')),
  name    varchar(120) NOT NULL,
  is_active boolean NOT NULL DEFAULT true,
  UNIQUE (domain, name)
);

-- Key/value system configuration (e.g. matching weights). Values are JSON.
CREATE TABLE system_settings (
  key         varchar(100) PRIMARY KEY,
  value       jsonb NOT NULL,
  description text,
  updated_by  uuid,          -- FK added after users exists (migration 002)
  updated_at  timestamptz NOT NULL DEFAULT now()
);
