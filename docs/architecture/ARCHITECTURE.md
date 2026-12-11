# System Architecture — Trabaho ug Asenso

## 1. Overview

```mermaid
flowchart LR
  subgraph Client
    FW[Flutter Web app<br/>Material 3, Riverpod, go_router<br/>flutter_map + OSM tiles]
  end
  subgraph Server["Node.js / Express API (backend/)"]
    MW[Middleware<br/>helmet, CORS, rate limit,<br/>auth, permission, validation]
    RT[Routes → Controllers]
    SV[Services<br/>business logic + transactions]
    MT[Weighted matching engine<br/>+ skills gap]
    NT[Notification service<br/>in-app; optional SMTP adapter]
  end
  subgraph ML["Python ML service (ml_service/)"]
    KNN[FastAPI + scikit-learn<br/>experimental KNN]
  end
  DB[(PostgreSQL 18<br/>+ PostGIS)]
  FS[(Upload storage<br/>backend/uploads)]
  OSM[(OpenStreetMap<br/>tile servers)]

  FW -- HTTPS JSON / JWT --> MW --> RT --> SV
  SV --> MT
  SV --> NT
  SV -- parameterised SQL --> DB
  SV -- files --> FS
  SV -- optional HTTP: pseudonymous features only --> KNN
  FW -- map tiles --> OSM
```

**Request path:** Flutter → Express middleware (security headers, CORS, rate limit, JWT, permission check, zod validation) → controller (HTTP only) → service (rules, ownership/scope checks, SQL in transactions) → PostgreSQL.

**Matching:** the explainable weighted engine runs in the backend so the core feature never depends on another service. The KNN service is optional and stateless: it has **no database access**. The backend sends pseudonymous features (opaque keys, skill ids/levels, education rank, category ids, employment type, arrangement) and receives ranked keys. Residents always see weighted results; the KNN is used only for the admin comparison (`POST /api/matching/evaluate`, aggregate metrics only, audit-logged). If it is down, status reports it offline and the comparison returns 503; nothing else is affected.

## 2. Roles and permission matrix

Permissions are stored in `permissions` / `role_permissions` and enforced server-side. Ownership and scope rules (e.g. "employer may only edit vacancies of their own verified business", "barangay staff only see residents in assigned barangays") are enforced in services. Businesses and training providers are managed by their **members** (`employer_members`, `provider_members`): the one owner (`is_owner`, mirrored in `owner_user_id`) edits the organisation, its documents and its staff; staff members the owner invited manage listings and applicants (`orgStaff.service`).

| Permission | Resident | Employer | Training provider | PESO officer | Barangay staff | Super admin |
|---|:-:|:-:|:-:|:-:|:-:|:-:|
| profile.manage_own | ✔ | ✔ | ✔ | ✔ | ✔ | ✔ |
| resident.read_assigned (scoped) | | | | ✔ | ✔ (own barangays) | ✔ |
| resident.assist_encode | | | | ✔ | ✔ (own barangays) | ✔ |
| jobs.browse / apply | ✔ | | | | | |
| jobs.manage_own | | ✔ (verified business) | | | | |
| jobs.approve | | | | ✔ | | ✔ |
| applicants.review_own | | ✔ (own vacancies) | | | | |
| business.manage_own | | ✔ | | | | |
| business.verify | | | | ✔ | | ✔ |
| training.manage_own | | | ✔ (verified provider) | | | |
| training.approve / provider.verify | | | | ✔ | | ✔ |
| livelihood.apply | ✔ | | | | | |
| livelihood.manage | | | | ✔ | | ✔ |
| referrals.manage | | | | ✔ | ✔ (create, own barangays) | ✔ |
| analytics.view_citywide | | | | ✔ | | ✔ |
| analytics.view_barangay | | | | ✔ | ✔ (own barangays) | ✔ |
| reports.export | | | | ✔ | | ✔ |
| matching.configure | | | | | | ✔ |
| users.manage / roles.manage / settings.manage | | | | | | ✔ |
| audit.read | | | | | | ✔ |
| certificates.verify | | | | ✔ | | ✔ |

Employers never get bulk access to resident records. They see an applicant's profile **only** for applications submitted to their own vacancy, and only the fields the resident consented to share.

## 3. Workflow state machines

**Job application:** `submitted → under_review → shortlisted → interview → hired | not_selected`; `withdrawn` allowed by the resident before a final state.

**Livelihood application:** `submitted → under_review → eligibility_assessment → referred → approved | rejected → assistance_received → completed`; `withdrawn` before a final state. The system records the provider's decision; it never approves financial assistance itself.

**Training enrollment:** `applied → under_review → accepted | rejected → enrolled → completed | dropped`; `withdrawn` before acceptance.

**Listings (vacancy / training / livelihood):** `draft → pending_approval → approved | rejected`; approved listings become `closed` or `expired` (deadline passed). Only `approved`, non-expired listings from `verified` organisations appear publicly or in recommendations.

Every transition writes a row to `application_status_history` (or `audit_logs` for listings) with actor and timestamp. Allowed transitions are defined once in `backend/src/utils/workflows.js`.

## 4. Matching engine (baseline)

```
Match = 0.40·Skills + 0.20·Education + 0.15·Experience + 0.15·Location + 0.10·Preference
```
Component rules (engine `weighted-1.0`, `backend/src/services/matching/engine.js`):

| Component | Rule |
|---|---|
| Skills | Per listed skill: 1 if proficiency ≥ required, have/required if lower, 0 if missing; mandatory skills weigh 2, preferred 1. No listed skills → 1. |
| Education | Highest of profile level and completed entries. ≥ required → 1; one rank below → 0.5; lower or unknown → 0. No requirement → 1. |
| Experience | Overlaps counted once; same-category months ×1, other categories ×0.5; min(1, relevant ÷ required). None required → 1. |
| Location | Remote or same barangay 1; same city 0.8 (0.5 if resident prefers own barangay); outside city 0.1–0.7 by the resident's travel preference. No resident coordinates are used. |
| Preference | Mean of stated preferences only (category, employment type, arrangement, monthly salary). None stated → 0.5. |

Weights are initial, configurable values stored in `system_settings` (`matching.weights`) — not proven optimal. Each component is 0–1, and the API returns the components, matched/missing/partial skills, and unmet mandatory requirements so every recommendation is explainable. Results are stored in `recommendations` + `matching_results`. Recommendations never decide hiring.

## 5. GIS

- `geography(Point, 4326)` columns on businesses, vacancies, training programmes, livelihood providers and service locations; GiST indexes.
- A coordinate is shown on a public map **only** when `location_verified = true` (set by an officer).
- Resident locations are never stored as points; residents are linked to a barangay only, and maps show barangay **aggregates** with small-count suppression (counts < 5 shown as "<5").
- "Nearby" uses `ST_DWithin` from a barangay centroid or a user-chosen point (not stored).

## 6. Security summary
- **Sign-in required for every feature.** Job, training and livelihood listings and the map are served only to signed-in accounts (API: `authenticate`; web: `/jobs`, `/training`, `/livelihood`, `/map`, `/verify-referral` and `/app` redirect to sign-in and return afterwards). Public without sign-in: the home page, `/about`, `/privacy`, sign-in/registration (with the reference lists it needs), the health check, `GET /api/public/summary` (counts only, for the home page: published vacancies, openings, training and livelihood programmes, barangays) and the older `GET /api/vacancies/open-count` (a number only; no longer used by the web app).

helmet headers · strict CORS allow-list · rate limiting (stricter on auth) · bcrypt cost 12 · account lockout after repeated failures · JWT 15-min access + rotating hashed refresh tokens · zod validation · parameterised SQL · upload MIME/size allow-list with random stored names outside the web root · audit log of administrative actions · centralised error handler that never leaks stack traces in production.
