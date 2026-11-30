#!/usr/bin/env python3
"""Cross-platform replacement for the Makefile (works on Windows without `make`).

    python tasks.py test        core test suite
    python tasks.py check       validate the dataset
    python tasks.py assess      brief CLI: assess the sample trips  -> build/assess.jsonl
    python tasks.py ask         brief CLI: answer the sample questions -> build/answers.jsonl
    python tasks.py serve       local engine for the app
                                  --lan            listen on your Wi-Fi address (real phone)
                                  --data DIR       use another dataset, e.g. data_mangystau
    python tasks.py import-map FILE.osm.pbf [--bbox W,S,E,N] [--out data_mangystau]
                                build a road graph + places from the OpenStreetMap file you downloaded
    python tasks.py build-apk  [--osm data_mangystau]
                                build the Android APK on this PC (needs Flutter + Android SDK)
    python tasks.py telegram-chat-id   show the chat id of your SOS group (after you wrote in it)
    python tasks.py telegram-test      send a test SOS message to the group
    python tasks.py build-db    SQLite database for the offline package
    python tasks.py manifest    package manifest
    python tasks.py sync-schemas  copy the shared SQL schema into the Flutter assets
    python tasks.py all         test + check + assess + ask

Run it from the repository root. Uses whatever `python` runs this file.

Settings (Telegram token etc.) can live in a file `safetrip.env` next to this
script, one KEY=VALUE per line (it is git-ignored); see safetrip.env.example.
"""
from __future__ import annotations

import os
import shutil
import subprocess
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent
BUILD = ROOT / "build"


def local_env() -> dict:
    """KEY=VALUE lines from safetrip.env (if present); real environment variables win."""
    out = {}
    f = ROOT / "safetrip.env"
    if f.exists():
        for line in f.read_text(encoding="utf-8-sig").splitlines():
            line = line.strip()
            if line and not line.startswith("#") and "=" in line:
                k, v = line.split("=", 1)
                out[k.strip()] = v.strip().strip('"').strip("'")
    return out


def run(args: list[str], cwd: Path = ROOT) -> int:
    env = {**local_env(), **os.environ, "PYTHONPATH": str(ROOT / "core"), "PYTHONIOENCODING": "utf-8"}
    print("$", " ".join(args), flush=True)
    return subprocess.call(args, cwd=cwd, env=env)


def st(*args: str) -> int:
    return run([sys.executable, "-m", "safetrip", *args])


def show(path: Path) -> None:
    sys.stdout.buffer.write(path.read_bytes())
    sys.stdout.flush()


def task_test(_):
    try:
        import pytest  # noqa: F401
    except ImportError:
        print("pytest is missing: run  python -m pip install pytest jsonschema", file=sys.stderr)
        return 1
    return run([sys.executable, "-m", "pytest", "-q"], cwd=ROOT / "core")


def task_check(_):
    return st("check")


def task_assess(_):
    BUILD.mkdir(exist_ok=True)
    rc = st("assess", "--trips", "data/trips_t001.jsonl", "--out", "build/assess.jsonl")
    if rc == 0:
        show(BUILD / "assess.jsonl")
    return rc


def task_ask(_):
    BUILD.mkdir(exist_ok=True)
    rc = st("ask", "--questions", "data/qa_t001.jsonl", "--out", "build/answers.jsonl")
    if rc == 0:
        show(BUILD / "answers.jsonl")
    return rc


def _opt(rest, name, default=None):
    if name in rest:
        i = rest.index(name)
        if i + 1 < len(rest):
            return rest[i + 1]
    return default


def task_serve(rest):
    host = "0.0.0.0" if "--lan" in rest else "127.0.0.1"
    args = ["serve", "--host", host, "--port", _opt(rest, "--port", "8765")]
    data = _opt(rest, "--data")
    if data:
        args += ["--data-dir", data]
    return st(*args)


def task_import_map(rest):
    if not rest or rest[0].startswith("--"):
        print("usage: python tasks.py import-map path/to/kazakhstan-latest.osm.pbf [--bbox W,S,E,N] [--out DIR]")
        return 2
    args = ["import-osm", rest[0], "--out", _opt(rest, "--out", "data_mangystau")]
    if _opt(rest, "--bbox"):
        args += ["--bbox", _opt(rest, "--bbox")]
    return st(*args)


def _tool(name):
    """Command prefix for flutter/dart (Windows needs cmd /c for .bat files)."""
    path = shutil.which(name)
    if not path:
        raise SystemExit(f"'{name}' not found on PATH - install Flutter and add its bin folder to PATH (SETUP.md)")
    return ["cmd", "/c", path] if os.name == "nt" and path.lower().endswith((".bat", ".cmd")) else [path]


def task_build_apk(rest):
    """Same steps as .github/workflows/build-apk.yml, on this machine."""
    osm = _opt(rest, "--osm", "data_mangystau")
    if osm and not (ROOT / osm / "geo" / "roads.geojson").exists():
        print(f"{osm} not found: run  python tasks.py import-map <kazakhstan-...osm.pbf>  first, "
              "or pass --osm \"\" to build with the demo data only")
        if osm:
            return 1
    code = subprocess.call([sys.executable, str(ROOT / "tools" / "build_app_data.py"), "--osm", osm], cwd=ROOT)
    if code:
        return code
    mob = ROOT / "mobile"
    env = dict(os.environ)
    flutter, dart = _tool("flutter"), _tool("dart")
    steps = []
    if not (mob / "android").exists():
        steps.append(flutter + ["create", ".", "--platforms=android", "--project-name", "safetrip", "--org", "kz.safetrip"])
    steps += [
        [sys.executable, str(ROOT / "tools" / "patch_platform.py")],
        flutter + ["pub", "get"],
        dart + ["run", "flutter_launcher_icons"],
        flutter + ["build", "apk", "--release", "--split-per-abi"]
        + ([f"--dart-define=CONTENT_URL={_opt(rest, '--content-url')}"] if _opt(rest, "--content-url") else []),
    ]
    for cmd in steps:
        print("$", " ".join(cmd), flush=True)
        code = subprocess.call(cmd, cwd=mob, env=env)
        if code:
            return code
        stray = mob / "test" / "widget_test.dart"   # generated by flutter create, references MyApp
        if stray.exists():
            stray.unlink()
    out = mob / "build" / "app" / "outputs" / "flutter-apk"
    print("\nAPKs:", *sorted(str(p) for p in out.glob("*.apk")), sep="\n  ")
    return 0


def task_telegram_chat_id(rest):
    return st("telegram-chat-id", *rest)


def task_telegram_test(rest):
    return st("telegram-test", *rest)


def task_build_db(_):
    BUILD.mkdir(exist_ok=True)
    return st("build-db", "--out", "build/safetrip.db")


def task_manifest(_):
    return st("manifest")


def task_sync_schemas(_):
    dst = ROOT / "mobile" / "assets" / "schemas" / "001_core.sql"
    shutil.copyfile(ROOT / "schemas" / "sqlite" / "001_core.sql", dst)
    print("copied to", dst)
    return 0


def task_all(rest):
    for t in (task_test, task_check, task_assess, task_ask):
        rc = t(rest)
        if rc:
            return rc
    return 0


TASKS = {name[5:].replace("_", "-"): fn for name, fn in globals().items() if name.startswith("task_")}

if __name__ == "__main__":
    if len(sys.argv) < 2 or sys.argv[1] not in TASKS:
        print(__doc__)
        sys.exit(2)
    sys.exit(TASKS[sys.argv[1]](sys.argv[2:]))
