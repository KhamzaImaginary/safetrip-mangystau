"""Rule-based intent classification (keyword stems in all three languages).

Deliberately simple and transparent; an embedding classifier can replace
`classify` later without touching the rest of the pipeline.
"""
from __future__ import annotations

from ..text import norm

# Order matters: first match wins.
INTENTS: list[tuple[str, list[str]]] = [
    ("fuel_enough", ["хватит ли топлив", "хватит топлив", "хватит ли бензин", "хватит бензин", "запас хода",
                     "жанармай жете", "жанармай жетеді", "enough fuel", "enough gas", "fuel last", "fuel enough"]),
    ("nearest_fuel", ["заправк", "азс", "бензоколон", "жанармай бекет", "жанармай құю", "жанармай қай",
                      "gas station", "fuel station", "petrol", "nearest fuel", "refuel", "filling station"]),
    ("sunset", ["закат", "до темноты", "стемнеет", "успею", "успеем", "күн бат", "батқанша", "қараңғы түск",
                "үлгер", "sunset", "before dark", "make it before", "get there before"]),
    ("rules", ["правил", "как вести", "как себя вести", "дресс код", "одежд", "ереже", "қалай ұста", "киім",
               "rules", "etiquette", "how to behave", "how should i behave", "dress code"]),
    ("hours", ["часы работы", "режим работы", "во сколько открыва", "когда открыт", "жұмыс уақыт",
               "қашан ашыл", "opening hours", "open hours", "when does", "what time does"]),
    ("phone", ["телефон", "контакт", "позвонить", "байланыс", "phone", "contact", "call"]),
    ("safety", ["безопасн", "опасн", "қауіпсіз", "қауіпті", "safe", "danger", "risky"]),
    ("describe", ["что известно", "что такое", "расскажи", "туралы", "деген не", "what is", "tell me about",
                  "what do you know"]),
]

FIELD_FOR_INTENT = {"rules": "rules", "hours": "hours", "phone": "phone", "describe": "description"}


def classify(question: str) -> str:
    q = f" {norm(question)} "
    for intent, keys in INTENTS:
        for k in keys:
            if f" {k}" in q:                       # word-start match, stems allowed
                return intent
    return "generic"
