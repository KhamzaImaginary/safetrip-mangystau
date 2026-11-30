import 'dart:convert';

import 'package:flutter/services.dart' show rootBundle;
import 'package:path/path.dart' as p;
import 'package:sqflite/sqflite.dart';

import '../sos/sos_watchdog.dart';
import '../time_util.dart';

/// Local SQLite store using the SAME schema as the core
/// (schemas/sqlite/001_core.sql, copied to assets/schemas/ by `python tasks.py sync-schemas`).
/// Every statement is CREATE ... IF NOT EXISTS, so it is re-applied on each open:
/// tables added later (e.g. app_kv) appear in existing installs too.
class LocalStore {
  Database? _db;

  Future<void> open() async {
    final schema = _statements(await rootBundle.loadString('assets/schemas/001_core.sql'));
    _db = await openDatabase(
      p.join(await getDatabasesPath(), 'safetrip.db'),
      version: 1,
      onOpen: (db) async {
        for (final stmt in schema) {
          await db.execute(stmt);
        }
      },
    );
  }

  /// Strips `--` comments, then splits on ';'.
  static List<String> _statements(String sql) {
    final noComments = sql.split('\n').map((l) {
      final i = l.indexOf('--');
      return i >= 0 ? l.substring(0, i) : l;
    }).join('\n');
    return noComments.split(';').map((s) => s.trim()).where((s) => s.isNotEmpty).toList();
  }

  Future<void> saveTrip(Map<String, dynamic> trip) async {
    await _db?.insert('trips',
        {'trip_id': trip['trip_id'], 'record_json': jsonEncode(trip), 'updated_at': isoAktau(nowAktau())},
        conflictAlgorithm: ConflictAlgorithm.replace);
  }

  Future<void> saveAssessment(Map<String, dynamic> result) async {
    await _db?.insert('assessments', {
      'trip_id': result['trip_id'], 'created_at': isoAktau(nowAktau()),
      'risk': result['risk'], 'result_json': jsonEncode(result),
    });
  }

  Future<SosState?> loadSos() async {
    final rows = await _db?.query('sos_state', where: 'id = 1') ?? const [];
    if (rows.isEmpty) return null;
    return SosState.fromJson(Map<String, dynamic>.from(rows.first));
  }

  Future<void> saveSos(SosState s) async {
    await _db?.insert('sos_state', {
      'id': 1, 'state': s.state, 'trip_id': s.tripId, 'return_by': s.returnBy, 'text': s.text,
      'reason': s.reason, 'updated_at': s.updatedAt ?? isoAktau(nowAktau()),
    }, conflictAlgorithm: ConflictAlgorithm.replace);
  }

  /// JSON value from app_kv, or null.
  Future<dynamic> getJson(String key) async {
    final rows = await _db?.query('app_kv', where: 'key = ?', whereArgs: [key]) ?? const [];
    if (rows.isEmpty) return null;
    try {
      return jsonDecode(rows.first['value'] as String);
    } catch (_) {
      return null;
    }
  }

  Future<void> putJson(String key, Object? value) async {
    if (value == null) {
      await _db?.delete('app_kv', where: 'key = ?', whereArgs: [key]);
      return;
    }
    await _db?.insert('app_kv', {'key': key, 'value': jsonEncode(value)},
        conflictAlgorithm: ConflictAlgorithm.replace);
  }
}
