# Implementation Plan — Trabaho ug Asenso

## 1. Environment findings (2026-12-06)

| Component | Found | Notes |
|---|---|---|
| Node.js | 24.22 / npm 12.2 | Backend runtime |
| Flutter | 3.47.4 (Dart 3.13.3) | Web target |
| Python | 3.13.5 | ML service; packages installed into `ml_service/.venv` |
| PostgreSQL | 18 (Windows service `postgresql-x64-18`) | Running |
| PostGIS | **Not installed at inspection time** | Install via Stack Builder → Spatial Extensions |
| Git | 2.50 | Repository initialised on `main` |
| Docker | Not available | Not required |

## 2. Key architecture decisions

| Decision | Choice | Reason |
|---|---|---|
| Migrations | Plain, ordered SQL files in `database/migrations` + a small Node runner that records applied files in `schema_migrations` | Transparent for reviewers, no ORM lock-in, PostGIS DDL is easy to express |
| DB access | `pg` with parameterised queries only, in service-layer modules | Prevents SQL injection; explicit transactions |
| Validation | `zod` schemas per route | One source of truth for request shape |
| Auth | Short-lived JWT access token (15 min) held in memory by the client + rotating refresh token in an `httpOnly` cookie, stored hashed in `auth_tokens` | Access token never in localStorage; refresh tokens revocable |
| Passwords | `bcryptjs` (cost 12) | Pure JS, no native build on Windows |
| Authorization | Permission codes (`jobs.approve`, …) mapped to roles in DB, enforced by `requirePermission()` middleware **and** ownership/scope checks in services | Backend-enforced, configurable |
| Primary matching | Weighted, explainable scoring implemented **inside the Node backend** | Core feature works with no external AI service and no ML service running |
| Experimental KNN | Python FastAPI `ml_service` (scikit-learn), called by backend; failures degrade gracefully | Isolates Python ML; comparison against baseline is documented, not assumed |
| GIS | PostGIS `geography(Point,4326)` columns, Leaflet + OpenStreetMap tiles via `flutter_map` | Free/open; list-view fallback when tiles are unreachable |
| Frontend state | `flutter_riverpod` + `go_router` | Testable, role-aware routing |
| Data provenance | `data_origin` column (`live` / `demo` / `test`) on public-facing records; `verification_status` on organisations & listings | Demo data is never mistaken for real Cabadbaran data; analytics can exclude it |

## 3. Development sequence

| Phase | Deliverable | Exit criterion |
|---|---|---|
| 1 Investigation | This plan, environment report | ✅ |
| 2 Design | Architecture, ERD, permission matrix, API outline | Docs committed |
| 3 Foundation | Migrations, Express app, auth, RBAC, Flutter shell, health check | Browser → API → DB round-trip verified |
| 4 Core modules | Resident registry → Employers/businesses → Vacancies → Applications → Training → Livelihood → Notifications | Each module: API tests + UI wired |
| 5 Advanced | Weighted matching + explanations → skills gap → KNN experiment → GIS map → analytics → reports (CSV/PDF) | Tests + evaluation notebook/report |
| 6 Testing | Full test plan execution, security checks, responsive checks | Test report |
| 7 Documentation | Install, API, user/admin guides, deployment, backup | Docs complete |

## 4. External dependencies that need the City / user

These cannot be completed by software alone and are tracked in `PROJECT_PROGRESS.md`:

- Verified barangay boundaries/centroids (PSA PSGC + city planning office). Barangay names are seeded but marked unverified until confirmed.
- Verified coordinates for employers, training centres, and PESO offices (entered/approved by officers; never fabricated).
- SMTP or SMS provider credentials for external notifications (in-app notifications work without them).
- Formal Data Privacy (RA 10173) review: privacy notice text, retention periods, DPO contact.
- Government authorisation for any official use; the system complements PESO, it does not replace it.
