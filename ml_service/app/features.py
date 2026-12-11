"""Feature encoding for the experimental KNN matcher.

Residents and vacancies are encoded into the same vector space, block by block:

  skills          one dimension per skill id; resident = proficiency/4, vacancy = required level/4
                  (preferred vacancy skills scaled by 0.6 so mandatory ones dominate)
  category        one dimension per job category; resident = preferred + experienced categories
  education       2-D angle encoding of the rank (0..7), so nearby ranks are similar
  employment type one-hot; a resident with no stated preference is spread uniformly ("any")
  arrangement     one-hot; resident "any" is spread uniformly

Each block is L2-normalised and multiplied by a block weight, so no block dominates just because it
has more dimensions. Block weights are experimental starting values, not tuned on outcomes.

Only pseudonymous features are received: opaque keys, numeric ids and levels — no names or contact data.
"""
from __future__ import annotations

import math
from dataclasses import dataclass

import numpy as np

from .schemas import ResidentFeatures, VacancyFeatures

EMPLOYMENT_TYPES = ["full_time", "part_time", "contract", "seasonal", "internship"]
ARRANGEMENTS = ["onsite", "hybrid", "remote"]
MAX_EDUCATION_RANK = 7
PREFERRED_SKILL_SCALE = 0.6

BLOCK_WEIGHTS = {
    "skills": 1.0,
    "category": 0.6,
    "education": 0.4,
    "employment_type": 0.3,
    "arrangement": 0.3,
}


@dataclass(frozen=True)
class Vocabulary:
    skill_index: dict[int, int]
    category_index: dict[int, int]

    @property
    def dimension(self) -> int:
        return len(self.skill_index) + len(self.category_index) + 2 + len(EMPLOYMENT_TYPES) + len(ARRANGEMENTS)


def build_vocabulary(residents: list[ResidentFeatures], vacancies: list[VacancyFeatures]) -> Vocabulary:
    skills = sorted({s.skill_id for r in residents for s in r.skills} | {s.skill_id for v in vacancies for s in v.skills})
    cats = sorted({c for r in residents for c in r.category_ids} | {v.category_id for v in vacancies})
    return Vocabulary({sid: i for i, sid in enumerate(skills)}, {cid: i for i, cid in enumerate(cats)})


def _unit(block: np.ndarray, weight: float) -> np.ndarray:
    norm = float(np.linalg.norm(block))
    return block * (weight / norm) if norm > 0 else block


def _education(rank: int | None) -> np.ndarray:
    if rank is None:
        return np.zeros(2)
    theta = (min(max(rank, 0), MAX_EDUCATION_RANK) / MAX_EDUCATION_RANK) * (math.pi / 2)
    return np.array([math.cos(theta), math.sin(theta)])


def _one_of(values: list[str], allowed: list[str]) -> np.ndarray:
    vec = np.array([1.0 if a in values else 0.0 for a in allowed])
    return vec if vec.any() else np.ones(len(allowed))  # nothing stated → "any"


def encode_resident(r: ResidentFeatures, vocab: Vocabulary) -> np.ndarray:
    skills = np.zeros(len(vocab.skill_index))
    for s in r.skills:
        skills[vocab.skill_index[s.skill_id]] = s.level / 4
    cats = np.zeros(len(vocab.category_index))
    for c in r.category_ids:
        cats[vocab.category_index[c]] = 1.0
    arrangement = [] if r.work_arrangement == "any" else [r.work_arrangement]
    return np.concatenate([
        _unit(skills, BLOCK_WEIGHTS["skills"]),
        _unit(cats, BLOCK_WEIGHTS["category"]),
        _unit(_education(r.education_rank), BLOCK_WEIGHTS["education"]),
        _unit(_one_of(r.employment_types, EMPLOYMENT_TYPES), BLOCK_WEIGHTS["employment_type"]),
        _unit(_one_of(arrangement, ARRANGEMENTS), BLOCK_WEIGHTS["arrangement"]),
    ])


def encode_vacancy(v: VacancyFeatures, vocab: Vocabulary) -> np.ndarray:
    skills = np.zeros(len(vocab.skill_index))
    for s in v.skills:
        skills[vocab.skill_index[s.skill_id]] = (s.level / 4) * (1.0 if s.mandatory else PREFERRED_SKILL_SCALE)
    cats = np.zeros(len(vocab.category_index))
    cats[vocab.category_index[v.category_id]] = 1.0
    return np.concatenate([
        _unit(skills, BLOCK_WEIGHTS["skills"]),
        _unit(cats, BLOCK_WEIGHTS["category"]),
        _unit(_education(v.education_rank), BLOCK_WEIGHTS["education"]),
        _unit(_one_of([v.employment_type], EMPLOYMENT_TYPES), BLOCK_WEIGHTS["employment_type"]),
        _unit(_one_of([v.work_arrangement], ARRANGEMENTS), BLOCK_WEIGHTS["arrangement"]),
    ])


def has_enough_signal(r: ResidentFeatures) -> bool:
    """Without skills or categories a resident would be matched only on generic fields; skip instead of guessing."""
    return bool(r.skills) or bool(r.category_ids)
