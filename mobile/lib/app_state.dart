import 'dart:async';
import 'dart:convert';

import 'package:flutter/widgets.dart';
import 'package:http/http.dart' as http;
import 'package:latlong2/latlong.dart';

import 'content/content_service.dart';
import 'core/guide_ai.dart';
import 'core/fmt.dart' show parseDt;
import 'engine/http_engine.dart';
import 'engine/local_engine.dart';
import 'location/location_service.dart';
import 'map/map_data.dart';
import 'models/trip_form.dart';
import 'nav/nav_session.dart';
import 'nav/osrm_client.dart';
import 'nav/route_plan.dart';
import 'net/online_probe.dart';
import 'package/package_service.dart';
import 'settings/app_settings.dart';
import 'sos/sos_composer.dart';
import 'sos/sos_watchdog.dart';
import 'sos/telegram_transport.dart';
import 'storage/local_store.dart';
import 'time_util.dart';

class ChatTurn {
  ChatTurn(this.question, {this.answer, this.error, this.fromChip = false});
  final String question;
  Map<String, dynamic>? answer; // {answer, citations, abstained, ...}
  String? error;
  final bool fromChip;
}

/// Single app-wide state object (plain ChangeNotifier; no state-management
/// package chosen on purpose - the team can swap this out).
///
/// Parts, each behind its own small class so they can be replaced:
///   engine (risk + assistant)  -> engine/        GPS          -> location/
///   SOS composer + watchdog    -> sos/           Telegram     -> sos/telegram_transport.dart
///   online check               -> net/           package/map  -> package/, map/
///
/// Every calculation (risk check, routes, navigation, Guide AI's suggested questions) runs on the
/// phone in [local] - no server needed. An optional [server] adds typed questions to Guide AI,
/// data-package updates and the server-side SOS watch.
class AppState extends ChangeNotifier {
  AppState({LocalStore? store}) : store = store ?? LocalStore();

  static const _gpsFreshFor = Duration(minutes: 10);

  /// The engine inside the app (null only while its data is loading at start-up).
  LocalEngine? local;
  String? engineError;

  /// Optional server (Settings); [serverOnline] when it answered the last health check.
  HttpEngine? server;
  bool serverOnline = false;

  final LocalStore store;
  AppSettings settings = AppSettings.defaults();

  bool get engineOnline => local != null;
  String lang = 'ru'; // language for summaries and assistant default
  List<Map<String, dynamic>> nodes = [];

  TripForm form = TripForm.t001();
  Map<String, dynamic>? trip; // last submitted trip JSON
  Map<String, dynamic>? assessment; // last assess result (the brief's format)
  Map<String, dynamic>? assessmentDisplay; // factor and mitigation texts in ru/kk/en
  List<LatLng> route = []; // planned route polyline (drawing only)
  String? lastError;

  String currentNode = 'A'; // nearest graph node (from GPS, or picked by hand)
  double? currentNodeKm; // distance from the GPS fix to that node
  final List<ChatTurn> chat = [];

  // GPS
  final LocationService location = LocationService();
  GpsFix? fix;
  String? gpsError;
  GpsFix? _lastNearestAt;

  // online / offline (real internet, not the local engine)
  final OnlineProbe _probe = OnlineProbe();
  final OnlineTracker online = OnlineTracker();

  // trip planner (Roadtrippers-style list of stops)
  final List<TripStop> stops = [];
  RoutePlan? plan;
  String? planError;
  bool planning = false;

  // navigation
  NavSession? nav;
  DateTime? _lastReroute;
  bool rerouting = false;

  // engine inside the app
  bool engineStarting = true;
  Map<String, dynamic>? engineInfo;

  // sacred-site etiquette pack
  SacredPack? sacredPack;
  bool packOfferPending = false; // ask to download (once per app run) when online
  bool _packOffered = false;
  String? packStatus;

  // offline package + map
  LocalPackage? package;
  MapData? mapData;
  String? packageStatus;

  // SOS
  SosWatchdog sos = SosWatchdog();
  double? lastWaterLeftL;
  Timer? _ticker;
  int _ticks = 0;

  /// Telegram: last delivery result, and an SOS waiting for a connection.
  SosDelivery? lastDelivery;
  Map<String, dynamic>? outbox;
  bool _sending = false;

  /// Server-side watch registered for the current control time: {id, url}.
  Map<String, dynamic>? serverWatch;
  String? serverWatchStatus;

  /// The optional server's address ('' = none).
  String get remoteEngineUrl => settings.server;

  /// Pick the text for the current language.
  String t(String ru, String kk, String en) => lang == 'kk' ? kk : (lang == 'en' ? en : ru);

  /// Guide AI's name in the current language.
  String get guideName => GuideAI.name[lang] ?? 'Guide AI';

  /// Typed questions to Guide AI need the server (and internet); offline only the suggested ones.
  bool get canType => serverOnline;

  // ------------------------------------------------------------ lifecycle
  Future<void> init() async {
    try {
      await store.open();
      final saved = await store.loadSos();
      if (saved != null) sos = SosWatchdog(saved);
      final st = await store.getJson('settings');
      if (st is Map) settings = AppSettings.fromJson(Map<String, dynamic>.from(st));
      final l = await store.getJson('lang');
      if (l is String && const {'ru', 'kk', 'en'}.contains(l)) lang = l;
      final ob = await store.getJson('tg_outbox');
      if (ob is Map) outbox = Map<String, dynamic>.from(ob);
      final w = await store.getJson('server_watch');
      if (w is Map) serverWatch = Map<String, dynamic>.from(w);
    } catch (e) {
      lastError = 'Local storage: $e';
    }
    try {
      package = await PackageService.loadLocal();
    } catch (_) {}
    sacredPack = await ContentService.loadLocal();
    _ticker = Timer.periodic(const Duration(seconds: 30), (_) => _onTimer());
    await bootEngine();
    _onTimer();
  }

  @override
  void dispose() {
    _ticker?.cancel();
    location.stop();
    super.dispose();
  }

  void _onTimer() {
    tick();
    if (_ticks++ % 2 == 0) checkOnline(); // every 60 s
  }

  /// Loads the engine's data (roads, places, rules) into memory - a few seconds on first start.
  Future<void> bootEngine() async {
    engineStarting = true;
    notifyListeners();
    try {
      local ??= await LocalEngine.load();
      engineInfo = local!.info();
      nodes = await local!.nodes();
      await _pushPack();
      await loadMap();
      engineError = null;
    } catch (e) {
      engineError = '$e';
    }
    engineStarting = false;
    _connectServer();
    notifyListeners();
  }

  /// (Re)creates the optional server client from Settings and checks it.
  void _connectServer() {
    final url = settings.server;
    if (url.isEmpty) {
      server = null;
      serverOnline = false;
    } else if (server?.baseUrl != url) {
      server = HttpEngine(url);
      serverOnline = false;
    }
    refreshServer();
  }

  Future<void> refreshServer() async {
    final sv = server;
    serverOnline = sv != null && await sv.health();
    notifyListeners();
  }

  // ------------------------------------------------------------ sacred-site etiquette pack
  Future<void> _pushPack() async {
    final p = sacredPack, e = local;
    if (p == null || e == null) return;
    try {
      await e.loadPack(p.json);
    } catch (_) {}
  }

  /// Downloads the etiquette pack (needs internet), stores it, loads it into the engine.
  Future<String?> downloadPack() async {
    final url = settings.contentSource(remoteEngineUrl: remoteEngineUrl);
    if (url.isEmpty) {
      packStatus = t('Не задан адрес пакета правил (Настройки → Правила)', 'Ережелер пакетінің мекенжайы жоқ (Баптаулар → Ережелер)',
          'No address for the etiquette pack (Settings → Etiquette)');
      notifyListeners();
      return packStatus;
    }
    try {
      sacredPack = await ContentService.download(url);
      packOfferPending = false;
      packStatus = t('Правила посещения загружены', 'Келу ережелері жүктелді', 'Etiquette pack downloaded');
      await _pushPack();
      notifyListeners();
      return null;
    } catch (e) {
      packStatus = '${t('Не удалось загрузить правила', 'Ережелерді жүктеу мүмкін болмады', 'Could not download the etiquette')}: '
          '${e is StateError ? e.message : e}';
      notifyListeners();
      return packStatus;
    }
  }

  void dismissPackOffer() {
    packOfferPending = false;
    notifyListeners();
  }

  Future<void> saveSettings(AppSettings s) async {
    settings = s;
    await store.putJson('settings', s.toJson());
    _connectServer();
    notifyListeners();
  }

  // ------------------------------------------------------------ online / offline
  /// Real internet check (2 successes in a row = online). Being online flushes the
  /// Telegram outbox and, if enabled, counts as "back in coverage" for the watchdog.
  Future<void> checkOnline() async {
    final reachable = await _probe.check(settings.probeTarget());
    final cameOnline = online.record(reachable, DateTime.now());
    if (online.online == true) {
      if (sacredPack == null && !_packOffered) {
        _packOffered = true;
        packOfferPending = true;
      }
      if (cameOnline && settings.autoDisarmOnline && sos.s.state == 'armed') {
        sos.reportOnline(nowAktau());
        await _persist();
        await _serverCheckIn();
      }
      if (outbox != null) await flushOutbox();
      if (fix != null && serverWatch != null) await _serverUpdatePosition();
    }
    if (server != null) {
      await refreshServer();
      return;
    }
    notifyListeners();
  }

  // ------------------------------------------------------------ GPS
  Future<String?> startGps() async {
    gpsError = await location.start(_onFix, lang: lang);
    notifyListeners();
    return gpsError;
  }

  Future<void> stopGps() async {
    await location.stop();
    notifyListeners();
  }

  GpsFix? get freshFix {
    final f = fix;
    if (f == null || f.age(DateTime.now().toUtc()) > _gpsFreshFor) return null;
    return f;
  }

  void _onFix(GpsFix f) {
    fix = f;
    final n = nav;
    if (n != null && !n.arrived) {
      if (n.update(LatLng(f.lat, f.lon))) _reroute();
    }
    nearbySacred = sacredPack?.siteNear(f.lat, f.lon);
    final last = _lastNearestAt;
    if (last == null || haversineKm(last.lat, last.lon, f.lat, f.lon) > 0.2) {
      _lastNearestAt = f;
      _updateNearestNode(f);
    }
    notifyListeners();
  }

  /// GPS -> nearest graph node, used as "where am I" by the assistant (brief: positions are nodes).
  Future<void> _updateNearestNode(GpsFix f) async {
    Map<String, dynamic>? hit;
    final e = local;
    if (e != null) {
      try {
        hit = await e.nearest(f.lat, f.lon);
      } catch (_) {}
    }
    if (hit != null) {
      currentNode = hit['id'] as String;
      currentNodeKm = (hit['distance_km'] as num?)?.toDouble();
    } else {
      final n = nearestNode(nodes, f.lat, f.lon); // offline: nearest listed (named) node
      if (n != null) {
        currentNode = n.$1;
        currentNodeKm = n.$2;
      }
    }
    notifyListeners();
  }

  // ------------------------------------------------------------ package + map
  Future<String?> downloadPackage(void Function(int done, int total, String path) onProgress) async {
    final sv = server;
    if (sv == null) return t('Сервер не указан (Настройки)', 'Сервер көрсетілмеген (Баптаулар)', 'No server set (Settings)');
    try {
      final m = await sv.packageManifest();
      package = await PackageService.download(sv.baseUrl, m, onProgress: onProgress);
      packageStatus = t('Загружено файлов: ${package!.files.length}', 'Жүктелген файлдар: ${package!.files.length}',
          'Downloaded ${package!.files.length} files');
      await loadMap();
      return null;
    } catch (e) {
      packageStatus = '${t('Ошибка загрузки', 'Жүктеу қатесі', 'Download failed')}: $e';
      notifyListeners();
      return packageStatus;
    }
  }

  /// Map file in use: Settings path, else the first *.mbtiles in the package.
  String? get mbtilesPath {
    if (settings.mapPath.trim().isNotEmpty) return settings.mapPath.trim();
    final list = package?.mbtiles() ?? const <String>[];
    return list.isEmpty ? null : list.first;
  }

  /// The map comes from the engine's own data (roads, sea, lakes, towns, places); a downloaded
  /// package with newer roads replaces the road lines.
  Future<void> loadMap() async {
    try {
      final e = local;
      final pkg = package;
      final roads = pkg?.find('geo/roads_display.geojson') ?? pkg?.find('geo/roads.geojson');
      final base = e == null ? null : MapData.fromDataset(e.ds, lang, reuse: mapData);
      if (roads != null) {
        final p = await MapData.fromFiles(roadsPath: roads, placesPath: pkg!.find('kb/places.jsonl'), lang: lang);
        mapData = MapData(p.roads, p.places.isEmpty ? (base?.places ?? const []) : p.places, 'package',
            areas: base?.areas ?? const {});
      } else {
        mapData = base;
      }
    } catch (e) {
      packageStatus = '${t('Данные карты', 'Карта деректері', 'Map data')}: $e';
    }
    notifyListeners();
  }

  // ------------------------------------------------------------ trip planner
  TripStop stopFromPlace(MapPlace p) =>
      TripStop(name: p.name, lat: p.point.latitude, lon: p.point.longitude, node: p.node, type: p.type, placeId: p.id);

  TripStop? myPositionStop() {
    final f = fix;
    if (f == null) return null;
    return TripStop(name: t('Моё местоположение', 'Менің орным', 'My location'), lat: f.lat, lon: f.lon, type: 'gps');
  }

  void addStop(TripStop st, {bool asStart = false}) {
    if (asStart) {
      stops.insert(0, st);
    } else {
      stops.add(st);
    }
    _stopsChanged();
  }

  void removeStop(int i) {
    stops.removeAt(i);
    _stopsChanged();
  }

  /// ReorderableListView semantics.
  void moveStop(int from, int to) {
    if (to > from) to -= 1;
    stops.insert(to, stops.removeAt(from));
    _stopsChanged();
  }

  /// The brief's control example T-001 (points A -> C) as the current trip - placeholder data.
  void loadDemoT001() {
    form = TripForm.t001();
    stops
      ..clear()
      ..add(TripStop(name: nodeLabel('A'), lat: 43.65, lon: 51.17, node: 'A', type: 'settlement'))
      ..add(TripStop(name: nodeLabel('C'), lat: 43.56, lon: 52.28, node: 'C', type: 'settlement'));
    _stopsChanged();
  }

  void clearStops() {
    stops.clear();
    _stopsChanged();
  }

  void _stopsChanged() {
    plan = null;
    route = [];
    planError = null;
    notifyListeners();
    if (stops.length >= 2) planRoute();
  }

  /// Fastest route through all stops: online OSRM-compatible router if enabled and reachable,
  /// otherwise the offline router inside the engine. Returns an error text or null.
  Future<String?> planRoute() async {
    if (stops.length < 2) {
      plan = null;
      return t('Нужно минимум две точки', 'Кемінде екі нүкте керек', 'Add at least two stops');
    }
    planning = true;
    planError = null;
    notifyListeners();
    try {
      RoutePlan? p;
      final osrm = settings.onlineRouterUrl.trim();
      if (settings.preferOnlineRouting && osrm.isNotEmpty && online.online == true) {
        try {
          p = await OsrmClient(osrm).route([for (final st in stops) LatLng(st.lat, st.lon)]);
        } catch (_) {
          p = null; // fall back to the offline router
        }
      }
      if (p == null) {
        final e = local;
        if (e == null) throw StateError(t('Данные ещё загружаются…', 'Деректер жүктелуде…', 'Data is still loading…'));
        final pts = [
          for (final st in stops) st.node != null ? {'node': st.node} : {'lat': st.lat, 'lon': st.lon}
        ];
        p = RoutePlan.fromEngine(await e.route(pts, drive: form.drive));
        for (var i = 0; i < stops.length && i < p.snappedNodes.length; i++) {
          stops[i].node ??= p.snappedNodes[i];
        }
      }
      plan = p;
      route = p.points;
    } on RouteError catch (e) {
      planError = '${t('Не удалось построить маршрут', 'Бағыт құру мүмкін болмады', 'Could not build the route')}: ${e.message}';
    } catch (e) {
      planError = '$e';
    }
    planning = false;
    notifyListeners();
    return planError;
  }

  /// Road nodes for stops that have none (needed by the risk check).
  Future<void> _snapStops() async {
    for (final st in stops) {
      if (st.node != null) continue;
      try {
        st.node = (await local?.nearest(st.lat, st.lon))?['id'] as String?;
      } catch (_) {}
    }
  }

  // ------------------------------------------------------------ navigation
  Map<String, dynamic>? nearbySacred; // pack site within 2 km of the GPS position

  Future<String?> startNavigation() async {
    if (plan == null) {
      final err = await planRoute();
      if (err != null) return err;
    }
    nav = NavSession(plan!);
    if (!location.running) {
      final err = await startGps();
      if (err != null) return err;
    }
    notifyListeners();
    return null;
  }

  void stopNavigation() {
    nav = null;
    notifyListeners();
  }

  /// Off the route: new route from the GPS position to the final stop (offline router).
  Future<void> _reroute() async {
    final f = fix, n = nav;
    if (f == null || n == null || rerouting) return;
    final last = _lastReroute;
    if (last != null && DateTime.now().difference(last) < const Duration(seconds: 20)) return;
    _lastReroute = DateTime.now();
    rerouting = true;
    notifyListeners();
    try {
      final dest = stops.isNotEmpty ? stops.last : null;
      final Map<String, dynamic> to = dest == null
          ? {'lat': n.plan.points.last.latitude, 'lon': n.plan.points.last.longitude}
          : (dest.node != null ? {'node': dest.node} : {'lat': dest.lat, 'lon': dest.lon});
      final e = local;
      if (e == null) throw StateError('engine not ready');
      final p = RoutePlan.fromEngine(await e.route([{'lat': f.lat, 'lon': f.lon}, to], drive: form.drive));
      plan = p;
      route = p.points;
      nav = NavSession(p);
    } catch (_) {
      // keep the old route; try again after the pause
    }
    rerouting = false;
    notifyListeners();
  }

  // ------------------------------------------------------------ trip check
  Future<bool> assess() async {
    lastError = null;
    if (stops.length >= 2) {
      if (stops.any((s) => s.node == null)) await _snapStops();
      if (stops.every((s) => s.node != null)) {
        form.nodes = [for (final s in stops) s.node!];
        if (form.tripId == 'T-001' && !form.nodes.every((n) => const {'A', 'B', 'C'}.contains(n))) {
          form.tripId = 'TRIP-${DateTime.now().millisecondsSinceEpoch ~/ 1000}';
          form.nightWindows = []; // computed from coordinates by the engine
        }
      }
    }
    trip = form.toJson();
    final e = local;
    if (e == null) {
      lastError = t('Данные ещё загружаются, подождите несколько секунд.', 'Деректер жүктелуде, бірнеше секунд күтіңіз.',
          'Data is still loading, wait a few seconds.');
      notifyListeners();
      return false;
    }
    try {
      final r = await e.assess(trip!);
      assessment = Map<String, dynamic>.from(r['result'] as Map);
      assessmentDisplay = Map<String, dynamic>.from(r['display'] as Map);
      route = [
        for (final c in (r['route'] as List? ?? const []))
          LatLng(((c as List)[1] as num).toDouble(), (c[0] as num).toDouble())
      ];
      if (form.nodes.isNotEmpty) currentNode = form.nodes.first;
      await store.saveTrip(trip!);
      await store.saveAssessment(assessment!);
      notifyListeners();
      return true;
    } catch (e) {
      lastError = '$e';
      notifyListeners();
      return false;
    }
  }

  void setLang(String v) {
    lang = v;
    store.putJson('lang', v);
    notifyListeners();
    loadMap();
  }

  void setCurrentNode(String v) {
    currentNode = v;
    currentNodeKm = null;
    notifyListeners();
  }

  String? get targetNode => trip == null ? null : (form.nodes.isEmpty ? null : form.nodes.last);

  String nodeLabel(String id) {
    final n = nodeInfo(id);
    final name = (n?['name'] as Map?)?[lang] as String?;
    return name == null || name == id ? id : '$name ($id)';
  }

  // ------------------------------------------------------------ Guide AI
  /// What Guide AI knows now: the trip, its last check, where we are and where we go.
  GuideContext guideContext() {
    final tr = form.toJson(); // current settings (the last checked trip may be older)
    final nodesOnRoute = <String>[];
    final a = local?.lastAssessment;
    if (a != null && a.pathEdges.isNotEmpty) {
      nodesOnRoute.add(a.pathEdges.first.src);
      for (final e in a.pathEdges) {
        nodesOnRoute.add(e.dst);
      }
    } else {
      nodesOnRoute.addAll([for (final st in stops) if (st.node != null) st.node!]);
      if (nodesOnRoute.isEmpty) nodesOnRoute.addAll(form.nodes);
    }
    final live = freshFix != null || nav != null;
    DateTime depart;
    try {
      depart = live ? DateTime.now().toUtc() : parseDt(form.startAt);
    } catch (_) {
      depart = DateTime.now().toUtc();
    }
    final known = local?.ds.graph.nodes;
    String? ok(String? n) => (n != null && (known == null || known.contains(n))) ? n : null;
    final stopNodes = [for (final st in stops) if (st.node != null) st.node!];
    final planned = stopNodes.length >= 2 ? stopNodes : form.nodes;
    return GuideContext(
      tripId: '${tr['trip_id'] ?? 'trip'}',
      trip: tr,
      assessment: a != null && trip != null && a.result['trip_id'] == trip!['trip_id'] ? a : null,
      fromNode: ok(live ? currentNode : (planned.isNotEmpty ? planned.first : currentNode)),
      targetNode: ok(planned.length >= 2 ? planned.last : null),
      departAt: depart,
      routeNodes: nodesOnRoute,
    );
  }

  List<GuideChip> guideChips() {
    final e = local;
    if (e == null) return const [];
    return e.guide.suggestions(guideContext());
  }

  /// A suggested question: answered on the phone, offline.
  void askChip(GuideChip chip) {
    final e = local;
    if (e == null) return;
    final turn = ChatTurn(chip.label[lang] ?? chip.label['en']!, fromChip: true);
    chat.add(turn);
    try {
      turn.answer = e.answerChip(chip, guideContext(), lang);
    } catch (err) {
      turn.error = '$err';
    }
    notifyListeners();
  }

  /// Opens a citation: calculations and KB fields on the phone, else the server's.
  Future<Map<String, dynamic>?> openRef(String citation) async {
    final r = await local?.ref(citation);
    if (r != null) return r;
    final sv = server;
    return sv != null && serverOnline ? sv.ref(citation) : null;
  }

  /// A typed question - needs the server.
  Future<void> ask(String question, {String? langOverride}) async {
    final turn = ChatTurn(question);
    chat.add(turn);
    notifyListeners();
    final sv = server;
    if (sv == null || !serverOnline) {
      turn.error = t('Нет связи с сервером. Офлайн выберите вопрос из подсказок ниже.',
          'Сервермен байланыс жоқ. Офлайн режимде төмендегі ұсынылған сұрақты таңдаңыз.',
          'No connection to the server. Offline, pick a suggested question below.');
      notifyListeners();
      return;
    }
    final q = <String, dynamic>{
      'qid': 'app-${chat.length}',
      'question': question,
      if (langOverride != null) 'lang': langOverride,
      'context': {
        if (trip != null) 'trip_id': trip!['trip_id'],
        'node': currentNode,
        if (targetNode != null) 'target': targetNode,
        'now': isoAktau(nowAktau()),
      },
    };
    try {
      turn.answer = await sv.ask(q);
    } catch (e) {
      serverOnline = false;
      turn.error = '${t('Сервер не ответил', 'Сервер жауап бермеді', 'The server did not answer')}: $e';
    }
    notifyListeners();
  }

  // ------------------------------------------------------------ SOS: compose
  Map<String, dynamic>? nodeInfo(String id) {
    for (final n in nodes) {
      if (n['id'] == id) return n;
    }
    return null;
  }

  /// Local (Dart) composer: works without the engine. Uses a fresh GPS fix when there is
  /// one (exact), else the current node's coordinates (approximate, marked "~").
  Map<String, dynamic> draftSos({
    required String description,
    double? waterLeftL,
    double? lon,
    double? lat,
  }) {
    var approx = false;
    final f = freshFix;
    if ((lon == null || lat == null) && f != null) {
      lon = f.lon;
      lat = f.lat;
      approx = f.accuracyM > 100;
    }
    if (lon == null || lat == null) {
      final n = nodeInfo(currentNode);
      lon = (n?['lon'] as num?)?.toDouble();
      lat = (n?['lat'] as num?)?.toDouble();
      approx = true;
    }
    if (waterLeftL != null) lastWaterLeftL = waterLeftL;
    final t = trip ?? form.toJson();
    final out = composeSos(
      lon: lon,
      lat: lat,
      approx: approx,
      people: t['people'] as int?,
      vehicles: t['vehicles'] as int?,
      drive: (t['vehicle'] as Map?)?['drive'] as String?,
      waterLeftL: waterLeftL ?? lastWaterLeftL,
      description: description,
      returnBy: sos.s.returnBy,
      tripId: t['trip_id'] as String?,
    );
    out['lat'] = lat;
    out['lon'] = lon;
    return out;
  }

  /// Extra lines for Telegram (the SMS line stays first and unchanged).
  Map<String, Object?> sosDetails() {
    final t = trip ?? form.toJson();
    final f = freshFix;
    return {
      'trip': t['trip_id'],
      'route': (form.nodes).map(nodeLabel).join(' -> '),
      'people': t['people'],
      'vehicles': '${t['vehicles']} x ${(t['vehicle'] as Map?)?['drive']}',
      'water left, L': lastWaterLeftL,
      'control time': sos.s.returnBy,
      'position': f != null
          ? 'GPS +-${f.accuracyM.round()} m, ${f.age(DateTime.now().toUtc()).inMinutes} min old'
          : 'approximate: near ${nodeLabel(currentNode)}',
      'phone time': isoAktau(nowAktau()),
    };
  }

  Future<void> _persist() async {
    try {
      await store.saveSos(sos.s);
    } catch (_) {}
    notifyListeners();
  }

  Future<String?> _guard(void Function() action) async {
    try {
      action();
      await _persist();
      return null;
    } on StateError catch (e) {
      return e.message;
    }
  }

  // ------------------------------------------------------------ SOS: watchdog
  Future<String?> armSos(String returnBy) async {
    final err = await _guard(() => sos.arm(returnBy, nowAktau(), tripId: trip?['trip_id'] as String?));
    if (err == null && settings.useServerWatch) await _serverArm();
    return err;
  }

  Future<String?> checkIn() async {
    final err = await _guard(() => sos.checkIn(nowAktau()));
    if (err == null) await _serverCheckIn();
    return err;
  }

  Future<String?> reportOnline() async {
    final err = await _guard(() => sos.reportOnline(nowAktau()));
    if (sos.s.state == 'cancelled') await _serverCheckIn();
    return err;
  }

  Future<String?> prepareSos(String text) => _guard(() => sos.prepareManual(text, nowAktau()));
  Future<String?> markSent() => _guard(() => sos.markSent(nowAktau()));

  Future<String?> cancelSos() async {
    final err = await _guard(() => sos.cancel(nowAktau()));
    if (err == null) await _serverCheckIn();
    return err;
  }

  bool get alarmActive => sos.s.state == 'prepared' && sos.s.reason == 'control_time_passed';

  /// Dead-man's-switch check: runs every 30 s while the app is open and on resume.
  void tick() {
    if (sos.s.state != 'armed') return;
    final draft = draftSos(
      description: 'No check-in by control time',
      waterLeftL: lastWaterLeftL ?? ((trip?['water_l'] as num?)?.toDouble()),
    );
    if (sos.tick(nowAktau(), draftText: draft['text'] as String?)) {
      _persist();
      if (settings.autoSendTelegram && draft['text'] != null) {
        _queue(draft['text'] as String, draft['lat'] as double?, draft['lon'] as double?);
        flushOutbox();
      }
    }
  }

  // ------------------------------------------------------------ SOS: Telegram
  SosTransport? get telegram => settings.telegramTransport(engineUrl: remoteEngineUrl);

  String get _tgNotSet => t('Telegram не настроен (Настройки → Telegram)', 'Telegram бапталмаған (Баптаулар → Telegram)',
      'Telegram is not set up (Settings → Telegram)');

  void _queue(String text, double? lat, double? lon) {
    outbox = {
      'text': text, 'details': sosDetails(), 'lat': lat, 'lon': lon,
      'accuracy_m': freshFix?.accuracyM, 'queued_at': isoAktau(nowAktau()),
    };
    store.putJson('tg_outbox', outbox);
  }

  /// Sends the prepared SOS now. If there is no connection it stays queued and is
  /// re-sent automatically as soon as the internet check succeeds.
  Future<String> sendPreparedViaTelegram() async {
    final text = sos.s.text;
    if (sos.s.state != 'prepared' || text == null) {
      return t('Сначала подготовьте SOS', 'Алдымен SOS дайындаңыз', 'Prepare the SOS first');
    }
    if (telegram == null) return _tgNotSet;
    final d = draftSos(description: 'x'); // only for the coordinates
    _queue(text, d['lat'] as double?, d['lon'] as double?);
    return await flushOutbox() ?? t('Отправлено в Telegram', 'Telegram-ға жіберілді', 'Sent to Telegram');
  }

  /// Returns null on success, else the reason (the SOS stays queued).
  Future<String?> flushOutbox() async {
    final ob = outbox;
    final t = telegram;
    if (ob == null || _sending) {
      return ob == null ? null : this.t('Уже отправляется…', 'Жіберілуде…', 'Sending already in progress');
    }
    if (t == null) return _tgNotSet;
    _sending = true;
    try {
      final r = await t.send(
        text: ob['text'] as String,
        details: Map<String, Object?>.from(ob['details'] as Map? ?? const {}),
        lat: (ob['lat'] as num?)?.toDouble(),
        lon: (ob['lon'] as num?)?.toDouble(),
        accuracyM: (ob['accuracy_m'] as num?)?.toDouble(),
      );
      lastDelivery = r;
      if (r.ok) {
        outbox = null;
        await store.putJson('tg_outbox', null);
        if (sos.s.state == 'prepared') {
          sos.markSent(nowAktau());
          await _persist();
        }
        return null;
      }
      return this.t('Пока не доставлено (${r.error}); повторим, когда появится интернет.',
          'Әлі жеткізілмеді (${r.error}); интернет пайда болғанда қайталаймыз.',
          'Not delivered yet (${r.error}); it will be retried when online.');
    } finally {
      _sending = false;
      notifyListeners();
    }
  }

  Future<String> telegramTest() async {
    final t = telegram;
    if (t == null) return _tgNotSet;
    final r = await t.send(
      text: 'SafeTrip test message - not an emergency',
      details: {'phone time': isoAktau(nowAktau())},
      lat: freshFix?.lat,
      lon: freshFix?.lon,
      accuracyM: freshFix?.accuracyM,
    );
    lastDelivery = r;
    notifyListeners();
    return r.ok
        ? '${this.t('Доставлено', 'Жеткізілді', 'Delivered')} (${r.mode}${r.locationSent ? ', ${this.t('с геопозицией', 'орналасуымен', 'with location')}' : ''})'
        : '${this.t('Не удалось', 'Сәтсіз', 'Failed')}: ${r.error}';
  }

  // ------------------------------------------------------------ SOS: server watch
  /// Server that watches the control time: Settings value, else the remote engine, else the
  /// Telegram relay (the Cloudflare Worker supports watches). Never the engine inside the phone.
  String get _watchBase {
    if (settings.watchUrl.trim().isNotEmpty) return settings.watchUrl.trim();
    if (remoteEngineUrl.isNotEmpty) return remoteEngineUrl;
    final relay = Uri.tryParse(settings.tgRelayUrl.trim());
    if (settings.tgMode == 'relay' && relay != null && relay.scheme == 'https') {
      return '${relay.scheme}://${relay.authority}';
    }
    return '';
  }

  Map<String, String> get _watchHeaders => {
        'Content-Type': 'application/json',
        if (settings.tgSecret.trim().isNotEmpty) 'X-SafeTrip-Secret': settings.tgSecret.trim(),
      };

  Future<Map<String, dynamic>?> _watchPost(String path, Map<String, dynamic> body) async {
    final r = await http
        .post(Uri.parse('$_watchBase$path'), headers: _watchHeaders, body: jsonEncode(body))
        .timeout(const Duration(seconds: 10));
    final d = jsonDecode(utf8.decode(r.bodyBytes));
    if (d is Map && d['ok'] == true) return Map<String, dynamic>.from(d['watch'] as Map);
    throw StateError(d is Map ? '${d['error']}' : 'HTTP ${r.statusCode}');
  }

  Future<void> _serverArm() async {
    if (_watchBase.isEmpty) {
      serverWatchStatus = t(
          'Серверный контроль не настроен: укажите Telegram relay (Cloudflare Worker) в настройках.',
          'Серверлік бақылау бапталмаған: баптауларда Telegram relay (Cloudflare Worker) көрсетіңіз.',
          'Server watch not set up: add the Telegram relay (Cloudflare Worker) in Settings.');
      notifyListeners();
      return;
    }
    final draft = draftSos(
      description: 'No check-in by control time',
      waterLeftL: lastWaterLeftL ?? ((trip?['water_l'] as num?)?.toDouble()),
    );
    if (draft['text'] == null) {
      serverWatchStatus = '${t('Серверный контроль не включён', 'Серверлік бақылау қосылмады', 'Server watch not set')}: '
          '${(draft['missing'] as List?)?.join(', ')}';
      notifyListeners();
      return;
    }
    try {
      final w = await _watchPost('/sos/watch', {
        'trip_id': trip?['trip_id'],
        'return_by': sos.s.returnBy,
        'text': draft['text'],
        'details': sosDetails(),
        'lat': draft['lat'],
        'lon': draft['lon'],
        'accuracy_m': freshFix?.accuracyM,
      });
      serverWatch = {'id': w!['id'], 'url': _watchBase};
      serverWatchStatus = t('Серверный контроль включён: сервер отправит SOS в Telegram, если вы не отметитесь',
          'Серверлік бақылау қосулы: белгі бермесеңіз, сервер SOS-ты Telegram-ға жібереді',
          'Server watch armed: it sends the SOS to Telegram if you do not check in');
      await store.putJson('server_watch', serverWatch);
    } catch (e) {
      serverWatchStatus = t('Серверный контроль НЕ включён ($e). Контрольное время отслеживает только телефон.',
          'Серверлік бақылау ҚОСЫЛМАДЫ ($e). Бақылау уақытын тек телефон қадағалайды.',
          'Server watch NOT armed ($e). Only this phone watches the control time.');
    }
    notifyListeners();
  }

  Future<void> _serverCheckIn() async {
    final w = serverWatch;
    if (w == null) return;
    try {
      await _watchPost('/sos/watch/checkin', {'id': w['id']});
      serverWatch = null;
      serverWatchStatus = t('Серверный контроль отменён', 'Серверлік бақылау тоқтатылды', 'Server watch cancelled');
      await store.putJson('server_watch', null);
    } catch (e) {
      serverWatchStatus = t(
          'Не удалось связаться с сервером для отмены ($e) — он всё ещё отправит SOS в контрольное время. Отметьтесь снова, когда будет интернет.',
          'Бақылауды тоқтату үшін серверге қосылу мүмкін болмады ($e) — ол бақылау уақытында SOS жібереді. Интернет болғанда қайта белгі беріңіз.',
          'Could not reach the server to cancel its watch ($e) - it will still send the SOS at the control time. Check in again when online.');
    }
    notifyListeners();
  }

  Future<void> _serverUpdatePosition() async {
    final w = serverWatch, f = freshFix;
    if (w == null || f == null) return;
    try {
      await _watchPost('/sos/watch/update', {'id': w['id'], 'lat': f.lat, 'lon': f.lon, 'accuracy_m': f.accuracyM});
    } catch (_) {}
  }
}

/// A stop in the trip planner (Roadtrippers-style list). [node] is the road-graph node,
/// filled in by the router when the stop came from a map tap or GPS.
class TripStop {
  TripStop({required this.name, required this.lat, required this.lon, this.node, this.type, this.placeId});

  final String name;
  final double lat;
  final double lon;
  String? node;
  final String? type;
  final String? placeId;
}

class AppScope extends InheritedNotifier<AppState> {
  const AppScope({super.key, required AppState state, required super.child}) : super(notifier: state);

  static AppState of(BuildContext context) => context.dependOnInheritedWidgetOfExactType<AppScope>()!.notifier!;
}
