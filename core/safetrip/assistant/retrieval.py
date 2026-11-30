"""Hybrid retrieval: BM25 (SQLite FTS5) + embeddings, fused by reciprocal rank.

Only the BM25 half is implemented. `EmbeddingRetriever` is an unwired stub
(returns no hits) so the fusion code path exists and is tested; plug in a
small quantized multilingual encoder later without changing callers.
"""
from __future__ import annotations

import sqlite3
from dataclasses import dataclass

from ..db import has_fts5
from ..text import tokens

STOP = {"и", "в", "на", "о", "об", "по", "до", "ли", "что", "как", "где", "мне", "я", "мы", "the", "a", "an",
        "is", "are", "of", "to", "in", "at", "what", "how", "i", "we", "me", "мен", "бен", "не", "ма", "ме"}


@dataclass
class Hit:
    place_id: str
    field: str
    lang: str
    text: str
    score: float


def content_tokens(question: str) -> list[str]:
    return [t for t in tokens(question) if len(t) > 1 and t not in STOP]


def _stem(t: str) -> str:
    # Crude prefix stemming for Russian/Kazakh endings; FTS5 prefix query does the rest.
    return t[: max(4, len(t) - 2)] if len(t) > 5 else t


class BM25Retriever:
    def __init__(self, conn: sqlite3.Connection):
        self.conn = conn
        self.fts = has_fts5(conn)

    def search(self, question: str, lang: str | None = None, k: int = 5) -> list[Hit]:
        toks = content_tokens(question)
        if not toks:
            return []
        if not self.fts:                       # degraded fallback: naive term overlap
            return self._fallback(toks, lang, k)
        query = " OR ".join(f'"{_stem(t)}"*' for t in toks)
        sql = ("SELECT f.place_id, f.field, f.lang, pf.text, bm25(place_fts) AS s FROM place_fts f "
               "JOIN place_fields pf ON pf.place_id=f.place_id AND pf.field=f.field AND pf.lang=f.lang "
               "WHERE place_fts MATCH ?" + (" AND f.lang = ?" if lang else "") + " ORDER BY s LIMIT ?")
        args = (query, lang, k) if lang else (query, k)
        try:
            rows = self.conn.execute(sql, args).fetchall()
        except sqlite3.OperationalError:
            return []
        return [Hit(r[0], r[1], r[2], r[3], -float(r[4])) for r in rows]

    def _fallback(self, toks, lang, k):
        rows = self.conn.execute("SELECT place_id, field, lang, text FROM place_fields"
                                 + (" WHERE lang=?" if lang else ""), (lang,) if lang else ()).fetchall()
        scored = []
        for r in rows:
            words = set(tokens(r[3]))
            s = sum(any(w.startswith(_stem(t)) for w in words) for t in toks)
            if s:
                scored.append(Hit(r[0], r[1], r[2], r[3], float(s)))
        return sorted(scored, key=lambda h: -h.score)[:k]


class EmbeddingRetriever:
    """STUB: semantic half of hybrid search. Not wired to any model yet."""

    def search(self, question: str, lang: str | None = None, k: int = 5) -> list[Hit]:
        return []


def rrf(rankings: list[list[Hit]], k: int = 60) -> list[Hit]:
    """Reciprocal rank fusion; identity of a hit = (place_id, field, lang)."""
    score: dict[tuple, float] = {}
    best: dict[tuple, Hit] = {}
    for ranking in rankings:
        for rank, h in enumerate(ranking, 1):
            key = (h.place_id, h.field, h.lang)
            score[key] = score.get(key, 0.0) + 1.0 / (k + rank)
            best.setdefault(key, h)
    return [Hit(**{**best[key].__dict__, "score": s}) for key, s in sorted(score.items(), key=lambda kv: -kv[1])]


class HybridRetriever:
    def __init__(self, conn: sqlite3.Connection, embedder: EmbeddingRetriever | None = None):
        self.bm25 = BM25Retriever(conn)
        self.emb = embedder or EmbeddingRetriever()

    def search(self, question: str, lang: str | None = None, k: int = 5) -> list[Hit]:
        return rrf([self.bm25.search(question, lang, k), self.emb.search(question, lang, k)])[:k]


def coverage(question: str, text: str) -> float:
    """Share of the question's content words found (by stem) in `text`."""
    q = content_tokens(question)
    if not q:
        return 0.0
    words = tokens(text)
    return sum(any(w.startswith(_stem(t)) for w in words) for t in q) / len(q)
