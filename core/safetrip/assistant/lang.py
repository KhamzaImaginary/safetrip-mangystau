"""Language identification for kk / ru / en.

Rules (in order): an explicit `lang` field wins (handled by the caller);
recognised place names are removed first so they never flip the language;
Kazakh-specific letters -> kk; mostly Latin -> en; otherwise function-word
hints decide between kk and ru (ru on a tie).

Known limitation: Russian or Kazakh typed in Latin transliteration is detected
as English.
"""
from __future__ import annotations

from ..text import norm

KK_LETTERS = set("әғқңөұүһі")
KK_HINTS = {"бар", "ба", "бе", "ма", "ме", "па", "пе", "жол", "жолмен", "қай", "қалай", "неше", "кезде",
            "дейін", "үшін", "керек", "бола", "мен", "бен", "жақын", "ең", "қандай", "ережелері", "туралы",
            "жетемін", "жетеміз", "үлгеремін", "үлгереміз", "бармыз", "барамыз", "жер", "уақыт"}
RU_HINTS = {"ли", "как", "где", "что", "когда", "можно", "до", "на", "в", "и", "есть", "какие", "какой",
            "ближайшая", "ближайший", "успею", "успеем", "правила", "хватит", "о", "об", "про", "известно",
            "нужно", "сколько", "далеко"}


def detect(text: str, strip: list[str] | None = None) -> str:
    t = norm(text)
    for s in strip or []:
        t = t.replace(norm(s), " ")
    if any(ch in KK_LETTERS for ch in t):
        return "kk"
    letters = [c for c in t if c.isalpha()]
    cyr = sum(1 for c in letters if "Ѐ" <= c <= "ӿ")
    lat = len(letters) - cyr
    if lat > cyr:
        return "en"
    if cyr == 0:
        return "ru"
    words = t.split()
    kk = sum(w in KK_HINTS for w in words)
    ru = sum(w in RU_HINTS for w in words)
    return "kk" if kk > ru else "ru"
