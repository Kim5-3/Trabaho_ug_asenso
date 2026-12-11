-- Resident document uploads: certificate files (certifications.file_id already exists) and documents attached to
-- livelihood applications. Files themselves live in `files` (type checked from their bytes, stored outside the web root).

CREATE TABLE livelihood_application_documents (
  id              uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  application_id  uuid NOT NULL REFERENCES livelihood_applications(id) ON DELETE CASCADE,
  file_id         uuid NOT NULL UNIQUE REFERENCES files(id) ON DELETE CASCADE,
  document_label  varchar(120) NOT NULL,   -- one of the programme's required documents, or the resident's own label
  created_at      timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX livelihood_application_documents_app_idx ON livelihood_application_documents (application_id);

-- PESO checks resident certificates against the uploaded copy. On a fresh install the seed grants it
-- (roles are created by the seed, after migrations); on an existing database this grants it now.
INSERT INTO permissions (code, description)
VALUES ('certificates.verify', 'Verify or reject residents'' certificates')
ON CONFLICT (code) DO NOTHING;

INSERT INTO role_permissions (role_id, permission_id)
SELECT r.id, p.id FROM roles r JOIN permissions p ON p.code = 'certificates.verify'
 WHERE r.code IN ('peso_officer', 'super_admin')
ON CONFLICT DO NOTHING;
