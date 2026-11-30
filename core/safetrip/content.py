"""Downloadable content packs (e.g. content/sacred_rules.json) merged into the KB at runtime.

merge_pack(ds, pack):
  * adds the pack's place records (id "sacred:<name>") to ds.places;
  * copies each pack site's `rules` onto OSM places of type "sacred" within RULES_RADIUS_KM
    (the imported map may already hold the same site under another id), unless they have rules;
  * returns what changed. The assistant must be rebuilt afterwards (its index is built once).
"""
from __future__ import annotations

from .osm.importer import haversine_km

RULES_RADIUS_KM = 2.0


def merge_pack(ds, pack: dict) -> dict:
    if not isinstance(pack, dict) or not isinstance(pack.get("places"), list):
        raise ValueError("not a SafeTrip content pack (needs a 'places' list)")
    added, linked = [], []
    for rec in pack["places"]:
        if not rec.get("id") or not rec.get("names"):
            continue
        ds.places[rec["id"]] = rec
        added.append(rec["id"])
        c = rec.get("coordinates")
        rules = (rec.get("fields") or {}).get("rules")
        if not (c and rules):
            continue
        for p in list(ds.places.values()):
            if p is rec or p.get("type") != "sacred" or p["id"].startswith("sacred:"):
                continue
            pc = p.get("coordinates") or (ds.node_coords(p["node"]) if p.get("node") else None)
            if pc and haversine_km(tuple(c), tuple(pc)) <= RULES_RADIUS_KM:
                fields = p.setdefault("fields", {})
                if not fields.get("rules"):
                    fields["rules"] = rules
                    p.setdefault("rules_source", rec["id"])
                    linked.append(p["id"])
        if not rec.get("node") and ds.graph.node_coords:
            best = min(ds.graph.node_coords.items(), key=lambda kv: haversine_km(tuple(c), kv[1]))
            if haversine_km(tuple(c), best[1]) <= RULES_RADIUS_KM:
                rec["node"] = best[0]
    return {"pack": pack.get("pack"), "version": pack.get("version"), "added": added, "linked": linked}
