"""Choosing mitigations for detected factors (brief 4.7).

mitigations.csv conditions use a tiny, safe expression language evaluated on
the factor's context (public evidence + internal values):

    always
    flag                      e.g.  starts_at_trip_start
    not flag
    name OP number|name       OP in  > >= < <= == !=
    term and term and ...

`param` is a template such as "{need_l}" filled from the same context.
"""
from __future__ import annotations

import operator
import re

from .data import Mitigation

_OPS = {">": operator.gt, ">=": operator.ge, "<": operator.lt, "<=": operator.le,
        "==": operator.eq, "!=": operator.ne}
_CMP = re.compile(r"^\s*([A-Za-z_][\w.]*)\s*(>=|<=|==|!=|>|<)\s*(\S+)\s*$")


def _value(token: str, ctx: dict):
    if token in ctx:
        return ctx[token]
    if token in ("true", "false"):
        return token == "true"
    try:
        return float(token)
    except ValueError:
        return token


def condition_holds(cond: str, ctx: dict) -> bool:
    cond = (cond or "always").strip()
    if cond == "always":
        return True
    for term in re.split(r"\s+and\s+", cond):
        term = term.strip()
        m = _CMP.match(term)
        if m:
            left, op, right = m.groups()
            try:
                ok = _OPS[op](_value(left, ctx), _value(right, ctx))
            except TypeError:
                ok = False
        elif term.startswith("not "):
            ok = not bool(ctx.get(term[4:].strip(), False))
        else:
            ok = bool(ctx.get(term, False))
        if not ok:
            return False
    return True


def render_param(template: str, ctx: dict) -> str:
    if not template:
        return ""
    try:
        return template.format(**ctx)
    except (KeyError, IndexError, ValueError):
        return template


def select(factors: list[dict], table: list[Mitigation]) -> list[dict]:
    """Return mitigation entries {code, param?, text: {ru,kk,en}} in factor order,
    each (code, param) once per trip."""
    chosen: dict[tuple[str, str], dict] = {}
    for f in factors:
        ctx = {**f["evidence"], **f.get("_ctx", {}), "segment": f["segment"], "day": f["day"]}
        for m in table:
            if m.factor != f["code"] or not condition_holds(m.condition, ctx):
                continue
            param = render_param(m.param, ctx)
            key = (m.code, param)
            if key not in chosen:
                text = {lang: t.replace("{param}", param) for lang, t in m.text.items()}
                chosen[key] = {"code": m.code, "param": param, "text": text, "factor": f["code"]}
    return list(chosen.values())


def coverage_gaps(table: list[Mitigation], codes: list[str]) -> list[str]:
    """Factor codes without at least one mitigation row (brief 4.7 requires >= 1)."""
    have = {m.factor for m in table}
    return [c for c in codes if c not in have]
