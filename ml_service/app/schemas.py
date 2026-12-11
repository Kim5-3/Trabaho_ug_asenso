"""Request / response models. Inputs are pseudonymous features only (opaque keys, ids, levels)."""
from __future__ import annotations

from typing import Literal

from pydantic import BaseModel, ConfigDict, Field
from pydantic.alias_generators import to_camel


class _Model(BaseModel):
    model_config = ConfigDict(alias_generator=to_camel, populate_by_name=True, extra="forbid")


class ResidentSkill(_Model):
    skill_id: int = Field(gt=0)
    level: int = Field(ge=1, le=4)


class VacancySkill(_Model):
    skill_id: int = Field(gt=0)
    level: int = Field(ge=1, le=4)
    mandatory: bool = False


class ResidentFeatures(_Model):
    key: str = Field(min_length=1, max_length=64)
    skills: list[ResidentSkill] = Field(default_factory=list, max_length=200)
    education_rank: int | None = Field(default=None, ge=0, le=7)
    category_ids: list[int] = Field(default_factory=list, max_length=100)
    employment_types: list[Literal["full_time", "part_time", "contract", "seasonal", "internship", "self_employment"]] = Field(
        default_factory=list, max_length=6
    )
    work_arrangement: Literal["onsite", "hybrid", "remote", "any"] = "any"


class VacancyFeatures(_Model):
    key: str = Field(min_length=1, max_length=64)
    skills: list[VacancySkill] = Field(default_factory=list, max_length=100)
    education_rank: int | None = Field(default=None, ge=0, le=7)
    category_id: int = Field(gt=0)
    employment_type: Literal["full_time", "part_time", "contract", "seasonal", "internship"]
    work_arrangement: Literal["onsite", "hybrid", "remote"]


class RecommendRequest(_Model):
    residents: list[ResidentFeatures] = Field(min_length=1, max_length=20000)
    vacancies: list[VacancyFeatures] = Field(min_length=1, max_length=5000)
    k: int = Field(default=10, ge=1, le=50)


class Neighbour(_Model):
    vacancy_key: str
    similarity: float
    rank: int


class RecommendResponse(_Model):
    algorithm: str
    version: str
    feature_count: int
    results: dict[str, list[Neighbour]]
    skipped: list[str]
