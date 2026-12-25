import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:wave_radio/services/stream_tap.dart';

/// Запись разных видов потоков. Звук не нужен: проверяются сами байты.
void main() {
  late Directory dir;
  late HttpServer server;
  late StreamTap tap;
  String url(String p) => 'http://127.0.0.1:${server.port}/$p';

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('wave_tap_');
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    tap = StreamTap();
  });
  tearDown(() async {
    await tap.close();
    await server.close(force: true);
    await dir.delete(recursive: true);
  });

  final frame = [0xFF, 0xFB, 0x90, 0x64, ...List.filled(413, 7)];

  test('файл меняется ровно на границе трека (SHOUTcast «ICY 200 OK», .pls)', () async {
    final icy = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    icy.listen((s) {
      s.done.catchError((_) {});
      s.listen((_) async {
        List<int> meta(String t) {
          final m = utf8.encode("StreamTitle='$t';StreamUrl='';");
          final n = (m.length + 15) ~/ 16;
          return [n, ...m, ...List.filled(n * 16 - m.length, 0)];
        }

        s.write('ICY 200 OK\r\nicy-metaint:417\r\n\r\n');
        s.add([...frame, ...meta('A - 1'), ...frame, 0, ...frame, ...meta("B - Don't"), ...frame, 0]);
        await s.flush();
      }, onError: (_) {});
    });
    server.listen((r) {
      r.response.write('[playlist]\nNumberOfEntries=1\nFile1=http://127.0.0.1:${icy.port}/\n');
      r.response.close();
    });

    final titles = <String>[];
    tap.onTitle = (t) async {
      titles.add(t);
      if (titles.length == 2) await tap.writeTo('${dir.path}/2.mp3');
    };
    await tap.connect(url('radio.pls'));
    await tap.writeTo('${dir.path}/1.mp3');
    await Future<void>.delayed(const Duration(milliseconds: 500));
    await tap.close();
    await icy.close();
    expect(titles, ['A - 1', "B - Don't"]);
    expect(File('${dir.path}/1.mp3').lengthSync(), 417 * 3);
    expect(File('${dir.path}/2.mp3').readAsBytesSync(), frame);
  });

  test('HLS: отрезки склеиваются по порядку и без повторов', () async {
    var polls = 0;
    server.listen((r) {
      final p = r.uri.path;
      if (p == '/master.m3u8') {
        r.response.write('#EXTM3U\n#EXT-X-STREAM-INF:BANDWIDTH=1\nlow/list.m3u8\n');
      } else if (p == '/low/list.m3u8') {
        final a = 10 + polls++;
        r.response.write('#EXTM3U\n#EXT-X-TARGETDURATION:1\n#EXT-X-MEDIA-SEQUENCE:$a\n'
            '#EXTINF:1,\ns$a.ts\n#EXTINF:1,\ns${a + 1}.ts\n');
      } else {
        r.response.write('[${p.split('/').last}]');
      }
      r.response.close();
    });
    await tap.connect(url('master.m3u8'));
    expect(tap.ext, 'ts');
    await tap.writeTo('${dir.path}/h.ts');
    await Future<void>.delayed(const Duration(milliseconds: 2600));
    await tap.close();
    expect(File('${dir.path}/h.ts').readAsStringSync(),
        startsWith('[s10.ts][s11.ts][s12.ts]'));
  });

  test('Ogg: файл, начатый посреди эфира, получает заголовок потока', () async {
    List<int> page(int flags, int granule, int fill) => [
          ...'OggS'.codeUnits, 0, flags, granule, 0, 0, 0, 0, 0, 0, 0, //
          ...List.filled(12, 0), 1, 5, ...List.filled(5, fill),
        ];
    server.listen((r) async {
      r.response.bufferOutput = false;
      r.response.add([...page(2, 0, 1), ...page(0, 0, 2)]);
      for (var i = 1; i < 20; i++) {
        final b = page(0, i, 100 + i);
        r.response.add(b.sublist(0, 9)); // страница приходит кусками
        await Future<void>.delayed(const Duration(milliseconds: 30));
        r.response.add(b.sublist(9));
      }
      await r.response.close().catchError((_) {});
    });
    await tap.connect(url('x.ogg'));
    await tap.writeTo('${dir.path}/1.ogg');
    await Future<void>.delayed(const Duration(milliseconds: 250));
    await tap.writeTo('${dir.path}/2.ogg');
    await Future<void>.delayed(const Duration(milliseconds: 150));
    await tap.close();
    final b = File('${dir.path}/2.ogg').readAsBytesSync();
    expect(b.length % 33, 0, reason: 'только целые страницы');
    expect(b.sublist(0, 66), [...page(2, 0, 1), ...page(0, 0, 2)]);
    expect(b.length, greaterThan(66));
  });
}
