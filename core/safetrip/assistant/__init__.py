"""Offline assistant (`safetrip ask`), plan section 6.

Pipeline: language -> place-name normalisation -> intent -> retrieval or
deterministic calculation -> trilingual template -> citations / abstention.
No generative model is wired in; see llm.py for the stub interface.
"""
from .answer import Assistant  # noqa: F401
