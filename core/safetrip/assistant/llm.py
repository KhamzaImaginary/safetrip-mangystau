"""STUB interface for an optional on-device language model (plan section 6, step 6).

Nothing here loads a model. The contract any future implementation must keep:
  * the model may only re-phrase an already-complete template answer;
  * every number in the template must survive unchanged (`numbers_preserved`),
    otherwise the template text is used as-is;
  * citations and the abstained flag are never touched by the model.
"""
from __future__ import annotations

import re
from typing import Protocol

_NUM = re.compile(r"\d+(?:[.,:]\d+)?")


class Paraphraser(Protocol):
    def paraphrase(self, text: str, lang: str) -> str: ...


class NullParaphraser:
    """Default: returns the template answer unchanged."""

    def paraphrase(self, text: str, lang: str) -> str:
        return text


class LlamaCppParaphraser:
    """Placeholder for a quantized GGUF model via llama.cpp (e.g. a 1-3B model).
    Intentionally not implemented in the skeleton."""

    def __init__(self, model_path: str):
        self.model_path = model_path

    def paraphrase(self, text: str, lang: str) -> str:
        raise NotImplementedError("On-device LLM is not integrated in the MVP skeleton")


def numbers_preserved(original: str, rewritten: str) -> bool:
    return sorted(_NUM.findall(original)) == sorted(_NUM.findall(rewritten))


def safe_paraphrase(p: Paraphraser, text: str, lang: str) -> str:
    try:
        out = p.paraphrase(text, lang)
    except Exception:  # model unavailable -> template answer
        return text
    return out if out and numbers_preserved(text, out) else text
