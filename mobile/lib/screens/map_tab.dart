import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';

import '../app_state.dart';
import '../location/location_service.dart';
import '../main.dart';
import '../map/map_data.dart';
import '../map/offline_map.dart';
import '../nav/route_plan.dart';
import '../theme.dart';
import '../widgets/guide_avatar.dart';
import 'shell.dart';

/// Home: full-screen offline map with a floating search bar and category chips (2GIS-style),
/// a place card for the tapped place, and the planned route summary.
class MapTab extends StatefulWidget {
  const MapTab({super.key});

  @override
  State<MapTab> createState() => _MapTabState();
}

class _MapTabState extends State<MapTab> {
  final _ctl = MapController();
  MapPlace? _selected;
  String? _category; // null = default layering

  static const _cats = ['fuel', 'water', 'sacred', 'sight', 'overnight', 'settlement'];

  String _catLabel(AppState s, String c) => switch (c) {
        'fuel' => s.t('Заправки', 'ЖҚС', 'Fuel'),
        'water' => s.t('Вода', 'Су', 'Water'),
        'sacred' => s.t('Святыни', 'Киелі орындар', 'Sacred'),
        'sight' => s.t('Места', 'Көрікті жерлер', 'Sights'),
        'overnight' => s.t('Ночлег', 'Түнеу', 'Stay'),
        _ => s.t('Посёлки', 'Елді мекендер', 'Towns'),
      };

  void _select(MapPlace p) {
    setState(() => _selected = p);
    _ctl.move(p.point, _ctl.camera.zoom < 11 ? 11 : _ctl.camera.zoom);
  }

  Future<void> _search(AppState s) async {
    final p = await showModalBottomSheet<MapPlace>(
      context: context,
      isScrollControlled: true,
      builder: (_) => _SearchSheet(places: s.mapData?.places ?? const [], s: s),
    );
    if (p != null) _select(p);
  }

  void _say(String msg) => ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));

  Future<void> _routeHere(AppState s, MapPlace p) async {
    final me = s.myPositionStop();
    if (s.stops.isEmpty) {
      if (me == null) {
        final err = await s.startGps();
        if (err != null) {
          _say(s.t('Включите GPS или добавьте начальную точку в «Поездке».',
              'GPS қосыңыз немесе «Сапарда» бастапқы нүкте қосыңыз.', 'Turn on GPS or add a start point in Trip.'));
          return;
        }
        await Future<void>.delayed(const Duration(seconds: 2));
      }
      final start = s.myPositionStop();
      if (start == null) {
        _say(s.t('Ждём GPS…', 'GPS күтілуде…', 'Waiting for GPS…'));
        return;
      }
      s.addStop(start);
    }
    s.addStop(s.stopFromPlace(p));
    setState(() => _selected = null);
  }

  @override
  Widget build(BuildContext context) {
    final s = AppScope.of(context);
    final sel = _selected;
    final plan = s.plan;
    final top = MediaQuery.of(context).padding.top;
    return Scaffold(
      body: Stack(children: [
        OfflineMap(
          data: s.mapData,
          route: s.route,
          fix: s.fix,
          mbtilesPath: s.mbtilesPath,
          controller: _ctl,
          categories: _category == null ? null : {_category!},
          selectedId: sel?.id,
          stops: [for (final st in s.stops) LatLng(st.lat, st.lon)],
          onPlaceTap: _select,
          onMapTap: (_) => setState(() => _selected = null),
          controlsTop: top + 130,
          noDataText: s.engineError != null
              ? '${s.t('Ошибка загрузки данных', 'Деректерді жүктеу қатесі', 'Could not load data')}: ${s.engineError}'
              : s.t('Загружаем карту…', 'Карта жүктелуде…', 'Loading the map…'),
        ),
        // search bar + chips
        Positioned(
          left: 12,
          right: 12,
          top: top + 8,
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Glass(
              radius: 28,
              opacity: 0.9,
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
              child: Row(children: [
                Padding(
                  padding: const EdgeInsets.all(4),
                  child: ClipRRect(borderRadius: BorderRadius.circular(18), child: Image.asset('assets/logo.png', width: 36, height: 36)),
                ),
                Expanded(
                  child: InkWell(
                    onTap: () => _search(s),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(vertical: 14, horizontal: 6),
                      child: Row(children: [
                        const Icon(Icons.search_rounded, color: SafeTripTheme.muted, size: 20),
                        const SizedBox(width: 6),
                        Expanded(
                          child: Text(
                              s.t('Поиск: места, заправки, святыни', 'Іздеу: орындар, ЖҚС, киелі жерлер', 'Search places, fuel, sacred sites'),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(color: SafeTripTheme.muted, fontSize: 15)),
                        ),
                      ]),
                    ),
                  ),
                ),
                IconButton(
                  tooltip: s.guideName,
                  onPressed: () => shellTab.value = 2,
                  icon: const GuideAvatar(size: 30),
                ),
              ]),
            ),
            const SizedBox(height: 8),
            SizedBox(
              height: 38,
              child: ListView(scrollDirection: Axis.horizontal, children: [
                for (final c in _cats)
                  Padding(
                    padding: const EdgeInsets.only(right: 6),
                    child: FilterChip(
                      elevation: 1,
                      shadowColor: Colors.black26,
                      showCheckmark: false,
                      avatar: Icon(SafeTripTheme.placeIcon(c), size: 16, color: SafeTripTheme.placeColor(c)),
                      label: Text(_catLabel(s, c)),
                      selected: _category == c,
                      onSelected: (on) => setState(() => _category = on ? c : null),
                    ),
                  ),
              ]),
            ),
            if (s.engineStarting)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: Chip(
                    avatar: const SizedBox(width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 2)),
                    label: Text(s.t('Загружаем офлайн-данные…', 'Офлайн деректер жүктелуде…', 'Loading offline data…')),
                  ),
                ),
              ),
            if (s.packOfferPending) _PackOffer(s: s),
          ]),
        ),
        // bottom cards
        Positioned(
          left: 12,
          right: 12,
          bottom: MediaQuery.paddingOf(context).bottom + 10,
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            if (s.nearbySacred != null && sel == null) _SacredCard(s: s, site: s.nearbySacred!),
            if (sel != null)
              _PlaceCard(
                s: s,
                place: sel,
                onClose: () => setState(() => _selected = null),
                onRoute: () => _routeHere(s, sel),
                onAdd: () {
                  s.addStop(s.stopFromPlace(sel));
                  _say(s.t('Добавлено в поездку', 'Сапарға қосылды', 'Added to the trip'));
                },
              )
            else if (plan != null || s.planning || s.planError != null)
              _RouteCard(s: s, plan: plan),
          ]),
        ),
      ]),
    );
  }
}

class _PackOffer extends StatelessWidget {
  const _PackOffer({required this.s});
  final AppState s;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(top: 8),
        child: FloatingCard(
          child: Row(children: [
            const Icon(Icons.mosque, color: Color(0xFF7B1FA2)),
            const SizedBox(width: 10),
            Expanded(
              child: Text(s.t('Есть интернет: загрузить правила посещения святых мест? Они понадобятся офлайн.',
                  'Интернет бар: киелі орындарға бару ережелерін жүктейміз бе? Олар офлайн керек болады.',
                  'You are online: download the sacred-site etiquette? You will need it offline.')),
            ),
            TextButton(onPressed: s.dismissPackOffer, child: Text(s.t('Позже', 'Кейін', 'Later'))),
            FilledButton(
              onPressed: () async {
                final err = await s.downloadPack();
                if (context.mounted) {
                  ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(err ?? s.packStatus ?? 'OK')));
                }
              },
              child: Text(s.t('Скачать', 'Жүктеу', 'Download')),
            ),
          ]),
        ),
      );
}

class _PlaceCard extends StatelessWidget {
  const _PlaceCard({required this.s, required this.place, required this.onClose, required this.onRoute, required this.onAdd});
  final AppState s;
  final MapPlace place;
  final VoidCallback onClose, onRoute, onAdd;

  @override
  Widget build(BuildContext context) {
    final f = s.fix;
    final dist = f == null ? null : haversineKm(f.lat, f.lon, place.point.latitude, place.point.longitude);
    final rules = place.type == 'sacred' ? s.sacredPack?.siteNear(place.point.latitude, place.point.longitude) : null;
    final color = SafeTripTheme.placeColor(place.type);
    return FloatingCard(
      padding: const EdgeInsets.fromLTRB(16, 12, 8, 12),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          CircleAvatar(backgroundColor: color.withValues(alpha: 0.12), child: Icon(SafeTripTheme.placeIcon(place.type), color: color)),
          const SizedBox(width: 12),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(place.name, style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700)),
              Text([
                _typeName(s, place.type),
                if (dist != null) formatKm(dist, s.lang),
              ].join(' · '), style: const TextStyle(color: Colors.black54)),
            ]),
          ),
          IconButton(onPressed: onClose, icon: const Icon(Icons.close)),
        ]),
        if (place.type == 'sacred') ...[
          const SizedBox(height: 8),
          Text(
            rules != null
                ? '${((rules['fields'] as Map)['rules'] as Map)[s.lang]}'
                : s.t('Правила посещения не загружены (нужен интернет один раз).',
                    'Келу ережелері жүктелмеген (бір рет интернет керек).', 'Etiquette not downloaded yet (needs internet once).'),
            maxLines: 4,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(fontSize: 13),
          ),
          if (rules == null)
            TextButton.icon(
              onPressed: () => s.downloadPack(),
              icon: const Icon(Icons.download),
              label: Text(s.t('Загрузить правила', 'Ережелерді жүктеу', 'Download etiquette')),
            ),
        ],
        const SizedBox(height: 10),
        Row(children: [
          Expanded(
            child: FilledButton.icon(
              onPressed: onRoute,
              icon: const Icon(Icons.directions),
              label: Text(s.t('Маршрут', 'Бағыт', 'Route')),
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: OutlinedButton.icon(
              onPressed: onAdd,
              icon: const Icon(Icons.add_location_alt_outlined),
              label: Text(s.t('В поездку', 'Сапарға', 'Add stop')),
            ),
          ),
          const SizedBox(width: 8),
        ]),
      ]),
    );
  }
}

String _typeName(AppState s, String type) => switch (type) {
      'fuel' => s.t('АЗС', 'ЖҚС', 'Fuel station'),
      'water' => s.t('Вода', 'Су', 'Water point'),
      'sacred' => s.t('Святое место', 'Киелі орын', 'Sacred site'),
      'sight' => s.t('Достопримечательность', 'Көрікті жер', 'Sight'),
      'overnight' => s.t('Ночлег', 'Түнеу', 'Place to stay'),
      'settlement' => s.t('Населённый пункт', 'Елді мекен', 'Settlement'),
      _ => type,
    };

class _RouteCard extends StatelessWidget {
  const _RouteCard({required this.s, required this.plan});
  final AppState s;
  final RoutePlan? plan;

  @override
  Widget build(BuildContext context) {
    final p = plan;
    return FloatingCard(
      child: s.planning
          ? Row(children: [
              const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2)),
              const SizedBox(width: 12),
              Text(s.t('Строим маршрут…', 'Бағыт құрылуда…', 'Building the route…')),
            ])
          : p == null
              ? Text(s.planError ?? '', style: const TextStyle(color: SafeTripTheme.danger))
              : Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Row(children: [
                    Text(formatMin(p.driveMin, s.lang), style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w800)),
                    const SizedBox(width: 10),
                    Text(formatKm(p.distanceKm, s.lang), style: const TextStyle(fontSize: 16, color: Colors.black54)),
                    const Spacer(),
                    Text(p.source == 'osrm' ? 'OSRM' : s.t('офлайн', 'офлайн', 'offline'),
                        style: const TextStyle(fontSize: 12, color: Colors.black45)),
                  ]),
                  if (p.surfacesKm.isNotEmpty)
                    Text(p.surfacesKm.entries.map((e) => '${_surface(s, e.key)} ${formatKm(e.value, s.lang)}').join(' · '),
                        style: const TextStyle(fontSize: 13, color: Colors.black54)),
                  const SizedBox(height: 10),
                  Row(children: [
                    Expanded(
                      child: FilledButton.icon(
                        onPressed: () async {
                          final err = await s.startNavigation();
                          if (!context.mounted) return;
                          if (err != null) {
                            ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(err)));
                          } else {
                            Navigator.pushNamed(context, Routes.tripMode);
                          }
                        },
                        icon: const Icon(Icons.navigation),
                        label: Text(s.t('Поехали', 'Жүрдік', 'Go')),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: OutlinedButton.icon(
                        onPressed: () => shellTab.value = 1,
                        icon: const Icon(Icons.list_alt),
                        label: Text(s.t('Поездка', 'Сапар', 'Trip')),
                      ),
                    ),
                  ]),
                ]),
    );
  }
}

String _surface(AppState s, String k) => switch (k) {
      'asphalt' => s.t('асфальт', 'асфальт', 'asphalt'),
      'grader' => s.t('грейдер', 'грейдер', 'gravel'),
      'dirt' => s.t('грунт', 'топырақ', 'dirt'),
      'offroad' => s.t('бездорожье', 'жолсыз', 'off-road'),
      _ => k,
    };

class _SacredCard extends StatelessWidget {
  const _SacredCard({required this.s, required this.site});
  final AppState s;
  final Map<String, dynamic> site;

  @override
  Widget build(BuildContext context) {
    final name = (((site['names'] as Map)[s.lang] as List?) ?? const ['?']).first;
    final rules = ((site['fields'] as Map)['rules'] as Map)[s.lang];
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: FloatingCard(
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          const Icon(Icons.mosque, color: Color(0xFF7B1FA2)),
          const SizedBox(width: 10),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(s.t('Рядом святое место: $name', 'Жақын маңда киелі орын: $name', 'Sacred site nearby: $name'),
                  style: const TextStyle(fontWeight: FontWeight.w700)),
              Text('$rules', maxLines: 3, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 13)),
            ]),
          ),
        ]),
      ),
    );
  }
}

class _SearchSheet extends StatefulWidget {
  const _SearchSheet({required this.places, required this.s});
  final List<MapPlace> places;
  final AppState s;

  @override
  State<_SearchSheet> createState() => _SearchSheetState();
}

class _SearchSheetState extends State<_SearchSheet> {
  String _q = '';

  @override
  Widget build(BuildContext context) {
    final s = widget.s;
    final f = s.fix;
    final q = _q.toLowerCase();
    final hits = [
      for (final p in widget.places)
        if (q.isEmpty || p.name.toLowerCase().contains(q)) p
    ];
    if (f != null) {
      hits.sort((a, b) => haversineKm(f.lat, f.lon, a.point.latitude, a.point.longitude)
          .compareTo(haversineKm(f.lat, f.lon, b.point.latitude, b.point.longitude)));
    }
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.of(context).viewInsets.bottom),
      child: SizedBox(
        height: MediaQuery.of(context).size.height * 0.75,
        child: Column(children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
            child: TextField(
              autofocus: true,
              decoration: InputDecoration(prefixIcon: const Icon(Icons.search), hintText: s.t('Название места', 'Орын атауы', 'Place name')),
              onChanged: (v) => setState(() => _q = v),
            ),
          ),
          Expanded(
            child: ListView.builder(
              itemCount: hits.length > 200 ? 200 : hits.length,
              itemBuilder: (_, i) {
                final p = hits[i];
                return ListTile(
                  leading: Icon(SafeTripTheme.placeIcon(p.type), color: SafeTripTheme.placeColor(p.type)),
                  title: Text(p.name),
                  subtitle: Text(_typeName(s, p.type) +
                      (f == null ? '' : ' · ${formatKm(haversineKm(f.lat, f.lon, p.point.latitude, p.point.longitude), s.lang)}')),
                  onTap: () => Navigator.pop(context, p),
                );
              },
            ),
          ),
        ]),
      ),
    );
  }
}
