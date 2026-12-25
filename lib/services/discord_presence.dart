import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';

import 'app_settings.dart';
import 'crash_log.dart';
import 'player_service.dart';

/// Discord Rich Presence через локальный IPC клиента Discord.
/// В профиле: «Слушает <название вашего приложения Discord>», ниже — трек
/// (details) и станция (state). Имя после «Слушает» берётся из названия
/// приложения, созданного на discord.com/developers, поэтому назовите его «Волна».
/// Работает на Linux и Windows; Discord должен быть запущен.
class DiscordPresence {
  DiscordPresence(this.settings, this.player) {
    settings.addListener(_changed);
    player.addListener(_changed);
    _changed();
  }

  final AppSettings settings;
  final PlayerService player;

  Socket? _sock; // Linux
  RandomAccessFile? _pipe; // Windows (только запись)
  String _connectedApp = '';
  String _lastSent = '';
  Timer? _debounce;
  Timer? _retry;
  DateTime? _since;
  String? _sinceKey;

  static bool get supported => Platform.isLinux || Platform.isWindows;

  bool get connected => _sock != null || _pipe != null;
  String status = '';

  void _changed() {
    if (!supported) return;
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 1200), _update);
  }

  Future<void> _update() async {
    final id = settings.discordAppId;
    if (!settings.discordEnabled || id.isEmpty) {
      await _disconnect();
      status = settings.discordEnabled ? 'Укажите Application ID' : '';
      return;
    }
    final s = player.current;
    final active = player.isActive && s != null;
    final payload = <String, dynamic>{};
    if (active) {
      final track = player.nowPlaying;
      final key = '${s.id}|$track';
      if (key != _sinceKey) {
        _sinceKey = key;
        _since = DateTime.now();
      }
      payload['details'] = _clip(track ?? s.name);
      payload['state'] = _clip(track != null ? s.name : 'В прямом эфире');
      payload['type'] = 2; // «Слушает»
      payload['timestamps'] = {
        'start': _since!.millisecondsSinceEpoch ~/ 1000,
      };
      payload['assets'] = assets(
        cover: player.coverUrl,
        logo: s.favicon,
        station: s.name,
      );
    }
    final body = active ? jsonEncode(payload) : 'null';
    if (body == _lastSent && connected && _connectedApp == id) return;
    try {
      if (!connected || _connectedApp != id) {
        await _disconnect();
        await _connect(id);
      }
      _send(1, {
        'cmd': 'SET_ACTIVITY',
        'args': {'pid': pid, 'activity': active ? payload : null},
        'nonce': DateTime.now().microsecondsSinceEpoch.toString(),
      });
      _lastSent = body;
      status = active ? 'Показывается в Discord' : 'Подключено';
    } catch (e) {
      status = 'Discord не найден (запущен ли он?)';
      await _disconnect();
      _retry?.cancel();
      _retry = Timer(const Duration(seconds: 30), _changed);
      CrashLog.write('Discord: $e');
    }
  }

  /// Картинки статуса. Discord сам скачивает их по ссылке, поэтому годятся
  /// только адреса из интернета (не файлы с диска).
  ///
  /// Обложка трека — большая, логотип станции — значком в углу. Нет обложки:
  /// логотип большой. Нет ничего: картинка `logo` из приложения Discord.
  @visibleForTesting
  static Map<String, String> assets({
    String? cover,
    required String logo,
    required String station,
  }) {
    final big = _imageUrl(cover);
    final small = _imageUrl(logo);
    return {
      'large_image': big ?? small ?? 'logo',
      if (big != null && small != null) ...{
        'small_image': small,
        'small_text': _clip(station),
      },
    };
  }

  static String? _imageUrl(String? url) {
    final u = Uri.tryParse(url ?? '');
    if (u == null || u.host.isEmpty) return null;
    if (u.scheme != 'http' && u.scheme != 'https') return null;
    // Discord принимает до 256 символов, SVG не показывает
    if (url!.length > 256 || u.path.toLowerCase().endsWith('.svg')) return null;
    return url;
  }

  static String _clip(String s) {
    final t = s.trim();
    // Discord требует от 2 до 128 символов
    final u = t.length < 2 ? '$t ' : t;
    return u.length > 128 ? u.substring(0, 128) : u;
  }

  Future<void> _connect(String appId) async {
    if (Platform.isWindows) {
      for (var i = 0; i < 10; i++) {
        try {
          // именно \\?\ : путь вида \\.\pipe Dart превращает в сетевой и не находит
          _pipe = File('\\\\?\\pipe\\discord-ipc-$i').openSync(mode: FileMode.append);
          break;
        } catch (_) {}
      }
      if (_pipe == null) throw 'pipe не найден';
    } else {
      final env = Platform.environment;
      final bases = <String>{
        if (env['XDG_RUNTIME_DIR'] != null) env['XDG_RUNTIME_DIR']!,
        if (env['XDG_RUNTIME_DIR'] != null)
          '${env['XDG_RUNTIME_DIR']}/app/com.discordapp.Discord',
        if (env['XDG_RUNTIME_DIR'] != null)
          '${env['XDG_RUNTIME_DIR']}/snap.discord',
        env['TMPDIR'] ?? '/tmp',
        '/tmp',
      };
      Object? last;
      outer:
      for (final b in bases) {
        for (var i = 0; i < 10; i++) {
          final path = '$b/discord-ipc-$i';
          if (!File(path).existsSync()) continue;
          try {
            final sock = await Socket.connect(
              InternetAddress(path, type: InternetAddressType.unix),
              0,
              timeout: const Duration(seconds: 2),
            );
            _sock = sock;
            sock.listen((_) {}, onError: (_) => _drop(sock), onDone: () => _drop(sock));
            break outer;
          } catch (e) {
            last = e;
          }
        }
      }
      if (_sock == null) throw last ?? 'сокет не найден';
    }
    _connectedApp = appId;
    _send(0, {'v': 1, 'client_id': appId});
    await Future<void>.delayed(const Duration(milliseconds: 400));
  }

  void _drop(Socket old) {
    if (!identical(_sock, old)) return; // закрылось прежнее соединение
    _sock = null;
    _lastSent = '';
    _connectedApp = '';
    if (settings.discordEnabled) {
      _retry?.cancel();
      _retry = Timer(const Duration(seconds: 15), _changed);
    }
  }

  void _send(int op, Map<String, dynamic> data) {
    final json = utf8.encode(jsonEncode(data));
    final b = ByteData(8 + json.length);
    b.setInt32(0, op, Endian.little);
    b.setInt32(4, json.length, Endian.little);
    final out = Uint8List.view(b.buffer)..setRange(8, 8 + json.length, json);
    if (_sock != null) {
      _sock!.add(out);
    } else if (_pipe != null) {
      _pipe!.writeFromSync(out);
    }
  }

  Future<void> _disconnect() async {
    try {
      if (connected && _lastSent != 'null' && _lastSent.isNotEmpty) {
        _send(1, {
          'cmd': 'SET_ACTIVITY',
          'args': {'pid': pid, 'activity': null},
          'nonce': 'clear',
        });
      }
    } catch (_) {}
    try {
      await _sock?.close();
    } catch (_) {}
    try {
      _pipe?.closeSync();
    } catch (_) {}
    _sock = null;
    _pipe = null;
    _lastSent = '';
    _connectedApp = '';
  }

  Future<void> dispose() async {
    settings.removeListener(_changed);
    player.removeListener(_changed);
    _debounce?.cancel();
    _retry?.cancel();
    await _disconnect();
  }
}
