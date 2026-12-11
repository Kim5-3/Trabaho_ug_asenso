# ML service (experimental)

An optional Python service that ranks open vacancies for each resident with a **content-based k-nearest-neighbours** model
(cosine similarity, scikit-learn). It exists only to **compare** against the explainable weighted engine in the backend.
Residents always see the weighted results; the platform works fully when this service is off.

## Privacy design

- **No database access and nothing stored.** The backend sends features in each request and gets ranked keys back.
- **Pseudonymous input only:** opaque keys (`r0`, `v3`), skill ids and levels, education rank, category ids, employment types
  and work arrangement. Names, contact details, birth dates, addresses and locations are never sent. Unknown fields are rejected (HTTP 422).
- Binds to `127.0.0.1`. If `ML_SERVICE_TOKEN` is set here and in `backend/.env`, every request must carry it in `X-Service-Token`.

## How it works

Residents and vacancies are encoded into one vector space (`app/features.py`): skills (level / 4; preferred vacancy skills ×0.6),
job categories (resident: preferred + experienced), education rank (angle encoding, so nearby ranks are similar), employment type and
work arrangement ("any" spreads evenly). Each block is unit-normalised and weighted (skills 1.0, category 0.6, education 0.4,
type 0.3, arrangement 0.3). These weights are **experimental starting values**. They have not been tuned because no hiring
outcomes exist yet. Residents with no skills and no categories are skipped rather than guessed.

## Run (Windows PowerShell)

```powershell
cd ml_service
python -m venv .venv
.\.venv\Scripts\python.exe -m pip install -r requirements-dev.txt
.\.venv\Scripts\python.exe -m pytest -q                                   # tests
.\.venv\Scripts\python.exe -m uvicorn app.main:app --host 127.0.0.1 --port 8001
```

The backend uses it via `ML_SERVICE_URL=http://127.0.0.1:8001` (use 127.0.0.1, not `localhost`, which may resolve to IPv6).

## API

- `GET /health` → status, algorithm, version.
- `POST /knn/recommend` `{ residents: [...], vacancies: [...], k }` → `{ results: { residentKey: [{ vacancyKey, similarity, rank }] }, skipped, featureCount }`.

Super admins run the comparison from **Matching settings → Experimental KNN comparison** (backend `POST /api/matching/evaluate`).
It reports only aggregate metrics: overlap@k, first-choice agreement, the weighted score of each method's picks, strict-requirement
pass rates, and latency. Agreement shows how similar the methods are, not which is better. That can only be judged against real hiring
outcomes once they are recorded.
