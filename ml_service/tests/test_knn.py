import numpy as np
import pytest
from fastapi.testclient import TestClient

from app.features import build_vocabulary, encode_resident, encode_vacancy
from app.main import app
from app.schemas import RecommendRequest, ResidentFeatures, VacancyFeatures

client = TestClient(app)

BAKER = {"key": "v-baker", "skills": [{"skillId": 1, "level": 2, "mandatory": True}, {"skillId": 2, "level": 1}],
         "educationRank": 3, "categoryId": 10, "employmentType": "full_time", "workArrangement": "onsite"}
WELDER = {"key": "v-welder", "skills": [{"skillId": 7, "level": 3, "mandatory": True}],
          "educationRank": 4, "categoryId": 20, "employmentType": "contract", "workArrangement": "onsite"}
CODER = {"key": "v-coder", "skills": [{"skillId": 9, "level": 3, "mandatory": True}],
         "educationRank": 6, "categoryId": 30, "employmentType": "full_time", "workArrangement": "remote"}


def resident(key="r1", **kw):
    base = {"key": key, "skills": [{"skillId": 1, "level": 3}], "educationRank": 3, "categoryIds": [10]}
    return {**base, **kw}


def test_health():
    body = client.get("/health").json()
    assert body["status"] == "ok"
    assert body["version"].endswith("experimental")


def test_nearest_vacancy_is_the_one_sharing_skills_and_category():
    res = client.post("/knn/recommend", json={"residents": [resident()], "vacancies": [WELDER, CODER, BAKER], "k": 3})
    assert res.status_code == 200
    ranked = res.json()["results"]["r1"]
    assert [n["vacancyKey"] for n in ranked][0] == "v-baker"
    sims = [n["similarity"] for n in ranked]
    assert sims == sorted(sims, reverse=True)
    assert all(0 <= s <= 1 for s in sims)
    assert [n["rank"] for n in ranked] == [1, 2, 3]


def test_k_is_capped_by_number_of_vacancies():
    res = client.post("/knn/recommend", json={"residents": [resident()], "vacancies": [BAKER], "k": 10})
    assert len(res.json()["results"]["r1"]) == 1


def test_residents_without_skills_or_categories_are_skipped_not_guessed():
    res = client.post("/knn/recommend", json={
        "residents": [resident("empty", skills=[], categoryIds=[]), resident("ok")], "vacancies": [BAKER, CODER]})
    body = res.json()
    assert body["skipped"] == ["empty"]
    assert "empty" not in body["results"]
    assert "ok" in body["results"]


def test_validation_rejects_unknown_fields_and_bad_levels():
    bad_field = client.post("/knn/recommend", json={"residents": [resident(name="Juan")], "vacancies": [BAKER]})
    assert bad_field.status_code == 422  # personal fields are refused, not silently accepted
    bad_level = client.post("/knn/recommend", json={"residents": [resident(skills=[{"skillId": 1, "level": 9}])], "vacancies": [BAKER]})
    assert bad_level.status_code == 422
    assert client.post("/knn/recommend", json={"residents": [], "vacancies": [BAKER]}).status_code == 422


def test_service_token_enforced_when_configured(monkeypatch):
    monkeypatch.setenv("ML_SERVICE_TOKEN", "secret-token")
    payload = {"residents": [resident()], "vacancies": [BAKER]}
    assert client.post("/knn/recommend", json=payload).status_code == 401
    assert client.post("/knn/recommend", json=payload, headers={"X-Service-Token": "wrong"}).status_code == 401
    assert client.post("/knn/recommend", json=payload, headers={"X-Service-Token": "secret-token"}).status_code == 200


def test_blocks_are_unit_scaled_by_weight():
    r = ResidentFeatures.model_validate(resident(skills=[{"skillId": 1, "level": 4}, {"skillId": 2, "level": 4}]))
    v = VacancyFeatures.model_validate(BAKER)
    vocab = build_vocabulary([r], [v])
    rv, vv = encode_resident(r, vocab), encode_vacancy(v, vocab)
    n_skills = len(vocab.skill_index)
    assert np.linalg.norm(rv[:n_skills]) == pytest.approx(1.0)  # skills block weight 1.0
    assert rv.shape == vv.shape == (vocab.dimension,)


def test_education_encoding_prefers_close_ranks():
    def sim(a, b):
        req = RecommendRequest.model_validate({
            "residents": [resident(educationRank=a, skills=[], categoryIds=[10])],
            "vacancies": [{**BAKER, "skills": [], "educationRank": b}]})
        vocab = build_vocabulary(req.residents, req.vacancies)
        x, y = encode_resident(req.residents[0], vocab), encode_vacancy(req.vacancies[0], vocab)
        return float(x @ y / (np.linalg.norm(x) * np.linalg.norm(y)))
    assert sim(3, 3) > sim(3, 5) > sim(0, 7)
