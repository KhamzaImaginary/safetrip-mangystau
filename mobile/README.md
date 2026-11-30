# SafeTrip mobile app (Flutter)

Map-first app (2GIS-like home, Roadtrippers-like trip timeline) with the Python engine running
inside it (serious_python). Build steps: ../SETUP.md, step 3.

```
lib/
  main.dart                 theme, routes, lifecycle re-check of the SOS control time, alarm banner
  theme.dart                colours, cards, place icons
  screens/shell.dart        bottom tabs: Map, Trip, GeorgiAI, SOS, More
  screens/map_tab.dart      home map: search, category chips, place card, route card
  screens/trip_tab.dart     trip planner timeline, risk check, start navigation
  screens/trip_mode_screen.dart  navigation (turn-by-turn, ETA, re-route, check-in)
  screens/assistant_screen.dart  GeorgiAI / ДжорджИИ chat (widgets/georgi_avatar.dart = smiley)
  screens/more_tab.dart     parameters, results, etiquette pack, package, settings
  engine/embedded_engine.dart    starts app/main.py (the Python engine) inside the app
  nav/                      route model, NavSession (progress/off-route), OSRM client
  content/content_service.dart   sacred-site etiquette pack download
  app_state.dart            one ChangeNotifier (swap for your preferred state management)
  time_util.dart            UTC+5 helpers
  models/trip_form.dart     wizard values -> trips_*.jsonl record
  engine/engine.dart        SafeTripEngine interface
  engine/http_engine.dart   calls `safetrip serve` on localhost
  engine/on_device_engine.dart   STUB for running the core in-app
  sos/sos_composer.dart     Dart port of core/safetrip/sos.py (shared fixtures)
  sos/sos_watchdog.dart     dead-man's switch state machine
  sos/telegram_transport.dart    Telegram delivery: relay (token on the server) or direct
  settings/app_settings.dart     Telegram / map / watch settings (persisted; --dart-define defaults)
  net/online_probe.dart     real internet check (2 successes in a row = online)
  location/location_service.dart GPS stream (geolocator), nearest node
  package/package_service.dart   package download with SHA-256 check
  map/                      offline map: map_data (roads/places), mbtiles_provider, offline_map widget
  storage/local_store.dart  sqflite with the shared schema (assets/schemas/001_core.sql)
  screens/                  home, trip setup, risk results, package, trip mode, assistant, SOS, settings
test/sos_composer_test.dart  must agree with ../schemas/fixtures/sos_cases.json
test/telegram_test.dart      Telegram transports, settings, online tracker, map parsing
test/nav_session_test.dart   navigation progress, off-route, arrival, formatting
app/main.py                  engine entry point; tools/build_app_python.py fills app/src/
```

Build-time Telegram defaults (instead of typing them in Settings):
`flutter run --dart-define=TG_RELAY=https://… --dart-define=TG_SECRET=…`

After editing `schemas/sqlite/001_core.sql`, run `python tasks.py sync-schemas` from the repo root.
