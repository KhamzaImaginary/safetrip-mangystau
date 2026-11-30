import 'dart:convert';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/painting.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:sqflite/sqflite.dart';

/// Offline background map from a RASTER .mbtiles file (PNG/JPG/WebP tiles in SQLite),
/// read with sqflite - no network, no extra package. Vector (pbf) MBTiles are not
/// supported by this simple provider (see SETUP.md for how to make a raster file).
///
/// MBTiles stores rows in TMS order, so y is flipped: tile_row = 2^z - 1 - y.
class MbTiles {
  MbTiles._(this.db, this.format, this.minZoom, this.maxZoom);

  final Database db;
  final String format;
  final int? minZoom;
  final int? maxZoom;

  bool get isRaster => const {'png', 'jpg', 'jpeg', 'webp'}.contains(format);

  static Future<MbTiles> open(String path) async {
    final db = await openDatabase(path, readOnly: true, singleInstance: false);
    final meta = <String, String>{};
    try {
      for (final r in await db.query('metadata')) {
        meta['${r['name']}'] = '${r['value']}';
      }
    } catch (_) {}
    return MbTiles._(db, (meta['format'] ?? 'png').toLowerCase(), int.tryParse(meta['minzoom'] ?? ''),
        int.tryParse(meta['maxzoom'] ?? ''));
  }

  Future<void> close() => db.close();
}

class MbTilesTileProvider extends TileProvider {
  MbTilesTileProvider(this.tiles);

  final MbTiles tiles;

  @override
  ImageProvider getImage(TileCoordinates coordinates, TileLayer options) =>
      _MbTileImage(tiles.db, coordinates.z, coordinates.x, coordinates.y);
}

final Uint8List _transparentPng = base64Decode(
    'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNkYAAAAAYAAjCB0C8AAAAASUVORK5CYII=');

class _MbTileImage extends ImageProvider<_MbTileImage> {
  const _MbTileImage(this.db, this.z, this.x, this.y);

  final Database db;
  final int z;
  final int x;
  final int y;

  @override
  Future<_MbTileImage> obtainKey(ImageConfiguration configuration) => SynchronousFuture<_MbTileImage>(this);

  @override
  ImageStreamCompleter loadImage(_MbTileImage key, ImageDecoderCallback decode) =>
      MultiFrameImageStreamCompleter(codec: _load(decode), scale: 1.0);

  Future<ui.Codec> _load(ImageDecoderCallback decode) async {
    var bytes = _transparentPng; // missing tile = transparent, not an error
    try {
      final rows = await db.query('tiles',
          columns: ['tile_data'],
          where: 'zoom_level = ? AND tile_column = ? AND tile_row = ?',
          whereArgs: [z, x, (1 << z) - 1 - y],
          limit: 1);
      if (rows.isNotEmpty && rows.first['tile_data'] != null) bytes = rows.first['tile_data'] as Uint8List;
    } catch (_) {}
    return decode(await ui.ImmutableBuffer.fromUint8List(bytes));
  }

  @override
  bool operator ==(Object other) =>
      other is _MbTileImage && other.db.path == db.path && other.z == z && other.x == x && other.y == y;

  @override
  int get hashCode => Object.hash(db.path, z, x, y);
}
