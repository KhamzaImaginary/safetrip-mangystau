import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

/// SOS delivery over Telegram (temporary channel: needs some internet).
///
/// Two modes, same message:
///  * [TelegramRelayTransport]  - POSTs {text, details, lat, lon, accuracy_m} to a relay that
///    holds the bot token: `safetrip serve` (POST /sos/telegram) or relay/telegram-relay-worker.js.
///    Recommended: the token never ships inside the app.
///  * [TelegramDirectTransport] - the app calls api.telegram.org itself with a bot token.
///    Quick for a demo, but anyone with the APK can extract the token. Use a throwaway bot.
///
/// Bot API methods: sendMessage(chat_id, text), sendLocation(chat_id, latitude, longitude,
/// horizontal_accuracy 0-1500 m). Same message format as core/safetrip/telegram.py.
class SosDelivery {
  SosDelivery.sent({required this.mode, this.messageId, this.locationSent = false})
      : ok = true,
        error = null;
  SosDelivery.failed(this.mode, this.error)
      : ok = false,
        messageId = null,
        locationSent = false;

  final bool ok;
  final String mode;
  final int? messageId;
  final bool locationSent;
  final String? error;
}

abstract class SosTransport {
  String get mode;

  /// Never throws: failures come back as [SosDelivery.failed] so the SOS stays 'prepared'.
  Future<SosDelivery> send({
    required String text,
    Map<String, Object?> details = const {},
    double? lat,
    double? lon,
    double? accuracyM,
  });
}

const _timeout = Duration(seconds: 15);
const int telegramMaxText = 4096;

/// The 160-char SOS line first (identical to the SMS), then non-empty detail lines.
String telegramText(String text, Map<String, Object?> details) {
  final lines = [text.trim()];
  details.forEach((k, v) {
    if (v != null && '$v'.isNotEmpty) lines.add('$k: $v');
  });
  final out = lines.join('\n');
  return out.length > telegramMaxText ? out.substring(0, telegramMaxText) : out;
}

bool _validCoords(double? lat, double? lon) =>
    lat != null && lon != null && lat.abs() <= 90 && lon.abs() <= 180;

class TelegramDirectTransport implements SosTransport {
  TelegramDirectTransport({required this.token, required this.chatId, http.Client? client})
      : _client = client ?? http.Client();

  final String token;
  final String chatId;
  final http.Client _client;

  @override
  String get mode => 'direct';

  Future<Map<String, dynamic>> _call(String method, Map<String, Object?> body) async {
    final r = await _client
        .post(Uri.parse('https://api.telegram.org/bot$token/$method'),
            headers: {'Content-Type': 'application/json'}, body: jsonEncode(body))
        .timeout(_timeout);
    final decoded = jsonDecode(utf8.decode(r.bodyBytes));
    if (decoded is! Map || decoded['ok'] != true) {
      throw StateError('$method failed: ${decoded is Map ? decoded['description'] : decoded}');
    }
    return Map<String, dynamic>.from(decoded);
  }

  @override
  Future<SosDelivery> send({
    required String text,
    Map<String, Object?> details = const {},
    double? lat,
    double? lon,
    double? accuracyM,
  }) async {
    if (text.trim().isEmpty) return SosDelivery.failed(mode, 'empty SOS text');
    if (token.isEmpty || chatId.isEmpty) return SosDelivery.failed(mode, 'bot token or chat id not set');
    int? messageId;
    try {
      final r = await _call('sendMessage', {'chat_id': chatId, 'text': telegramText(text, details)});
      messageId = ((r['result'] as Map?)?['message_id'] as num?)?.toInt();
    } catch (e) {
      return SosDelivery.failed(mode, _short(e));
    }
    var locationSent = false;
    if (_validCoords(lat, lon)) {
      try {
        await _call('sendLocation', {
          'chat_id': chatId,
          'latitude': lat,
          'longitude': lon,
          if (accuracyM != null) 'horizontal_accuracy': accuracyM.clamp(0, 1500).toDouble(),
        });
        locationSent = true;
      } catch (_) {
        // The text (with coordinates) already arrived; the map pin is a bonus.
      }
    }
    return SosDelivery.sent(mode: mode, messageId: messageId, locationSent: locationSent);
  }
}

class TelegramRelayTransport implements SosTransport {
  TelegramRelayTransport({required this.url, this.secret, http.Client? client}) : _client = client ?? http.Client();

  final String url;
  final String? secret;
  final http.Client _client;

  @override
  String get mode => 'relay';

  @override
  Future<SosDelivery> send({
    required String text,
    Map<String, Object?> details = const {},
    double? lat,
    double? lon,
    double? accuracyM,
  }) async {
    if (text.trim().isEmpty) return SosDelivery.failed(mode, 'empty SOS text');
    try {
      final r = await _client
          .post(Uri.parse(url),
              headers: {
                'Content-Type': 'application/json',
                if (secret != null && secret!.isNotEmpty) 'X-SafeTrip-Secret': secret!,
              },
              body: jsonEncode({'text': text, 'details': details, 'lat': lat, 'lon': lon, 'accuracy_m': accuracyM}))
          .timeout(_timeout);
      final decoded = jsonDecode(utf8.decode(r.bodyBytes));
      if (decoded is Map && decoded['ok'] == true) {
        return SosDelivery.sent(
          mode: mode,
          messageId: (decoded['message_id'] as num?)?.toInt(),
          locationSent: decoded['location_sent'] == true,
        );
      }
      return SosDelivery.failed(mode, 'relay refused (HTTP ${r.statusCode}): ${decoded is Map ? decoded['error'] : decoded}');
    } catch (e) {
      return SosDelivery.failed(mode, _short(e));
    }
  }
}

String _short(Object e) {
  final s = '$e';
  return s.length > 200 ? '${s.substring(0, 200)}...' : s;
}
