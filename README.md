# SafeTrip Mangystau — MVP skeleton

Working structure for the SafeTrip Mangystau track: risk engine + CLI, SQLite data layer, offline
trilingual assistant, SOS composer with a dead-man's switch, and a Flutter app shell with plain,
unstyled screens. Visual design and several technical choices are deliberately left to the team.

**Setup, Windows, map import, APK build, Telegram, etiquette pack, navigation: see [SETUP.md](SETUP.md).**

The phone app is standalone: a pure-Dart port of the engine (`mobile/lib/core/`: risk check with all
12 factors, offline router + turn-by-turn, Guide AI / Гид ИИ / Гид ЖИ answers to suggested questions)
computes everything on the phone with no server. Its results are checked against the Python engine in
CI (`mobile/test/core_engine_test.dart`, cases recorded by `tools/export_engine_fixtures.py`). The map
of Mangystau (roads, Caspian Sea, lakes, towns, places) is built in from OpenStreetMap. The UI is
trilingual (kk / ru / en) with a soft 2GIS / Apple Maps-like design and a frosted floating tab bar.
An optional server only adds typed questions to Guide AI, data updates and the server SOS watch.

**Data status.** `data/` holds only the brief's synthetic control example T-001 (points A, B, C); all
tests use it. Real roads and places come from your own OpenStreetMap download via
`python tasks.py import-map kazakhstan-latest.osm.pbf` → `data_mangystau/` (heuristic surfaces, no
coverage/sor data, unverified fuel/water — see SETUP.md). No rules or permits have been collected yet.

## Layout

```
core/       Python 3.11+ engine, CLI, assistant, SOS, local server (standard library only)
  safetrip/   engine.py  graph.py  sun.py  mitigations.py  texts.py  data.py  db.py
              assistant/ (lang, places, intents, retrieval, templates, answer, llm stub)
              sos.py  telegram.py (SOS to Telegram)  watch.py (server-side dead-man's switch)
              osm/ (pbf.py: .osm.pbf reader, importer.py: OSM -> road graph + places,
                    areas.py + geom.py: sea from the coastline, lakes, towns, salt flats)
              nav.py (offline fastest route + kk/ru/en turn-by-turn)  content.py (etiquette pack merge)
              server.py  cli.py  package.py
  tests/      102 tests: T-001 exact, Appendix A boundaries, T-002, assistant, SOS, Telegram, watch,
              OSM import + areas, navigation, etiquette pack, app data file, server, CLI, platform patch
data/       kb/places.jsonl  kb/synonyms.json  geo/roads.geojson  trips_t001.jsonl  qa_t001.jsonl  mitigations.csv
schemas/    JSON Schemas for every file format, shared SQLite schema (sqlite/), shared SOS fixtures
mobile/     Flutter app: map (home), trip planner, navigation, Guide AI, SOS, more/settings;
            lib/core/ = the engine in Dart; assets/engine/mangystau.json = built-in data (generated)
content/    sacred_rules.json - sacred-site etiquette pack (sources inside) + its build script
relay/      Cloudflare Worker: Telegram SOS relay + server-side dead-man's switch (node --test)
tools/      patch_platform.py (permissions, minSdk), build_app_data.py (OSM import -> the app's data file),
            export_engine_fixtures.py (Python results the Dart engine must reproduce)
.github/    workflows/build-apk.yml - builds the APK in GitHub Actions
tasks.py    cross-platform task runner (use this on Windows instead of make)
```

## Run the core (no internet, no installs)

```bash
python tasks.py test          # all tests (needs: python -m pip install pytest jsonschema)
python tasks.py check         # dataset + "every factor has a mitigation"
python tasks.py assess        # safetrip assess on T-001
python tasks.py ask           # safetrip ask on the sample questions (ru / kk / en)
python tasks.py import-map kazakhstan-latest.osm.pbf     # -> data_mangystau/
python tasks.py serve [--lan] [--data data_mangystau]    # local API for the app
```

On macOS/Linux `make test`, `make assess`, … do the same.

Or call the CLI directly (`PYTHONPATH=core python3 -m safetrip ...`, or `pip install ./core` for a
`safetrip` command):

```bash
safetrip assess --trips data/trips_t001.jsonl [--graph jury.geojson] --out build/assess.jsonl
safetrip ask    --questions data/qa_t001.jsonl [--graph jury.geojson] --out build/answers.jsonl [--verbose]
safetrip ref    "calc:T-001#route" --calc build/answers.calc.jsonl     # open a citation
safetrip ref    "kb:place:C#description"
safetrip sos    --trip-id T-001 --node C --water-left 6 --description "Застряли в соре"
safetrip build-db --out build/safetrip.db                              # SQLite for the offline package
safetrip manifest                                                       # files, sizes, SHA-256, 4 GB budget
safetrip serve                                                          # local JSON API for the app
safetrip import-osm kazakhstan-latest.osm.pbf --out data_mangystau [--bbox W,S,E,N]
safetrip telegram-chat-id | telegram-test                               # Telegram setup helpers (online)
safetrip sos ... --send-telegram                                        # compose and deliver
```

`assess` and `ask` write exactly one result per input ID. Calculation records that `calc:` citations
point to are written next to the output (`*.calc.jsonl`).

### Docker (jury conditions)

```bash
make docker-build
make docker-run               # --network none --cpus 4 --memory 8g
```

Not executed in the workspace this skeleton was built in (no Docker daemon there); the same package
install was verified outside Docker.

## Run the app

The Flutter SDK was not available where this was written, so the Dart code has **not been compiled
yet**. Expect a few small fixes on first build.

```bash
cd mobile
flutter create . --platforms=android,ios --project-name safetrip   # generates android/ and ios/
python ../tools/patch_platform.py           # location, internet, plain HTTP to the laptop engine
flutter pub get
# in another terminal, from the repo root:  python tasks.py serve
flutter run
flutter test                                # SOS composer vs Python fixtures, Telegram, map parsing
```

- Engine address: Settings screen. Desktop / iOS simulator `http://127.0.0.1:8765`; Android emulator
  `http://10.0.2.2:8765`; real phone: `python tasks.py serve --lan` prints the address.
- Flow: Trip setup (preset T-001, or points by name / GPS) → Risk results → Trip mode (map, GPS) →
  Assistant / SOS.
- SOS composer and dead-man's switch run in Dart on the phone and work with the engine switched off.
  Telegram delivery and the server watch are described in SETUP.md, step 4.

## Input format additions

The brief fixes the core fields; these optional trip fields fill the gaps it leaves open (all in
`schemas/trip.schema.json`):

| Field | Meaning |
| --- | --- |
| `days[].stops[] {node, duration_min}` | Delays arrival after that node; not counted as driving time |
| `days[].night_windows[]` (also trip-level) | Input sunset / next sunrise per point |
| `days[].weather`, `days[].segment_weather{edge or segment ID}` | Overrides trip-level weather |
| `point_types {node: settlement / overnight / ...}` | Which points are checked for `after_sunset` |
| `fuel_available [node or place ID]` | Where refuelling is available in this scenario |
| `camps[] {id, day, node / coordinates, cliff_distance_m}` | Distance computed from `geo/cliffs.geojson` if not given |
| `permit_zones[] {id, edges, nodes}` | Plus any edge flagged `restricted` (zone = `edge.zone`) |
| `sacred_points [node or place ID]` | Plus KB places of type `sacred` |

## Interpretation notes (where the brief is open)

Each is a single constant or function, easy to change once the jury clarifies.

1. **Factor localisation.** Edge rules (`sor_wet`, `single_vehicle_offroad`, `vehicle_mismatch`, `wind_dust`)
   use the edge ID. Interval rules (`fuel_gap`, `no_coverage_long`) use `<start>-<end>` and the day the
   interval completes (T-001 gives `A-C`). `long_drive` uses segment `"day"` + day number
   (`LONG_DRIVE_SEGMENT_ID`). `heat_water` uses the required-node segment. Point rules use node, camp,
   zone or place IDs.
2. **Strict thresholds.** Compared on raw floats before rounding; values within 1e-9 of a threshold
   count as equal, so every exact-threshold case does not trigger.
3. **`after_sunset`** is checked at the first arrival per day at points listed in `night_windows`,
   typed `settlement`/`overnight`, or KB places of type `settlement`. Without input windows it uses
   coordinates; with neither, the trip is `insufficient_data`.
4. **Fuel.** No refuel at the start node even if it is a station (start range = full × fraction, as the
   brief says). Intervals and no-coverage runs continue across days when the route is contiguous.
5. **Weather** resolves edge → segment → day → trip. Temperature is always required; rain only on `sor`
   edges; gusts only on open-terrain edges.
6. **Missing data** → `"risk": "insufficient_data"` plus a `missing` list naming each field.
7. **Mitigations** are listed once per `(code, param)` per trip.
8. **Sunset fallback:** NOAA solar-position equations (Meeus), zenith 90.833°, UTC+5.
9. **Assistant:** "will I make it" is *yes* when arrival ≤ sunset (matching `after_sunset`).

## What is stubbed (decisions for the team)

| Area | Skeleton state |
| --- | --- |
| On-device engine | Pure-Dart port in `mobile/lib/core/`, parity-tested against the Python engine; no server needed |
| Semantic search | `EmbeddingRetriever` returns nothing; BM25 (SQLite FTS5) + rank fusion are wired |
| Generative model | `LlamaCppParaphraser` raises `NotImplementedError`; templates answer everything. A number-preservation guard is already in place |
| Offline map | Built-in roads + places from the OSM import, search, categories, route, numbered stops, GPS; optional raster MBTiles background. No vector-tile styling |
| Navigation | Offline fastest route + kk/ru/en turn-by-turn + re-routing; optional OSRM-compatible online router. No voice guidance yet |
| Guide AI offline | Suggested questions only (computed on the phone, cited); typed questions need the server |
| Package download/update | Works (SHA-256 checked, atomic rename); no resume of a broken download |
| SMS sending | "Copy for SMS" only; no automatic SMS or 112 delivery |
| Telegram SOS | Works via the Cloudflare Worker relay (or a laptop engine, or direct); queued and retried when offline. Needs internet at send time |
| Background SOS while the app is killed | Phone: checks every 30 s while open and on resume. The Worker's server watch covers the killed/no-signal case |
| Mobile coverage / wet sor data | Not in OSM: imported edges have `no_coverage=false`, `sor=false` |
| Weather forecast import | Optional Open-Meteo forecast button (online); otherwise typed in |
| UI design, theming, i18n of UI strings | Soft 2GIS / Apple Maps-like theme; all screens in kk / ru / en (Kazakh not yet native-reviewed) |

## Language review

Kazakh texts (summaries, mitigations, answers) and some English wording were drafted without a
native-speaker review. `mitigations.csv` marks every row `native_review=pending`. The synthetic KB
records list their machine-translated languages under `translated`.

## Third-party components and methods

| Component | Use | Licence |
| --- | --- | --- |
| Python 3 + standard library (incl. `sqlite3`) | Core runtime | PSF License |
| SQLite with FTS5 (`bm25()` ranking) | Data layer and lexical search | Public domain |
| pytest | Tests (dev only) | MIT |
| jsonschema | Optional schema validation (dev only) | MIT |
| Docker image `python:3.11-slim` | Judged CLI image | Python: PSF; base OS: Debian licences |
| Flutter SDK, Dart, Material icons | Mobile app | BSD-3-Clause (Flutter, Dart); Apache-2.0 (Material icons) |
| `http` (dart.dev) | Optional server, forecast, Telegram | BSD-3-Clause |
| `sqflite` (tekartik.com) | Local SQLite on the phone | BSD-2-Clause |
| `path` (dart.dev) | DB file path | BSD-3-Clause |
| `flutter_map` (fleaflet.dev) | Offline map widget | BSD-3-Clause |
| `latlong2` (femtopedia.de) | Coordinates for flutter_map | Apache-2.0 |
| `geolocator` (baseflow.com) | GPS position | MIT |
| `path_provider` (flutter.dev) | App documents folder for the package | BSD-3-Clause |
| `crypto` (dart.dev) | SHA-256 of downloaded files | BSD-3-Clause |
| `flutter_lints` | Lint rules (dev only) | BSD-3-Clause |
| OpenStreetMap data (Geofabrik extract) | Road graph, places, map (after `import-map`) | ODbL 1.0, © OpenStreetMap contributors |
| OSM PBF format specification (wiki.openstreetmap.org/wiki/PBF_Format) | Own pure-Python reader | Documentation, CC BY-SA |
| Telegram Bot API (`sendMessage`, `sendLocation`, `getUpdates`) | SOS delivery | Free service, Telegram terms |
| Cloudflare Workers + Workers KV + Cron Triggers | Always-online SOS relay and server watch | Free plan, Cloudflare terms |
| Open-Meteo forecast API (open-meteo.com) | Optional weather forecast in Trip settings | Data CC BY 4.0; free API for non-commercial use |
| `flutter_launcher_icons` (fluttercommunity.dev) | App icon from the SafeTrip logo (dev only) | MIT |
| Douglas–Peucker line simplification; shoelace polygon area | Map areas from the OSM coastline | Published methods |
| A* search (Hart, Nilsson & Raphael, 1968) | Offline fastest-route search | Published method |
| OSRM HTTP API (Project-OSRM) | Optional online routing | OSRM is BSD-2-Clause; servers have their own usage policies |
| GitHub Actions, `actions/*`, `subosito/flutter-action` | Cloud APK build | Free tier; MIT (actions) |
| Geofabrik downloads | Kazakhstan OSM extract in the cloud build | OSM data ODbL |
| Sacred-site etiquette sources (Lonely Planet, Kazakhstan.travel, Welcome.kz, Eurasia.Travel, Orexca, QazaqCulture, Tengrinews, Aviasales.kz, Live the World, DangerousRoads, UNESCO WHC documents) | Etiquette pack (paraphrased, linked) | Each site's own terms; content paraphrased with links |
| SafeTrip logo (provided by the team) | App icon and in-app logo | Team's own |
| NOAA Solar Calculator equations, after J. Meeus, *Astronomical Algorithms* | Sunset/sunrise fallback | Published method (US government work) |
| BM25 (Robertson & Spärck Jones) via FTS5; Reciprocal Rank Fusion (Cormack, Clarke & Büttcher, 2009) | Retrieval methods | Published methods |
| SafeTrip Mangystau brief (T-001, Appendix A, Bozzhyra name variants) | Test fixtures, synonyms | Organiser's brief |

The map shows "(c) OpenStreetMap contributors" at all times (OSMF attribution guidelines). An imported
dataset is a derived database under the ODbL: share it under the same licence if you distribute it.
