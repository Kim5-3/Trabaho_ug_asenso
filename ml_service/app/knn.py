"""Experimental content-based KNN: nearest vacancies to each resident by cosine similarity.

This is unsupervised (no hiring outcomes exist yet to learn from). It is offered only for comparison with
the explainable weighted engine and never replaces it.
"""
from __future__ import annotations

import numpy as np
from sklearn.neighbors import NearestNeighbors

from .features import build_vocabulary, encode_resident, encode_vacancy, has_enough_signal
from .schemas import Neighbour, RecommendRequest, RecommendResponse

ALGORITHM = "knn-cosine"
VERSION = "knn-0.1-experimental"


def recommend(req: RecommendRequest) -> RecommendResponse:
    vocab = build_vocabulary(req.residents, req.vacancies)
    usable = [r for r in req.residents if has_enough_signal(r)]
    skipped = [r.key for r in req.residents if not has_enough_signal(r)]
    results: dict[str, list[Neighbour]] = {}
    if usable:
        vac_matrix = np.vstack([encode_vacancy(v, vocab) for v in req.vacancies])
        res_matrix = np.vstack([encode_resident(r, vocab) for r in usable])
        k = min(req.k, len(req.vacancies))
        model = NearestNeighbors(n_neighbors=k, metric="cosine", algorithm="brute").fit(vac_matrix)
        distances, indices = model.kneighbors(res_matrix)
        for r, dist_row, idx_row in zip(usable, distances, indices):
            results[r.key] = [
                Neighbour(vacancy_key=req.vacancies[int(i)].key, similarity=round(float(np.clip(1.0 - d, 0.0, 1.0)), 4), rank=rank + 1)
                for rank, (d, i) in enumerate(zip(dist_row, idx_row))
            ]
    return RecommendResponse(algorithm=ALGORITHM, version=VERSION, feature_count=vocab.dimension, results=results, skipped=skipped)
