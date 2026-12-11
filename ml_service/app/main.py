"""Trabaho ug Asenso — experimental ML service (FastAPI).

Stateless: no database access and nothing stored. The backend sends pseudonymous features and receives
ranked vacancy keys. Bind to localhost; if ML_SERVICE_TOKEN is set, callers must send it in X-Service-Token.
"""
from __future__ import annotations

import hmac
import os

import sklearn
from fastapi import Depends, FastAPI, Header, HTTPException

from . import knn
from .schemas import RecommendRequest, RecommendResponse

app = FastAPI(
    title="Trabaho ug Asenso ML service (experimental)",
    version=knn.VERSION,
    docs_url="/docs" if os.getenv("ML_SERVICE_DOCS", "1") == "1" else None,
    redoc_url=None,
)


def require_token(x_service_token: str | None = Header(default=None)) -> None:
    expected = os.getenv("ML_SERVICE_TOKEN")
    if expected and not (x_service_token and hmac.compare_digest(x_service_token, expected)):
        raise HTTPException(status_code=401, detail="Invalid service token")


@app.get("/health")
def health() -> dict:
    return {"status": "ok", "algorithm": knn.ALGORITHM, "version": knn.VERSION, "sklearn": sklearn.__version__}


@app.post("/knn/recommend", response_model=RecommendResponse, response_model_by_alias=True, dependencies=[Depends(require_token)])
def recommend(req: RecommendRequest) -> RecommendResponse:
    return knn.recommend(req)
