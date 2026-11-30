import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';

import '../location/location_service.dart';
import '../theme.dart';
import 'map_data.dart';
import 'mbtiles_provider.dart';

/// Offline map: optional raster MBTiles background, roads from the OpenStreetMap import,
/// the planned route, numbered trip stops, KB places (filtered by category) and the GPS position.
class OfflineMap extends StatefulWidget {
  const OfflineMap({
    super.key,
    this.data,
    this.route = const [],
    this.fix,
    this.mbtilesPath,
    this.onPlaceTap,
    this.onMapTap,
    this.controller,
    this.categories,
    this.selectedId,
    this.stops = const [],
    this.follow = false,
    this.showControls = true,
    this.controlsTop = 8,
    this.noDataText = 'Loading map…',
  });

  /// Shown while there is no map data (translated by the caller).
  final String noDataText;

  final MapData? data;
  final List<LatLng> route;
  final GpsFix? fix;
  final String? mbtilesPath;
  final void Function(MapPlace place)? onPlaceTap;
  final void Function(LatLng point)? onMapTap;
  final MapController? controller;

  /// Place types to show; null = settlements always, everything else when zoomed in.
  final Set<String>? categories;
  final String? selectedId;
  final List<LatLng> stops;

  /// Keep the camera on the GPS position (navigation).
  final bool follow;
  final bool showControls;
  final double controlsTop;

  @override
  State<OfflineMap> createState() => _OfflineMapState();
}

class _OfflineMapState extends State<OfflineMap> {
  static const _fallbackCenter = LatLng(43.65, 51.17); // Aktau
  static const _detailZoom = 9.0;

  late final MapController _ctl = widget.controller ?? MapController();
  bool _ready = false;
  MbTiles? _tiles;
  String? _tilesError;
  bool _detail = false;
  List<Polyline> _major = const [], _minor = const [], _tracks = const [];
  List<Polygon> _base = const [], _overlay = const [];
  MapData? _builtFor;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _openTiles());
  }

  @override
  void didUpdateWidget(OfflineMap old) {
    super.didUpdateWidget(old);
    if (old.mbtilesPath != widget.mbtilesPath) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _openTiles());
    }
    final f = widget.fix;
    if (widget.follow && _ready && f != null && (old.fix?.lat != f.lat || old.fix?.lon != f.lon)) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _ctl.move(LatLng(f.lat, f.lon), _ctl.camera.zoom < 14 ? 15 : _ctl.camera.zoom);
      });
    }
  }

  Future<void> _openTiles() async {
    final old = _tiles;
    _tiles = null;
    _tilesError = null;
    await old?.close();
    if (!mounted) return;
    final path = widget.mbtilesPath;
    if (path == null || path.isEmpty) {
      setState(() {});
      return;
    }
    if (!File(path).existsSync()) {
      setState(() => _tilesError = 'Map file not found: $path');
      return;
    }
    try {
      final t = await MbTiles.open(path);
      if (!mounted) return;
      setState(() {
        if (t.isRaster) {
          _tiles = t;
        } else {
          _tilesError = 'This .mbtiles has "${t.format}" (vector) tiles; the viewer needs raster PNG/JPG tiles.';
          t.close();
        }
      });
    } catch (e) {
      if (mounted) setState(() => _tilesError = 'Could not open map file: $e');
    }
  }

  @override
  void dispose() {
    _tiles?.close();
    super.dispose();
  }

  /// 2GIS-like styling: warm land, soft blue sea and lakes, beige towns; orange main roads with
  /// a darker casing, white minor roads with a light border, thin sandy tracks.
  void _buildRoads() {
    final d = widget.data;
    if (identical(d, _builtFor)) return;
    _builtFor = d;
    final major = <Polyline>[], minor = <Polyline>[], tracks = <Polyline>[];
    for (final r in d?.roads ?? const <RoadLine>[]) {
      if (r.kind == 'major') {
        major.add(Polyline(
          points: r.points,
          strokeWidth: 4,
          color: SafeTripTheme.roadMajor,
          borderStrokeWidth: 1.2,
          borderColor: SafeTripTheme.roadMajorCasing,
        ));
      } else if (r.kind == 'track' || r.surface == 'offroad') {
        tracks.add(Polyline(points: r.points, strokeWidth: 1.4, color: SafeTripTheme.track));
      } else {
        minor.add(Polyline(
          points: r.points,
          strokeWidth: 2.6,
          color: SafeTripTheme.roadMinor,
          borderStrokeWidth: 0.8,
          borderColor: SafeTripTheme.roadMinorCasing,
        ));
      }
    }
    _major = major;
    _minor = minor;
    _tracks = tracks;
    final areas = d?.areas ?? const <String, List<List<LatLng>>>{};
    List<Polygon> fill(String kind, Color color, {Color? border}) => [
          for (final ring in areas[kind] ?? const <List<LatLng>>[])
            Polygon(
              points: ring,
              color: color,
              borderStrokeWidth: border == null ? 0 : 0.8,
              borderColor: border ?? Colors.transparent,
            )
        ];
    _base = [
      ...fill('sea', SafeTripTheme.sea),
      ...fill('islands', SafeTripTheme.land),
      ...fill('salt', SafeTripTheme.salt),
      ...fill('green', SafeTripTheme.park),
      ...fill('water', SafeTripTheme.lake, border: const Color(0xFF9CC4E4)),
    ];
    _overlay = [
      ...fill('industrial', SafeTripTheme.industrial),
      ...fill('town', SafeTripTheme.town, border: const Color(0xFFDCD2C0)),
    ];
  }

  LatLng get _center {
    final f = widget.fix;
    if (f != null) return LatLng(f.lat, f.lon);
    if (widget.route.isNotEmpty) return widget.route.first;
    return _fallbackCenter; // Aktau (computing the centre of 600k road points on every build is too slow)
  }

  bool _visible(MapPlace p) {
    final c = widget.categories;
    if (p.id == widget.selectedId) return true;
    if (c != null) return c.contains(p.type);
    return _detail || p.type == 'settlement' || p.type == 'sacred';
  }

  Marker _placeMarker(MapPlace p) {
    final selected = p.id == widget.selectedId;
    final color = SafeTripTheme.placeColor(p.type);
    return Marker(
      point: p.point,
      width: selected ? 150 : 120,
      height: selected ? 56 : 44,
      alignment: Alignment.topCenter,
      child: GestureDetector(
        onTap: widget.onPlaceTap == null ? null : () => widget.onPlaceTap!(p),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Container(
            padding: EdgeInsets.all(selected ? 7 : 4.5),
            decoration: BoxDecoration(
              color: color,
              shape: BoxShape.circle,
              border: Border.all(color: Colors.white, width: selected ? 3 : 2),
              boxShadow: const [BoxShadow(color: Color(0x33000000), blurRadius: 5, offset: Offset(0, 1.5))],
            ),
            child: Icon(SafeTripTheme.placeIcon(p.type), size: selected ? 20 : 13, color: Colors.white),
          ),
          if (_detail || selected || p.type == 'settlement')
            Text(p.name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                    fontSize: selected ? 12.5 : 10.5,
                    color: const Color(0xFF3A3A3C),
                    fontWeight: selected ? FontWeight.w700 : FontWeight.w600,
                    shadows: const [
                      Shadow(color: Colors.white, blurRadius: 2),
                      Shadow(color: Colors.white, blurRadius: 4),
                      Shadow(color: Colors.white, blurRadius: 6),
                    ])),
        ]),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    _buildRoads();
    final fix = widget.fix;
    final places = [for (final p in widget.data?.places ?? const <MapPlace>[]) if (_visible(p)) p];
    return Stack(children: [
      FlutterMap(
        mapController: _ctl,
        options: MapOptions(
          initialCenter: _center,
          initialZoom: widget.follow ? 15 : 8,
          minZoom: 4,
          maxZoom: 18,
          backgroundColor: SafeTripTheme.land,
          onMapReady: () => _ready = true,
          onTap: widget.onMapTap == null ? null : (_, p) => widget.onMapTap!(p),
          onPositionChanged: (camera, hasGesture) {
            final detail = camera.zoom >= _detailZoom;
            if (detail != _detail) {
              WidgetsBinding.instance.addPostFrameCallback((_) {
                if (mounted && detail != _detail) setState(() => _detail = detail);
              });
            }
          },
        ),
        children: [
          if (_tiles != null)
            TileLayer(
              tileProvider: MbTilesTileProvider(_tiles!),
              minNativeZoom: _tiles!.minZoom ?? 0,
              maxNativeZoom: _tiles!.maxZoom ?? 19,
            ),
          if (_tiles == null && _base.isNotEmpty) PolygonLayer(polygons: _base),
          if (_tiles == null && _overlay.isNotEmpty) PolygonLayer(polygons: _overlay),
          if (_detail) PolylineLayer(polylines: _tracks),
          if (_detail) PolylineLayer(polylines: _minor),
          PolylineLayer(polylines: _major),
          if (widget.route.length > 1)
            PolylineLayer(polylines: [
              Polyline(
                points: widget.route,
                strokeWidth: 6,
                color: SafeTripTheme.blue,
                borderStrokeWidth: 2.5,
                borderColor: Colors.white,
              ),
            ]),
          MarkerLayer(markers: [for (final p in places) _placeMarker(p)]),
          MarkerLayer(markers: [
            for (var i = 0; i < widget.stops.length; i++)
              Marker(
                point: widget.stops[i],
                width: 30,
                height: 30,
                child: Container(
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: i == 0 ? SafeTripTheme.green : (i == widget.stops.length - 1 ? SafeTripTheme.danger : SafeTripTheme.blue),
                    shape: BoxShape.circle,
                    border: Border.all(color: Colors.white, width: 2.5),
                    boxShadow: const [BoxShadow(color: Color(0x33000000), blurRadius: 6, offset: Offset(0, 2))],
                  ),
                  child: Text('${i + 1}', style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w700)),
                ),
              ),
          ]),
          if (fix != null) ...[
            CircleLayer(circles: [
              CircleMarker(
                point: LatLng(fix.lat, fix.lon),
                radius: fix.accuracyM,
                useRadiusInMeter: true,
                color: SafeTripTheme.blue.withValues(alpha: 0.12),
                borderColor: SafeTripTheme.blue.withValues(alpha: 0.4),
                borderStrokeWidth: 1,
              ),
            ]),
            MarkerLayer(markers: [
              Marker(
                point: LatLng(fix.lat, fix.lon),
                width: 22,
                height: 22,
                child: Container(
                  decoration: BoxDecoration(
                    color: SafeTripTheme.blue,
                    shape: BoxShape.circle,
                    border: Border.all(color: Colors.white, width: 3.5),
                    boxShadow: const [BoxShadow(color: Color(0x552F80ED), blurRadius: 10, spreadRadius: 2)],
                  ),
                ),
              ),
            ]),
          ],
          SimpleAttributionWidget(source: const Text('© OpenStreetMap contributors')),
        ],
      ),
      if (widget.showControls)
        Positioned(
          right: 12,
          top: widget.controlsTop,
          child: Column(children: [
            _MapButton(icon: Icons.add, onTap: () => _ctl.move(_ctl.camera.center, _ctl.camera.zoom + 1)),
            const SizedBox(height: 8),
            _MapButton(icon: Icons.remove, onTap: () => _ctl.move(_ctl.camera.center, _ctl.camera.zoom - 1)),
            const SizedBox(height: 8),
            _MapButton(
              icon: Icons.near_me,
              onTap: () => _ctl.move(_center, _ctl.camera.zoom < 12 ? 13 : _ctl.camera.zoom),
            ),
          ]),
        ),
      if (_tilesError != null || widget.data == null || widget.data!.isEmpty)
        Positioned(
          left: 12,
          bottom: 28,
          right: 70,
          child: FloatingCard(
            padding: const EdgeInsets.all(8),
            child: Text(
              _tilesError ?? widget.noDataText,
              style: const TextStyle(fontSize: 12),
            ),
          ),
        ),
    ]);
  }
}

class _MapButton extends StatelessWidget {
  const _MapButton({required this.icon, required this.onTap});
  final IconData icon;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => GestureDetector(
        onTap: onTap,
        child: Glass(
          radius: 22,
          padding: EdgeInsets.zero,
          opacity: 0.88,
          child: SizedBox(width: 44, height: 44, child: Icon(icon, color: SafeTripTheme.ink, size: 22)),
        ),
      );
}
