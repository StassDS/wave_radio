import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:wave_radio/audio/spectrum.dart';
import 'package:wave_radio/audio/stream_relay.dart';
import 'package:wave_radio/models/recording.dart';
import 'package:wave_radio/models/station.dart';

import 'support/harness.dart';

const _rate = SpectrumAnalyzer.sampleRate;

List<SoundFrame> _analyze(double Function(double t) sound, double seconds) {
  final pcm = Int16List((_rate * seconds).round());
  for (var i = 0; i < pcm.length; i++) {
    pcm[i] = (sound(i / _rate).clamp(-1.0, 1.0) * 32767).round();
  }
  final out = <SoundFrame>[];
  SpectrumAnalyzer().add(pcm, out.add);
  return out;
}

/// Удары бочки через неравные промежутки.
const _kicks = [1.0, 1.5, 2.3, 2.8, 3.9, 4.4, 5.0, 6.1, 6.6, 7.4, 8.0, 9.1, 9.6, 10.5, 11.2, 12.0];

double _drum(double t) {
  var v = 0.01 * math.sin(2 * math.pi * 900 * t);
  for (final k in _kicks) {
    final d = t - k;
    if (d >= 0 && d < 0.3) v += 0.8 * math.exp(-d * 14) * math.sin(2 * math.pi * 70 * d);
  }
  return v;
}

Uint8List _wav(double seconds) {
  const rate = 44100;
  final n = (rate * seconds).round();
  final b = ByteData(44 + n * 2);
  void s(int at, String v) {
    for (var i = 0; i < v.length; i++) {
      b.setUint8(at + i, v.codeUnitAt(i));
    }
  }

  s(0, 'RIFF');
  b.setUint32(4, 36 + n * 2, Endian.little);
  s(8, 'WAVEfmt ');
  b.setUint32(16, 16, Endian.little);
  b.setUint16(20, 1, Endian.little);
  b.setUint16(22, 1, Endian.little);
  b.setUint32(24, rate, Endian.little);
  b.setUint32(28, rate * 2, Endian.little);
  b.setUint16(32, 2, Endian.little);
  b.setUint16(34, 16, Endian.little);
  s(36, 'data');
  b.setUint32(40, n * 2, Endian.little);
  for (var i = 0; i < n; i++) {
    b.setInt16(44 + i * 2, (_drum(i / rate).clamp(-1.0, 1.0) * 32767).round(), Endian.little);
  }
  return b.buffer.asUint8List();
}

/// Моменты ударов, которые видит визуализатор на отрезке времени плеера.
List<double> _beats(SoundFrame? Function(double) at, double from, double to) {
  final out = <double>[];
  for (var t = from; t < to; t += 0.005) {
    if ((at(t)?.beat ?? 0) == 1 && (out.isEmpty || t - out.last > 0.1)) out.add(t);
  }
  return out;
}

void _expectKicks(List<double> seen, double from, double to) {
  final want = [for (final k in _kicks) if (k > from + 0.1 && k < to - 0.1) k];
  expect(want.length, greaterThan(3));
  for (final k in want) {
    expect(seen.any((s) => (s - k).abs() < 0.06), isTrue, reason: 'удар $k, увидели $seen');
  }
  expect(seen.length, lessThanOrEqualTo(want.length + 1), reason: 'лишние удары: $seen');
}

void main() {
  group('спектр', () {
    test('тон попадает в свою полосу при любой громкости', () {
      for (final hz in [80.0, 440.0, 3000.0, 8000.0]) {
        for (final gain in [0.9, 0.05]) {
          final f = _analyze((t) => gain * math.sin(2 * math.pi * hz * t), 3).last;
          final top = f.bands.indexOf(f.bands.reduce(math.max));
          expect((top - SpectrumAnalyzer.bandOf(hz)).abs(), lessThanOrEqualTo(1), reason: '$hz Гц');
          expect(f.bands[top], greaterThan(0.8), reason: '$hz Гц, громкость $gain');
        }
      }
    });

    test('в тишине всё стоит на нуле', () {
      final f = _analyze((_) => 0, 3).last;
      expect(f.level, 0);
      expect(f.beat, 0);
    });

    test('удары бочки замечены вовремя, ровный тон ударов не даёт', () {
      final frames = _analyze(_drum, 12.5);
      final beats = _beats(
        (t) {
          final i = (t * SpectrumAnalyzer.framesPerSecond).round();
          return i < frames.length ? frames[i] : null;
        },
        0.8,
        12.5,
      );
      _expectKicks(beats, 0.8, 12.5);
      final tone = _analyze((t) => 0.5 * math.sin(2 * math.pi * 70 * t), 6).skip(43);
      expect(tone.where((f) => f.beat == 1), isEmpty);
    });
  });

  test('вставки с названиями треков вырезаются при любой нарезке', () {
    final src = <int>[];
    final audio = <int>[];
    for (var i = 0; i < 5; i++) {
      final a = List.generate(100, (k) => (i * 7 + k) % 256);
      audio.addAll(a);
      src.addAll([...a, if (i.isEven) 0 else ...[2, ...List.filled(32, 0xEE)]]);
    }
    for (final step in [1, 7, 99, 101, 1000]) {
      final s = IcyStripper(100);
      final out = <int>[];
      for (var i = 0; i < src.length; i += step) {
        out.addAll(s.audio(src.sublist(i, math.min(i + step, src.length))));
      }
      expect(out, audio, reason: 'кусками по $step');
    }
  });

  final skip = findLibmpv() == null ? 'libmpv не найден' : null;

  group('с настоящим плеером', () {
    late Rig rig;
    late HttpServer server;
    late Uint8List wav;
    var requests = 0;

    setUp(() async {
      rig = await Rig.create(prefs: {'visualizer_enabled': true});
      wav = _wav(30);
      requests = 0;
      server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      server.listen((r) async {
        requests++;
        final out = r.response..bufferOutput = false;
        if (r.uri.path == '/list.m3u') {
          out.headers.set('content-type', 'audio/x-mpegurl');
          out.write('http://127.0.0.1:${server.port}/live\n');
          await out.close();
          return;
        }
        out.headers.set('content-type', 'audio/wav');
        // запас в 2 секунды, дальше в реальном времени
        final clock = Stopwatch()..start();
        var sent = 0;
        try {
          while (sent < wav.length) {
            final due = math.min(wav.length, (clock.elapsedMilliseconds + 2000) * 88 ~/ 2 * 2);
            if (due > sent) out.add(wav.sublist(sent, due));
            sent = math.max(sent, due);
            await out.flush();
            await pause(50);
          }
          await out.close();
        } catch (_) {}
      });
    });
    tearDown(() async {
      await rig.close();
      await server.close(force: true);
    });

    Future<double> pos() async =>
        double.parse(await rig.player.debugNativePlayer!.getProperty('time-pos'));

    test('станция: одно соединение, удары совпадают со временем плеера', () async {
      final p = rig.player;
      p.sound.attach();
      await p.play(Station(id: 'x', name: 'Удары', url: 'http://127.0.0.1:${server.port}/live'));
      expect(await eventually(() => p.sound.frame != null), isTrue, reason: p.sound.debugState);
      await pause(6500);
      final now = await pos();
      expect(p.sound.debugState, contains('с начала true'));
      _expectKicks(_beats(p.sound.debugFrameAt, 0.8, now), 0.8, now);
      expect(requests, 1);
      await p.toggle();
      expect(p.sound.frame, isNull);
    }, skip: skip);

    test('плейлист открывается как раньше, мимо ретранслятора', () async {
      final p = rig.player;
      p.sound.attach();
      await p.play(Station(id: 'l', name: 'Список', url: 'http://127.0.0.1:${server.port}/list.m3u'));
      expect(await eventually(() => p.playing), isTrue);
      expect(p.error, isNull);
    }, skip: skip);

    test('станция с названиями треков: названия и звук на месте', () async {
      final p = rig.player;
      p.sound.attach();
      await p.play(rig.station('ok'));
      expect(await eventually(() => p.playing), isTrue);
      expect(await eventually(() => p.nowPlaying == 'Artist One - First Song'), isTrue);
      expect(await eventually(() => p.sound.frame != null), isTrue, reason: p.sound.debugState);
      expect(rig.radio.count('ok'), 1);
      await p.toggle();
      expect(await eventually(() => rig.radio.listeners == 0, seconds: 5), isTrue);
    }, skip: skip);

    test('запись: удары на месте и после перемотки назад', () async {
      final f = File('${rig.dir.path}/drum.wav')..writeAsBytesSync(wav);
      final p = rig.player;
      p.sound.attach();
      await p.playRecording(Recording(
        id: 'r',
        path: f.path,
        title: 'Удары',
        artist: '',
        station: 'x',
        stationUrl: '',
        stationId: '',
        stationFavicon: '',
        recordedAt: DateTime.now(),
        durationMs: 30000,
        sizeBytes: wav.length,
        status: RecStatus.full,
      ));
      expect(await eventually(() => p.sound.frame != null), isTrue, reason: p.sound.debugState);
      expect(await eventually(() => p.sound.debugFrameAt(12.2) != null), isTrue);
      _expectKicks(_beats(p.sound.debugFrameAt, 0.8, 12.2), 0.8, 12.2);
      await p.seek(const Duration(seconds: 20));
      await pause(800);
      expect(p.sound.frame, isNotNull, reason: p.sound.debugState);
    }, skip: skip);
  });
}
