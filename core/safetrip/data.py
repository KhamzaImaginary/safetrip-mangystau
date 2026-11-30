"""Loading the brief's input files (plan section 4): kb/places.jsonl,
geo/roads.geojson, optional geo/cliffs.geojson, mitigations.csv, trips/qa JSONL.

`Dataset` bundles everything the engine and assistant need. The `--graph`
override from the brief simply replaces `Dataset.graph`.
"""
from __future__ import annotations

import csv
import glob
import json
import math
import os
from dataclasses import dataclass, field
from pathlib import Path

from .graph import Graph

ROOT = Path(__file__).resolve().parents[2]          # repo root when run from source


def _locate(env: str, name: str) -> Path:
    """$ENV, else <repo>/<name> when running from source, else ./<name>."""
    if os.environ.get(env):
        return Path(os.environ[env])
    return ROOT / name if (ROOT / name).exists() else Path.cwd() / name


DEFAULT_DATA_DIR = _locate("SAFETRIP_DATA", "data")
SCHEMA_DIR = _locate("SAFETRIP_SCHEMAS", "schemas")


def read_jsonl(path: str | Path) -> list[dict]:
    rows = []
    with open(path, encoding="utf-8") as fh:
        for n, line in enumerate(fh, 1):
            line = line.strip()
            if not line:
                continue
            try:
                rows.append(json.loads(line))
            except json.JSONDecodeError as exc:
                raise ValueError(f"{path}:{n}: invalid JSON: {exc}") from None
    return rows


def write_jsonl(path: str | Path, rows: list[dict]) -> None:
    Path(path).parent.mkdir(parents=True, exist_ok=True)
    with open(path, "w", encoding="utf-8") as fh:
        for r in rows:
            fh.write(json.dumps(r, ensure_ascii=False) + "\n")


@dataclass
class Mitigation:
    code: str
    factor: str
    param: str
    condition: str
    text: dict[str, str]
    native_review: str = "pending"


def read_mitigations(path: str | Path) -> list[Mitigation]:
    out = []
    with open(path, encoding="utf-8", newline="") as fh:
        for row in csv.DictReader(fh):
            out.append(Mitigation(
                code=row["code"].strip(), factor=row["factor"].strip(), param=(row.get("param") or "").strip(),
                condition=(row.get("condition") or "always").strip() or "always",
                text={"ru": row["text_ru"], "kk": row["text_kk"], "en": row["text_en"]},
                native_review=(row.get("native_review") or "pending").strip()))
    return out


@dataclass
class Cliffs:
    """Cliff edges as polylines; distance from a camp is computed when the trip
    does not give cliff_distance_m directly."""
    lines: list[list[tuple[float, float]]] = field(default_factory=list)

    @classmethod
    def from_geojson(cls, path: str | Path) -> "Cliffs":
        data = json.loads(Path(path).read_text(encoding="utf-8"))
        lines = []
        for f in data.get("features", []):
            g = f.get("geometry") or {}
            if g.get("type") == "LineString":
                lines.append([tuple(c[:2]) for c in g["coordinates"]])
            elif g.get("type") == "MultiLineString":
                lines.extend([tuple(c[:2]) for c in part] for part in g["coordinates"])
        return cls(lines)

    def distance_m(self, lon: float, lat: float) -> float | None:
        if not self.lines:
            return None
        # Local equirectangular projection: plenty accurate at the tens-of-metres scale.
        kx = 111320.0 * math.cos(math.radians(lat))
        ky = 110540.0
        best = math.inf
        for line in self.lines:
            pts = [((x - lon) * kx, (y - lat) * ky) for x, y in line]
            for (x1, y1), (x2, y2) in zip(pts, pts[1:]):
                dx, dy = x2 - x1, y2 - y1
                L2 = dx * dx + dy * dy
                t = 0.0 if L2 == 0 else max(0.0, min(1.0, -(x1 * dx + y1 * dy) / L2))
                best = min(best, math.hypot(x1 + t * dx, y1 + t * dy))
        return best


@dataclass
class Dataset:
    graph: Graph
    places: dict[str, dict]
    mitigations: list[Mitigation]
    synonyms: dict[str, dict] = field(default_factory=dict)
    cliffs: Cliffs = field(default_factory=Cliffs)
    trips: dict[str, dict] = field(default_factory=dict)
    data_dir: Path | None = None

    def place_by_node(self, node: str) -> list[dict]:
        return [p for p in self.places.values() if p.get("node") == node]

    def node_coords(self, node: str) -> tuple[float, float] | None:
        for p in self.place_by_node(node):
            if p.get("coordinates"):
                return tuple(p["coordinates"][:2])
        return self.graph.node_coords.get(node)


def load_dataset(data_dir: str | Path | None = None, graph_path: str | Path | None = None,
                 trips_paths: list[str] | None = None) -> Dataset:
    d = Path(data_dir) if data_dir else DEFAULT_DATA_DIR
    graph = Graph.from_geojson(graph_path or d / "geo" / "roads.geojson")
    places = {}
    kb = d / "kb" / "places.jsonl"
    if kb.exists():
        for p in read_jsonl(kb):
            places[p["id"]] = p
    syn = d / "kb" / "synonyms.json"
    synonyms = {k: v for k, v in json.loads(syn.read_text(encoding="utf-8")).items()
                if not k.startswith("_")} if syn.exists() else {}
    cliffs_p = d / "geo" / "cliffs.geojson"
    cliffs = Cliffs.from_geojson(cliffs_p) if cliffs_p.exists() else Cliffs()
    mit_p = d / "mitigations.csv"
    mitigations = read_mitigations(mit_p) if mit_p.exists() else []
    trips = {}
    for tp in (trips_paths or sorted(glob.glob(str(d / "trips_*.jsonl")))):
        for t in read_jsonl(tp):
            trips[t.get("trip_id")] = t
    return Dataset(graph=graph, places=places, mitigations=mitigations, synonyms=synonyms,
                   cliffs=cliffs, trips=trips, data_dir=d)


def validate(record: dict, schema_name: str) -> list[str]:
    """Validate against schemas/<name>.schema.json when `jsonschema` is installed.
    The engine never depends on this: missing required values are caught by the
    engine itself and reported as insufficient_data."""
    try:
        import jsonschema  # optional
    except ImportError:
        return []
    schema = json.loads((SCHEMA_DIR / f"{schema_name}.schema.json").read_text(encoding="utf-8"))
    v = jsonschema.Draft202012Validator(schema)
    return [f"{'/'.join(map(str, e.path)) or '<root>'}: {e.message}" for e in v.iter_errors(record)]
