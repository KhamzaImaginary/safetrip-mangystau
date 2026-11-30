# SafeTrip Mangystau — setup guide

Windows first; macOS/Linux commands are the same unless noted.

**What the phone app contains:** the offline map of Mangystau (roads, Caspian Sea, lakes, towns and
places from OpenStreetMap), the risk engine, the offline router with turn-by-turn steps and the
Guide AI / Гид ИИ / Гид ЖИ companion, all **computed on the phone in Dart** with no internet and no
server. Internet is only needed for: Telegram SOS, downloading the sacred-site etiquette pack once,
the optional weather forecast (Open-Meteo), typed questions to Guide AI (needs your server) and
(optionally) online routing.

## 0. What you need

| Tool | Why | Get it |
| --- | --- | --- |
| Python 3.11+ | core, map import, APK preparation | python.org (tick "Add python.exe to PATH") |
| pytest, jsonschema | running the tests only | `python -m pip install pytest jsonschema` |
| Flutter SDK + Android Studio | building the APK on your PC (not needed with GitHub Actions, step 3A) | docs.flutter.dev |
| Your `kazakhstan-…osm.pbf` | map, roads, places | download.geofabrik.de/asia/kazakhstan.html |
| A Telegram account; a free Cloudflare account | SOS messages | — |

**No `make` on Windows.** Every command is `python tasks.py <task>` (`python tasks.py` lists them).
If `python` opens the Microsoft Store, use `py`.

## 1. Check the core

```powershell
cd C:\path\to\safetrip
python tasks.py all          # tests + T-001 + sample questions
```

## 2. Import your map

```powershell
python tasks.py import-map C:\Users\New\Downloads\kazakhstan-261128_osm.pbf
```

About a minute. Creates `data_mangystau\` (road graph, settlements, fuel, water, sacred sites,
sights, places to stay). With your file: ~60 000 road edges, 370 places. Details and caveats
(inferred road surfaces, no coverage/sor data in OSM, unverified fuel/water) are in
`data_mangystau\ATTRIBUTION.md`. The default area is an approximate Mangystau box
(`--bbox 50.0,41.0,56.2,46.2`), not an official boundary.

## 3. Get the APK

### 3A. In the cloud with GitHub Actions (easiest — no Flutter on your PC)

1. Create a repository on github.com (public is simplest: the app downloads the etiquette pack
   from it) and upload this project folder (GitHub Desktop: *Add existing repository* → *Publish*).
   Do **not** upload `safetrip.env` (it is git-ignored) or the `.osm.pbf` (too big; the build
   downloads a fresh Kazakhstan extract from Geofabrik itself).
2. On GitHub: **Actions → Build APK → Run workflow**. It runs the tests, imports the map, builds
   the APK (~15–25 min).
3. Open the finished run → **Artifacts → safetrip-apk** → download, unzip.
4. Copy `app-arm64-v8a-release.apk` to the phone (most phones; `armeabi-v7a` for old ones,
   `x86_64` for the emulator) and open it. Allow "install unknown apps" when asked.

### 3B. On your PC

First make `flutter` work in PowerShell (if it says "не распознано как имя командлета"):
add Flutter's `bin` folder to PATH, then open a **new** PowerShell window:

```powershell
[Environment]::SetEnvironmentVariable("Path", [Environment]::GetEnvironmentVariable("Path","User") + ";C:\src\flutter\bin", "User")
flutter doctor
flutter doctor --android-licenses
```

(use the folder where you unzipped Flutter; `flutter doctor` tells you what else is missing —
often Git and the Android "Command-line Tools").

Then:

```powershell
python tasks.py build-apk --content-url https://raw.githubusercontent.com/<you>/<repo>/main/content/sacred_rules.json
```

It prepares the in-app engine and map, runs `flutter create`, adds permissions, makes the icon from
`mobile\assets\icon\`, packages Python, and builds. The APKs are in
`mobile\build\app\outputs\flutter-apk\`. Install on a connected phone with
`flutter install` or copy the file.

For development: `cd mobile` then `flutter run` (an emulator or phone connected).

The Dart code was written without a Flutter SDK, so the first build may stop on a few small
compile errors — send me the messages and I fix them.

## 4. Telegram SOS (temporary channel)

The engine is inside the phone, so the bot token must live somewhere that is always online:
a free **Cloudflare Worker** (`relay/telegram-relay-worker.js`). It also runs the
**server-side dead-man's switch**: if you do not check in by the control time, the Worker sends
the SOS even when your phone has no signal.

1. **Bot.** Telegram → **@BotFather** → `/newbot` → copy the token.
2. **Group.** Create a group for your rescue/organisers, add the bot, write `/start@YourBotName`.
3. **Chat id.** Put the token into `safetrip.env` (copy `safetrip.env.example`), then
   `python tasks.py telegram-chat-id` → copy the negative number of your group.
4. **Worker** (dash.cloudflare.com, free):
   - Workers & Pages → Create → *Hello World* → Deploy → *Edit code*: paste
     `relay\telegram-relay-worker.js` → Deploy.
   - Storage & Databases → KV → create `safetrip_watches`; Worker → Settings → Bindings →
     KV namespace, variable name **WATCHES**.
   - Worker → Settings → Variables and secrets (type Secret): **TG_TOKEN** (bot token),
     **TG_CHAT** (chat id), **RELAY_KEY** (any long random text).
   - Worker → Settings → Trigger events → Cron trigger **`*/2 * * * *`**.
5. **App** → Ещё/More → Settings → Telegram: mode **relay**, Relay URL
   `https://<worker-name>.<you>.workers.dev`, secret = RELAY_KEY, keep *Server watch* on →
   **Save & send test message**.
   (Or build the APK with repository secrets `TG_RELAY` and `TG_SECRET`, step 3A, and it is
   preset.)

How SOS goes out:
- **SOS tab → Compose → Prepare → Send via Telegram**: the 160-character SOS line, group/vehicle/
  water details and a location pin. Without internet it is queued and re-sent automatically.
- **Control time (dead-man's switch)**: arm it while you still have internet. The phone watches
  it (and can auto-send, Settings), and the Worker watches it too and sends if you don't check
  in. Test: arm 2 minutes ahead, don't check in, wait ~2–4 minutes.
- Telegram needs some internet; it does not replace **112** (call it whenever you have signal).

Laptop alternative (demo): `python tasks.py serve --lan --data data_mangystau` with the token in
`safetrip.env`, app More → Settings → Server (address it prints), Telegram relay URL empty.

## 5. Sacred-site etiquette (downloaded when online)

The rules for Beket-Ata, Shopan-Ata, Shakpak-Ata, Karaman-Ata and Sultan-Epe plus general rules
(dress, silence, shoes, photos, food, order of visits, protected monuments) were collected from
public sources (listed in the pack and in the app). They are **not** inside the APK: the first
time the phone is online the map shows *"download the etiquette?"*. After that they work offline:
the place card shows them, navigation reminds you within 2 km of the site, and Guide AI offers
"Правила посещения: Бекет-Ата" as a suggested question with a citation.

The pack is `content/sacred_rules.json` (rebuild with `python content/build_sacred_pack.py`).
The app downloads it from your repository (step 3A sets this automatically) or the URL in
Settings → Content packs.

## 6. Routing and navigation

- **Offline router (default):** fastest route on the imported OpenStreetMap roads using the
  brief's surface speeds; 4WD-only tracks avoided for 2WD vehicles. Turn-by-turn instructions in
  kk/ru/en, automatic re-routing when you leave the route.
- **Online router (optional):** Settings → Routing → any OSRM-compatible server (e.g. your own
  OSRM). The app falls back to offline routing when it fails.
- Plan: Map → tap a place → **Маршрут / Route** (from your GPS position) or **В поездку / Add
  stop**; the Trip tab shows the numbered stops, distances and times; **Проверить риски** runs the
  brief's risk check; **Поехали / Go** starts navigation.
- Demo with the brief's data: Trip → **Пример T-001**.

## 7. Optional: background map picture

Without it the map shows the imported roads and places (works offline). For a picture background,
make a **raster** `.mbtiles` (QGIS → *Generate XYZ tiles (MBTiles)*, zoom 6–12), save it as
`data_mangystau\maps\mangystau.mbtiles`, and set its path in Settings → Map (or download it with
the Offline package screen from a laptop engine). Never bulk-download tiles from
tile.openstreetmap.org (its policy forbids offline use).

## Troubleshooting

| Symptom | Fix |
| --- | --- |
| `make: …` errors on Windows | use `python tasks.py …` |
| `flutter` "не распознано" | add `…\flutter\bin` to PATH, open a new window (step 3B) |
| `edge … length_km must be > 0` | old import: delete `data_mangystau` and import again |
| App shows "Loading offline data…" for long | the data file loads in a few seconds; if it never finishes, Settings → Engine on the phone shows the error |
| Guide AI: no text field | normal offline: pick a suggested question. Typing needs Settings → Server (`python tasks.py serve --lan`) |
| Etiquette download fails | the repository must be public, or set a reachable URL in Settings → Content packs |
| Telegram `bad or missing X-SafeTrip-Secret` | app secret ≠ Worker RELAY_KEY |
| Telegram `chat not found` / `Unauthorized` | wrong TG_CHAT / token |
| Server watch not armed | arm while online; Worker needs the WATCHES binding and the cron trigger |
