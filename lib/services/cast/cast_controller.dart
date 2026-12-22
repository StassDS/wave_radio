import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import '../../models/station.dart';
import '../crash_log.dart';
import 'cast_discovery.dart';
import 'cast_session.dart';

/// Управляет подключением к Chromecast: поиск устройств, сессия, запуск потока.
class CastController extends ChangeNotifier {
  List<CastDevice> devices = [];
  bool scanning = false;
  CastDevice? device;
  String playerState = 'IDLE';
  String? idleReason;
  double? volume;

  CastSession? _session;

  bool get connected => device != null && (_session?.connected ?? false);

  Future<void> scan() async {
    if (scanning) return;
    scanning = true;
    notifyListeners();
    try {
      devices = await CastDiscovery.scan();
    } finally {
      scanning = false;
      notifyListeners();
    }
  }

  Future<void> connect(CastDevice d) async {
    await disconnect();
    final s = CastSession(d.host, d.port);
    s.onMediaState = (state, reason) {
      playerState = state;
      idleReason = reason;
      notifyListeners();
    };
    s.onVolume = (v) {
      volume = v;
      notifyListeners();
    };
    s.onClosed = () {
      if (identical(_session, s)) {
        _session = null;
        device = null;
        playerState = 'IDLE';
        notifyListeners();
      }
    };
    await s.connect();
    _session = s;
    device = d;
    playerState = 'IDLE';
    idleReason = null;
    notifyListeners();
  }

  /// Запускает поток станции на устройстве.
  Future<void> load(Station s, {String? title, String? coverUrl}) async {
    final session = _session;
    if (session == null) throw StateError('нет подключения к устройству');
    final url = await _resolveUrl(s.url);
    playerState = 'BUFFERING';
    notifyListeners();
    await session.load(
      url: url,
      contentType: _contentType(s, url),
      title: title ?? s.name,
      artist: title == null ? null : s.name,
      imageUrl: coverUrl ?? (s.favicon.startsWith('http') ? s.favicon : null),
    );
  }

  void stopMedia() => _session?.stopMedia();

  void setVolume(double level) => _session?.setVolume(level);

  Future<void> disconnect({bool stopApp = false}) async {
    final s = _session;
    _session = null;
    device = null;
    playerState = 'IDLE';
    if (s != null) await s.disconnect(stopApplication: stopApp);
    notifyListeners();
  }

  /// Chromecast не понимает плейлисты .pls и .m3u — достаём из них адрес потока.
  static Future<String> _resolveUrl(String url) async {
    final lower = url.toLowerCase().split('?').first;
    if (!(lower.endsWith('.pls') || lower.endsWith('.m3u'))) return url;
    try {
      final r = await http.get(Uri.parse(url)).timeout(const Duration(seconds: 8));
      for (final raw in r.body.split(RegExp(r'\r?\n'))) {
        var line = raw.trim();
        if (line.toLowerCase().startsWith('file') && line.contains('=')) {
          line = line.substring(line.indexOf('=') + 1).trim();
        }
        if (line.startsWith('http://') || line.startsWith('https://')) return line;
      }
    } catch (e) {
      CrashLog.write('cast: плейлист $url не разобран: $e');
    }
    return url;
  }

  static String _contentType(Station s, String url) {
    final u = url.toLowerCase().split('?').first;
    if (u.endsWith('.m3u8')) return 'application/x-mpegURL';
    switch (s.codec.toLowerCase()) {
      case 'aac':
      case 'aac+':
        return 'audio/aac';
      case 'ogg':
      case 'vorbis':
      case 'opus':
        return 'audio/ogg';
      case 'flac':
        return 'audio/flac';
    }
    if (u.endsWith('.aac')) return 'audio/aac';
    if (u.endsWith('.ogg') || u.endsWith('.opus')) return 'audio/ogg';
    return 'audio/mpeg';
  }

  @override
  void dispose() {
    _session?.disconnect();
    super.dispose();
  }
}
