"""The assistant: one question in, one cited answer (or honest refusal) out.

Rules kept here (brief 4.8-4.9):
  * reply in the question's language (`lang` field wins over detection);
  * facts come from KB fields, numbers from the engine; nothing is invented;
  * every substantive claim carries a citation kb:place:<id>#<field> or calc:<id>#<part>;
  * full refusal -> abstained = true; partial answer -> answer the known part,
    name what is missing, abstained = false.
"""
from __future__ import annotations

from datetime import datetime

from .. import db
from ..data import Dataset
from ..engine import FUEL_SHARE, eta, gt
from ..fmt import iso, km, minutes, parse_dt
from ..sun import night_windows_around
from . import templates as tpl
from .intents import FIELD_FOR_INTENT, classify
from .lang import detect
from .llm import NullParaphraser, Paraphraser, safe_paraphrase
from .places import PlaceMatcher
from .retrieval import HybridRetriever, coverage

LANGS = ("ru", "kk", "en")
GENERIC_MIN_COVERAGE = 0.5
FUEL_TYPES = {"fuel", "fuel_station"}


class Assistant:
    def __init__(self, ds: Dataset, paraphraser: Paraphraser | None = None):
        self.ds = ds
        self.conn = db.connect()
        db.load(self.conn, ds)
        self.retriever = HybridRetriever(self.conn)
        self.matcher = PlaceMatcher(ds.places, ds.synonyms)
        self.para = paraphraser or NullParaphraser()

    # ------------------------------------------------------------ public
    def ask(self, rec: dict) -> tuple[dict, list[dict]]:
        """Returns (verbose answer, calc records). The CLI keeps only the brief's
        four keys unless --verbose is given."""
        qid = str(rec.get("qid", ""))
        question = str(rec.get("question", ""))
        matches = self.matcher.find(question)
        lang = rec.get("lang") if rec.get("lang") in LANGS else detect(question, [m.surface for m in matches])
        intent = classify(question)
        ctx = rec.get("context") or {}
        handler = {
            "sunset": self._sunset, "fuel_enough": self._fuel_enough, "nearest_fuel": self._nearest_fuel,
            "rules": self._field, "hours": self._field, "phone": self._field, "describe": self._field,
            "safety": self._safety,
        }.get(intent, self._generic)
        answer, citations, abstained, missing, calc = handler(qid, question, lang, intent, ctx, matches)
        if not abstained:
            answer = safe_paraphrase(self.para, answer, lang)
        out = {"qid": qid, "answer": answer, "citations": citations, "abstained": abstained,
               "lang": lang, "intent": intent, "missing": missing}
        for c in calc:
            c["qid"] = qid
        return out, calc

    # ------------------------------------------------------------ helpers
    def _abstain(self, lang, missing, lead=None):
        return tpl.abstain_text(lang, missing, lead), [], True, missing, []

    def _trip(self, ctx, missing):
        tid = ctx.get("trip_id")
        if not tid:
            return None
        trip = self.ds.trips.get(tid)
        if trip is None:
            missing.append(f"trip:{tid}")
        return trip

    def _name(self, node_or_pid: str, lang: str) -> str:
        p = self.ds.places.get(node_or_pid) or next(iter(self.ds.place_by_node(node_or_pid)), None)
        if p:
            return (p.get("names", {}).get(lang) or [node_or_pid])[0]
        return node_or_pid

    def _ref_base(self, ctx, qid):
        return ctx.get("trip_id") or qid

    # ------------------------------------------------------------ intents
    def _sunset(self, qid, question, lang, intent, ctx, matches):
        missing = [f"context.{k}" for k in ("node", "target", "now") if not ctx.get(k)]
        trip = self._trip(ctx, missing)
        if missing:
            return self._abstain(lang, missing)
        now = parse_dt(ctx["now"])
        node, target = ctx["node"], ctx["target"]
        route = eta(self.ds, node, target, now) if node in self.ds.graph.nodes and target in self.ds.graph.nodes else None
        if route is None:
            return self._abstain(lang, [f"route:{node}>{target}"])
        arr = route["arrive"]
        ref = f"calc:{self._ref_base(ctx, qid)}#route"
        record = {"ref": ref, "from": node, "to": target, "edges": route["edges"],
                  "distance_km": km(route["distance_km_raw"]), "drive_min": minutes(route["drive_min_raw"]),
                  "depart_at": iso(now), "arrive_at": iso(arr)}
        window, method = self._night_window(trip, target, arr)
        if window is None:
            text = tpl.render("sunset_partial", lang, target=self._name(target, lang), arr=tpl.when(arr, now))
            miss = [f"sunset:{self._name(target, lang)}"]
            text = f"{text} " + tpl.T["missing"][lang].format(items=tpl.missing_label(miss[0], lang))
            return text, [ref], False, miss, [record]
        sunset, sunrise = window
        record.update({"sunset_at": iso(sunset), "next_sunrise_at": iso(sunrise), "sun_method": method})
        if arr <= sunset:
            margin = minutes((sunset - arr).total_seconds() / 60)
            record["margin_min"] = margin
            text = tpl.render("sunset_yes", lang, arr=tpl.when(arr, now), sunset=tpl.when(sunset, now),
                              margin=tpl.duration(margin, lang))
        else:
            late = minutes((arr - sunset).total_seconds() / 60)
            record["late_min"] = late
            text = tpl.render("sunset_no", lang, arr=tpl.when(arr, now), sunset=tpl.when(sunset, now),
                              late=tpl.duration(late, lang))
        return text, [ref], False, [], [record]

    def _night_window(self, trip, node, arr: datetime):
        given = []
        if trip:
            for d in trip.get("days") or []:
                given += [w for w in d.get("night_windows") or [] if w.get("node") == node]
            given += [w for w in trip.get("night_windows") or [] if w.get("node") == node]
        if given:
            wins, method = [(parse_dt(w["sunset_at"]), parse_dt(w["next_sunrise_at"])) for w in given], "input"
        else:
            c = self.ds.node_coords(node)
            if c is None:
                return None, None
            wins, method = night_windows_around(arr, c[0], c[1]), "astronomical"
        upcoming = [w for w in wins if w[1] > arr]
        return (min(upcoming, key=lambda w: w[1]), method) if upcoming else (None, None)

    def _fuel_enough(self, qid, question, lang, intent, ctx, matches):
        missing = [f"context.{k}" for k in ("node", "target") if not ctx.get(k)]
        trip = self._trip(ctx, missing)
        veh = (trip or {}).get("vehicle") or {}
        frac = ctx.get("fuel_fraction", veh.get("fuel_fraction"))
        if veh.get("full_range_km") is None or frac is None:
            missing.append("vehicle_fuel")
        if missing:
            return self._abstain(lang, missing)
        node, target = ctx["node"], ctx["target"]
        path = self.ds.graph.shortest_path(node, target) if node in self.ds.graph.nodes else None
        if path is None:
            return self._abstain(lang, [f"route:{node}>{target}"])
        dist = sum(e.length_km for e in path)
        rng = float(veh["full_range_km"]) * float(frac)
        safe = FUEL_SHARE * rng
        ref = f"calc:{self._ref_base(ctx, qid)}#fuel_check"
        record = {"ref": ref, "from": node, "to": target, "edges": [e.id for e in path], "distance_km": km(dist),
                  "available_range_km": km(rng), "reserve_share": 1 - FUEL_SHARE, "usable_km": km(safe)}
        key = "fuel_no" if gt(dist, safe) else "fuel_yes"
        text = tpl.render(key, lang, target=self._name(target, lang), dist=float(km(dist)),
                          range=float(km(rng)), safe=float(km(safe)))
        return text, [ref], False, [], [record]

    def _nearest_fuel(self, qid, question, lang, intent, ctx, matches):
        if not ctx.get("node"):
            return self._abstain(lang, ["context.node"])
        missing: list[str] = []
        trip = self._trip(ctx, missing)
        if missing:
            return self._abstain(lang, missing)
        cands: dict[str, str | None] = {}            # node -> place id
        if trip and trip.get("fuel_available"):
            for ident in trip["fuel_available"]:
                p = self.ds.places.get(ident)
                cands[p["node"] if p and p.get("node") else ident] = p["id"] if p else None
        else:
            for p in self.ds.places.values():
                if p.get("type") in FUEL_TYPES and p.get("node"):
                    cands[p["node"]] = p["id"]
        if not cands:
            return self._abstain(lang, ["fuel_stations"])
        dist = self.ds.graph.distances_from(ctx["node"]) if ctx["node"] in self.ds.graph.nodes else {}
        reach = sorted((dist[n], pid or n, n) for n, pid in cands.items() if n in dist)
        if not reach:
            return self._abstain(lang, ["fuel_stations"])
        best = min(reach, key=lambda r: (round(r[0], 9), r[1]))       # tie -> smaller ID
        d, ident, node = best
        ref = f"calc:{self._ref_base(ctx, qid)}#nearest_fuel"
        record = {"ref": ref, "from": ctx["node"], "station": ident, "station_node": node, "distance_km": km(d)}
        citations = [ref]
        if ident in self.ds.places:
            citations.insert(0, f"kb:place:{ident}#names")
        text = tpl.render("nearest_fuel", lang, name=self._name(ident, lang), dist=float(km(d)))
        return text, citations, False, [], [record]

    def _field(self, qid, question, lang, intent, ctx, matches):
        if not matches:
            if intent == "describe":
                return self._generic(qid, question, lang, intent, ctx, matches)
            return self._abstain(lang, ["place_name"])
        m = matches[0]
        name = m.display.get(lang) or m.key
        if m.place_id is None:
            return self._abstain(lang, [f"kb_record:{name}"])
        field = FIELD_FOR_INTENT[intent]
        text = ((self.ds.places[m.place_id].get("fields") or {}).get(field) or {}).get(lang)
        if not text:
            return self._abstain(lang, [f"field:{field}:{name}"])
        answer = tpl.render(f"field_{field}", lang, name=name, text=text)
        return answer, [f"kb:place:{m.place_id}#{field}"], False, [], []

    def _safety(self, qid, question, lang, intent, ctx, matches):
        missing = []
        for m in matches[:1]:
            if m.place_id is None:
                missing.append(f"kb_record:{m.display.get(lang) or m.key}")
        missing.append("trip_details")
        return self._abstain(lang, missing, lead=tpl.T["safety_lead"][lang])

    def _generic(self, qid, question, lang, intent, ctx, matches):
        for m in matches:
            if m.place_id and ((self.ds.places[m.place_id].get("fields") or {}).get("description") or {}).get(lang):
                return self._field(qid, question, lang, "describe", ctx, [m])
        for h in self.retriever.search(question, lang=lang, k=5):
            if coverage(question, h.text) >= GENERIC_MIN_COVERAGE:
                answer = tpl.render("kb_generic", lang, name=self._name(h.place_id, lang), text=h.text)
                return answer, [f"kb:place:{h.place_id}#{h.field}"], False, [], []
        missing = ["topic"] if matches else ["place_name", "topic"]
        if matches and matches[0].place_id is None:
            missing = [f"kb_record:{matches[0].display.get(lang) or matches[0].key}"]
        return self._abstain(lang, missing)


def resolve_ref(ref: str, ds: Dataset, calc_records: list[dict] | None = None) -> dict | None:
    """Open a citation: kb:place:<id>#<field> or calc:<id>#<part>."""
    if ref.startswith("kb:place:"):
        pid, _, field = ref[len("kb:place:"):].partition("#")
        p = ds.places.get(pid)
        if p is None:
            return None
        value = p.get("names") if field == "names" else (p.get("fields") or {}).get(field)
        if value is None:
            return None
        return {"ref": ref, "place_id": pid, "field": field, "value": value,
                "source": p.get("source"), "source_date": p.get("source_date"), "synthetic": p.get("synthetic", False)}
    for c in reversed(calc_records or []):
        if c.get("ref") == ref:
            return c
    return None
