import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/foundation.dart';

import '../../models/recording.dart';
import '../../models/station.dart';
import '../../theme/theme_manager.dart';
import '../app_settings.dart';
import '../crash_log.dart';
import '../favorites_store.dart';
import '../player_service.dart';
import '../recordings_store.dart';
import 'devices.dart';
import 'lan_discovery.dart';
import 'protocol.dart';

/// Связь с привязанным устройством (WebSocket) и его последний статус.
class RemoteLink {
  RemoteLink(this.deviceId);

  final String deviceId;
  WebSocket? ws;
  bool connecting = false;
  DateTime lastTry = DateTime.fromMillisecondsSinceEpoch(0);
  String? error;
  Map<String, dynamic> status = const {};

  bool get online => ws != null;
}

/// Всё, что связывает устройства между собой: сервер, привязка по коду,
/// синхронизация избранного/тем/записей и пульт управления воспроизведением.
class DeviceManager extends ChangeNotifier {
  DeviceManager({
    required this.registry,
    required this.settings,
    required this.favorites,
    required this.themes,
    required this.recordings,
    required this.player,
  }) {
    discovery = LanDiscovery(
      selfId: registry.myId,
      selfName: () => registry.myName,
      selfPort: () => port,
    );
    discovery.addListener(notifyListeners);
    favorites.onLocalChange = _localChanged;
    themes.onLocalChange = _localChanged;
    recordings.onLocalChange = _localChanged;
    player.addListener(_onPlayerChanged);
  }

  final DeviceRegistry registry;
  final AppSettings settings;
  final FavoritesStore favorites;
  final ThemeManager themes;
  final RecordingsStore recordings;
  final PlayerService player;
  late final LanDiscovery discovery;

  HttpServer? _server;
  int port = 0;
  Timer? _tick;
  Timer? _syncDebounce;
  Timer? _statusDebounce;

  final Map<String, RemoteLink> links = {};
  final List<(String, WebSocket)> _clients = []; // кто управляет этим устройством
  final Map<String, int> _seenSigs = {}; // подпись → когда получена
  final Map<String, bool> syncing = {};
  final Map<String, String> lastSyncMessage = {};

  // привязка
  String? pairingCode;
  DateTime? _pairingExpires;
  int _pairFails = 0;

  bool get started => _server != null;

  // ------------------------------------------------------------------
  // Запуск
  // ------------------------------------------------------------------

  Future<void> start() async {
    if (_server != null) return;
    try {
      try {
        _server = await HttpServer.bind(InternetAddress.anyIPv4, kSyncPort, shared: false);
      } on SocketException {
        _server = await HttpServer.bind(InternetAddress.anyIPv4, 0);
      }
      port = _server!.port;
      _server!.listen(
        (r) => _handle(r).catchError((Object e, StackTrace st) {
          CrashLog.error(e, st, where: 'sync server');
        }),
      );
      CrashLog.write('устройства: сервер на порту $port');
    } catch (e, st) {
      CrashLog.error(e, st, where: 'DeviceManager.start');
      return;
    }
    await discovery.start();
    _tick = Timer.periodic(const Duration(seconds: 6), (_) => _maintain());
    _maintain();
    notifyListeners();
  }

  /// Раз в несколько секунд: обновляем адреса по маячкам и (пере)подключаемся
  /// к привязанным устройствам.
  void _maintain() {
    final now = DateTime.now();
    for (final d in registry.paired) {
      final f = discovery.found[d.id];
      if (f != null && now.difference(f.seen) < const Duration(seconds: 15)) {
        registry.touch(d, host: f.host, port: f.port, name: f.name);
      }
      final link = links.putIfAbsent(d.id, () => RemoteLink(d.id));
      if (link.online || link.connecting || d.host.isEmpty) continue;
      if (now.difference(link.lastTry) < const Duration(seconds: 12)) continue;
      _connect(d);
    }
    if (_pairingExpires != null && now.isAfter(_pairingExpires!)) stopPairing();
  }

  // ------------------------------------------------------------------
  // Привязка
  // ------------------------------------------------------------------

  String startPairing() {
    pairingCode = randomCode(8);
    _pairingExpires = DateTime.now().add(const Duration(minutes: 5));
    _pairFails = 0;
    notifyListeners();
    return pairingCode!;
  }

  void stopPairing() {
    pairingCode = null;
    _pairingExpires = null;
    notifyListeners();
  }

  /// Привязка к устройству, показывающему код. Возвращает текст ошибки или null.
  Future<String?> pairWith(String host, int port, String code) async {
    final nonceC = randomHex(16);
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 6);
    try {
      final req = await client.postUrl(Uri.parse('http://$host:$port/pair'));
      req.headers.contentType = ContentType.json;
      req.add(utf8.encode(jsonEncode({
        'id': registry.myId,
        'name': registry.myName,
        'platform': platformName(),
        'port': this.port,
        'nonceC': nonceC,
        'proofC': pairProofClient(code, registry.myId, nonceC),
      })));
      final resp = await req.close().timeout(const Duration(seconds: 10));
      final text = await utf8.decodeStream(resp);
      if (resp.statusCode == 403) return 'Неверный код или время кода истекло';
      if (resp.statusCode != 200) return 'Ошибка привязки (${resp.statusCode})';
      final j = jsonDecode(text) as Map<String, dynamic>;
      final sid = (j['id'] ?? '').toString();
      final nonceS = (j['nonceS'] ?? '').toString();
      final proofS = (j['proofS'] ?? '').toString();
      if (!constantTimeEquals(proofS, pairProofServer(code, sid, nonceC, nonceS))) {
        return 'Устройство не подтвердило код';
      }
      registry.upsert(PairedDevice(
        id: sid,
        name: (j['name'] ?? '').toString(),
        platform: (j['platform'] ?? '').toString(),
        secret: pairSecret(code, registry.myId, sid, nonceC, nonceS),
        host: host,
        port: port,
      ));
      _maintain();
      return null;
    } on TimeoutException {
      return 'Устройство не отвечает';
    } on SocketException catch (e) {
      return 'Нет соединения: ${e.message}';
    } catch (e) {
      return 'Ошибка: $e';
    } finally {
      client.close(force: true);
    }
  }

  Future<void> unpair(String id) async {
    final d = registry.byId(id);
    if (d != null && (links[id]?.online ?? false)) {
      try {
        await _request(d, 'POST', '/unpair', json: {});
      } catch (_) {}
    }
    _dropLink(id);
    links.remove(id);
    registry.remove(id);
    notifyListeners();
  }

  // ------------------------------------------------------------------
  // Сервер
  // ------------------------------------------------------------------

  Future<List<int>> _readBody(HttpRequest req) async {
    final out = BytesBuilder();
    await for (final chunk in req) {
      out.add(chunk);
      if (out.length > 8 * 1024 * 1024) throw const HttpException('слишком большой запрос');
    }
    return out.takeBytes();
  }

  Future<void> _reply(HttpRequest req, int code, [String text = '']) async {
    req.response.statusCode = code;
    req.response.write(text);
    await req.response.close();
  }

  Future<void> _handle(HttpRequest req) async {
    final path = req.uri.path;
    if (req.method == 'POST' && path == '/pair') return _handlePair(req);

    // у WebSocket-запроса тела нет; его нельзя «прочитать» перед апгрейдом
    final body = path == '/ws' ? const <int>[] : await _readBody(req);
    final reqSig = req.headers.value('x-wave-sig') ?? '';
    final dev = _authenticate(req, body, reqSig);
    if (dev == null) return _reply(req, 401, 'unauthorized');

    registry.touch(dev, host: req.connectionInfo?.remoteAddress.address);

    if (path == '/ws') return _handleWs(req, dev);

    Future<void> json(Object obj) async {
      final bytes = utf8.encode(jsonEncode(obj));
      req.response.headers.contentType = ContentType.json;
      req.response.headers.set('x-wave-sig', signResponse(dev.secret, reqSig, bytes));
      req.response.add(bytes);
      await req.response.close();
    }

    switch ((req.method, path)) {
      case ('GET', '/state'):
        return json(await _buildState());
      case ('POST', '/favorites'):
        if (settings.syncFavorites) {
          final data = jsonDecode(utf8.decode(body));
          if (data is Map) favorites.mergeRemote(Map<String, dynamic>.from(data));
        }
        return json({'ok': true});
      case ('POST', '/pull'):
        if (settings.syncAuto) unawaited(syncWith(dev.id, reverse: false));
        return json({'ok': true});
      case ('POST', '/cmd'):
        final data = jsonDecode(utf8.decode(body));
        if (data is Map) await _exec(Map<String, dynamic>.from(data));
        return json({'ok': true});
      case ('POST', '/unpair'):
        await json({'ok': true});
        _dropLink(dev.id);
        links.remove(dev.id);
        registry.remove(dev.id);
        notifyListeners();
        return;
    }

    if (req.method == 'GET' && path.startsWith('/theme/') && settings.syncThemes) {
      final bytes = await themes.readThemeFile(Uri.decodeComponent(path.substring(7)));
      if (bytes == null) return _reply(req, 404);
      req.response.add(bytes);
      return req.response.close();
    }
    if (req.method == 'GET' && settings.syncRecordings) {
      if (path.startsWith('/rec/')) {
        return _serveFile(req, recordings.byId(path.substring(5))?.path);
      }
      if (path.startsWith('/cover/')) {
        return _serveFile(req, recordings.byId(path.substring(7))?.coverPath);
      }
    }
    return _reply(req, 404);
  }

  Future<void> _serveFile(HttpRequest req, String? path) async {
    if (path == null || path.isEmpty) return _reply(req, 404);
    final f = File(path);
    if (!await f.exists()) return _reply(req, 404);
    req.response.headers.contentLength = await f.length();
    await req.response.addStream(f.openRead());
    await req.response.close();
  }

  PairedDevice? _authenticate(HttpRequest req, List<int> body, String sig) {
    final id = req.headers.value('x-wave-id') ?? '';
    final ts = int.tryParse(req.headers.value('x-wave-ts') ?? '') ?? 0;
    final dev = registry.byId(id);
    if (dev == null || sig.isEmpty) return null;
    final now = DateTime.now().millisecondsSinceEpoch;
    if ((now - ts).abs() > 120000) return null;
    final expect = signRequest(
      secret: dev.secret,
      method: req.method,
      path: req.uri.path,
      ts: ts,
      body: body,
    );
    if (!constantTimeEquals(expect, sig)) return null;
    if (_seenSigs.containsKey(sig)) return null; // повтор того же запроса
    _seenSigs[sig] = now;
    // старые подписи можно забыть: их уже отсекает проверка времени выше
    if (_seenSigs.length > 500) {
      _seenSigs.removeWhere((_, t) => now - t > 300000);
    }
    return dev;
  }

  Future<void> _handlePair(HttpRequest req) async {
    try {
      final code = pairingCode;
      final expires = _pairingExpires;
      if (code == null || expires == null || DateTime.now().isAfter(expires)) {
        return await _reply(req, 403, 'no pairing');
      }
      final body = jsonDecode(utf8.decode(await _readBody(req))) as Map<String, dynamic>;
      final cid = (body['id'] ?? '').toString();
      final nonceC = (body['nonceC'] ?? '').toString();
      final proofC = (body['proofC'] ?? '').toString();
      if (cid.isEmpty ||
          !constantTimeEquals(proofC, pairProofClient(code, cid, nonceC))) {
        if (++_pairFails >= 5) stopPairing(); // защита от перебора кода
        return await _reply(req, 403, 'bad code');
      }
      final nonceS = randomHex(16);
      registry.upsert(PairedDevice(
        id: cid,
        name: (body['name'] ?? '').toString(),
        platform: (body['platform'] ?? '').toString(),
        secret: pairSecret(code, cid, registry.myId, nonceC, nonceS),
        host: req.connectionInfo?.remoteAddress.address ?? '',
        port: body['port'] is num ? (body['port'] as num).toInt() : kSyncPort,
      ));
      stopPairing();
      final out = utf8.encode(jsonEncode({
        'id': registry.myId,
        'name': registry.myName,
        'platform': platformName(),
        'nonceS': nonceS,
        'proofS': pairProofServer(code, registry.myId, nonceC, nonceS),
      }));
      req.response.headers.contentType = ContentType.json;
      req.response.add(out);
      await req.response.close();
      _maintain();
    } catch (e) {
      await _reply(req, 400, 'bad request');
    }
  }

  Future<void> _handleWs(HttpRequest req, PairedDevice dev) async {
    final ws = await WebSocketTransformer.upgrade(req);
    ws.pingInterval = const Duration(seconds: 10);
    final entry = (dev.id, ws);
    _clients.add(entry);
    ws.add(jsonEncode({'type': 'status', ...statusMap()}));
    ws.listen(
      (m) {
        try {
          final j = jsonDecode(m as String);
          if (j is Map && j['type'] == 'cmd') _exec(Map<String, dynamic>.from(j));
        } catch (_) {}
      },
      onDone: () => _clients.remove(entry),
      onError: (_) => _clients.remove(entry),
    );
    notifyListeners();
  }

  // ------------------------------------------------------------------
  // Статус и команды (пульт)
  // ------------------------------------------------------------------

  Map<String, dynamic> statusMap() {
    final s = player.current;
    final cover = player.coverUrl;
    return {
      'device': registry.myName,
      'station': (s != null && !player.isLocal) ? s.toJson() : null,
      'local': player.isLocal ? s?.name : null,
      'playing': player.isActive,
      'title': player.nowPlaying,
      'cover': (cover != null && cover.startsWith('http')) ? cover : null,
      'volume': player.volume,
      'text': player.statusText,
      'cast': player.castDeviceName,
    };
  }

  void _onPlayerChanged() {
    if (_clients.isEmpty) return;
    _statusDebounce?.cancel();
    _statusDebounce = Timer(const Duration(milliseconds: 400), () {
      final msg = jsonEncode({'type': 'status', ...statusMap()});
      for (final c in List.of(_clients)) {
        try {
          c.$2.add(msg);
        } catch (_) {
          _clients.remove(c);
        }
      }
    });
  }

  Future<void> _exec(Map<String, dynamic> m) async {
    try {
      switch ((m['cmd'] ?? '').toString()) {
        case 'toggle':
          await player.toggle();
        case 'play':
          final st = m['station'];
          if (st is Map) await player.play(Station.fromJson(Map<String, dynamic>.from(st)));
        case 'stop':
          await player.stop();
        case 'volume':
          final v = m['value'];
          if (v is num) await player.setVolume(v.toDouble());
      }
    } catch (e, st) {
      CrashLog.error(e, st, where: 'remote cmd');
    }
  }

  /// Команда другому устройству (пульт).
  bool sendCmd(String deviceId, Map<String, dynamic> cmd) {
    final ws = links[deviceId]?.ws;
    if (ws == null) return false;
    ws.add(jsonEncode({'type': 'cmd', ...cmd}));
    return true;
  }

  /// Передать текущую станцию на другое устройство и выключить здесь.
  Future<void> transferTo(String deviceId) async {
    final s = player.current;
    if (s == null || player.isLocal) return;
    if (!sendCmd(deviceId, {'cmd': 'play', 'station': s.toJson()})) return;
    await player.stop();
  }

  /// Забрать воспроизведение с другого устройства сюда.
  Future<void> takeOver(String deviceId) async {
    final st = links[deviceId]?.status['station'];
    if (st is! Map) return;
    final station = Station.fromJson(Map<String, dynamic>.from(st));
    sendCmd(deviceId, {'cmd': 'stop'});
    await player.play(station);
  }

  // ------------------------------------------------------------------
  // Клиентская часть: подключение и запросы
  // ------------------------------------------------------------------

  Map<String, String> _signedHeaders(PairedDevice d, String method, String path, List<int> body) {
    final ts = DateTime.now().millisecondsSinceEpoch;
    return {
      'x-wave-id': registry.myId,
      'x-wave-ts': '$ts',
      'x-wave-sig': signRequest(
        secret: d.secret,
        method: method,
        path: path,
        ts: ts,
        body: body,
      ),
    };
  }

  Future<void> _connect(PairedDevice d) async {
    final link = links.putIfAbsent(d.id, () => RemoteLink(d.id));
    link.connecting = true;
    link.lastTry = DateTime.now();
    try {
      final ws = await WebSocket.connect(
        'ws://${d.host}:${d.port}/ws',
        headers: _signedHeaders(d, 'GET', '/ws', const []),
      ).timeout(const Duration(seconds: 6));
      ws.pingInterval = const Duration(seconds: 10);
      link.ws = ws;
      link.connecting = false;
      link.error = null;
      ws.listen(
        (m) {
          try {
            final j = jsonDecode(m as String);
            if (j is Map && j['type'] == 'status') {
              link.status = Map<String, dynamic>.from(j);
              notifyListeners();
            }
          } catch (_) {}
        },
        onDone: () => _dropLink(d.id, ws),
        onError: (_) => _dropLink(d.id, ws),
      );
      notifyListeners();
      if (settings.syncAuto) unawaited(syncWith(d.id));
    } on WebSocketException catch (e) {
      link.connecting = false;
      link.error = e.message.contains('401') ? 'Привязка удалена на другом устройстве' : e.message;
      notifyListeners();
    } catch (e) {
      link.connecting = false;
      link.error = 'Нет связи';
      notifyListeners();
    }
  }

  /// [only] — закрылось именно это соединение; новое, открытое взамен, не трогаем.
  void _dropLink(String id, [WebSocket? only]) {
    final l = links[id];
    if (l == null || (only != null && !identical(l.ws, only))) return;
    try {
      l.ws?.close();
    } catch (_) {}
    l.ws = null;
    l.status = const {};
    l.connecting = false;
    notifyListeners();
  }

  /// Подписанный запрос с JSON-ответом (и проверкой подписи ответа).
  Future<Map<String, dynamic>> _request(
    PairedDevice d,
    String method,
    String path, {
    Object? json,
  }) async {
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 6);
    try {
      final body = json == null ? <int>[] : utf8.encode(jsonEncode(json));
      final headers = _signedHeaders(d, method, path, body);
      final req = await client.openUrl(method, Uri.parse('http://${d.host}:${d.port}$path'));
      headers.forEach(req.headers.set);
      if (body.isNotEmpty) {
        req.headers.contentType = ContentType.json;
        req.add(body);
      }
      final resp = await req.close().timeout(const Duration(seconds: 20));
      final bytes = BytesBuilder();
      await for (final c in resp) {
        bytes.add(c);
      }
      final data = bytes.takeBytes();
      if (resp.statusCode != 200) throw HttpException('HTTP ${resp.statusCode}');
      final sig = resp.headers.value('x-wave-sig') ?? '';
      if (!constantTimeEquals(sig, signResponse(d.secret, headers['x-wave-sig']!, data))) {
        throw const HttpException('подпись ответа неверна');
      }
      final out = jsonDecode(utf8.decode(data));
      return out is Map ? Map<String, dynamic>.from(out) : <String, dynamic>{};
    } finally {
      client.close(force: true);
    }
  }

  Future<void> _download(PairedDevice d, String path, File out, int expectedSize) async {
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 6);
    try {
      final req = await client.getUrl(Uri.parse('http://${d.host}:${d.port}$path'));
      _signedHeaders(d, 'GET', path, const []).forEach(req.headers.set);
      final resp = await req.close();
      if (resp.statusCode != 200) {
        await resp.drain<void>();
        throw HttpException('HTTP ${resp.statusCode}');
      }
      final sink = out.openWrite();
      try {
        await sink.addStream(resp);
      } finally {
        await sink.close();
      }
      if (expectedSize > 0 && await out.length() != expectedSize) {
        await out.delete();
        throw const HttpException('файл получен не полностью');
      }
    } finally {
      client.close(force: true);
    }
  }

  // ------------------------------------------------------------------
  // Синхронизация
  // ------------------------------------------------------------------

  Future<Map<String, dynamic>> _buildState() async {
    return {
      'device': {'id': registry.myId, 'name': registry.myName, 'platform': platformName()},
      'favorites': settings.syncFavorites ? favorites.exportState() : null,
      'themes': settings.syncThemes ? await themes.exportUserThemes() : null,
      'recordings': settings.syncRecordings ? await _recordingsMeta() : null,
      'status': statusMap(),
    };
  }

  Future<List<Map<String, dynamic>>> _recordingsMeta() async {
    final out = <Map<String, dynamic>>[];
    for (final r in recordings.items) {
      final f = File(r.path);
      if (!await f.exists()) continue;
      final j = r.toJson()
        ..remove('path')
        ..remove('coverPath');
      j['file'] = f.uri.pathSegments.last;
      j['size'] = await f.length();
      final cp = r.coverPath;
      if (cp != null && cp.isNotEmpty && await File(cp).exists()) {
        j['coverSize'] = await File(cp).length();
        j['coverExt'] = cp.contains('.') ? cp.substring(cp.lastIndexOf('.')) : '.jpg';
      }
      out.add(j);
    }
    return out;
  }

  void _localChanged() {
    if (!settings.syncAuto) return;
    _syncDebounce?.cancel();
    _syncDebounce = Timer(const Duration(seconds: 2), syncAll);
  }

  Future<void> syncAll() async {
    for (final d in List.of(registry.paired)) {
      if (links[d.id]?.online ?? false) await syncWith(d.id);
    }
  }

  /// Двусторонняя синхронизация с устройством. Что именно переносится,
  /// определяют переключатели в настройках (на обоих устройствах).
  Future<void> syncWith(String id, {bool reverse = true}) async {
    final d = registry.byId(id);
    if (d == null || syncing[id] == true) return;
    syncing[id] = true;
    lastSyncMessage.remove(id);
    notifyListeners();
    final notes = <String>[];
    try {
      final st = await _request(d, 'GET', '/state');

      final fav = st['favorites'];
      if (settings.syncFavorites && fav is Map) {
        final changed = favorites.mergeRemote(Map<String, dynamic>.from(fav));
        if (changed) notes.add('избранное');
        await _request(d, 'POST', '/favorites', json: favorites.exportState());
      }

      final th = st['themes'];
      if (settings.syncThemes && th is List) {
        var n = 0;
        final local = {
          for (final e in await themes.exportUserThemes()) e['file'] as String: e['mtime'] as int,
        };
        for (final e in th) {
          if (e is! Map) continue;
          final file = (e['file'] ?? '').toString();
          final mtime = e['mtime'] is num ? (e['mtime'] as num).toInt() : 0;
          if (ThemeManager.safeThemeName(file) == null) continue;
          if (themes.removedAfter(file, mtime)) continue; // здесь удалена позже
          if (local.containsKey(file) && local[file]! + 1000 >= mtime) continue;
          final tmp = File('${Directory.systemTemp.path}/wave_theme_${randomHex(4)}');
          try {
            await _download(d, '/theme/${Uri.encodeComponent(file)}', tmp, 0);
            await themes.writeSyncedTheme(file, await tmp.readAsBytes(), mtime);
            if (file.endsWith('.json')) n++;
          } finally {
            if (await tmp.exists()) await tmp.delete();
          }
        }
        if (n > 0) notes.add('темы: $n');
      }

      final rec = st['recordings'];
      if (settings.syncRecordings && rec is List) {
        final n = await _pullRecordings(d, rec);
        if (n > 0) notes.add('записи: $n');
      }

      if (reverse) await _request(d, 'POST', '/pull', json: {});
      lastSyncMessage[id] = notes.isEmpty
          ? 'Всё актуально'
          : 'Получено: ${notes.join(', ')}';
    } catch (e) {
      lastSyncMessage[id] = 'Ошибка синхронизации: $e';
      CrashLog.write('sync с ${d.name}: $e');
    } finally {
      syncing[id] = false;
      notifyListeners();
    }
  }

  Future<int> _pullRecordings(PairedDevice d, List<dynamic> list) async {
    var count = 0;
    final dir = await player.recordDirectory();
    final sep = Platform.pathSeparator;
    for (final e in list) {
      if (e is! Map) continue;
      final j = Map<String, dynamic>.from(e);
      final id = (j['id'] ?? '').toString();
      if (id.isEmpty || recordings.byId(id) != null || recordings.wasRemoved(id)) {
        continue;
      }
      final size = j['size'] is num ? (j['size'] as num).toInt() : 0;

      var name = (j['file'] ?? 'record.mp3').toString().replaceAll(RegExp(r'[\\/:*?"<>|]'), '_');
      if (name.startsWith('.')) name = 'rec$name';
      var target = File('${dir.path}$sep$name');
      var n = 1;
      while (await target.exists()) {
        final dot = name.lastIndexOf('.');
        final base = dot > 0 ? name.substring(0, dot) : name;
        final ext = dot > 0 ? name.substring(dot) : '';
        target = File('${dir.path}$sep$base ($n)$ext');
        n++;
      }
      final part = File('${target.path}.part');
      try {
        await _download(d, '/rec/${Uri.encodeComponent(id)}', part, size);
        await part.rename(target.path);

        String? coverPath;
        final coverSize = j['coverSize'] is num ? (j['coverSize'] as num).toInt() : 0;
        if (coverSize > 0 && recordings.coverDirPath != null) {
          final ext = (j['coverExt'] ?? '.jpg').toString();
          final cf = File('${recordings.coverDirPath}$sep$id${RegExp(r'^\.[a-z0-9]{1,5}$').hasMatch(ext) ? ext : '.jpg'}');
          try {
            await _download(d, '/cover/${Uri.encodeComponent(id)}', cf, coverSize);
            coverPath = cf.path;
          } catch (_) {}
        }

        final r = Recording.fromJson({...j, 'path': target.path, 'coverPath': coverPath});
        await recordings.addSynced(r);
        count++;
      } catch (err) {
        if (await part.exists()) await part.delete();
        CrashLog.write('запись $id не загружена: $err');
        rethrow;
      }
    }
    return count;
  }

  @override
  void dispose() {
    _tick?.cancel();
    _syncDebounce?.cancel();
    _statusDebounce?.cancel();
    player.removeListener(_onPlayerChanged);
    for (final l in links.values) {
      l.ws?.close();
    }
    for (final c in _clients) {
      c.$2.close();
    }
    _server?.close(force: true);
    discovery.dispose();
    super.dispose();
  }
}
