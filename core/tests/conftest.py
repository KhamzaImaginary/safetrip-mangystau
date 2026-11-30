"""Test helpers: build small synthetic datasets in memory."""
from __future__ import annotations

import copy
import sys
from pathlib import Path

import pytest

CORE = Path(__file__).resolve().parents[1]
REPO = CORE.parent
sys.path.insert(0, str(CORE))

from safetrip.data import Dataset, load_dataset, read_jsonl, read_mitigations  # noqa: E402
from safetrip.graph import Edge, Graph  # noqa: E402

MITIGATIONS = read_mitigations(REPO / "data" / "mitigations.csv")


def edge(id, src, dst, km, surface="asphalt", coords=(), **flags):
    return Edge(id=id, src=src, dst=dst, length_km=km, surface=surface, coords=coords, **flags)


def make_ds(edges, places=None, trips=None, synonyms=None) -> Dataset:
    return Dataset(graph=Graph(edges), places={p["id"]: p for p in (places or [])}, mitigations=MITIGATIONS,
                   synonyms=synonyms or {}, trips={t["trip_id"]: t for t in (trips or [])}, data_dir=REPO / "data")


def trip(nodes=("A", "C"), start="2026-11-28T14:00:00+05:00", drive="4WD", full=200, frac=1.0, vehicles=1,
         people=2, water=40, weather=None, trip_id="T-X", **extra) -> dict:
    t = {"trip_id": trip_id,
         "days": [{"day": 1, "nodes": list(nodes), "start_at": start, "stops": []}],
         "vehicle": {"drive": drive, "full_range_km": full, "fuel_fraction": frac},
         "vehicles": vehicles, "people": people, "water_l": water,
         "weather": weather or {"temp_c": 18, "gust_m_s": 3, "rain_72h_mm": 0}}
    t.update(extra)
    return t


@pytest.fixture(scope="session")
def repo_ds() -> Dataset:
    return load_dataset(REPO / "data")


@pytest.fixture()
def t001() -> dict:
    return copy.deepcopy(read_jsonl(REPO / "data" / "trips_t001.jsonl")[0])


def t001_graph():
    return [edge("AB", "A", "B", 60, "asphalt"), edge("BC", "B", "C", 30, "dirt")]


def keyset(result):
    return {(f["code"], f["segment"], f["day"]) for f in result["factors"]}
