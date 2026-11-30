import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:safetrip/map/map_data.dart';
import 'package:safetrip/net/online_probe.dart';
import 'package:safetrip/settings/app_settings.dart';
import 'package:safetrip/sos/telegram_transport.dart';

void main() {
  const sos = 'SOS ~43.6000N 51.9100E | 2ppl 1car 4WD | water 6L';

  test('direct mode: sendMessage then sendLocation, same format as the Python core', () async {
    final calls = <(String, Map)>[];
    final client = MockClient((req) async {
      calls.add((req.url.path, jsonDecode(req.body) as Map));
      return http.Response(jsonEncode({'ok': true, 'result': {'message_id': 42}}), 200);
    });
    final t = TelegramDirectTransport(token: '123:ABC', chatId: '-100500', client: client);
    final r = await t.send(text: sos, details: {'trip': 'T-001', 'empty': null}, lat: 43.6, lon: 51.91, accuracyM: 5000);
    expect(r.ok, isTrue);
    expect(r.messageId, 42);
    expect(r.locationSent, isTrue);
    expect(calls[0].$1, '/bot123:ABC/sendMessage');
    expect(calls[0].$2['text'], '$sos\ntrip: T-001');
    expect(calls[1].$2['horizontal_accuracy'], 1500.0);
  });

  test('failure never throws and keeps the reason', () async {
    final client = MockClient((_) async => http.Response(jsonEncode({'ok': false, 'description': 'chat not found'}), 400));
    final r = await TelegramDirectTransport(token: 't', chatId: 'c', client: client).send(text: sos);
    expect(r.ok, isFalse);
    expect(r.error, contains('chat not found'));
  });

  test('relay mode posts the payload with the secret header', () async {
    late http.Request seen;
    final client = MockClient((req) async {
      seen = req;
      return http.Response(jsonEncode({'ok': true, 'message_id': 7, 'location_sent': true}), 200);
    });
    final s = AppSettings(tgMode: 'relay', tgSecret: 's3');
    final t = s.telegramTransport(engineUrl: 'http://10.0.2.2:8765', client: client)!;
    final r = await t.send(text: sos, lat: 43.6, lon: 51.91);
    expect(r.ok, isTrue);
    expect(seen.url.toString(), 'http://10.0.2.2:8765/sos/telegram');
    expect(seen.headers['X-SafeTrip-Secret'], 's3');
  });

  test('settings round-trip and off mode', () {
    final s = AppSettings(tgMode: 'direct', tgToken: 't', tgChatId: '1', useServerWatch: false, mapPath: '/x.mbtiles');
    final back = AppSettings.fromJson(s.toJson());
    expect(back.tgMode, 'direct');
    expect(back.useServerWatch, isFalse);
    expect(back.mapPath, '/x.mbtiles');
    expect(AppSettings(tgMode: 'off').telegramTransport(engineUrl: 'x'), isNull);
  });

  test('online needs two successes in a row', () {
    final t = OnlineTracker();
    final now = DateTime(2026);
    expect(t.record(true, now), isFalse);
    expect(t.record(true, now), isTrue);
    expect(t.record(false, now), isFalse);
    expect(t.online, isFalse);
  });

  test('map data parses roads and places', () {
    final roads = MapData.roadsFromGeoJson({
      'features': [
        {'geometry': {'type': 'LineString', 'coordinates': [[51.17, 43.65], [51.91, 43.60]]},
         'properties': {'kind': 'major', 'surface': 'asphalt'}}
      ]
    });
    expect(roads.single.points.first.latitude, 43.65);
    final places = MapData.placesFromJsonl(
        '{"id":"C","names":{"ru":["Пункт C"],"en":["Point C"]},"node":"C","coordinates":[52.28,43.56],"type":"settlement"}\n',
        'en');
    expect(places.single.name, 'Point C');
    expect(places.single.node, 'C');
  });
}
