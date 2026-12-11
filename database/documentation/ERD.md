# Entity-Relationship Diagram

Source of truth: `database/migrations/*.sql`. Diagram groups tables by domain; timestamps and some descriptive columns are omitted for readability.

```mermaid
erDiagram
  roles ||--o{ users : has
  roles ||--o{ role_permissions : grants
  permissions ||--o{ role_permissions : in
  users ||--o{ auth_tokens : owns
  users ||--o{ audit_logs : performs
  users ||--o{ files : uploads
  users ||--o{ barangay_staff_assignments : assigned
  barangays ||--o{ barangay_staff_assignments : covers

  users ||--o| resident_profiles : "is (resident)"
  barangays ||--o{ resident_profiles : "lives in"
  education_levels ||--o{ resident_profiles : highest
  resident_profiles ||--o{ resident_skills : has
  skills ||--o{ resident_skills : ""
  skill_categories ||--o{ skills : groups
  resident_profiles ||--o{ educational_background : ""
  resident_profiles ||--o{ work_experiences : ""
  resident_profiles ||--o{ certifications : ""
  resident_profiles ||--o{ resident_preferred_categories : prefers
  job_categories ||--o{ resident_preferred_categories : ""

  users ||--o{ businesses : owns
  businesses ||--o{ employer_members : staff
  users ||--o{ employer_members : ""
  businesses ||--o{ verification_documents : submits
  training_providers ||--o{ verification_documents : submits
  files ||--o{ verification_documents : ""
  users ||--o{ training_providers : owns
  training_providers ||--o{ provider_members : staff
  users ||--o{ provider_members : ""

  businesses ||--o{ job_vacancies : posts
  job_categories ||--o{ job_vacancies : ""
  job_vacancies ||--o{ job_vacancy_skills : requires
  skills ||--o{ job_vacancy_skills : ""
  job_vacancies ||--o{ job_applications : receives
  resident_profiles ||--o{ job_applications : submits

  training_providers ||--o{ training_programs : offers
  program_categories ||--o{ training_programs : ""
  training_programs ||--o{ training_program_skills : teaches
  skills ||--o{ training_program_skills : ""
  training_programs ||--o{ training_enrollments : ""
  resident_profiles ||--o{ training_enrollments : ""

  livelihood_providers ||--o{ livelihood_programs : offers
  program_categories ||--o{ livelihood_programs : ""
  livelihood_programs ||--o{ livelihood_applications : ""
  resident_profiles ||--o{ livelihood_applications : ""

  resident_profiles ||--o{ referrals : "referred"
  users ||--o{ referrals : "refers"
  referrals |o--o{ job_applications : "may lead to"
  referrals |o--o{ training_enrollments : ""
  referrals |o--o{ livelihood_applications : ""
  service_locations |o--o{ referrals : ""

  resident_profiles ||--o{ recommendations : ""
  recommendations ||--o{ matching_results : contains
  job_vacancies ||--o{ matching_results : ""
  resident_profiles ||--o{ employment_outcomes : ""
  job_applications |o--o| employment_outcomes : ""

  users ||--o{ notifications : receives
  notifications ||--o{ notification_deliveries : "email/sms attempts"
```

## Table summary

| Domain | Table | Purpose |
|---|---|---|
| Reference | `barangays` | 31 Cabadbaran barangays (names seeded, `reference_verified=false` until checked against PSGC); optional verified centroid/boundary |
| | `education_levels` | Ordered levels; `rank` used by the education score |
| | `job_categories`, `program_categories`, `skill_categories`, `skills` | Controlled vocabularies used by matching and analytics |
| | `system_settings` | JSON config, e.g. `matching.weights` |
| Identity | `users`, `roles`, `permissions`, `role_permissions` | Accounts and RBAC |
| | `auth_tokens` | Hashed refresh / reset / verify tokens |
| | `barangay_staff_assignments` | Scope of barangay personnel |
| | `files` | Upload metadata (files stored outside web root) |
| | `audit_logs` | Who did what, when |
| Registry | `resident_profiles` (+ skills, education, experience, certifications, preferred categories) | Community employment registry |
| Organisations | `businesses`, `employer_members`, `training_providers`, `provider_members`, `livelihood_providers`, `service_locations`, `verification_documents` | Verified participants and public service points |
| Jobs | `job_vacancies`, `job_vacancy_skills`, `job_applications` | Vacancies, requirements, applications |
| Training | `training_programs`, `training_program_skills`, `training_enrollments` | Programmes and enrollment |
| Livelihood | `livelihood_programs`, `livelihood_applications` | Programmes and assistance applications |
| Tracking | `application_status_history`, `referrals`, `employment_outcomes` | Timelines, referrals, placements |
| Matching | `recommendations`, `matching_results` | Stored, explainable recommendation runs |
| Messaging | `notifications`, `notification_deliveries` | In-app notifications; real e-mail/SMS delivery outcomes |

## Integrity and privacy conventions

- UUID primary keys for user-facing entities; serial keys for reference data.
- `CHECK` constraints encode every enumerated status; workflow transitions are enforced in the service layer.
- `data_origin` (`live`/`demo`/`test`) on users, organisations and listings so analytics can exclude non-real data.
- `verification_status` + `location_verified` gate public visibility and map display.
- Residents have **no geographic point**; only a barangay. `street_address` is never exposed outside the resident and authorised staff.
- Soft delete (`deleted_at`) on users, organisations and listings to preserve history; hard delete cascades only for owned child rows.
