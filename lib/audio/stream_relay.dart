import 'dart:async';
import 'dart:collection';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show visibleForTesting;

import '../services/crash_log.dart';

/// Ретранслятор эфира внутри программы: одно соединение со станцией, а
/// одинаковые байты получают и плеер, и анализатор звука. Поэтому время у них
/// общее, а трафик не удваивается. Второе соединение для этого не годится:
/// многие станции отдают его с другого сервера, со сдвигом в секунды.
///
/// Всё, что не похоже на обычный поток (HLS, плейлисты, ошибки, старые серверы
/// SHOUTcast), плеер получает как перенаправление на исходный адрес и открывает
/// сам, будто ретранслятора нет.
class StreamRelay {
  static const _agent = 'WaveRadio/0.3';
  static const _timeout = Duration(seconds: 10);

  /// Сколько последних байт хранится для анализатора. Радио играет с отставанием
  /// в буфер плеера (до 30–40 с), и подключившийся позже должен это место застать.
  static const _tailLimit = 1536 * 1024;

  HttpServer? _server;
  RelaySession? _session;

  /// Готовит адреса для станции. Прежняя раздача прекращается.
  Future<RelaySession> open(String url) async {
    final server = _server ??= await _listen();
    _session?.close();
    final r = Random.secure();
    final token = [for (var i = 0; i < 16; i++) r.nextInt(256).toRadixString(16)].join('-');
    return _session = RelaySession._(url, 'http://127.0.0.1:${server.port}/$token');
  }

  Future<HttpServer> _listen() async {
    final s = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    s.listen((req) {
      final session = _session;
      final path = req.uri.path;
      if (session == null || !path.startsWith(Uri.parse(session._base).path)) {
        req.response.statusCode = 404;
        unawaited(req.response.close().catchError((_) {}));
      } else if (path.endsWith('/play')) {
        unawaited(session._play(req.response));
      } else {
        unawaited(session._listenIn(req.response));
      }
    }, onError: (Object e) => CrashLog.write('ретранслятор: $e'));
    return s;
  }

  void stop() {
    _session?.close();
    _session = null;
  }

  Future<void> dispose() async {
    stop();
    await _server?.close(force: true);
    _server = null;
  }
}

class RelaySession {
  RelaySession._(this.source, this._base);

  /// Исходный адрес станции.
  final String source;
  final String _base;

  String get playUrl => '$_base/play';
  String get tapUrl => '$_base/tap';

  final Completer<bool> _ready = Completer<bool>();
  HttpClient? _client;
  HttpResponse? _tap;
  ContentType? _type;
  final ListQueue<List<int>> _tail = ListQueue();
  int _tailSize = 0;
  bool _used = false;
  bool _closed = false;

  /// Начало потока уже не хранится: время анализатора надо подгонять.
  bool _trimmed = false;

  /// То же для уже подключившегося анализатора.
  bool tapLate = false;

  // вставки с названием трека анализатору не нужны, см. [IcyStripper]
  IcyStripper _strip = IcyStripper(0);

  /// true — байты идут через ретранслятор, false — плеер открыл станцию сам.
  Future<bool> get relayed => _ready.future;

  static void _redirect(HttpResponse out, String to) {
    out.statusCode = 302;
    out.headers.set('location', to);
    unawaited(out.close().catchError((_) {}));
  }

  Future<void> _play(HttpResponse out) async {
    if (_used || _closed) return _redirect(out, source);
    _used = true;
    final HttpClientResponse resp;
    try {
      resp = await _connect();
    } catch (e) {
      _client?.close(force: true);
      if (!_ready.isCompleted) _ready.complete(false);
      return _redirect(out, source);
    }
    _type = resp.headers.contentType;
    _strip = IcyStripper(int.tryParse(resp.headers.value('icy-metaint') ?? '') ?? 0);
    out.bufferOutput = false;
    resp.headers.forEach((k, v) {
      if (k == 'content-type' || k.startsWith('icy-')) out.headers.set(k, v);
    });
    if (!_ready.isCompleted) _ready.complete(true);
    try {
      await out.addStream(resp.map((chunk) {
        _copy(_strip.audio(chunk));
        return chunk;
      }));
    } catch (_) {
      // плеер отключился или станция пропала: дальше решает сам плеер
    }
    unawaited(out.close().catchError((_) {}));
    close();
  }

  void _copy(List<int> chunk) {
    _tap?.add(chunk);
    _tail.add(chunk);
    _tailSize += chunk.length;
    while (_tailSize > StreamRelay._tailLimit) {
      _tailSize -= _tail.removeFirst().length;
      _trimmed = true;
    }
  }

  /// Анализатор получает поток с самого начала, а опоздав — всё сохранённое.
  Future<void> _listenIn(HttpResponse out) async {
    if (!await _ready.future || _closed) return _redirect(out, source);
    out.bufferOutput = false;
    if (_type != null) out.headers.contentType = _type;
    unawaited(out.done.then<void>((_) => _drop(out), onError: (_) => _drop(out)));
    tapLate = _trimmed;
    _tail.forEach(out.add);
    _tap = out;
  }

  void _drop(HttpResponse out) {
    if (identical(_tap, out)) _tap = null;
  }

  Future<HttpClientResponse> _connect() async {
    final uri = Uri.parse(source);
    if (!uri.isScheme('http') && !uri.isScheme('https')) {
      throw const HttpException('не http');
    }
    final client = _client = HttpClient()
      ..connectionTimeout = StreamRelay._timeout
      ..userAgent = StreamRelay._agent
      ..autoUncompress = false
      // как и libmpv: у многих станций просроченный сертификат
      ..badCertificateCallback = (_, __, ___) => true;
    final req = await client.getUrl(uri).timeout(StreamRelay._timeout);
    req.headers.set('Icy-MetaData', '1');
    final resp = await req.close().timeout(StreamRelay._timeout);
    final type = resp.headers.contentType?.mimeType.toLowerCase() ?? '';
    final ok = resp.statusCode == 200 &&
        (type.startsWith('audio/') || type == 'application/ogg') &&
        !type.contains('mpegurl') &&
        !type.contains('scpls');
    if (!ok) throw HttpException('ответ ${resp.statusCode}, $type');
    return resp;
  }

  void close() {
    if (_closed) return;
    _closed = true;
    _tail.clear();
    if (!_ready.isCompleted) _ready.complete(false);
    _client?.close(force: true);
    final tap = _tap;
    _tap = null;
    if (tap != null) unawaited(tap.close().catchError((_) {}));
  }
}

/// Убирает из потока вставки ICY (названия треков), оставляя чистый звук.
@visibleForTesting
class IcyStripper {
  IcyStripper(this.metaInt) : _left = metaInt;

  /// Через сколько байтов звука идёт вставка (0 — вставок нет).
  final int metaInt;
  int _left;
  int _skip = 0;

  List<int> audio(List<int> chunk) {
    if (metaInt <= 0) return chunk;
    final out = BytesBuilder(copy: false);
    var i = 0;
    while (i < chunk.length) {
      if (_skip > 0) {
        final n = min(_skip, chunk.length - i);
        _skip -= n;
        i += n;
      } else if (_left > 0) {
        final n = min(_left, chunk.length - i);
        out.add(chunk.sublist(i, i + n));
        _left -= n;
        i += n;
      } else {
        _skip = chunk[i++] * 16;
        _left = metaInt;
      }
    }
    return out.takeBytes();
  }
}
