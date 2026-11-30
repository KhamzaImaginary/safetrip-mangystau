import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:http/http.dart' as http;
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

/// The offline package as stored on the phone: <app documents>/package/<manifest paths>
/// plus the manifest itself (package/manifest.json).
class LocalPackage {
  LocalPackage(this.root, this.manifest);

  final String root;
  final Map<String, dynamic> manifest;

  List<Map<String, dynamic>> get files =>
      [for (final f in (manifest['files'] as List? ?? const [])) Map<String, dynamic>.from(f as Map)];

  String localPath(String rel) => p.joinAll([root, ...rel.split('/')]);

  /// First downloaded file whose manifest path ends with [suffix] (e.g. 'geo/roads_display.geojson').
  String? find(String suffix) {
    for (final f in files) {
      final rel = f['path'] as String;
      if (rel.endsWith(suffix) && File(localPath(rel)).existsSync()) return localPath(rel);
    }
    return null;
  }

  /// Raster map files (*.mbtiles) in the package.
  List<String> mbtiles() => [
        for (final f in files)
          if ((f['path'] as String).endsWith('.mbtiles') && File(localPath(f['path'] as String)).existsSync())
            localPath(f['path'] as String)
      ];

  int get totalBytes => files.fold(0, (a, f) => a + ((f['bytes'] as num?)?.toInt() ?? 0));
}

class PackageError implements Exception {
  PackageError(this.message);
  final String message;
  @override
  String toString() => message;
}

/// Online-mode download of the offline package from the engine (`GET /package`, `/package/file`).
/// Files are written to `<name>.part`, checked against the manifest SHA-256, then renamed,
/// so a half-finished download is never used. Unchanged files are skipped.
class PackageService {
  static Future<String> rootDir() async =>
      p.join((await getApplicationDocumentsDirectory()).path, 'package');

  static Future<LocalPackage?> loadLocal() async {
    final root = await rootDir();
    final f = File(p.join(root, 'manifest.json'));
    if (!f.existsSync()) return null;
    try {
      return LocalPackage(root, Map<String, dynamic>.from(jsonDecode(await f.readAsString()) as Map));
    } catch (_) {
      return null;
    }
  }

  static Future<LocalPackage> download(
    String baseUrl,
    Map<String, dynamic> manifest, {
    void Function(int doneBytes, int totalBytes, String path)? onProgress,
    http.Client? client,
  }) async {
    final c = client ?? http.Client();
    final root = await rootDir();
    final old = await loadLocal();
    final oldSha = {for (final f in old?.files ?? const <Map<String, dynamic>>[]) f['path']: f['sha256']};
    final pkg = LocalPackage(root, manifest);
    final total = pkg.totalBytes;
    var done = 0;
    for (final f in pkg.files) {
      final rel = f['path'] as String;
      final size = (f['bytes'] as num).toInt();
      final target = File(pkg.localPath(rel));
      if (oldSha[rel] == f['sha256'] && target.existsSync() && target.lengthSync() == size) {
        done += size;
        onProgress?.call(done, total, rel);
        continue;
      }
      await target.parent.create(recursive: true);
      final part = File('${target.path}.part');
      final resp = await c.send(http.Request('GET', Uri.parse('$baseUrl/package/file?path=${Uri.encodeQueryComponent(rel)}')));
      if (resp.statusCode != 200) {
        throw PackageError('HTTP ${resp.statusCode} for $rel');
      }
      final sink = part.openWrite();
      try {
        await for (final chunk in resp.stream) {
          sink.add(chunk);
          done += chunk.length;
          onProgress?.call(done, total, rel);
        }
      } finally {
        await sink.close();
      }
      final digest = (await sha256.bind(part.openRead()).first).toString();
      if (digest != f['sha256']) {
        await part.delete();
        throw PackageError('Checksum mismatch for $rel - download it again');
      }
      if (target.existsSync()) await target.delete();
      await part.rename(target.path);
    }
    await File(p.join(root, 'manifest.json')).writeAsString(jsonEncode(manifest));
    return pkg;
  }
}
