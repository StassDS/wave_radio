import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'crash_log.dart';
import 'icy_text.dart';

/// Источник байтов эфира: уже открытое соединение со станцией.
class _Source {
  _Source(this.bytes, {this.metaInt = 0, this.ext, required this.abort});

  final Stream<List<int>> bytes;

  /// Через сколько байтов звука идёт вставка с названием трека (0 — нет).
  final int metaInt;

  /// Расширение файла, если его определяет сам поток (HLS).
  final String? ext;
  final void Function() abort;
}

/// Пишет эфир в файл собственным соединением со станцией.
///
/// Встроенная запись libmpv (`stream-record`) для этого не годится: библиотеки
/// media_kit для Windows и Android собраны без единого формата записи, и файл
/// просто не создаётся. Здесь байты станции сохраняются как есть, без
/// перекодирования. Названия треков приходят внутри самого потока, поэтому
/// файл меняется ровно на границе. Цена — второе соединение на время записи.
class StreamTap {
  /// Пришло название трека. Пока обработчик не закончит работу (в нём можно
  /// вызвать [writeTo]), следующие байты в файл не попадут.
  Future<void> Function(String title)? onTitle;

  static const _agent = 'WaveRadio/0.3';
  static const _timeout = Duration(seconds: 12);

  String _url = '';
  _Source? _src;
  IOSink? _sink;
  int _session = 0;

  // разбор ICY
  int _untilMeta = 0;
  int _metaLeft = -1; // -1 — ждём байт длины
  final BytesBuilder _meta = BytesBuilder();
  String? _lastTitle;

  // выравнивание начала файла и страницы Ogg
  bool _needSync = false;
  bool? _ogg;
  List<int> _oggTail = const [];
  final BytesBuilder _oggHeaders = BytesBuilder();
  bool _oggHeadersOpen = false;

  bool get connected => _src != null;
  bool get hasTitles => (_src?.metaInt ?? 0) > 0;
  String? get ext => _src?.ext;

  /// Подключается к станции. Бросает исключение, если не удалось.
  Future<void> connect(String url) async {
    await close();
    final session = ++_session;
    _url = url;
    _ogg = null;
    _oggTail = const [];
    _oggHeaders.clear();
    _oggHeadersOpen = false;
    _lastTitle = null;
    final src = await _open(Uri.parse(url));
    if (session != _session) {
      src.abort();
      return;
    }
    _attach(src);
    unawaited(_run(session));
  }

  void _attach(_Source src) {
    _src = src;
    _untilMeta = src.metaInt;
    _metaLeft = -1;
    _meta.clear();
  }

  /// Дальше писать в [path]; прежний файл дописывается и закрывается.
  Future<void> writeTo(String path) async {
    final old = _sink;
    final sink = File(path).openWrite();
    // ошибка диска не должна ронять программу; о ней скажет пустой файл
    sink.done.catchError((Object e) => CrashLog.write('запись в $path: $e'));
    if (_oggHeaders.length > 0) sink.add(_oggHeaders.toBytes());
    _needSync = true;
    _sink = sink;
    await _finish(old);
  }

  /// Отключается и закрывает файл.
  Future<void> close() async {
    _session++;
    _src?.abort();
    _src = null;
    final old = _sink;
    _sink = null;
    await _finish(old);
  }

  static Future<void> _finish(IOSink? s) async {
    if (s == null) return;
    try {
      await s.close();
    } catch (e) {
      CrashLog.write('запись: файл не закрыт: $e');
    }
  }

  Future<void> _run(int session) async {
    while (session == _session) {
      final src = _src;
      if (src != null) {
        try {
          await for (final chunk in src.bytes) {
            if (session != _session) return;
            await _consume(chunk);
            if (session != _session) return;
          }
        } catch (e) {
          if (session == _session) CrashLog.write('запись: соединение: $e');
        }
        src.abort();
      }
      if (session != _session) return;
      // поток плеера мог и не прерваться, поэтому дописываем в тот же файл
      await Future<void>.delayed(const Duration(seconds: 1));
      if (session != _session) return;
      try {
        final next = await _open(Uri.parse(_url));
        if (session != _session) {
          next.abort();
          return;
        }
        _oggTail = const [];
        _attach(next);
      } catch (e) {
        CrashLog.write('запись: повторное подключение: $e');
        await Future<void>.delayed(const Duration(seconds: 3));
      }
    }
  }

  // ------------------------------------------------------------------
  // Разбор потока
  // ------------------------------------------------------------------

  Future<void> _consume(List<int> chunk) async {
    if (!hasTitles) {
      _audio(chunk);
      return;
    }
    final session = _session;
    var i = 0;
    while (i < chunk.length) {
      if (_untilMeta > 0) {
        final n = _untilMeta < chunk.length - i ? _untilMeta : chunk.length - i;
        _audio(chunk.sublist(i, i + n));
        _untilMeta -= n;
        i += n;
        continue;
      }
      if (_metaLeft < 0) {
        _metaLeft = chunk[i++] * 16;
      } else {
        final n = _metaLeft < chunk.length - i ? _metaLeft : chunk.length - i;
        _meta.add(chunk.sublist(i, i + n));
        _metaLeft -= n;
        i += n;
      }
      if (_metaLeft == 0) {
        _metaLeft = -1;
        _untilMeta = _src?.metaInt ?? 0;
        final title = parseIcyTitle(_meta.takeBytes());
        if (title != null && title.isNotEmpty && title != _lastTitle) {
          _lastTitle = title;
          await onTitle?.call(title);
          if (session != _session) return;
        }
      }
    }
  }

  void _audio(List<int> b) {
    if (b.isEmpty) return;
    _ogg ??= b.length >= 4 && _isOgg(b, 0);
    if (_ogg!) {
      _oggPages(b);
      return;
    }
    final sink = _sink;
    if (sink == null) return;
    if (_needSync && _src?.ext == null) {
      // начинаем файл с целого кадра MP3/AAC, а не с середины
      for (var i = 0; i + 1 < b.length; i++) {
        if (b[i] == 0xFF && (b[i + 1] & 0xE0) == 0xE0) {
          _needSync = false;
          sink.add(i == 0 ? b : b.sublist(i));
          return;
        }
      }
      return;
    }
    sink.add(b);
  }

  static bool _isOgg(List<int> b, int i) =>
      b[i] == 0x4F && b[i + 1] == 0x67 && b[i + 2] == 0x67 && b[i + 3] == 0x53;

  /// Ogg пишется целыми страницами. Заголовок потока запоминаем: без него
  /// файл, начатый посреди эфира, не откроется.
  void _oggPages(List<int> b) {
    final data = _oggTail.isEmpty ? b : [..._oggTail, ...b];
    var i = 0;
    while (data.length - i >= 27) {
      if (!_isOgg(data, i)) {
        i++;
        continue;
      }
      final segments = data[i + 26];
      if (data.length - i < 27 + segments) break;
      var size = 27 + segments;
      for (var k = 0; k < segments; k++) {
        size += data[i + 27 + k];
      }
      if (data.length - i < size) break;
      final page = data.sublist(i, i + size);
      if ((page[5] & 0x02) != 0) {
        _oggHeaders.clear();
        _oggHeadersOpen = true;
      }
      if (_oggHeadersOpen) {
        // у страниц заголовка положение (granule) равно нулю
        if (page.sublist(6, 14).every((x) => x == 0)) {
          _oggHeaders.add(page);
        } else {
          _oggHeadersOpen = false;
        }
      }
      _sink?.add(page);
      i += size;
    }
    _oggTail = data.sublist(i);
  }

  // ------------------------------------------------------------------
  // Соединение
  // ------------------------------------------------------------------

  static Future<_Source> _open(Uri url, [int depth = 0]) async {
    if (depth > 4) throw const HttpException('слишком длинная цепочка плейлистов');
    final client = HttpClient()
      ..connectionTimeout = _timeout
      ..userAgent = _agent
      ..autoUncompress = false
      // как и libmpv: у многих станций просроченный или чужой сертификат,
      // а кроме открытого эфира по этому соединению ничего не передаётся
      ..badCertificateCallback = (_, __, ___) => true;
    void abort() => client.close(force: true);
    try {
      final HttpClientResponse resp;
      try {
        final req = await client.getUrl(url).timeout(_timeout);
        req.headers.set('Icy-MetaData', '1');
        resp = await req.close().timeout(_timeout);
      } on HttpException {
        // старые серверы SHOUTcast отвечают «ICY 200 OK» вместо HTTP
        abort();
        if (url.scheme != 'http') rethrow;
        return await _openIcy(url);
      }
      if (resp.statusCode != 200) throw HttpException('ответ ${resp.statusCode}');
      var real = url;
      for (final r in resp.redirects) {
        real = real.resolveUri(r.location);
      }
      final type = resp.headers.contentType?.mimeType.toLowerCase() ?? '';
      final path = real.path.toLowerCase();
      if (type.contains('mpegurl') ||
          type.contains('scpls') ||
          path.endsWith('.m3u8') ||
          path.endsWith('.m3u') ||
          path.endsWith('.pls')) {
        final text = await _text(resp);
        if (text.contains('#EXT-X-')) return await _openHls(client, real, text);
        abort();
        return await _open(_firstLink(real, text), depth + 1);
      }
      return _Source(
        resp,
        metaInt: int.tryParse(resp.headers.value('icy-metaint') ?? '') ?? 0,
        abort: abort,
      );
    } catch (_) {
      abort();
      rethrow;
    }
  }

  static Future<String> _text(HttpClientResponse r) async {
    final out = BytesBuilder();
    await for (final c in r.timeout(_timeout)) {
      out.add(c);
      if (out.length > 512 * 1024) throw const HttpException('это не плейлист');
    }
    return utf8.decode(out.takeBytes(), allowMalformed: true);
  }

  /// Первая ссылка из .m3u или .pls.
  static Uri _firstLink(Uri base, String text) {
    for (final raw in const LineSplitter().convert(text)) {
      var line = raw.trim();
      final pls = RegExp(r'^file\d+\s*=\s*', caseSensitive: false).firstMatch(line);
      if (pls != null) line = line.substring(pls.end);
      if (line.isEmpty || line.startsWith('#') || line.startsWith('[')) continue;
      if (pls == null && RegExp(r'^\w+=').hasMatch(line)) continue;
      return base.resolve(line);
    }
    throw const HttpException('в плейлисте нет ссылок');
  }

  static Future<_Source> _openIcy(Uri url) async {
    final s = await Socket.connect(url.host, url.hasPort ? url.port : 80, timeout: _timeout);
    s.done.catchError((Object _) {});
    final path = url.hasQuery ? '${url.path}?${url.query}' : url.path;
    s.write('GET ${path.isEmpty ? '/' : path} HTTP/1.0\r\nHost: ${url.host}\r\n'
        'User-Agent: $_agent\r\nIcy-MetaData: 1\r\n\r\n');
    final ready = Completer<int>();
    final out = StreamController<List<int>>();
    final head = BytesBuilder();
    s.listen(
      (d) {
        if (ready.isCompleted) {
          out.add(d);
          return;
        }
        head.add(d);
        final all = head.toBytes();
        final text = latin1.decode(all);
        final end = text.indexOf('\r\n\r\n');
        if (end < 0) {
          if (all.length > 16384) {
            ready.completeError(const HttpException('непонятный ответ станции'));
          }
          return;
        }
        final first = text.split('\r\n').first;
        if (!RegExp(r'^(ICY|HTTP/1\.\d) 200').hasMatch(first)) {
          ready.completeError(HttpException('ответ станции: $first'));
          return;
        }
        final m = RegExp(r'icy-metaint:\s*(\d+)', caseSensitive: false)
            .firstMatch(text.substring(0, end));
        ready.complete(m == null ? 0 : int.parse(m.group(1)!));
        if (all.length > end + 4) out.add(all.sublist(end + 4));
      },
      onError: (Object e) {
        if (!ready.isCompleted) ready.completeError(e);
        out.close();
      },
      onDone: () {
        if (!ready.isCompleted) {
          ready.completeError(const HttpException('станция закрыла соединение'));
        }
        out.close();
      },
    );
    try {
      final metaInt = await ready.future.timeout(_timeout);
      return _Source(out.stream, metaInt: metaInt, abort: () {
        s.destroy();
        if (!out.isClosed) out.close();
      });
    } catch (_) {
      s.destroy();
      rethrow;
    }
  }

  // --- HLS (.m3u8) ---

  static Future<HttpClientResponse> _get(HttpClient c, Uri u) async {
    final r = await (await c.getUrl(u).timeout(_timeout)).close().timeout(_timeout);
    if (r.statusCode != 200) {
      await r.drain<void>();
      throw HttpException('ответ ${r.statusCode}');
    }
    return r;
  }

  static Future<_Source> _openHls(HttpClient client, Uri url, String text) async {
    var base = url;
    var list = text;
    if (list.contains('#EXT-X-STREAM-INF')) {
      base = _firstLink(url, list);
      list = await _text(await _get(client, base));
    }
    final key = RegExp(r'#EXT-X-KEY:METHOD=([A-Z0-9-]+)').firstMatch(list);
    if (key != null && key.group(1) != 'NONE') {
      throw const HttpException('поток зашифрован, запись невозможна');
    }
    final map = RegExp(r'#EXT-X-MAP:.*?URI="([^"]+)"').firstMatch(list)?.group(1);
    final first = _segments(base, list).firstOrNull?.$2.path.toLowerCase() ?? '';
    return _Source(
      _hlsBytes(client, base, list, map),
      ext: map != null ? 'm4a' : (first.endsWith('.aac') ? 'aac' : 'ts'),
      abort: () => client.close(force: true),
    );
  }

  static List<(int, Uri)> _segments(Uri base, String list) {
    var n = int.tryParse(
            RegExp(r'#EXT-X-MEDIA-SEQUENCE:(\d+)').firstMatch(list)?.group(1) ?? '') ??
        0;
    return [
      for (final l in const LineSplitter().convert(list))
        if (l.trim().isNotEmpty && !l.startsWith('#')) (n++, base.resolve(l.trim())),
    ];
  }

  static Stream<List<int>> _hlsBytes(
      HttpClient client, Uri base, String list, String? map) async* {
    if (map != null) yield* await _get(client, base.resolve(map));
    final segments = _segments(base, list);
    // начинаем с предпоследнего отрезка — примерно там же, где плеер
    var next = segments.isEmpty ? 0 : segments[segments.length < 2 ? 0 : segments.length - 2].$1;
    final step = int.tryParse(
            RegExp(r'#EXT-X-TARGETDURATION:(\d+)').firstMatch(list)?.group(1) ?? '') ??
        6;
    var text = list;
    while (true) {
      final fresh = _segments(base, text);
      // станция начала нумерацию заново
      if (fresh.isNotEmpty && fresh.last.$1 < next - 1) next = fresh.first.$1;
      for (final (n, uri) in fresh) {
        if (n < next) continue;
        yield* await _get(client, uri);
        next = n + 1;
      }
      if (text.contains('#EXT-X-ENDLIST')) return;
      await Future<void>.delayed(Duration(milliseconds: step.clamp(2, 10) * 500));
      text = await _text(await _get(client, base));
    }
  }
}

/// Достаёт название из вставки «StreamTitle='…';».
String? parseIcyTitle(List<int> raw) {
  var end = raw.length;
  while (end > 0 && raw[end - 1] == 0) {
    end--;
  }
  if (end == 0) return null;
  final bytes = raw.sublist(0, end);
  String text;
  try {
    text = utf8.decode(bytes);
  } on FormatException {
    text = fixIcyEncoding(latin1.decode(bytes));
  }
  const open = "StreamTitle='";
  final a = text.indexOf(open);
  if (a < 0) return null;
  var b = text.indexOf("';", a + open.length);
  // апостроф в самом названии: «Don't Stop';StreamUrl=…»
  if (b < 0) b = text.length;
  return text.substring(a + open.length, b).trim();
}
