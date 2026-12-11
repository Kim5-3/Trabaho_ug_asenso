# Project Progress — Trabaho ug Asenso

Legend: ✅ done and tested · 🟡 implemented, tests pending · 🔲 not started · ⛔ blocked

_Last updated: 2026-12-07_

## Phase status

| Phase | Status | Notes |
|---|---|---|
| 1 Investigation | ✅ | See `docs/architecture/IMPLEMENTATION_PLAN.md` |
| 2 Design | ✅ | Architecture & permission matrix (`docs/architecture/ARCHITECTURE.md`), ERD (`database/documentation/ERD.md`), 7 initial migrations (008–010 added in Modules 10–11, 011 for staff-assisted registration, 012 for resident documents, 013 for organisation staff, 014 for the training waiting list) |
| 3 Foundation | ✅ | PostgreSQL 18 + PostGIS 3.7.0, 7 migrations applied, 19/19 API tests pass, browser-origin E2E flow verified |
| 4 Core modules | ✅ | Modules 1–14 ✅ (see each module for its limitations). Next: phase 5–7 (hardening, full test pass, documentation) |
| 5 Hardening | 🟡 | Security & dependency review and phone-width layout pass done (see "Hardening pass"). Open: real-browser walkthrough, SMTP, production deployment |
| 6 Testing | 🟡 | Automated: backend 193, frontend 166 (incl. 40-page phone-width sweep), ML 8; live E2E per module. Open: hands-on browser/phone walkthrough by people, CSP test in a browser |
| 7 Documentation | ✅ | README, deployment guide, user guides for residents, employers/providers, PESO, barangay staff and administrators (`docs/`) |

## Blockers / external dependencies

| Item | Status | Owner |
|---|---|---|
| PostgreSQL bootstrap (app role `trabaho_app`, main + test DBs) | ✅ done 2026-12-06 | — |
| PostGIS extension on PostgreSQL 18 | ✅ 3.7.0 installed | — |
| Verified barangay PSGC codes / centroids | Open | City planning office / PSA |
| SMTP credentials (optional e-mail) | Open (in-app notifications don't need it) | Project owner |
| DPO review of privacy notice (currently DRAFT) | Open | City DPO |

---

## Module 1 — Authentication & user management ✅ (admin-side account management completed in Module 14)
- **Planned:** registration (resident/employer/training provider), login/logout, hashing, password recovery, e-mail verification, token management, RBAC, account status, profile/security settings.
- **Implemented:** all of the above, apart from admin-side account status management (Module 14). bcrypt (cost 12), lockout after 5 failures for 15 min, 15-min JWT + rotating hashed refresh token in httpOnly cookie with reuse detection, password reset (1 h, single use, revokes sessions), e-mail verification, change password, permission middleware with DB-defined role permissions, audit logging, rate limiting.
- **Database:** `users`, `roles`, `permissions`, `role_permissions`, `auth_tokens`, `audit_logs` ✅ (migrations written).
- **API:** `/api/auth/register|login|refresh|logout|me|forgot-password|reset-password|change-password|verify-email|resend-verification` ✅.
- **Frontend:** login, register (role selector, barangay list from API, privacy consent), forgot/reset password, verify e-mail, account page with change password, resend verification, session restore, route guards ✅ (built; manual browser walkthrough pending).
- **Tests:** 19/19 backend integration tests pass (`backend/tests/auth.test.js`). E2E via running server with browser Origin: health, CORS allow/deny, register, login + httpOnly cookie, /me, refresh, logout, refresh-after-logout = 401 ✅. Flutter: 4 unit tests ✅, analyzer clean ✅, web build ✅.
- **Remaining:** e-mail only sends when SMTP is configured (API reports `skipped_not_configured` honestly otherwise).

## Module 2 — Community employment registry ✅
- **Planned:** personal info, contact, barangay, employment status, education, skills, experience, certifications, preferred category/location/salary/arrangement, completeness indicator, skills-based profile for residents without resumes, minimal sensitive data.
- **Implemented:** all of the above.
  - Completeness = 10 equally weighted checks, each with a plain-language hint. Informal work counts as experience.
  - Sex is optional ("prefer not to say"). Street address is private: never in staff lists, never on maps or to employers.
  - Certifications show "not yet verified" and revert to pending when edited. Caps: 50 skills, 30 entries per section.
  - Staff view: PESO/super admin city-wide; barangay personnel only for assigned barangays (no assignment → sees nobody; out of scope → 404). Every staff profile view is audit-logged.
- **Database:** tables from migration 003. The pg driver now returns DATE as `YYYY-MM-DD` strings (no timezone shift) and NUMERIC/COUNT as numbers.
- **API:** `GET/PUT /api/residents/me/profile`, `PUT …/skills`, `PUT …/preferred-categories`, `POST/PUT/DELETE …/education|experience|certifications[/:id]`; staff `GET /api/residents` (search, barangay, status, pagination) and `GET /api/residents/:id` ✅.
- **Frontend:** My profile page (completeness card; editors for basics, skills, categories, education, experience, certifications; delete confirmation), dashboard completeness card, staff Residents list (search, filters, pagination) with read-only detail. Nav items appear by role/permission ✅.
- **Tests:**
  - Backend: 15 new integration tests, 34/34 total pass — validation, FK errors, idempotent skill replace, ownership (cannot delete another resident's entry), completeness 10%→100%, role blocking, barangay scoping, audit-on-view, injection-safe search (literal `%`).
  - Frontend: widget test renders the profile and performs a delete through the API; 5/5 pass; analyzer clean.
  - Live E2E on running server + real DB: completeness 10→60→70→80→90→100%, resident blocked from staff list (403).
- **Remaining:** ~~assisted encoding by barangay personnel~~ (done: see "Staff-assisted resident registration"); ~~certificate file upload~~ (done: see "Resident documents"); manual browser walkthrough by project owner.

## Module 3 — Employer & business management ✅ (vacancy-related parts in Module 4)
- **Planned:** business registration, employer profiles, verification, location management, employer approval, vacancy management/expiry/approval, activity monitoring, employer dashboard.
- **Implemented:**
  - Registration of up to 5 businesses per employer account, with owner membership (`employer_members`).
  - Optional map pin, always unverified until PESO confirms it; moving a pin un-verifies it.
  - Document upload: type detected from file bytes (PDF/PNG/JPG only), 5 MB limit, random stored names outside the web root, SHA-256 recorded, max 15 per business.
  - Authorised download (members and verifiers only; others get 404), served as an attachment with `nosniff`.
  - Pending documents can be removed; reviewed ones cannot.
  - PESO queue: pending first, search, status filter, pagination.
  - Decisions verify / reject / suspend. A reason is required for reject and suspend; verifying requires at least one document. The decision marks pending documents reviewed, notifies employer members, and is audit-logged.
  - Status rules: identity changes on a verified business, or edits to a rejected one, send it back to pending (and alert verifiers). Suspended businesses cannot be edited or upload documents.
  - New registrations notify all verifiers in-app.
- **Not here:** vacancy management/expiry/approval and employer activity monitoring depend on vacancies, so they move to Module 4. "Employer account approval" is covered by business verification: unverified businesses won't be able to publish vacancies.
- **Database:** migration 004 tables. New `notification.service` writes in-app notifications inside the same transaction as the action.
- **API:** `GET /api/businesses/mine`, `POST /api/businesses`, `GET/PUT /api/businesses/:id`, `POST /api/businesses/:id/documents` (multipart), `DELETE /api/businesses/:id/documents/:docId`, `GET /api/businesses` (verifier queue), `POST /api/businesses/:id/decision`, `GET /api/files/:id/download` ✅.
- **Frontend:** employer "My business" (registration steps, status banner with PESO reason, details editor with re-verification warning, document upload via file picker, download, remove). PESO "Verification" queue and detail (documents, account holders, Verify / Reject / Suspend dialogs with location-verified checkbox). Nav by permission ✅.
- **Tests:**
  - Backend: 14 new tests (48/48 total) covering validation, cross-employer isolation, disguised executable rejected, oversize rejected, download authorisation, document removal rules, queue access, verify preconditions, notification + audit, rejection → resubmission, re-verification triggers, suspension lock, employer cannot decide.
  - Frontend: 4 new widget tests (9/9 total) — rejected-state rendering, empty state, verify-with-location request body, reason required to reject.
  - Live E2E on running server + real DB: register → upload PDF → PESO queue → verify with location → employer download → employer notified. Only the temp accounts were cleaned up.
- **Remaining:** (map pin picker added in Module 9.) Additional employer staff (HR members): built later (see *Staff accounts for employers and training providers*).

## Module 4 — Job vacancy management ✅ (incl. vacancy parts carried over from Module 3; job applications pulled forward from Module 10)
- **Planned:** vacancy posting with requirements, PESO approval, public search, deadlines/expiry, applications, applicant pipeline.
- **Implemented:**
  - Only members of a **verified** business can post. Vacancies: title, category, description, minimum education and experience (each optionally "strictly required"), skills with minimum level and required/preferred flag, salary range and period, employment type, arrangement, workplace barangay/address, openings, deadline (today to +180 days, Philippine time).
  - Lifecycle draft → pending_approval → approved / rejected → closed / expired. Editing a published vacancy sends it back for approval. Drafts and rejected vacancies can be deleted; published ones can only be closed.
  - Expiry runs at start-up and hourly (`expireVacancies`), using the Philippine date.
  - Location: own pin (unverified until PESO confirms), otherwise the business pin and its verified flag.
  - PESO review queue by status; approve (optionally verifying the pin) or reject with a required reason. Employer members are notified; audit-logged.
  - Public search (no login): keyword, category, type, arrangement, barangay, minimum salary; sort newest / deadline / salary; pagination. Only approved, non-expired vacancies of verified businesses are visible — everything else is 404.
  - Applications: residents only, one per vacancy, optional cover note. Employer pipeline follows the workflow (submitted → under review → shortlisted → interview → hired, or not selected at any step). Steps cannot be skipped. Residents can withdraw until a final status. Every change goes into `application_status_history` and notifies the other side. Hiring writes an `employment_outcomes` row.
  - Privacy: employers see contact details and the profile only if the resident enabled "share my profile with employers", and never birth date, sex or street address.
- **API:** public `GET /api/vacancies`, `GET /api/vacancies/:id`; employer `GET /api/vacancies/mine`, `POST /api/vacancies`, `PUT /:id`, `POST /:id/submit|close`, `DELETE /:id`, `GET /:id/applications`; PESO `GET /api/vacancies/review/queue`, `POST /:id/review`; resident `POST /:id/apply`, `GET /api/applications/mine`, `GET /api/applications/:id`, `POST /:id/withdraw`; employer `PATCH /api/applications/:id/status`, `GET /:id/applicant` ✅.
- **Frontend:**
  - Public: `/jobs` search with filters and `/jobs/:id` detail with Apply (or "Sign in to apply" / "Applied · status").
  - Landing page shows the latest 6 approved vacancies live from the API (an honest empty state when there are none) plus a search box. This replaces the placeholder.
  - Employer: Vacancies (status tabs, application counts, create/edit form with skill picker, submit/close/delete, PESO notes) and the Applicants pipeline (only valid next steps offered, note to the applicant, profile viewer if shared).
  - PESO: Vacancy review queue and detail with approve/reject dialogs.
  - Resident: My applications list and detail with a status timeline and withdraw.
  - Nav items by permission (`jobs.apply`, `jobs.manage_own`, `jobs.approve`) ✅.
- **Tests:**
  - Backend: 18 new tests (66/66 total).
  - Frontend: 7 new widget tests (16/16 total; analyzer clean) — apply request body, employer has no Apply, workflow-limited status buttons with note, hidden contact when not shared, PESO reject requires a reason, timeline + withdraw, posting disabled without a verified business.
  - Live E2E against the running API and real DB: 38/38 checks — register → document → verify → post → queue → approve → public search → apply (duplicate 409) → privacy checks → full pipeline to hired with outcome + notifications → withdraw → close → hidden. Temp accounts and their uploaded test files were removed afterwards; the owner's account was untouched.
- **Remaining:** referrals (PESO referring a resident to a vacancy) and outcome confirmation stay in Module 10. Recommendations ("why this job fits you") come with Module 5. Map view of vacancies comes with Module 9. Manual browser walkthrough by the project owner.
## Module 5 — AI-assisted matching ✅ (weighted engine + experimental KNN comparison)
- **Planned:** explainable weighted matching (0.40 skills / 0.20 education / 0.15 experience / 0.15 location / 0.10 preference, configurable), stored results, an explanation for every score, and an experimental KNN comparison.
- **Implemented (weighted engine `weighted-1.0`, `backend/src/services/matching/engine.js`, pure functions):**
  - **Skills:** per listed skill, full credit at or above the required level, partial credit = have ÷ required, none if missing. Mandatory skills count double. No listed skills → full credit, with a note saying so.
  - **Education:** highest of the profile level and completed education entries. At or above the requirement → 1, one level below → 0.5, lower → 0. No requirement → 1.
  - **Experience:** overlapping jobs are counted once. Months in the vacancy's category count fully, other categories half (transferable). Score = relevant months ÷ required, capped at 1.
  - **Location:** administrative areas only. Remote or same barangay → 1; same city → 0.8 (0.5 if the resident prefers their own barangay); outside the city 0.1–0.7 depending on how far the resident will travel. No distances yet: barangay centroids are unverified, and resident home locations are never used. Switches to PostGIS distance once verified centroids exist (Module 9).
  - **Preference:** average of only the preferences the resident stated (category, employment type, arrangement, salary for monthly pay). Nothing stated → neutral 0.5 plus a hint.
  - **Mandatory requirements** (strict skills, education, experience) are reported as `unmetMandatory`. Results that meet them rank first, then by score. Results below `matching.min_score_to_recommend` (default 0.30) are not shown.
- **Stored:** each resident run goes in `recommendations` (weights, minimum score, engine version, result hash) plus the top 50 in `matching_results` with every component and the explanation. Identical consecutive runs are stored once, so the history reflects real changes, not page views.
- **API:**
  - Resident: `GET /api/matching/me/jobs` (ranked, excludes vacancies already applied to, includes profile hints) and `GET /api/matching/me/jobs/:id` (explanation for one vacancy).
  - Staff (`referrals.create`: PESO city-wide, barangay personnel only for assigned barangays): `GET /api/matching/vacancies/:id/candidates`. Open-to-work, active residents only; minimal fields (no contact, birth date, sex or address); every view audit-logged. Employers are refused.
  - Settings: `GET /api/matching/settings`; `PUT` requires `matching.configure` (super admin), checks the weights sum to 1, and is audit-logged with before/after ✅.
- **Frontend:**
  - Resident "Recommended jobs" page: score ring, strict-requirement warning, "Why this match?" with weighted component bars, skills you have / lower level / to learn, plain-language reasons, profile hints, and a disclaimer that scores never decide hiring.
  - "How your profile matches" card on job pages.
  - Staff "Matching residents" page, opened from the job page or vacancy review, with a referral-only and logged notice.
  - Admin "Matching settings" with sliders, a 100% total check, minimum score and reset to defaults.
  - Nav items by permission ✅.
- **Tests:**
  - Backend: 17 engine unit tests and 10 API integration tests; 93/93 total pass.
  - Frontend: 5 new widget tests; 21/21 total pass; analyzer clean.
  - Live E2E against the running API and real DB: 21/21 — recommendation and storage, explanation for a weak profile, staff scoping (unassigned sees nobody, assigned sees own barangay only), privacy of candidate rows, audit rows, employer refused, invalid weights rejected, weight change alters scores. Original settings restored; temp accounts and their uploaded file removed.
- **Test harness fix:** `resetData` truncated `system_settings` through `TRUNCATE … CASCADE`, so earlier tests ran on fallback defaults. It now restores the settings seed after each reset.
- **Limitations (stated, not hidden):** the weights are starting values, not validated against real outcomes; they should be reviewed once real hires accumulate (`employment_outcomes`). Candidate matching scores all in-scope residents in memory, which is fine for a city-scale registry; it may need SQL pre-filtering past tens of thousands of residents.
- **5b — Experimental KNN (`ml_service/`, FastAPI + scikit-learn, `knn-0.1-experimental`):**
  - **Model:** content-based cosine nearest neighbours. Residents and vacancies share one vector space built from skills, categories, education rank (angle encoding), employment type and arrangement; each block is unit-normalised and weighted. Unsupervised, because no hiring outcomes exist to learn from. Residents with no skills or categories are skipped, not guessed.
  - **Privacy by design:** the service has no database access and stores nothing. The backend sends only opaque keys (`r0`, `v3`) and numeric features; unknown fields (e.g. a name) are rejected with 422. It binds to 127.0.0.1, with an optional shared token (`ML_SERVICE_TOKEN`). Its log records only request lines.
  - **Backend:** `knn.client.js` with a timeout. `GET /api/matching/knn/status` never throws. `POST /api/matching/evaluate` (super admin, k 1–20) compares both methods over all active residents and open vacancies and returns **aggregate metrics only**: overlap@k, first-choice agreement, the weighted score of each method's picks, strict-requirement pass rates, mean similarity, latency. It adds plain notes (too few residents; no hiring outcomes yet; agreement ≠ quality) and is audit-logged. ML service down → 503 for the comparison only; resident recommendations are unaffected. With no data it explains why instead of calling the service.
  - **Frontend:** "Experimental KNN comparison" card on Matching settings: online/offline chip, top-k selector, run button disabled when offline, metrics with explanations.
  - **Tests:** Python 8/8 (pytest). Backend 5 contract tests with a fake ML server (98/98 total; checks the payload carries no names, e-mails, titles or UUIDs). Frontend 2 new (23/23).
  - **Live:** the real Python service is reachable from the API. A comparison ran (2 temp residents; overlap@1 = 1, top-1 agreement = 1, KNN 51 ms) and the KNN picked the expected vacancy type for each profile. With the service stopped: status "offline", comparison 503, resident recommendations still 200. Temp data removed.
- **Not yet possible:** judging which method is better needs real hiring outcomes. Once `employment_outcomes` accumulate, add hit-rate@k against actual hires to the comparison.
## Module 6 — Skills gap analysis ✅
- **Planned:** show residents which skills, education or experience stand between them and jobs; link gaps to training; give PESO and barangays a demand-vs-supply view for training planning.
- **Implemented — resident (`GET /api/skills-gap/me[?vacancyId=]`):**
  - **Target vacancies:** a single vacancy, or open vacancies not yet applied to in the resident's preferred or experienced job categories, or all open vacancies when there are none (the page says which).
  - **For every skill below the requested level:** current level, the level needed to qualify for all targets, demand (vacancies, strict requirements, openings) and **unlocks** — vacancies where this skill is the *only* strict requirement left. Ranked by unlocks, then strict demand, then demand.
  - Also: in-demand skills already held, and education and experience blockers.
  - Uses the same engine as matching; it now also returns machine-readable `unmetMandatoryKeys`.
  - **Training suggestions:** only approved, open programmes from verified providers that list the skill (max 3 each). Programmes come from Module 7 (now live); each suggestion links to the programme page. Nothing is invented.
- **Implemented — staff (`GET /api/skills-gap/overview[?barangayId=]`, `analytics.view_citywide` or `analytics.view_barangay`):**
  - Demand per skill across open public vacancies: vacancies, strict, openings, lowest level asked.
  - Supply: active, open-to-work residents with the skill at that lowest level; plus open training programmes per skill. Sorted by shortage.
  - Barangay personnel are limited to assigned barangays (none assigned → empty result with a note; others → 403).
  - Resident counts from 1 to threshold−1 are suppressed (`analytics.small_count_threshold`, default 5) and shown as "<5". No personal fields.
- **Frontend:**
  - Resident **Skills to learn** page: ready X of N, blockers, in-demand strengths, ranked gap cards with "Opens N jobs", level now → needed, training or an honest empty state, profile hints. Reachable from "What to learn for this job" on job pages.
  - Staff **Skills demand** page: barangay filter limited to the user's scope, table, privacy footnote.
  - Nav and dashboard updated ✅.
- **Tests:**
  - Backend: 7 new (105/105 total) — unlock ranking, training filters (draft and unverified provider excluded), bases, 404, suppression, scoping, role refusals.
  - Frontend: 4 new (27/27). They caught a real dropdown overflow on narrow widths, now fixed.
  - Live E2E: 15/15 (resident via API → interest-based gap, unlock and training suggestion, single-vacancy gap, PESO overview, suppression, barangay scoping, refusals). Temp data removed.
- **Limitations:** "needed level" is the highest level any target vacancy asks for. Education and experience gaps are reported as counts and not mapped to training. Supply counts residents' self-declared skills.
## Module 7 — Training providers & programmes ✅
- **Planned:** providers register and are verified by PESO; they publish programmes (with the skills taught) for PESO approval; residents apply and track status; completion feeds the resident's skills and PESO outcomes.
- **Providers (`/api/training-providers`):**
  - Owner-managed (up to 3 per account). Registration → `pending`, PESO alerted. Verification requires at least one document (TESDA registration, DepEd/CHED, DTI/SEC/CDA, permits, BIR, other).
  - Changing name, type, declared accreditation or address after verification sends it back to `pending`. A moved pin is unverified again.
  - **Accreditation is a claim until verified:** `accreditation_claim` is shown publicly only for verified providers.
  - Owner or `provider.verify` may view (others 404). Decision: verify (optionally the pin) / reject / suspend, with the owner notified. Suspended providers cannot edit.
- **Programmes (`/api/training-programs`):**
  - Same listing workflow as vacancies: draft → pending approval → approved (public) → closed/expired; editing an approved programme hides it until re-approved. Only verified providers can create or submit.
  - Fields: category (training domain checked), skills taught (1–20, must exist), education minimum, eligibility, dates (start ≥ deadline, end ≥ start), hours, class times, delivery mode, venue, slots, fee, deadline (≤ 180 days).
  - Public only if approved, deadline not passed and provider verified. Location: own pin (unverified until review) or the provider's pin; coordinates hidden publicly unless verified.
  - Public search: text, category, skill taught, delivery mode, barangay, free only; sort newest / closing soon / starting soon. Detail includes slots taken and the resident's own application.
  - Hourly expiry job also expires programmes past their deadline.
- **Enrollments (`/api/enrollments`, `/api/training-programs/:id/enroll|enrollments`):**
  - Resident applies (duplicate 409); provider notified. Withdraw while applied / under review.
  - Provider workflow: applied → under review → accepted → enrolled → completed, with rejected / dropped exits. Accepting checks free slots under a row lock (409 when full).
  - **Data shared with the provider:** name, barangay, education level, e-mail, phone — stated in the apply dialog as the consent basis. Birth date, sex and street address are never shared.
  - **Completion:** adds missing taught skills to the resident's profile at level 1 with source `training_completed` (existing entries untouched); records an `employment_outcomes` row of type `training_completed`; resident notified with how many skills were added.
  - Status history stored with `application_type = 'training'`; every change audited.
- **Frontend:**
  - Provider: **My institution** (details, documents, status banners), **Programmes** (status filter, form with skills autocomplete, submit/close/delete), **Applicants** pipeline (workflow buttons, slots-full state, completion explainer).
  - PESO: **Verification** now has Businesses / Training providers tabs; **Listing review** has Vacancies / Training tabs.
  - Public: **/training** search and **/training/:id** (apply dialog with sharing statement). Landing page and public header link to training.
  - Resident: **My trainings** list and detail with timeline, provider contact and withdraw. Skills-gap suggestions link to programmes.
  - Shared status timeline extracted for job and training applications. The side rail now scrolls when the menu is long.
- **Tests:**
  - Backend: 10 new (115/115 total) — verification needs a document, unverified can't publish, re-verification on identity change, access isolation, public visibility and accreditation, validation, re-review on edit, expiry, enrollment privacy, workflow, slot limit, completion side effects, non-public enroll refused.
  - Frontend: 9 new (36/36).
  - Live E2E: 26/26 (trainer self-registers → document upload → PESO verify → programme approval → public search by skill → 2 residents apply → slot limit → withdraw → completion adds skills, history, isolation, audit). Temp users, rows and the uploaded file removed.
- **Limitations:** staff accounts for institutions were added later (see *Staff accounts for employers and training providers*). Certificates of completion were added later (see *Training completion certificates*). A waiting list was added later (see *Training waiting list*).
## Module 8 — Livelihood programmes ✅
- **Design (from the schema):** livelihood providers are agencies and organisations (LGU livelihood office, national agencies, NGOs, cooperatives, financial institutions). PESO (`livelihood.manage`) encodes them and their programmes; there is no self-service provider role. Nothing is seeded — every provider and programme is entered by an officer and audited.
- **Providers (`/api/livelihood/providers`):** officers add/edit; new entries are "awaiting confirmation" until an officer confirms them (optionally the office pin). Suspending a provider hides all its programmes. A moved pin becomes unverified.
- **Programmes (`/api/livelihood/programs`):**
  - Fields: category (livelihood domain checked), assistance type (starter kit, grant, loan, training, equipment, market access, mentoring, other), eligibility, documents to prepare, target groups (same codes as residents' employment status), optional deadline (year-round programmes) and optional slots.
  - Draft → published (only for a confirmed provider) → closed / expired; drafts can be deleted. Hourly expiry covers livelihood too.
  - Public search: text, category, assistance type, target group (programmes without targets are open to all); sort newest / closing soon. Office pin shown only if verified. Residents get `targets_me` and their own application on the detail.
- **Applications (`/api/livelihood/applications`):**
  - Resident applies with an optional business idea (duplicate 409); officers are notified. Withdraw before a decision.
  - Officer workflow: submitted → under review → eligibility assessment → referred to the provider → approved / not approved → assistance received → completed. A decision after referral is stored as the provider's (`decided_by_provider`). Approval respects slots (409 when full). Rejection needs a reason; "assistance received" needs details of what was given.
  - **Assessment notes are officers-only**, never returned to the resident. Applicant lists show name, barangay, situation, contact and idea — not birth date, sex or address; officers can open the (separately permissioned, audited) resident record.
  - Assistance received → `employment_outcomes` row of type `livelihood_started`. Each step notifies the resident and is audited.
- **Frontend:** public `/livelihood` search and detail (apply dialog explains what PESO reviews; banner when the programme targets other groups); resident **My livelihood** list/detail (timeline, assistance, documents to prepare, withdraw, "Find programmes for me" using their situation); PESO **Livelihood** page (Programmes / Providers tabs, forms, confirm/suspend, publish/close) and the assessment pipeline (internal notes, slots-full state, reason required). Header and landing links.
- **Tests:** backend 6 new (121/121); frontend 4 new (40/40); live E2E 25/25 (provider confirm gate, publish, target-group search, two residents, referral decision, slot limit, reason required, assistance → outcome, notes hidden, isolation, notifications, suspension hides). Temp data removed (programmes and providers identified through the temp officer's own audit entries).
- **Limitations:** provider agencies have no login of their own (`managed_by_user_id` reserved); referral to the provider is recorded by PESO, not sent electronically (Module 10 adds referral slips). No document uploads on applications yet.
## Module 9 — GIS mapping ✅
- **Principle:** only opportunity and service locations are mapped, never where residents live. Only **verified** pins appear publicly; open listings with no pin or an unverified pin are counted as "not on the map yet" instead of being guessed. No coordinates are seeded or invented; `cabadbaranViewCenter` is only the initial viewport.
- **Public map (`GET /api/map/features`):** GeoJSON for the layers jobs / training / livelihood / services, with an optional bbox. Listings at the same point are grouped (max 25 items each); only publicly visible listings are included (same rules as the search pages). The response has per-layer `unmapped` counts.
- **Pin verification (`locations.manage`):** one queue across businesses, vacancies, training providers/programmes, livelihood providers and service locations. Verify, or clear a wrong pin (audited, with a note). Verifying a business/provider pin, here or during business/provider verification, also verifies vacancy/programme pins identical to it (inherited pins). A moved pin becomes unverified again.
- **Service locations:** PESO adds help desks, offices and barangay halls with office hours; they are public once the pin is verified, and can be deactivated.
- **Barangay overview (`GET /api/map/barangays`):** counts per barangay of residents, job seekers, open vacancies/openings, open training and service points. Resident and job-seeker counts below the small-count threshold are suppressed. Barangay staff see only their assigned barangays. A vacancy/programme without its own barangay is counted at its employer's/provider's barangay.
- **Centroids:** `reference.manage` only; a source is required and audited (official centroids are still an open blocker: city planning office / PSA).
- **Frontend:** flutter_map + OpenStreetMap tiles with attribution. Map pin picker in the business, training-provider and livelihood-provider forms (replacing typed coordinates). Public `/map` with layer chips, count badges and a list sheet linking to each listing. PESO **Maps & locations** (pins to check with a preview, service locations). **Barangay overview** (table with "<5" suppression, centroid editing for admins, map once centroids exist). Header and landing links.
- **Tests:** backend 5 new (126/126); frontend 3 new (43/43); live E2E 17/17 (unverified pin hidden but counted, queue, verify + propagation to the vacancy, no personal data in features, service point verify/clear, barangay counts, centroid admin-only with source, resident 403). Temp data removed and the touched centroid restored.
- **Limitations / production note:** the public OSM tile servers are for light use only (OSM tile usage policy); a heavy-traffic deployment needs its own tile server or a provider that permits it. No barangay boundary polygons (no verified source yet), no clustering beyond same-point grouping, no distance search.
## Module 10 — Application & referral tracking ✅
- **Migration 008:** referrals get a slip reference (10 characters, no 0/O/1/I), an optional slip note, acknowledged/closed times and closer; one active referral per resident and opportunity (partial unique indexes). Outcomes get `review_status` (pending / confirmed / rejected), a review note, an employer name for employers outside the system, and a link to the referral. Applied to the dev and test databases.
- **Referrals (`/api/referrals`):** PESO and barangay staff (`referrals.create`) refer a resident to an open vacancy, training or livelihood programme, or a service office (a listed active office or a described one in the slip note). Barangay staff can refer only residents of their assigned barangays. The target must be open; a resident who already applied, or already has an active referral to it, cannot be referred again (409). The resident is notified; creation and staff views are audited.
  - **Tracking:** when the resident applies, the application is linked and the referral moves to "in progress"; it closes automatically when the application ends (hired / course completed / assistance received → successful; not selected / rejected / dropped / withdrawn → not successful), and the referrer is notified. Other referrals are closed by hand with a required result note. Only PESO (`referrals.manage`) or the referrer can change a referral; barangay staff can see referrals for residents in their barangays.
  - **Resident:** list, detail, "I have seen this" (acknowledge), link to apply, slip.
  - **Slip:** printable page with the reference, resident name and barangay (no address, birth date or contact details), the opportunity, the note, the referrer and signature lines. **Slip check** `/verify-referral` (sign-in required since 2026-12-11) shows only whether the code is genuine and active, the opportunity and the holder's initials.
  - Employers, training providers and livelihood officers see a "Referred" tag on referred applicants.
- **Outcomes (`/api/outcomes`):** employer-reported hires and provider-reported course completions are now **pending until PESO confirms** them; livelihood assistance (recorded by PESO) and outcomes PESO records directly are confirmed at once. Residents can report their own outcome (hired / self-employed / other); PESO is notified, and a rejection needs a reason the resident can see. PESO can record an outcome against a referral, which closes it as successful. The KNN comparison now counts only confirmed hires.
- **Frontend:** staff **Referrals** (active/closed with counts, type, name or slip-code search, "made by me") and referral detail (resident contact, linked application status, close/cancel with note, slip, record outcome); "Refer" and "Record outcome" buttons on the resident record; resident **Referrals & outcomes** (referrals, acknowledge, apply link, slip, own outcomes, report an outcome); PESO **Outcomes** queue (pending / confirmed / not confirmed with counts, confirm / do not confirm, record outcome); printable slip; public slip check (landing footer link).
- **Tests:** backend 5 new (131/131); frontend 6 new (49/49); live E2E 28/28 (barangay scope, PESO job referral, duplicate 409, acknowledge, slip privacy, public check with initials only, apply → linked, employer "referred" flag, hire → auto-close + referrer notified, slip no longer active, hire pending → confirmed, self-report rejected with a visible note, PESO outcome closes a barangay referral, 403s, audit). Temp users and all their rows removed; the real account untouched.
- **Limitations:** referrals and outcomes keep the resident's data after the resident's account is deleted (no cascade) — to be handled with account erasure in Module 14 (issue #7). The slip is printed from the browser (no PDF). No follow-up reminder for referrals left open for a long time yet (Module 11 can add it). Hit-rate@k still needs enough confirmed hires.
## Module 11 — Notifications ✅
- **Migrations 009–010:** `user_notification_settings` (e-mail opt-in and when), `announcements`, one e-mail attempt per notification (unique index), `referrals.reminder_sent_at`; 010 widens `notification_deliveries.status` (issue #12). New setting `referrals.reminder_days` (default 14).
- **Inbox (`/api/notifications`):** every signed-in user sees only their own notifications: list (all / unread), unread count, mark one read (404 for anyone else's), mark all read.
- **E-mail copies:** opt-in per user on the Account page (off by default). A server job every minute e-mails new, unread notifications created after the user opted in, once each, and records the real result (`sent` / `failed` / `skipped_not_configured`). SMTP is **not configured** on this server, so nothing is e-mailed yet; the page says so. Links in e-mails point to the app's hash URLs.
- **Announcements (`notifications.broadcast`, PESO):** title, message, optional in-app link (external and `//` links refused), audience (everyone / residents / employers / training providers / staff), optionally residents of one barangay. The form shows the recipient count and requires ticking a confirmation; history shows how many recipients have read it. Stored and audited.
- **Referral reminders:** the hourly job sends one reminder for referrals still open or acknowledged after the configured days — to the resident (act on it or tell PESO) and the referrer (follow up or close).
- **Frontend:** bell with unread badge in the app bar (refreshes every minute and after actions); **Notifications** page (all / unread, tap opens the linked page and marks read, mark all read); e-mail setting card on Account; PESO **Announcements** (compose with recipient preview + confirmation, history).
- **Tests:** backend 4 new (135/135, including the e-mail dispatcher with a mocked mailer); frontend 3 new (52/52); live E2E 14/14 (announcement aimed at a barangay with no real residents — the script aborts if the preview includes anyone else; targeting, read state, isolation, history read count, e-mail opt-in with the real dispatcher recording "not configured", reminders, read-all). Temp data removed.
- **Limitations:** no SMS (would need a paid provider — not added without approval); no scheduled/recalled announcements; no per-type e-mail choices; the in-app list does not update live (polled each minute).
## Module 12 — Analytics ✅
- **API (`/api/analytics`, `analytics.view_citywide` or `analytics.view_barangay`):** `overview` (period from/to, default last 30 days, max 3 years; optional barangay) and `trends` (monthly, 1–36 months, Philippine time). Everything is counted from the database at request time; nothing is stored or estimated.
  - Figures: residents (registered, open to work, new; by situation), jobs (open vacancies and openings, verified employers, vacancies published, applications, hires reported by employers), training (open programmes, applications, completions), livelihood (open programmes, applications, assistance received), referrals (made, active, closed successful / not, success rate), outcomes (confirmed by type, awaiting review). Trends: registrations, applications, hires, referrals, confirmed outcomes, vacancies published.
  - **Live records only:** demo and test records are excluded and the number of excluded residents is reported.
  - **Scope:** barangay staff see only their assigned barangays (other barangays 403); PESO can narrow to one barangay. Listings are counted where they are (vacancy/programme barangay, else the employer's/provider's).
  - **Privacy:** resident-derived figures between 1 and the small-count threshold (5) are returned as hidden — always in breakdowns, and for headline figures and trend months whenever the view is narrowed to barangays. The referral success rate is shown only when at least 5 referrals closed in the period.
- **Frontend:** **Analytics** page — period presets and barangay filter in one row; stat tiles by area; breakdown bars (residents by situation, confirmed outcomes by type); six small-multiple monthly column charts (one measure each, own scale, per-bar tooltips, hidden months shown as a grey stub) with a "Show as table" view; "<5" for hidden figures with an explanation; links to the barangay overview and skills demand. Single validated chart hue on a recessive baseline.
- **Tests:** backend 3 new (138/138: live-only, exact city-wide totals, period filter and validation, narrowed suppression, barangay staff scope, trends sums); frontend 3 new (55/55); live E2E 13/13 against the dev database — each API figure equals an independent SQL count, a new temp resident moves the totals by one, scope and 403s, no personal fields. Temp users removed. Page rendered and checked visually at desktop width.
- **Limitations:** the narrow-screen layout was not checked visually (only via wrapping/scrolling filters); no custom date range picker (presets only); no export (Module 13).
## Module 13 — Reports ✅
- **API (`/api/reports`, `reports.export` — PESO and administrators only, both city-wide):** `GET /` lists the reports; `GET /:type?from&to&barangayId&format=json|csv|html` builds one from live records at request time. Period defaults to the last 30 days, max 3 years; optional barangay filter.
  - **Reports:** period summary (same figures and small-count hiding as Analytics); confirmed outcomes (date, type, job, employer, start date, resident name, barangay, who reported it, referral slip); referral log (slip, type, target, organisation, resident, barangay, referred by, status, closed date, result); vacancies by verified employer (published, openings, applications, hires in period); skills demand (current, not period-based).
  - **Live records only** (demo/test residents, vacancies and employers excluded).
  - **Personal data (RA 10173):** the outcome and referral reports list only name and barangay — no contact details, birth date or address — and carry a notice on screen, in the CSV and on the printed page. **Every report generated (view, CSV or print) is audit-logged** (`report.generate`, with format, period, barangay and row count).
  - **CSV:** UTF-8 with BOM (opens correctly in Excel), header lines (title, period, barangay, generated at/by, note), quoting, and a guard against spreadsheet formula injection (cells starting with = + - @ get a leading apostrophe).
  - **Printable view:** a self-contained HTML page (no external assets, all values HTML-escaped) whose table header repeats on every printed page; opened in a new tab for the browser's Print. The JSON preview is capped at 500 rows (says so); CSV and print always have every row.
- **Frontend:** **Reports** page (nav item for `reports.export`): report chips (personal-data reports marked with a lock), period presets and barangay filter, preview table with the privacy note, **Download CSV** and **Printable view** buttons.
- **Also fixed:** CORS now exposes `Content-Disposition`, so the web app gets the real file name on downloads (before, cross-origin downloads — including Module 3 verification documents — were saved as "download"); `api.download` accepts query parameters.
- **Tests:** backend 5 new (143/143: permissions, validation, live-only, no contact data, barangay filter, period filter, audit entries, vacancy counts, summary = analytics, CSV headers/BOM/quoting/injection guard, HTML escaping); frontend 3 new (58/58); live E2E 17/17 against the dev database — report row counts equal independent SQL counts, summary equals Analytics, CSV/HTML headers, exposed CORS header, 7 audit entries for 7 reports, barangay staff 403. Temp users and their audit rows removed; the real resident account untouched.
- **Limitations:** the dev database has almost no live employment activity yet, so the live E2E checked mostly empty reports (the automated tests cover filled ones). The printable page and CSV were not opened by eye in a browser/Excel in this session. No PDF export (print to PDF from the browser instead) and no scheduled/e-mailed reports.
## Module 14 — Administration & audit ✅
- **Users (`/api/admin/users`, `users.manage` — administrators only):** search/filter list with counts per role; account detail (role, status, record origin, last sign-in, consent, open sessions, lock, barangays, last 20 audit entries by or about the account).
  - **Staff accounts** (PESO officer, barangay personnel, administrator) are created here; residents, employers and providers still register themselves. No password is set by the administrator: the person gets a **one-time link (72 h)** to choose their own. It is e-mailed when SMTP is configured; otherwise the admin is told nothing was sent and sees the link once to hand over.
  - **Status:** suspend / deactivate / reactivate with a reason; suspension signs the person out at once (sessions revoked, access token rejected on the next request).
  - **Role change** only between staff roles (resident/employer/provider records depend on their role); barangay assignments are removed when leaving barangay personnel; sessions end.
  - **Barangay assignments** for barangay personnel (their scope everywhere).
  - **Password link** for any account (replaces older unused links).
  - **Safeguards:** nobody can change, suspend or erase their own account here; the last active administrator cannot be suspended, demoted or erased.
- **Account erasure (RA 10173) — closes issue #7:** "Delete my account" on the Account page for residents, employers and training providers (password + typing DELETE); administrators can erase any non-self account with a recorded reason (typing ERASE). Staff cannot erase themselves (accountability of official actions; an administrator deactivates them).
  - Removed: name, e-mail, phone, password, birth date, sex, address, headline, salary expectation, skills, education, work history, certifications, recommendations, **every uploaded file (database row and file on disk)**, sessions, notifications and their settings, barangay assignments; free-text notes in applications, enrollments, livelihood applications, referrals and outcomes.
  - Withdrawn / cancelled: open job applications, enrollments (enrolled → dropped), livelihood applications before a decision, active referrals; outcomes awaiting review are rejected. Each change is in the status history as "Account erased".
  - Kept without identity, so statistics stay right: the account row as a tombstone (`erased-<id>@erased.invalid`, "Erased account"), barangay and employment situation, the fact and dates of past hires, completions, assistance, referrals and confirmed outcomes. The e-mail address can register again.
  - An employer's / provider's open vacancies or programmes are closed; the organisation record stays (it is not personal data).
  - Audited as `user.erased` (admin, with reason) or `user.erased_self` (no actor id kept), with counts only — no name or e-mail.
- **Audit log (`/api/admin/audit`, `audit.read`):** read-only, newest first; filters for period (default 7 days), action, who did it (name or e-mail) and record id; shows role, IP, browser and details. Linked from each user's page.
- **System settings (`/api/admin/settings`, `settings.manage`):** small-count threshold (3–20), referral reminder days (1–90), privacy notice version; validated, and each change audit-logged with old and new value. Matching weights stay on their own page.
- **Frontend:** **Users**, user detail (actions, assignments, recent activity), **Audit log**, **System settings** pages and nav items by permission; **Delete my account** card on the Account page.
- **Tests:** backend 8 new (151/151: setup link flow and single use, barangay scope, permissions, suspension ends sessions, self/last-admin safeguards, resident role locked, audit filters, settings validation and audit, self and admin erasure incl. file on disk, notes cleared, facts kept, reports without the name, employer listings closed); frontend 7 new (65/65); live E2E 25/25 against the dev database with temp accounts only (settings were read, not changed). Temp users, their files and audit rows removed; the real resident account untouched.
- **Limitations:** there is still **no administrator account in the dev database** — create one with `npm run create-admin` (see the script header). Notifications already delivered to *other* people (e.g. an employer's "new applicant" notice) keep the name they showed. Audit entries are never deleted (no retention period set — needs the DPO's decision). No CSV export of the audit log. E-mail delivery of setup links is untested (SMTP not configured).

---

## Hardening pass (after Module 14)
- **Dependencies:** backend production dependencies — `npm audit --omit=dev`: 0 known vulnerabilities. 18 moderate advisories remain in Jest's dev-only tooling (never deployed). ML service runtime requirements — `pip-audit`: 0; dev tools upgraded (pip 26, pytest 9.0.3, `requirements-dev.txt` pinned `pytest>=9.0.3`), 8/8 ML tests pass.
- **Fixed — session tokens in logs (issue #15):** request logging wrote the refresh-token cookie (`Set-Cookie`) in plain text. Now redacted (verified on the running API). The tokens that had been logged belonged to temporary E2E accounts that were deleted.
- **Added — production start-up guard:** with `NODE_ENV=production` the API refuses to start unless the JWT secret is ≥ 32 characters, `CORS_ORIGINS` is set and https-only, `APP_PUBLIC_URL` is https, and `ML_SERVICE_TOKEN` is set when the ML service is used (unit-tested; with the dev `.env` it correctly refuses).
- **Added — audit of admin account views** (`user.view`), like staff views of residents.
- **Reviewed, no change needed:** SQL built only from fixed lookup tables (sorting) and parameters; uploads type-checked from file bytes; JWT algorithm pinned; constant-time token compare in the ML service, bound to localhost; rate limits on credential endpoints and the API; helmet headers; errors hide internals in production; CORS allow-list.
- **Phone layout (390 px):** `test/phone_sweep_test.dart` renders 31 main pages for every role and fails on any overflow; `test/phone_layout_test.dart` renders the newer staff/admin pages with realistic data (images in `test/goldens/phone/`, checked by eye). Fixed (issue #16): logo and public header (links now in a menu on phones), login/register links, profile list rows, page headers with buttons (My livelihood, KNN card), audit/users pager, settings tiles, label/value rows on user detail.
- **Still open:** a hands-on walkthrough in a real browser and on a real phone (the test renders use a block font, so they check layout, not appearance); SMTP; production web server headers (CSP, HSTS) — to be set in the deployment guide.

## Documentation (phase 7)
- `docs/DEPLOYMENT.md`: production setup on Ubuntu (Windows notes), configuration and the start-up guard, database bootstrap without storing the superuser password, first administrator, web build with self-hosted CanvasKit (`--no-web-resources-cdn`, verified), systemd, nginx + https, security headers with a **report-only** CSP (not yet tested in a browser — the guide says so), privacy go-live checklist, backups/restore, updates, monitoring, e-mail, security checklist.
- `docs/guides/`: RESIDENT_GUIDE, EMPLOYER_AND_PROVIDER_GUIDE, PESO_GUIDE, BARANGAY_STAFF_GUIDE, ADMIN_GUIDE — written from the actual screen labels and checked against the code.
- README: documentation table and status.
- `docs/guides/RESIDENT_GUIDE_CEB.md` (2026-12-07): Bisaya/Cebuano translation of the resident guide. **Draft:** must be reviewed by a native speaker before it is handed out. Button names are kept in English, as in the app.
- **Fixed (issue #17):** the dashboard's "Your services" list was a hand-written status table from early development and still said referrals, analytics, user management and audit logs were "Planned". It now shows shortcuts generated from the real menu, so it cannot drift again.
- **Gap found:** staff-assisted resident registration was not built. It is now (next section), and the barangay staff, PESO and admin guides describe it.

## Staff-assisted resident registration ✅ (2026-12-07)
For residents without e-mail, phone or internet. Permission `resident.assist_encode` (barangay personnel for their assigned barangays, PESO city-wide).
- **Migration 011:** `users.privacy_consent_method` (`online` / `in_person` / `paper_form`). Existing consents were backfilled to `online`, and self-registration now records `online`.
- **API:**
  - `POST /api/residents` registers a resident. It requires a consent method (in person or paper form) and a consent confirmation, and stores the privacy notice version in force. The barangay must be in the staff member's scope. A same-barangay resident with the same name (and birth date, when both are known) returns 409 `POSSIBLE_DUPLICATE` unless staff confirm. Without an e-mail address the account gets a non-deliverable placeholder (`…@no-email.invalid`, never shown and never e-mailed) and no usable password. If the resident has an e-mail address, a one-time setup link is issued.
  - Staff-managed profiles: `/api/residents/:id/profile/…` mirrors the resident's own profile routes. These work only while the account is staff-managed and the resident is in scope. Moving a resident outside the staff member's barangays is refused. Each change is audited (`resident.assisted_update`, with the section).
  - `POST /api/residents/:id/online-access` sets the resident's own e-mail and issues a one-time link. Once the resident sets a password, the profile is theirs and staff edits return 403.
  - The e-mail dispatcher skips `.invalid` addresses.
- **Web app:**
  - **Register a resident** on the Residents page: privacy notice link, consent method, confirmation, duplicate confirmation.
  - The resident record shows a staff-managed banner (who registered the resident, how consent was given), **Edit profile** (the normal profile editor pointed at that resident) and **Give online access**.
  - The registry list marks staff-managed residents.
  - The editor is read-only for residents who manage their own profile.
- **Tests:**
  - Backend: 9 new (161/161).
  - Frontend: 7 new, including the dialog at 390 px; the phone sweep now covers 33 pages (112/112).
  - Live E2E: 18/18 on the running API with temporary accounts only, cleaned up afterwards; the real account was checked as untouched.
- **Limits:**
  - ~~Barangay staff see all barangays in the form~~ — fixed in the follow-up: `GET /api/residents/scope`; the form lists only assigned barangays (preselected if one) and tells staff with none to ask the administrator.
  - Paper consent forms are kept by the office outside the system. Only the method is recorded.
- **Follow-up review (2026-12-07):**
  - Fixed issue #18.
  - Admin Users pages hide placeholder addresses ("No e-mail (staff-managed)") and show how consent was given.
  - Forgot-password ignores placeholder addresses.
  - Tests: backend 3 new (164/164), frontend 3 new (115/115), live E2E 21/21.

## Resident documents ✅ (2026-12-07)
Certificate copies on resident profiles and documents on livelihood applications. Uploads reuse the existing secure upload: type detected from the file's bytes (PDF/JPG/PNG only), 5 MB limit, random stored name outside the web root, downloads always as attachments.
- **Migration 012:** `livelihood_application_documents` (application, file, label). New permission `certificates.verify` (PESO, super admin), also added to the seed for fresh installs.
- **Certificates:**
  - Residents attach, replace or remove a copy per certification (`/api/residents/me/profile/certifications/:id/file`). Staff do the same on staff-managed profiles (audited as `resident.assisted_update`, section `certificate_file`). The file always belongs to the resident, so erasure removes it.
  - A new copy, an edit or a removal resets verification to pending. Deleting a certification deletes its file (row and disk).
  - PESO records **Verified** or **Could not be verified** (a reason is required). The resident is notified, and it is audited as `certificate.verified` / `certificate.rejected`.
- **Livelihood documents:**
  - Residents upload documents for the programme's required documents, or their own labels, at most 10. They can change them while the application is submitted, under review, in eligibility assessment or referred to the provider; after that they get 409.
  - Officers see a document count per applicant and a **Documents (n)** list showing what is still missing.
- **Who can open files:**
  - Certificate copies: the owner, PESO, and barangay personnel for their barangays.
  - Livelihood documents: the owner and livelihood officers.
  - Employers and other residents get 404. Every opening by staff is audited as `file.download`.
- **Tests:**
  - Backend: 8 new (172/172), covering replacement and disk clean-up, wrong file types, access by role and barangay, decisions and notifications, staff-managed uploads, the status lock, the 10-document limit and erasure.
  - Frontend: 6 new, plus the application page in the phone sweep (122/122).
  - Live E2E: 19/19 on the running API, with temporary accounts and a test programme removed afterwards.
- **Limits:**
  - Employers never get certificate copies: the applicant profile they see (only if the resident shares it) lists certifications with their verification status, without file or file name. The staff-registration fields are also removed from that view (found and fixed while building this).
  - No virus scanning of uploads. Files are type-checked and never served inline; a scanner (e.g. ClamAV) is recommended for production.
  - ~~Staff cannot upload livelihood documents for staff-managed residents~~: built later (see *Livelihood applications for staff-managed residents*).
  - Completion certificates from training providers: built next (see below).

## Training completion certificates ✅ (2026-12-07)
Training providers upload a certificate of completion for learners they marked *Completed*. No migration: uses the existing `training_enrollments.certificate_file_id` column and the same secure upload as other documents.
- **API:** `POST /api/enrollments/:id/certificate` (upload or replace) and `DELETE /api/enrollments/:id/certificate`, both `enrollments.review_own` and only for the institution that owns the programme (others get 404). Before completion: 409.
- **Ownership:** the file belongs to the resident (purpose `certificate`), so account erasure deletes it. Replacing or removing deletes the old file from the disk.
- **Notification and audit:** the resident is notified ("Training certificate available" / "…updated"); audited as `enrollment.certificate_upload` / `enrollment.certificate_remove`.
- **Who can open it:** the resident, the provider that issued it, and staff with resident access in the resident's barangay (PESO city-wide). Other providers, employers and residents get 404. Staff downloads are audited as `file.download`.
- **Screens:** provider's applicant list shows *Upload certificate* / file / *Replace* / *Remove* on completed learners. Resident: *certificate available* in My trainings, **Download certificate** on the enrollment (or a note that none was uploaded yet).
- **Tests:** backend 3 new (175/175); frontend 6 new plus 2 pages in the phone sweep (130/130, 36-page sweep); live E2E 25/25 on the running API with temporary accounts, provider, programme, enrollment, outcome and files removed afterwards.
- **Limits:** the system stores the certificate the provider issues; it does not generate certificates or check them with TESDA. Employers do not see training certificates.
- **Local testing note:** Avast WebShield on the development PC inspects local uploads and blocked some very small test files ("malicious content blocked"). Real certificate files were not affected; turn it off for localhost if uploads fail in local testing only.

## Staff accounts for employers and training providers ✅ (2026-12-07)
Owners of a business or training institution give co-workers their own sign-in instead of sharing one.
- **Migration 013:** `provider_members` (same shape as the existing `employer_members`), backfilled with each institution's owner; a unique index so each organisation has exactly one owner member (kept equal to `owner_user_id`); `users.invited_by`.
- **API** (both `/api/businesses/:id/staff…` and `/api/training-providers/:id/staff…`, owner only; staff get 403, others 404):
  - `POST /staff` `{displayName, email, position?}` creates an account with the organisation's role and no password, and returns a one-time set-up link (72 h, e-mailed when SMTP is set up). An e-mail that already has an account is refused (409): existing accounts are never attached to someone else's organisation. At most 20 members.
  - `POST /staff/:userId/setup-link` (only while the invite is unused; the old link stops working), `POST /staff/:userId/make-owner` (only to someone who has signed in), `DELETE /staff/:userId` (not the owner).
  - Audited as `org.staff_invite`, `org.staff_invite_resend`, `org.owner_transfer`, `org.staff_remove`.
- **Who can do what:** staff manage listings, applicants, enrollees and completion certificates, open the verification documents, and get the organisation's notifications. Only the owner edits the organisation's details and documents and manages staff. Training providers moved from a single `owner_user_id` check to membership everywhere (programmes, enrollments, certificates, file access, notifications).
- **Removal:** access ends at once because every check is by membership. An invited account that belongs to no other organisation is deactivated and its sessions and links revoked; self-registered accounts are not.
- **Erasure:** an owner's organisations pass to the longest-serving active staff member (notified) and keep their listings; only organisations left with nobody have their listings closed (as before). Erasure is never blocked.
- **Screens:** a *Staff accounts* card on My business and My institution (invite, new set-up link, make owner, remove, with confirmations). Staff see the card read-only, and the edit and document buttons are hidden for them.
- **Fixed while testing:** on a phone, the verification-documents rows overflowed when a document had a status chip plus buttons (never caught because the layout sweep used empty lists). The status now sits under the file details.
- **Tests:** backend 7 new (182/182); frontend 5 new incl. a phone-width check (135/135); live E2E 21/21 on the running API with temporary accounts and records removed afterwards.
- **Limits:**
  - One owner per organisation; there are no finer staff roles (for example "can view applicants only").
  - A person who already has an account (for example as a resident) cannot be added with that address: they need a separate work address.
  - Verification documents belong to the person who uploaded them and are deleted if that account is erased, even after ownership passes on.
  - Invited staff accounts do not record privacy consent, like PESO and barangay staff accounts created by the administrator. The DPO should confirm that the privacy notice covers organisation staff accounts.

## PESO certificate list ✅ (2026-12-07)
A **Certificates** page for those who check certificates (`certificates.verify`: PESO, super admin), so they no longer have to open resident records one by one.
- **API** (read-only, `certificates.verify`, limited to the staff member's barangay scope like other staff lists; erased accounts left out):
  - `GET /api/certificates/residents?status=pending|verified|rejected&q&barangayId&withCopy&page&pageSize`: residents' certifications with resident, barangay, issuer, credential number, dates, copy details and who decided. The pending queue lists certifications with a copy first, oldest first; decided ones newest first. `counts` per status follow the same filters.
  - `GET /api/certificates/training?q&barangayId&page&pageSize`: completion certificates uploaded by providers, with programme, provider and completion date.
  - Decisions reuse `POST /api/residents/:id/certifications/:certId/decision` (same notification and audit). Opening a copy uses the audited file download; the lists themselves are not audited (as with the residents list).
- **Screen:** *Certificates* in the menu with two tabs. *Residents' certificates*: To check / Verified / Could not be verified (with counts), search, *Only with an attached copy*, Open copy, Check certificate or Change result, Open record. *Training completion*: search and open.
- **Tests:** backend 3 new (185/185); frontend 4 new plus both tabs in the phone sweep (141/141); live E2E 33/33 (includes the training-certificate flow) with temporary records removed.
- **Limits:** barangay personnel do not get this page: they do not hold `certificates.verify` and see certificates on resident records. No bulk decisions; each certificate is checked on its own.

## Livelihood applications for staff-managed residents ✅ (2026-12-07)
Residents without e-mail or internet (staff-managed records) could not apply to livelihood programmes or provide documents. Staff who keep their record now do it for them.
- **No migration.** API under `/api/residents/:id/livelihood-applications` (`resident.assist_encode`, only for staff-managed residents in the staff member's barangays; others 404, self-managed residents 403): list, apply `{programId, businessIdea?}`, view, withdraw, add/remove documents. Officer-only assessment notes are never included.
- **Same rules as residents' own applications:** the same code paths (`createApplication`, `addDocumentFor`, `removeDocumentFor`, `withdrawFor`), so the duplicate check, the 10-document limit, the status lock, referral linking and officer notifications behave the same. History notes say "Submitted / Withdrawn by staff for the resident". Audited as `livelihood.apply_assisted`, `livelihood.withdraw_assisted`, and `livelihood.document_add/remove` with `for_resident`.
- **Files:** documents belong to the resident (erased with the account). Who can open them: the staff who keep the record (in scope), and livelihood officers; every opening by staff is audited (`file.download`).
- **Officers:** applicants are tagged *Staff-managed*; the placeholder e-mail is no longer shown in the applicant list; the status dialog says the resident will not see the update.
- **Hand-over:** once the resident accepts online access (chooses a password), staff lose access and the resident sees and manages the application themselves.
- **Screens:** *Livelihood applications* section on a staff-managed resident's record (Apply for a programme, with a required "the resident asked me" confirmation), and the application page in staff mode (banner, back to the record, documents, withdraw).
- **Fixed while testing:** at phone width, section headers with a long action label (shared `SectionCard`) overflowed; the action now moves under the title when there is no room.
- **Tests:** backend 3 new (188/188); frontend 4 new plus the staff application page in the phone sweep (146/146); live E2E 15/15 with temporary records removed.
- **Limits:** staff are not notified of PESO's decisions (they check the record); job and training applications on behalf of staff-managed residents are not built (referrals remain the route for those).

## Training waiting list ✅ (2026-12-11)
Full courses had no fair way to keep interested residents in line; providers could only reject them.
- **Migration 014:** enrollment status `waitlisted` and `training_enrollments.waitlisted_at` (with a partial index). Workflow: Applied / Under review → Waiting list → Accepted or Not accepted; residents can withdraw while waiting; account deletion withdraws it like other open applications.
- **Numbering:** position = order added to the list (`waitlisted_at`, then id), computed on read, so withdrawals and acceptances renumber the rest automatically. Shown to the resident (My trainings, training page, notification "You are number N on the waiting list") and to the provider (Applicants, waiting list first in order; banner with the count).
- **Slot opened:** when an Accepted or Enrolled learner is Dropped and people are waiting, every member of the provider's staff gets a notification with the count and the next person's name. Acceptance stays a provider decision (not automatic) and the slot limit still applies.
- **Tests:** backend 2 new (190/190); frontend 4 new plus the waiting-list training page in the phone sweep (151/151); analyzer clean; live E2E 17/17 with temporary records removed.
- **Limits:** a resident is not told when their number changes (only when their status changes); the waiting list does not expire on its own when the course starts; the provider closes it by accepting or marking *Not accepted*.

## Visual design refresh ✅ (2026-12-11)
The interface looked like a generic template (navy gradient, rows of identical rounded cards). It now has its own identity built around a public notice board.
- **Palette** (`lib/core/theme.dart`): river ink `#0B3C46` (primary, sidebar), signage yellow `#F2B61F` (one call to action per screen, selection markers; never used for text on white), river teal for icons and links, white "paper" on a cool mist background. The pending/warning colour is now a dark amber `#8F5A06` that is readable as text. Existing colour names (`navy`, `teal`, `amber`…) are kept, so every screen picked up the change.
- **Type:** Archivo Expanded / SemiExpanded for headings (sign-painted feel), Atkinson Hyperlegible for all reading text (designed for low-vision readers). Fonts are bundled in `frontend/assets/fonts` under the SIL Open Font License (licence files included); there is no font CDN, so the Content Security Policy is unchanged.
- **Landing page:** search-first hero; the newest PESO-approved vacancies are pinned as paper notices on a board (real listings only; when there are none, the board says so and explains how listings get there). "How it works" is a numbered sequence; "Who uses it" is three columns. Copy was rewritten in plainer language.
- **Signed-in layout:** a full-height dark sidebar with labelled items (current page marked in yellow; the user's name, role and Sign out at the bottom) replaces the tall icon rail; the drawer on phones uses the same design. The title bar sits over the content only.
- **Other:** the logo mark is a yellow tab; on narrow headers the name stacks onto two lines instead of shrinking. `Constrained` content is now full-width inside its max width, so content is left-aligned consistently. The browser theme colour is set to match the app.
- **Checked:** analyzer clean; frontend 151/151 (phone goldens regenerated; one test updated because the sidebar now shows the user's name); screenshots of the landing page, sign-in, resident and PESO dashboards, profile, jobs and My trainings at desktop and phone width.
- **Not done:** dark mode; individual page layouts beyond the shared theme (lists, forms and dashboards keep their structure).
- **Brand artwork (same day):** original vector artwork drawn for the project (no stock or AI images), sources in `frontend/assets/brand/*.svg`, exported PNGs next to them.
  - *Logo mark* (`mark.svg`): a yellow peak (the climb, *asenso*; Mt. Hilong-hilong) over a white river line (the Agusan) on the ink tile. Used in the app header, sidebar and footer, as the browser-tab icon (`web/favicon.png`) and as the installable-app icons (`web/icons/*`, including maskable versions).
  - *Logo lockup* (`logo_lockup.png` for light backgrounds, `logo_lockup_light.png` for dark): mark + wordmark in Archivo + tagline, for documents, slides and print. Not used inside the app, where the wordmark is live text.
  - *Hero illustration* (`landscape.svg`): Cabadbaran at dusk (the range, the river, rice fields, coconut palms, bahay kubo, the town on the plain) along the bottom of the landing hero; decorative (hidden from screen readers), transparent sky.
  - To change the artwork, edit the SVG and re-export the PNG at 2× (landscape) or 4× (mark).

## Sign-in required for all features ✅ (2026-12-11)
Decision by the project owner: visitors must register or sign in before using any feature; only the home page is public.
- **API:** job, training and livelihood listings (search and detail) and the map layers now require a signed-in account (any role); signed-out requests get 401. Still public: the home page data below, sign-in/registration and the reference lists the form needs, and the health check.
- **New public endpoint:** `GET /api/vacancies/open-count` returns only the number of open, approved vacancies, for the home page.
- **Website:** opening `/jobs`, `/training`, `/livelihood`, `/map` (or anything under `/app`) while signed out goes to the sign-in page, which explains why and links to registration; after signing in the visitor lands on the page they wanted (search terms kept). The home page board shows signed-out visitors the number of open vacancies with **Create a free profile** and **Sign in**; signed-in users see the pinned listings. A note under the search box says sign-in comes first.
- **Tests:** backend 3 new (193/193); the visitor-visibility tests now browse as a signed-in resident (`asViewer`). Frontend 8 new (160/160): visitor board, redirects for each area with the return address, referral check stays open. Checked live: listings and map return 401 signed out, the count and registration lists return 200.
- **Docs:** resident guide (English and Bisaya draft), employer/provider guide and architecture security summary updated.
- **Referral-slip check locked too (same day, owner's request):** `GET /api/referrals/verify/:ref` now needs a signed-in account (any role) and `/verify-referral` redirects to sign-in, keeping the code typed into the link. The printed slip now tells the employer to sign in (or register as an employer) to check it; the home-page footer link reads "Employers: sign in to check a referral slip". The result still shows only validity, the opportunity and the holder's initials. Tests updated (backend 193/193, frontend 160/160); checked live: signed out → 401.
  - *Trade-off:* an employer or office without an account must now register before checking a slip; slips printed before this change still show the old wording.

## Wide-screen layout ✅ (2026-12-11)
The owner reported pages looked squeezed into the centre on large monitors.
- Shared page width raised from 1200 to 1440 px, with side padding that grows with the screen (16 / 24 / 40 px).
- Signed-in pages sit beside the menu, left-aligned, up to 1600 px wide (no empty band between the menu and the content).
- Resident dashboard: on screens 1100 px and wider, *Profile completeness* and *Your services* sit side by side; narrower screens stack them as before.
- Jobs / Training / Livelihood / Map pages: up to 1760 px wide so they line up with the header.
- Home page: hero and sections at 1440 px, larger headline from 1500 px, taller landscape art.
- Checked by screenshots at 1920, 1400 and 390 px; phone goldens unchanged; tests 160/160.

## Professional redesign ✅ (2026-12-11)
Full UI/UX redesign to the owner's brief; architecture, routes, sign-in rules and data unchanged.
- **Theme:** palette navy #073B4C, teal #0B3D46, blue #1261A0, green #159957, gold #F4C542, background #F4F7FA, text #172B3A, muted #64748B; Archivo (headings) and Atkinson Hyperlegible (body), both already bundled; unused Archivo Expanded files removed. Component themes for inputs, buttons (gold focus ring), chips, tabs, tables, dialogs, snackbars.
- **Shared components:** `PageHeader`, `SectionHeading`, `StatusBadge` (all status chips use it), `MetricCard`, `ResponsiveGrid`, `EmptyState`, `ErrorState` (with retry), `SkeletonBlock`/`SkeletonList` (replace 28 spinners; pulse stops under reduced motion), `HoverLift`, `MessageBanner` tones, `JobCard`, `MetaPill`, `OrgInitials`.
- **Public site:** sticky nav (Home, Find jobs, Training, Livelihood, Opportunity map, About, Sign in, Register; menu drawer under 1180 px) and a full footer on every public page. New home page: hero "Your next opportunity starts here." with search and live counts, categories, newest jobs (real listings for signed-in users; count plus sign-up prompt for visitors), how it works (4 steps), training and livelihood, map preview (real pins only when signed in), who it is for. New public pages `/about` and `/privacy` (shows the privacy notice).
- **New endpoint** `GET /api/public/summary` — counts only, using the same "publicly visible" rules as the listings.
- **Sign-in / registration:** split screen from 1000 px ("Welcome back." brand panel); registration with account-type cards, grouped sections, show/hide password.
- **Signed-in area:** menu grouped (My activity, My organisation, Services, Review, Insights, Administration, Account). New role dashboards from real APIs: resident (active applications, trainings, livelihood, unread notifications, recommendations), employer (vacancies, openings, applicants, business status), training provider (programmes, open slots), PESO/barangay/admin (analytics totals, small counts shown as "<5", work areas).
- **Lists and detail:** job/training/livelihood search in a two-column card grid with empty and error states; filters read "Any"; job detail with header card and side column on wide screens.
- **Photos and full width (same day, owner's request):**
  - Home hero: brightened photo of the Cabadbaran Public Market (Wikimedia Commons, Lucky Ambago Purok Otso, CC BY-SA 4.0), shaded only behind the text so the right side stays clear. The counts card became a strip along the bottom of the hero, and the photo credit sits in it.
  - Sign-in and registration panel: photo of Barangay Puting Bato, Cabadbaran (same photographer and licence), cropped from the panorama. The form is centred vertically, and the form heading now reads "Sign in" (the panel says "Welcome back.").
  - Public pages are no longer held to 1440 px: the content runs up to 2200 px with side margins of 5 % of the window (48 to 120 px). The About page has two columns on wide screens; its text keeps a readable line length.
  - Credits: shown on the hero, the sign-in panel and the About page; details in `frontend/assets/brand/*.CREDIT.txt`. Both are licence conditions.
  - Checked by screenshots at 1920, 1440 and 390 px; analyzer clean; frontend 166/166.
- **Not done (need input):** Terms and Conditions (needs approved legal text), contact details (not verified), saved jobs (no backend feature), sortable admin tables.
- **Tests:** backend 193/193 (summary endpoint assertions added); frontend 166/166 (new: dashboard tests for employer/office/resident figures, public `/about` and `/privacy`, home-page summary); analyzer clean; phone goldens regenerated; screenshots reviewed at 1440 px and 390 px for home (signed out/in), sign-in, registration, about, dashboards for all roles, admin users, map, training, jobs.

## Issue log

| # | Issue | Root cause | Resolution |
|---|---|---|---|
| 1 | Dart analyzer errors in auth pages | Pattern assignment `(_a, _b) = (x, y)` isn't allowed on fields | Rewrote as plain assignments |
| 2 | Installer "Spatial database creation failed" | Optional bundle step that creates a sample DB; not needed | Ignored; PostGIS files installed correctly, extension enabled per database by `db:bootstrap` |
| 3 | Dev-DB cleanup after an E2E check truncated all `audit_logs`, including the owner's own registration/login entries | Overly broad cleanup command | Entries not recoverable (dev DB, no real users). Cleanups now delete only rows belonging to the temporary test account |
| 4 | Profile dates could shift by one day | `pg` parses DATE into a JS Date in local time | Type parser returns DATE as plain `YYYY-MM-DD` |
| 5 | Business update/decision returned 500 "inconsistent types deduced for parameter" | One parameter used as both the `verification_status` domain and plain text | Explicit `::text` / `::boolean` casts; covered by tests |
| 6 | E2E run blocked by 429/401 after repeated runs | Login/register limiter (20 per 15 min per IP) working as designed | No code change; restart the dev API between repeated E2E runs |
| 8 | Test DB had no `system_settings` rows | `TRUNCATE users … CASCADE` also empties tables referencing users (`system_settings.updated_by`) | `resetData` re-applies the settings seed after truncating |
| 10 | Enrollment status change returned 500 "inconsistent types deduced for parameter" | `$2` used both as the varchar column value and in a text comparison | `::text` casts; covered by the workflow test |
| 9 | Candidate endpoint 500 in tests | `staffBarangayScope` was not exported from `resident.service` | Exported; covered by the scoping tests |
| 11 | Barangay overview showed 0 open vacancies for a vacancy posted without its own barangay | Count used only `v.barangay_id`; vacancies inherit the location but not the barangay of the business | Counted at `COALESCE(v.barangay_id, business barangay)` (same for training programmes); found by live E2E, test added |
| 12 | Recording an unsent e-mail would fail: "value too long for type character varying(20)" | `notification_deliveries.status` was `varchar(20)` but its allowed value `skipped_not_configured` has 22 characters (since migration 007) | Migration 010 widens it to `varchar(30)`; found by the Module 11 dispatcher test |
| 13 | The referral slip printed a check address without `#` (`…/verify-referral`), which does not open the page | The web app uses hash URLs (`/#/…`) | Slip now prints `…/#/verify-referral`; e-mail links use `/#/` too (Module 11) |
| 14 | Downloads from the web app were saved as "download" instead of the server's file name | The API (port 4000) is a different origin from the web app, and CORS hides `Content-Disposition` unless exposed | `exposedHeaders: ['Content-Disposition']`; checked by the Module 13 live E2E |
| 15 | Refresh-token cookies were written to the request log in plain text | pino-http logs response headers; the redaction list covered request headers only | `res.headers["set-cookie"]` redacted; verified on the running API (hardening pass) |
| 16 | Several pages overflowed at phone width (public header, logo, login/register links, profile rows, some page headers, pager) | Rows of fixed-width items without wrapping | Fixed; 31-page phone-width sweep test added (hardening pass) |
| 17 | Dashboard listed finished features as "Planned" / "In development" | Static status table written during early modules, never updated | Replaced by shortcuts built from the role's menu (documentation pass) |
| 18 | An administrator's **Password link** on a staff-managed resident would have issued a link for the hidden placeholder address; using it would create a sign-in only the administrator knew and end staff management | `resetLink` did not distinguish placeholder addresses (found in the review of assisted registration) | Refused with 422 pointing to *Give online access*; button hidden in the admin page; tests and live E2E |
| 7 | **Fixed (Module 14):** deleting a user removed its `files` rows (cascade) but leaves the stored file on disk | No file-removal step on account deletion | Found during E2E cleanup; orphaned test PDFs removed by hand. To fix in Module 14 (account erasure must delete stored files — RA 10173). Since Module 10, referrals and outcomes also block a hard delete (no cascade): erasure must remove or anonymise them. Module 14 erasure keeps a tombstone, removes personal data and deletes stored files from disk (tested, incl. live E2E) |
| 19 | Landing page "Newest vacancies" (and other lists) stayed on "loading" | Site opened at `127.0.0.1:5173`, which was not an allowed API origin, so the browser blocked the replies; Riverpod 3 then silently retried each failed request up to 10 times, so no error was shown | Added `http://127.0.0.1:5173` to `CORS_ORIGINS` (`.env`, `.env.example`); providers now retry only network failures, twice (1 s, 2 s), so errors appear within seconds (`providerRetry`, unit-tested) |
