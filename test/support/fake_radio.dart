import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

/// Локальная «радиостанция» для тестов: отдаёт MP3 (тишину) в реальном времени
/// с ICY-названиями треков и умеет ломаться так же, как настоящие серверы.
class FakeRadio {
  late final ServerSocket _server;
  final List<String> requests = [];
  final Set<Socket> _open = {};

  /// Что сейчас в эфире: сырые байты, чтобы проверять разные кодировки.
  List<int> title = utf8.encode('Artist One - First Song');

  static const _metaInt = 4000;

  /// Кадр MPEG1 Layer III, 128 кбит/с, 44,1 кГц: нулевые данные — это тишина.
  static final Uint8List _frame = Uint8List(417)..setAll(0, [0xFF, 0xFB, 0x90, 0x64]);
  static const _bytesPerSecond = 16000;

  static Future<FakeRadio> start() async {
    final r = FakeRadio();
    r._server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    r._server.listen(r._client);
    return r;
  }

  String url(String path) => 'http://127.0.0.1:${_server.port}/$path';
  int count(String path) => requests.where((p) => p == path).length;
  int get listeners => _open.length;

  Future<void> close() async {
    for (final s in List.of(_open)) {
      s.destroy();
    }
    await _server.close();
  }

  void _client(Socket s) {
    s.done.catchError((_) {});
    final head = BytesBuilder();
    var started = false;
    s.listen((d) {
      if (started) return;
      head.add(d);
      final text = latin1.decode(head.toBytes());
      if (!text.contains('\r\n\r\n')) return;
      started = true;
      final path = text.split(' ')[1].substring(1);
      requests.add(path);
      _serve(s, path, text.toLowerCase().contains('icy-metadata: 1'));
    }, onError: (_) => _open.remove(s), onDone: () => _open.remove(s));
  }

  Future<void> _serve(Socket s, String path, bool meta) async {
    if (path == 'hang') return; // соединение есть, ответа нет
    if (path == '404') {
      s.write('HTTP/1.0 404 Not Found\r\nContent-Length: 0\r\n\r\n');
      await s.flush();
      s.destroy();
      return;
    }
    _open.add(s);
    s.write('HTTP/1.0 200 OK\r\nContent-Type: audio/mpeg\r\n'
        '${meta ? 'icy-metaint: $_metaInt\r\n' : ''}\r\n');
    var phase = 0;
    var untilMeta = _metaInt;
    List<int>? sent;

    void send(int n) {
      final out = BytesBuilder();
      for (var i = 0; i < n; i++) {
        out.addByte(_frame[phase]);
        phase = (phase + 1) % _frame.length;
        if (meta && --untilMeta == 0) {
          untilMeta = _metaInt;
          if (identical(sent, title)) {
            out.addByte(0);
          } else {
            sent = title;
            final m = [...latin1.encode("StreamTitle='"), ...title, ...latin1.encode("';")];
            final blocks = (m.length + 15) ~/ 16;
            out
              ..addByte(blocks)
              ..add(m)
              ..add(List.filled(blocks * 16 - m.length, 0));
          }
        }
      }
      s.add(out.toBytes());
    }

    try {
      send(_bytesPerSecond * 2);
      // «drop»: сервер обрывает эфир через 2 секунды
      final end = path == 'drop' ? DateTime.now().add(const Duration(seconds: 2)) : null;
      while (_open.contains(s)) {
        await Future<void>.delayed(const Duration(milliseconds: 100));
        if (end != null && DateTime.now().isAfter(end)) break;
        send(_bytesPerSecond ~/ 10);
      }
      await s.flush();
    } catch (_) {
    } finally {
      _open.remove(s);
      s.destroy();
    }
  }
}
