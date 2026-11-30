"""Offline-package manifest: every data file with size and SHA-256, the data
vintage, and the size budget from the brief (<= 4,000,000,000 bytes)."""
from __future__ import annotations

import hashlib
from pathlib import Path

from .data import Dataset
from .texts import DISCLAIMER

BUDGET_BYTES = 4_000_000_000


def sha256(path: Path) -> str:
    h = hashlib.sha256()
    with open(path, "rb") as fh:
        for chunk in iter(lambda: fh.read(1 << 20), b""):
            h.update(chunk)
    return h.hexdigest()


def manifest(ds: Dataset, extra_dirs: list[Path] | None = None) -> dict:
    files = []
    for root in [ds.data_dir, *(extra_dirs or [])]:
        if not root or not Path(root).exists():
            continue
        for p in sorted(Path(root).rglob("*")):
            if p.is_file() and not p.name.startswith("."):
                files.append({"path": p.relative_to(Path(root).parent).as_posix(), "bytes": p.stat().st_size,
                              "sha256": sha256(p)})
    total = sum(f["bytes"] for f in files)
    dates = [p.get("source_date") for p in ds.places.values() if p.get("source_date")]
    return {
        "data_vintage": max(dates) if dates else None,
        "synthetic_only": bool(ds.places) and all(p.get("synthetic") for p in ds.places.values()),
        "counts": {"places": len(ds.places), "edges": len(ds.graph.edges), "mitigations": len(ds.mitigations),
                   "trips": len(ds.trips)},
        "total_bytes": total,
        "budget_bytes": BUDGET_BYTES,
        "within_budget": total <= BUDGET_BYTES,
        "disclaimer": DISCLAIMER,
        "files": files,
    }
