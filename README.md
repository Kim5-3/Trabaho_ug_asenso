# Trabaho ug Asenso

*A GIS-Based and AI-Assisted Community Employment, Skills Development, and Livelihood Opportunity Matching System for Cabadbaran City.*

A community platform that connects residents, employers, training providers, livelihood programmes and government employment personnel. It is designed to **complement, not replace**, the Public Employment Service Office (PESO). It has not been officially adopted by any government office.

| Part | Tech | Folder |
|---|---|---|
| Web app | Flutter Web (Material 3, Riverpod, go_router, flutter_map) | `frontend/` |
| API | Node.js 20+, Express 5, zod, JWT | `backend/` |
| Database | PostgreSQL 16+ with PostGIS | `database/` |
| ML (experimental KNN) | Python, FastAPI, scikit-learn | `ml_service/` |
| Docs | Architecture, ERD, API, guides | `docs/`, `database/documentation/` |

Progress per module: [PROJECT_PROGRESS.md](PROJECT_PROGRESS.md).

## Documentation

| For | Document |
|---|---|
| Server administrators | [Deployment guide](docs/DEPLOYMENT.md): production setup, https, security headers, backups, updates |
| System administrators | [Administrator guide](docs/guides/ADMIN_GUIDE.md): staff accounts, audit log, settings, erasure requests |
| PESO officers | [PESO guide](docs/guides/PESO_GUIDE.md) |
| Barangay personnel | [Barangay staff guide](docs/guides/BARANGAY_STAFF_GUIDE.md) |
| Employers and training providers | [Employer and provider guide](docs/guides/EMPLOYER_AND_PROVIDER_GUIDE.md) |
| Residents | [Resident guide](docs/guides/RESIDENT_GUIDE.md) · [Bisaya draft](docs/guides/RESIDENT_GUIDE_CEB.md) (to be reviewed by a native speaker) |
| Developers | [Architecture](docs/architecture/ARCHITECTURE.md), [ERD](database/documentation/ERD.md), [progress and issue log](PROJECT_PROGRESS.md) |

**Status:** all 14 modules are built and pass their automated and live tests on a development machine. The system has not yet run in production; see the deployment guide's checklists before real use.

## Local setup (Windows)

Prerequisites: Node.js 20+, Flutter 3.35+, PostgreSQL 16+ **with PostGIS** (Stack Builder → Spatial Extensions → PostGIS).

```powershell
# 1. Backend configuration
cd backend
npm install
Copy-Item .env.example .env      # then set passwords/secrets (see comments in the file)

# 2. Create the app role, databases and extensions (needs the postgres superuser password once)
$env:PGSUPERPASS = '<postgres superuser password>'
npm run db:bootstrap
Remove-Item Env:PGSUPERPASS

# 3. Schema + reference data, then your first administrator
npm run db:setup
#    (run inside backend/; use an e-mail that has no account yet — the script refuses to convert existing accounts)
$env:ADMIN_EMAIL = 'you@example.org'; $env:ADMIN_PASSWORD = '<12+ chars, letters and numbers>'
npm run create-admin
Remove-Item Env:ADMIN_PASSWORD

# 4. Run the API (http://localhost:4000/api/health)
npm run dev

# 5. Run the web app (in another terminal)
cd ..\frontend
flutter pub get
flutter run -d chrome --web-port 5173
# or: flutter run -d web-server --web-port 5173

# 6. Optional: experimental ML service (only for the admin KNN comparison; everything else works without it)
cd ..\ml_service
python -m venv .venv
.\.venv\Scripts\python.exe -m pip install -r requirements.txt
.\.venv\Scripts\python.exe -m uvicorn app.main:app --host 127.0.0.1 --port 8001
```

Tests: `cd backend; npm test` (uses `TEST_DATABASE_URL`, which is wiped between tests), `cd frontend; flutter test`, and `cd ml_service; .\.venv\Scripts\python.exe -m pytest -q` (after installing `requirements-dev.txt`).

## Data honesty

- Reference data (barangay names, skills, categories) is seeded but flagged unverified until an administrator confirms it.
- Demonstration data is only loaded with `npm run db:seed:demo` and is stored with `data_origin = 'demo'`.
- No real businesses, vacancies, programmes or coordinates are invented. Listings and map points appear only after verification by authorised personnel.
