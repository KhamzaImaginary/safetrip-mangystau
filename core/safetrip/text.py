"""Text normalisation shared by the data layer and the assistant."""
from __future__ import annotations

import re

_PUNCT = re.compile(r"[^\w\s]", re.UNICODE)
_SPACE = re.compile(r"\s+")
# Single Cyrillic letters that look like Latin ones (users type 'С' for point 'C').
_HOMOGLYPH = {"а": "a", "в": "b", "с": "c", "е": "e", "к": "k", "м": "m", "н": "h",
              "о": "o", "р": "p", "т": "t", "х": "x", "у": "y"}


def norm(s: str) -> str:
    s = s.lower().replace("ё", "е").replace("-", " ").replace("_", " ")
    s = _PUNCT.sub(" ", s)
    return _SPACE.sub(" ", s).strip()


def tokens(s: str) -> list[str]:
    toks = norm(s).split()
    return [_HOMOGLYPH.get(t, t) if len(t) == 1 else t for t in toks]
