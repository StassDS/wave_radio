import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:media_kit/media_kit.dart';
import 'package:path_provider/path_provider.dart';

import '../services/crash_log.dart';
import 'orphans.dart';
import 'pcm_pipe.dart';
import 'spectrum.dart';
import 'stream_relay.dart';

/// Настоящий звук для визуализаторов.
///
/// Рядом с основным плеером работает второй, беззвучный экземпляр libmpv: он
/// декодирует те же байты и вместо колонок отдаёт отсчёты в память. Декодирует
/// он быстрее, чем радио играет, поэтому спектр известен заранее, и остаётся
/// показать кадр, который соответствует слышимому месту.
///
/// Основной плеер при этом не меняется: фильтры внутри него роняли программу.
class SoundTap {
  SoundTap(this._main);

  /// Основной плеер: у него спрашиваем, какое место сейчас звучит.
  final NativePlayer? Function() _main;

  final StreamRelay _relay = StreamRelay();
  RelaySession? _session;
  _Decoder? _decoder;

  String? _file;
  bool _radio = false;

  /// Растёт при каждой смене источника: запоздалые ответы отбрасываются.
  int _epoch = 0;

  int _viewers = 0;
  Timer? _poll;
  Timer? _idle;

  static const _pollEvery = Duration(milliseconds: 20);

  /// Столько анализ ждёт, если визуализатор не на экране. Потом он закрывается,
  /// а при возвращении подключается заново.
  static const _idleLimit = Duration(minutes: 8);

  // ------------------------------------------------------------------
  // Управление (вызывает PlayerService)
  // ------------------------------------------------------------------

  /// Адрес, который должен открыть основной плеер.
  Future<String> prepareRadio(String url) async {
    _reset();
    try {
      _session = await _relay.open(url);
      return _session!.playUrl;
    } catch (e) {
      CrashLog.write('ретранслятор не запущен: $e');
      return url;
    }
  }

  /// Основной плеер открыл адрес из [prepareRadio].
  void startRadio() {
    if (_session == null) return;
    _radio = true;
    // открываем сразу, даже если смотреть пока некому: с первого байта время
    // совпадает точно
    if (_viewers == 0) _sleep();
    unawaited(_openRadio());
  }

  void startFile(String path) {
    _reset();
    _file = path;
    if (_viewers > 0) unawaited(_openFile());
  }

  void stop() {
    _reset();
    _relay.stop();
  }

  /// Анализ больше не нужен, но станция продолжает играть.
  void pause() {
    _idle?.cancel();
    _closeDecoder();
  }

  /// Продолжить после [pause]. false — станция открыта без ретранслятора.
  bool resume() {
    if (!_radio) return false;
    if (_decoder == null && _viewers > 0) unawaited(_openRadio());
    return true;
  }

  void _reset() {
    _epoch++;
    _session = null;
    _file = null;
    _radio = false;
    _idle?.cancel();
    _closeDecoder();
  }

  void dispose() {
    _poll?.cancel();
    _reset();
    unawaited(_relay.dispose());
  }

  /// Визуализатор появился на экране.
  void attach() {
    if (_viewers++ > 0) return;
    _idle?.cancel();
    _poll ??= Timer.periodic(_pollEvery, (_) => _tick());
    if (_decoder != null) return;
    if (_radio) unawaited(_openRadio());
    if (_file != null) unawaited(_openFile());
  }

  void detach() {
    if (_viewers == 0 || --_viewers > 0) return;
    _poll?.cancel();
    _poll = null;
    _sleep();
  }

  /// Пока на визуализатор не смотрят, звук не читается: декодер упирается в
  /// полный канал и замирает, не тратя процессор.
  void _sleep() {
    _idle?.cancel();
    _idle = Timer(_idleLimit, _closeDecoder);
  }

  void _closeDecoder() {
    _decoder?.close();
    _decoder = null;
  }

  // ------------------------------------------------------------------
  // Открытие
  // ------------------------------------------------------------------

  Future<void> _openRadio() async {
    final session = _session;
    if (session == null) return;
    final epoch = _epoch;
    final relayed = await session.relayed;
    if (epoch != _epoch || _decoder != null) return;
    final hls = Uri.parse(session.source).path.toLowerCase().endsWith('.m3u8');
    final d = await _start(relayed ? session.tapUrl : session.source, epoch);
    // свой собственный поток (не через ретранслятор) начат почти одновременно с
    // основным; у HLS оба начинают с одного сегмента, у остальных время подгоняем
    if (d == null) return;
    if (relayed ? session.late : !hls) d.aligned = () => false;
  }

  Future<void> _openFile() async {
    final path = _file;
    if (path == null) return;
    final epoch = _epoch;
    final from = await _askMain('time-pos');
    if (epoch != _epoch || _decoder != null) return;
    final start = from.isFinite && from > 1 ? from : 0.0;
    await _start(path, epoch, from: start, file: true);
  }

  Future<_Decoder?> _start(String url, int epoch, {double from = 0, bool file = false}) async {
    final d = _Decoder(from: from, file: file);
    _decoder = d;
    try {
      await d.open(url);
      if (epoch == _epoch) return d;
    } catch (e, st) {
      CrashLog.error(e, st, where: 'анализ звука');
    }
    d.close();
    if (identical(_decoder, d)) _decoder = null;
    return null;
  }

  // ------------------------------------------------------------------
  // Время
  // ------------------------------------------------------------------

  final Stopwatch _clock = Stopwatch()..start();
  double get _now => _clock.elapsedMicroseconds / 1e6;

  /// Место основного плеера минус [_now]; NaN — ещё неизвестно.
  double _posBase = double.nan;
  double _lastPos = double.nan;
  double _nextAsk = 0;
  bool _asking = false;

  Future<double> _askMain(String name) async {
    final p = _main();
    if (p == null) return double.nan;
    try {
      return double.tryParse(await p.getProperty(name)) ?? double.nan;
    } catch (_) {
      return double.nan;
    }
  }

  void _tick() {
    final d = _decoder;
    if (d == null) return;
    final pos = _posBase + _now;
    d.read(pos.isFinite ? pos : 0, _now);
    if (!_asking && _now >= _nextAsk) {
      _asking = true;
      unawaited(_sync(d).whenComplete(() {
        _asking = false;
        _nextAsk = _now + 0.25;
      }));
    }
  }

  Future<void> _sync(_Decoder d) async {
    final before = _now;
    final pos = await _askMain('time-pos');
    final at = (before + _now) / 2;
    if (!pos.isFinite || pos == _lastPos) {
      // пауза, буферизация или станция ещё не зазвучала
      _posBase = double.nan;
    } else {
      final base = pos - at;
      // мелкие отклонения сглаживаем, чтобы картинка не дрожала
      final diff = base - _posBase;
      _posBase = diff.abs() < 0.12 ? _posBase + diff * 0.2 : base;
    }
    _lastPos = pos;
    // у некоторых потоков (FLAC) время идёт не с нуля, а с запуска станции
    if (!d.file && pos.isFinite && d.ahead(pos) < -30) d.aligned = () => false;
    if (!d.aligned()) {
      final edge = await _askMain('demuxer-cache-time');
      if (edge.isFinite) d.mainEdge(edge - _now, _now);
    }
    // перемотали запись: анализ продолжается с нового места
    if (d.file && pos.isFinite && !d.covers(pos) && identical(d, _decoder)) {
      _closeDecoder();
      unawaited(_openFile());
    }
  }

  /// То, что слышно прямо сейчас, или null, если настоящего звука пока нет.
  SoundFrame? get frame {
    final d = _decoder;
    if (d == null || !_posBase.isFinite) return null;
    return d.frameAt(_posBase + _now);
  }

  @visibleForTesting
  SoundFrame? debugFrameAt(double pos) => _decoder?.frameAt(pos);

  @visibleForTesting
  String get debugState {
    final d = _decoder;
    return 'место ${(_posBase + _now).toStringAsFixed(2)}, '
        '${d == null ? 'декодера нет' : 'разобрано ${d._time(d._count).toStringAsFixed(2)}, '
            'сдвиг ${d._shift.toStringAsFixed(3)}, с начала ${d.aligned()}'}';
  }
}

/// Беззвучный плеер, его канал и разобранные кадры.
class _Decoder {
  _Decoder({required this.from, required this.file});

  /// С какой секунды открыт источник.
  final double from;
  final bool file;

  /// Время этого декодера совпадает со временем основного плеера.
  bool Function() aligned = () => true;

  static const _fps = SpectrumAnalyzer.framesPerSecond;

  /// Хранится около трёх минут: у радио буфер бывает большим.
  static const _keep = 8000;

  /// Запись разбирается не дальше, чем на минуту вперёд.
  static const _ahead = 60.0;

  final Player _player = Player(
    configuration: const PlayerConfiguration(
      logLevel: MPVLogLevel.error,
      bufferSize: 8 * 1024 * 1024,
    ),
  );
  PcmPipe? _pipe;
  bool _closed = false;

  final SpectrumAnalyzer _analyzer = SpectrumAnalyzer();
  final List<SoundFrame?> _frames = List.filled(_keep, null);
  int _count = 0;
  int? _oddByte;

  Future<void> open(String url) async {
    final dir = Platform.isWindows ? '' : (await getTemporaryDirectory()).path;
    if (_closed) return;
    final pipe = _pipe = PcmPipe.create(dir);
    final p = _player.platform;
    if (p is! NativePlayer) throw UnsupportedError('нужен libmpv');
    await MpvOrphans.add(_player, pipe: pipe.fd);
    for (final e in {
      'ao-pcm-file': pipe.path,
      'ao-pcm-waveheader': 'no',
      'audio-samplerate': '${SpectrumAnalyzer.sampleRate}',
      'audio-channels': 'mono',
      'audio-format': 's16',
      'ao': 'pcm',
    }.entries) {
      await p.setProperty(e.key, e.value);
    }
    if (from > 0) await p.setProperty('start', from.toStringAsFixed(3));
    if (_closed) return;
    await _player.open(Media(url));
  }

  double _time(int frame) => from + frame / _fps;

  void read(double pos, double now) {
    final pipe = _pipe;
    if (pipe == null || _closed) return;
    // начало потока приходит разом; разбираем его порциями, не задерживая экран
    for (var i = 0; i < 6; i++) {
      if (file && _time(_count) > pos + _ahead) return;
      final bytes = pipe.read();
      if (bytes.isEmpty) break;
      _add(bytes);
    }
    if (_count > 0 && !aligned()) _edge(_tapEdges, _time(_count) - now, now);
  }

  void _add(Uint8List bytes) {
    var b = bytes;
    final odd = _oddByte;
    if (odd != null) b = Uint8List.fromList([odd, ...bytes]);
    _oddByte = b.length.isOdd ? b.last : null;
    _analyzer.add(b.buffer.asInt16List(0, b.length ~/ 2), (f) {
      _frames[_count % _keep] = f;
      _count++;
    });
  }

  // --- подгонка времени, если начало потока пропущено -------------------
  // Оба экземпляра получают одни и те же байты одновременно, поэтому места, до
  // которых они дошли, соответствуют друг другу.
  final List<(double, double)> _tapEdges = [];
  final List<(double, double)> _mainEdges = [];

  void mainEdge(double v, double now) => _edge(_mainEdges, v, now);

  static void _edge(List<(double, double)> l, double v, double now) {
    l.add((now, v));
    while (l.first.$1 < now - 8) {
      l.removeAt(0);
    }
  }

  static double _top(List<(double, double)> l) {
    if (l.length < 8 || l.last.$1 - l.first.$1 < 2.5) return double.nan;
    final v = [for (final e in l) e.$2]..sort();
    return v[(v.length * 0.95).floor()];
  }

  double _shift = 0;
  double _shiftAt = -1;

  void _updateShift() {
    if (aligned()) {
      _shift = 0;
      return;
    }
    final at = _mainEdges.isEmpty ? 0.0 : _mainEdges.last.$1;
    if (at == _shiftAt) return;
    _shiftAt = at;
    _shift = _top(_mainEdges) - _top(_tapEdges);
  }

  // ------------------------------------------------------------------

  /// На сколько секунд разбор опережает место [pos].
  double ahead(double pos) => _count == 0 ? 0 : _time(_count) - pos;

  bool covers(double pos) {
    if (_count == 0) return true; // ещё открывается
    return pos >= _time(_count > _keep ? _count - _keep : 0) - 0.5 &&
        pos <= _time(_count) + 5;
  }

  SoundFrame? frameAt(double pos) {
    _updateShift();
    final x = (pos - _shift - from) * _fps;
    if (!x.isFinite) return null;
    final i = x.round();
    if (i < 0 || i >= _count || i < _count - _keep) return null;
    return _frames[i % _keep];
  }

  /// Канал закрывается последним: запись в закрытый канал на Linux и Android
  /// завершила бы программу, поэтому до конца работы libmpv его дочитываем.
  void close() {
    if (_closed) return;
    _closed = true;
    final pipe = _pipe;
    final drain = Timer.periodic(const Duration(milliseconds: 20), (_) {
      for (var i = 0; i < 20 && (pipe?.read().isNotEmpty ?? false); i++) {}
    });
    unawaited(() async {
      try {
        await _player.stop();
        await MpvOrphans.remove(_player);
        await _player.dispose();
      } catch (e) {
        CrashLog.write('анализ звука: закрытие: $e');
      }
      // media_kit освобождает libmpv через несколько секунд после dispose
      await Future<void>.delayed(const Duration(seconds: 8));
      drain.cancel();
      pipe?.close();
    }());
  }
}
