import 'package:http/http.dart' as http;

import '../sos/telegram_transport.dart';

/// User-editable settings, persisted as one JSON value (LocalStore, table app_settings).
///
/// Build-time defaults can be passed without touching the code:
///   flutter run --dart-define=TG_RELAY=https://... --dart-define=TG_SECRET=...
///   flutter run --dart-define=TG_TOKEN=123:ABC --dart-define=TG_CHAT=-100123   (direct mode)
class AppSettings {
  AppSettings({
    this.tgMode = 'off',
    this.tgRelayUrl = '',
    this.tgSecret = '',
    this.tgToken = '',
    this.tgChatId = '',
    this.autoSendTelegram = false,
    this.autoDisarmOnline = false,
    this.mapPath = '',
    this.useServerWatch = true,
    this.watchUrl = '',
    this.engineMode = 'embedded',
    this.onlineRouterUrl = '',
    this.preferOnlineRouting = false,
    this.contentUrl = '',
    this.serverUrl = '',
  });

  /// Optional SafeTrip server (`python tasks.py serve --lan`, or a hosted one). The app does
  /// every calculation itself; the server only adds typed questions to Guide AI, data updates
  /// and the server-side SOS watch. Empty = fully standalone.
  String serverUrl;
  static const envServerUrl = String.fromEnvironment('SERVER_URL');

  /// The server to use ('' = none).
  String get server => serverUrl.trim().isNotEmpty ? serverUrl.trim().replaceAll(RegExp(r'/+$'), '') : envServerUrl;

  /// Kept only so settings saved by older versions still load (the engine is always on the phone now).
  String engineMode;

  /// Optional OSRM-compatible router (self-hosted OSRM, or a public server whose usage policy
  /// allows your use). Empty = offline router only.
  String onlineRouterUrl;
  bool preferOnlineRouting;

  /// Where the sacred-site etiquette pack is downloaded from. Empty = build-time default
  /// (--dart-define=CONTENT_URL=..., set automatically by the GitHub Actions build) or the
  /// remote engine's /content/sacred_rules.
  String contentUrl;

  /// off | relay | direct
  String tgMode;

  /// Empty in relay mode = use the local engine: <engine address>/sos/telegram.
  String tgRelayUrl;
  String tgSecret;
  String tgToken;
  String tgChatId;

  /// Send to Telegram by itself when the control time passes (retries until delivered).
  bool autoSendTelegram;

  /// Treat "internet reachable" (2 probes in a row) as being back online: disarms the
  /// dead-man's switch before the control time. Off by default so testing at a desk
  /// does not cancel every armed timer immediately.
  bool autoDisarmOnline;

  /// Raster MBTiles file for the offline map. Empty = first *.mbtiles in the downloaded package.
  String mapPath;

  /// Also register the control time with the server (POST /sos/watch), which sends the SOS to
  /// Telegram by itself if the phone does not check in - works even when the phone has no signal.
  bool useServerWatch;

  /// Server for the watch. Empty = the engine address. Must stay online during the trip.
  String watchUrl;

  static const _envRelay = String.fromEnvironment('TG_RELAY');
  static const _envSecret = String.fromEnvironment('TG_SECRET');
  static const _envToken = String.fromEnvironment('TG_TOKEN');
  static const _envChat = String.fromEnvironment('TG_CHAT');
  static const envContentUrl = String.fromEnvironment('CONTENT_URL');

  /// URL of the sacred-site etiquette pack, or '' when none is known.
  String contentSource({required String remoteEngineUrl}) {
    if (contentUrl.trim().isNotEmpty) return contentUrl.trim();
    if (envContentUrl.isNotEmpty) return envContentUrl;
    if (remoteEngineUrl.isNotEmpty) return '$remoteEngineUrl/content/sacred_rules';
    return '';
  }

  factory AppSettings.defaults() => AppSettings(
        tgMode: _envRelay.isNotEmpty ? 'relay' : (_envToken.isNotEmpty && _envChat.isNotEmpty ? 'direct' : 'off'),
        tgRelayUrl: _envRelay,
        tgSecret: _envSecret,
        tgToken: _envToken,
        tgChatId: _envChat,
      );

  Map<String, dynamic> toJson() => {
        'tg_mode': tgMode, 'tg_relay_url': tgRelayUrl, 'tg_secret': tgSecret, 'tg_token': tgToken,
        'tg_chat_id': tgChatId, 'auto_send_telegram': autoSendTelegram,
        'auto_disarm_online': autoDisarmOnline, 'map_path': mapPath,
        'use_server_watch': useServerWatch, 'watch_url': watchUrl,
        'engine_mode': engineMode, 'online_router_url': onlineRouterUrl,
        'prefer_online_routing': preferOnlineRouting, 'content_url': contentUrl,
        'server_url': serverUrl,
      };

  factory AppSettings.fromJson(Map<String, dynamic> j) {
    final d = AppSettings.defaults();
    String s(String k, String dflt) => (j[k] as String?) ?? dflt;
    return AppSettings(
      tgMode: s('tg_mode', d.tgMode),
      tgRelayUrl: s('tg_relay_url', d.tgRelayUrl),
      tgSecret: s('tg_secret', d.tgSecret),
      tgToken: s('tg_token', d.tgToken),
      tgChatId: s('tg_chat_id', d.tgChatId),
      autoSendTelegram: (j['auto_send_telegram'] as bool?) ?? false,
      autoDisarmOnline: (j['auto_disarm_online'] as bool?) ?? false,
      mapPath: s('map_path', ''),
      useServerWatch: (j['use_server_watch'] as bool?) ?? true,
      watchUrl: s('watch_url', ''),
      engineMode: s('engine_mode', 'embedded'),
      onlineRouterUrl: s('online_router_url', ''),
      preferOnlineRouting: (j['prefer_online_routing'] as bool?) ?? false,
      contentUrl: s('content_url', ''),
      serverUrl: s('server_url', ''),
    );
  }

  /// Null when Telegram is off or incomplete.
  SosTransport? telegramTransport({required String engineUrl, http.Client? client}) {
    switch (tgMode) {
      case 'relay':
        // Empty relay URL = the engine's /sos/telegram - only useful for a remote (laptop/server)
        // engine that holds the bot token; the engine inside the phone has no token.
        if (tgRelayUrl.trim().isEmpty && engineUrl.isEmpty) return null;
        final url = tgRelayUrl.trim().isNotEmpty ? tgRelayUrl.trim() : '$engineUrl/sos/telegram';
        return TelegramRelayTransport(url: url, secret: tgSecret.trim(), client: client);
      case 'direct':
        if (tgToken.trim().isEmpty || tgChatId.trim().isEmpty) return null;
        return TelegramDirectTransport(token: tgToken.trim(), chatId: tgChatId.trim(), client: client);
      default:
        return null;
    }
  }

  /// Where the internet probe goes: the relay itself if it is on the internet, else Telegram.
  Uri probeTarget() {
    final relay = Uri.tryParse(tgRelayUrl.trim());
    if (tgMode == 'relay' && relay != null && relay.scheme == 'https') return relay.replace(path: '/', query: '');
    return Uri.parse('https://api.telegram.org/');
  }
}
