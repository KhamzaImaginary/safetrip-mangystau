"""Place-name recognition with a synonym dictionary (plan section 6, step 2).

Variants come from every KB record's `names` plus kb/synonyms.json. Matching
is token-based and tolerant of short grammatical suffixes ("Бекет атаға",
"пункте C"), which matters for Kazakh and Russian case endings.
"""
from __future__ import annotations

from dataclasses import dataclass

from ..text import tokens

MAX_SUFFIX = 4


@dataclass
class PlaceMatch:
    key: str                 # canonical key (place id or synonym key)
    place_id: str | None     # KB record, or None when the name is known but has no record
    surface: str             # the words as they appeared in the question
    display: dict            # lang -> display name


class PlaceMatcher:
    def __init__(self, places: dict[str, dict], synonyms: dict[str, dict]):
        self._variants: list[tuple[list[str], str, str | None, dict]] = []
        for pid, p in places.items():
            display = {lang: (p.get("names", {}).get(lang) or [pid])[0] for lang in ("ru", "kk", "en")}
            for names in (p.get("names") or {}).values():
                for n in names:
                    self._add(n, pid, pid, display)
        for key, s in synonyms.items():
            pid = s.get("place_id")
            display = s.get("display") or {}
            if pid and pid in places:
                display = {lang: (places[pid]["names"].get(lang) or [pid])[0] for lang in ("ru", "kk", "en")}
            for v in s.get("variants", []):
                self._add(v, pid or key, pid if pid in places else None, display)
        self._variants.sort(key=lambda v: -len(v[0]))          # longest names first

    def _add(self, name, key, pid, display):
        toks = tokens(name)
        if toks:
            self._variants.append((toks, key, pid, display))

    @staticmethod
    def _tok_match(q: str, v: str) -> bool:
        if len(v) <= 2:
            return q == v
        return q.startswith(v) and len(q) - len(v) <= MAX_SUFFIX

    def find(self, text: str) -> list[PlaceMatch]:
        q = tokens(text)
        used = [False] * len(q)
        out: list[PlaceMatch] = []
        for vt, key, pid, display in self._variants:
            k = len(vt)
            for i in range(len(q) - k + 1):
                if any(used[i:i + k]):
                    continue
                if all(self._tok_match(q[i + j], vt[j]) for j in range(k)):
                    for j in range(i, i + k):
                        used[j] = True
                    if not any(m.key == key for m in out):
                        out.append(PlaceMatch(key, pid, " ".join(q[i:i + k]), display))
        return out
