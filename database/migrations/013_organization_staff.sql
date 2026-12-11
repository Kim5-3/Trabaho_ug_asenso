-- Staff accounts for employers and training providers.
-- employer_members already exists (owner + HR staff); training providers get the same membership table.
-- Each organisation has exactly one owner member, kept equal to the organisation's owner_user_id.

CREATE TABLE provider_members (
  provider_id  uuid NOT NULL REFERENCES training_providers(id) ON DELETE CASCADE,
  user_id      uuid NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  position     varchar(120),
  is_owner     boolean NOT NULL DEFAULT false,
  created_at   timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY (provider_id, user_id)
);
CREATE INDEX provider_members_user_idx ON provider_members (user_id);

INSERT INTO provider_members (provider_id, user_id, is_owner, created_at)
SELECT id, owner_user_id, true, created_at FROM training_providers;

CREATE UNIQUE INDEX employer_members_one_owner ON employer_members (business_id) WHERE is_owner;
CREATE UNIQUE INDEX provider_members_one_owner ON provider_members (provider_id) WHERE is_owner;

-- Who invited an organisation staff account (NULL for self-registered and staff-created accounts).
ALTER TABLE users ADD COLUMN invited_by uuid REFERENCES users(id) ON DELETE SET NULL;
COMMENT ON COLUMN users.invited_by IS 'Organisation owner who invited this staff account; such accounts are deactivated when removed from their last organisation.';
