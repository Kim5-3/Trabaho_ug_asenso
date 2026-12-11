-- 002: Users, roles, permissions, tokens, files, audit log

CREATE TABLE roles (
  id          smallserial PRIMARY KEY,
  code        varchar(40) NOT NULL UNIQUE,
  name        varchar(80) NOT NULL,
  description text,
  self_registrable boolean NOT NULL DEFAULT false   -- may a member of the public sign up with this role?
);

CREATE TABLE permissions (
  id          smallserial PRIMARY KEY,
  code        varchar(80) NOT NULL UNIQUE,
  description text NOT NULL
);

CREATE TABLE role_permissions (
  role_id        smallint NOT NULL REFERENCES roles(id) ON DELETE CASCADE,
  permission_id  smallint NOT NULL REFERENCES permissions(id) ON DELETE CASCADE,
  PRIMARY KEY (role_id, permission_id)
);

CREATE TABLE users (
  id                  uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  email               citext NOT NULL UNIQUE,
  phone               varchar(20),
  password_hash       text NOT NULL,
  role_id             smallint NOT NULL REFERENCES roles(id),
  status              varchar(20) NOT NULL DEFAULT 'active'
                      CHECK (status IN ('pending', 'active', 'suspended', 'deactivated')),
  display_name        varchar(160) NOT NULL,
  email_verified_at   timestamptz,
  last_login_at       timestamptz,
  failed_login_count  smallint NOT NULL DEFAULT 0,
  locked_until        timestamptz,
  password_changed_at timestamptz NOT NULL DEFAULT now(),
  privacy_consent_at  timestamptz,                    -- RA 10173 consent to the privacy notice
  privacy_consent_version varchar(20),
  data_origin         data_origin NOT NULL DEFAULT 'live',
  created_at          timestamptz NOT NULL DEFAULT now(),
  updated_at          timestamptz NOT NULL DEFAULT now(),
  deleted_at          timestamptz
);
CREATE INDEX users_role_idx ON users (role_id);
CREATE INDEX users_status_idx ON users (status) WHERE deleted_at IS NULL;
CREATE TRIGGER users_updated BEFORE UPDATE ON users FOR EACH ROW EXECUTE FUNCTION set_updated_at();

ALTER TABLE system_settings
  ADD CONSTRAINT system_settings_updated_by_fk FOREIGN KEY (updated_by) REFERENCES users(id) ON DELETE SET NULL;

-- Refresh, password-reset and email-verification tokens. Only a SHA-256 hash is stored.
CREATE TABLE auth_tokens (
  id          uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  user_id     uuid NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  type        varchar(20) NOT NULL CHECK (type IN ('refresh', 'password_reset', 'email_verify')),
  token_hash  char(64) NOT NULL UNIQUE,
  family_id   uuid,                 -- refresh-token rotation family, for reuse detection
  expires_at  timestamptz NOT NULL,
  used_at     timestamptz,
  revoked_at  timestamptz,
  user_agent  varchar(300),
  ip          inet,
  created_at  timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX auth_tokens_user_type_idx ON auth_tokens (user_id, type);

-- Barangay personnel may only act within assigned barangays.
CREATE TABLE barangay_staff_assignments (
  user_id      uuid NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  barangay_id  int  NOT NULL REFERENCES barangays(id) ON DELETE CASCADE,
  assigned_by  uuid REFERENCES users(id) ON DELETE SET NULL,
  assigned_at  timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY (user_id, barangay_id)
);

-- Uploaded files (verification documents, certificates). Stored outside the web root under a random name.
CREATE TABLE files (
  id             uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  owner_user_id  uuid NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  purpose        varchar(40) NOT NULL CHECK (purpose IN ('verification_document', 'certificate', 'requirement', 'other')),
  original_name  varchar(255) NOT NULL,
  stored_name    varchar(80) NOT NULL UNIQUE,
  mime_type      varchar(100) NOT NULL,
  size_bytes     integer NOT NULL CHECK (size_bytes > 0),
  sha256         char(64) NOT NULL,
  created_at     timestamptz NOT NULL DEFAULT now(),
  deleted_at     timestamptz
);
CREATE INDEX files_owner_idx ON files (owner_user_id);

CREATE TABLE audit_logs (
  id             bigserial PRIMARY KEY,
  actor_user_id  uuid REFERENCES users(id) ON DELETE SET NULL,
  action         varchar(80) NOT NULL,        -- e.g. 'business.verify', 'user.suspend', 'auth.login_failed'
  entity_type    varchar(60),
  entity_id      text,
  details        jsonb NOT NULL DEFAULT '{}'::jsonb,
  ip             inet,
  user_agent     varchar(300),
  created_at     timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX audit_logs_created_idx ON audit_logs (created_at DESC);
CREATE INDEX audit_logs_actor_idx ON audit_logs (actor_user_id);
CREATE INDEX audit_logs_entity_idx ON audit_logs (entity_type, entity_id);
