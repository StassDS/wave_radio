import 'dart:math' as math;
import 'dart:typed_data';

/// Что слышно в один момент. Все значения 0…1.
class SoundFrame {
  const SoundFrame({
    required this.bands,
    required this.level,
    required this.bass,
    required this.mid,
    required this.treble,
    required this.beat,
  });

  /// Полосы спектра от низких частот к высоким ([SpectrumAnalyzer.bandCount]).
  final Float32List bands;
  final double level;
  final double bass;
  final double mid;
  final double treble;

  /// Удар: 1 в момент удара, затем плавно спадает.
  final double beat;

  static final silent = SoundFrame(
    bands: Float32List(SpectrumAnalyzer.bandCount),
    level: 0,
    bass: 0,
    mid: 0,
    treble: 0,
    beat: 0,
  );

  /// Условное движение, когда настоящего звука нет: предпросмотр, Chromecast.
  factory SoundFrame.pretend(double t) {
    final level = 0.45 + 0.25 * math.sin(t * 2.1) + 0.15 * math.sin(t * 5.3);
    return SoundFrame(
      bands: Float32List.fromList([
        for (var i = 0; i < SpectrumAnalyzer.bandCount; i++)
          level * (0.6 + 0.4 * math.sin(t * (1.3 + (i * 0.37) % 1.7) + i * 1.7)),
      ]),
      level: level,
      bass: level,
      mid: level,
      treble: level * 0.5,
      beat: 0,
    );
  }

  /// Высота спектра в точке [x] (0 — самые низкие частоты, 1 — самые высокие).
  double at(double x) {
    final p = x.clamp(0.0, 1.0) * (bands.length - 1);
    final i = p.floor();
    final j = math.min(i + 1, bands.length - 1);
    return bands[i] + (bands[j] - bands[i]) * (p - i);
  }
}

/// Превращает звук (моно, 16 бит, [sampleRate]) в [SoundFrame]: один кадр на
/// каждые [hop] отсчётов. Громкость станций разная, поэтому шкала сама
/// подстраивается под самое громкое за последние секунды.
class SpectrumAnalyzer {
  static const sampleRate = 22050;
  static const size = 1024;
  static const hop = 512;
  static const bandCount = 24;
  static const framesPerSecond = sampleRate / hop;

  static const _minHz = 40.0;
  static const _maxHz = 10000.0;

  /// Сколько децибел от самого громкого помещается на шкалу.
  static const _rangeDb = 42.0;

  final Float64List _ring = Float64List(size);
  final Float64List _re = Float64List(size);
  final Float64List _im = Float64List(size);
  final Float64List _window = Float64List.fromList([
    for (var i = 0; i < size; i++) 0.5 - 0.5 * math.cos(2 * math.pi * i / size),
  ]);
  final Float64List _cos = Float64List.fromList(
      [for (var i = 0; i < size ~/ 2; i++) math.cos(2 * math.pi * i / size)]);
  final Float64List _sin = Float64List.fromList(
      [for (var i = 0; i < size ~/ 2; i++) math.sin(2 * math.pi * i / size)]);

  /// Границы полос в номерах линий спектра.
  static final List<int> _edges = _makeEdges();

  static List<int> _makeEdges() {
    final out = <int>[];
    for (var i = 0; i <= bandCount; i++) {
      final hz = _minHz * math.pow(_maxHz / _minHz, i / bandCount);
      final bin = (hz * size / sampleRate).round();
      out.add(out.isEmpty ? math.max(1, bin) : math.max(out.last + 1, bin));
    }
    return out;
  }

  /// Номер полосы, в которую попадает частота.
  static int bandOf(double hz) {
    final bin = (hz * size / sampleRate).round();
    for (var i = 0; i < bandCount; i++) {
      if (bin < _edges[i + 1]) return i;
    }
    return bandCount - 1;
  }

  int _filled = 0; // отсчётов до следующего кадра
  double _topDb = -20;
  double _beat = 0;
  int _sinceBeat = 1000;
  final Float64List _prev = Float64List(bandCount);
  final List<double> _flux = [];

  /// Добавляет звук и отдаёт готовые кадры в [out].
  void add(Int16List pcm, void Function(SoundFrame) out) {
    var i = 0;
    while (i < pcm.length) {
      final n = math.min(hop - _filled, pcm.length - i);
      if (_filled == 0) _ring.setRange(0, size - hop, _ring, hop);
      for (var k = 0; k < n; k++) {
        _ring[size - hop + _filled + k] = pcm[i + k] / 32768.0;
      }
      _filled += n;
      i += n;
      if (_filled == hop) {
        _filled = 0;
        out(_analyze());
      }
    }
  }

  SoundFrame _analyze() {
    for (var i = 0; i < size; i++) {
      _re[i] = _ring[i] * _window[i];
      _im[i] = 0;
    }
    _fft();

    final db = Float64List(bandCount);
    var peak = -100.0;
    for (var b = 0; b < bandCount; b++) {
      var sum = 0.0;
      for (var k = _edges[b]; k < _edges[b + 1]; k++) {
        sum += _re[k] * _re[k] + _im[k] * _im[k];
      }
      // синус полной громкости даёт около 0 дБ; верхние частоты в музыке
      // всегда тише, поэтому слегка приподняты
      final v = 10 * math.log(sum * 16 / (size * size) + 1e-10) / math.ln10 + b * 0.7;
      db[b] = v;
      peak = math.max(peak, v);
    }
    // шкала быстро поднимается и медленно (около 1,5 дБ/с) опускается; ниже
    // -45 дБ не опускаем, чтобы шум в тишине не превращался в «музыку»
    _topDb = peak > _topDb
        ? _topDb + (peak - _topDb) * 0.5
        : math.max(-45.0, _topDb - 1.5 / framesPerSecond);

    final bands = Float32List(bandCount);
    var flux = 0.0;
    for (var b = 0; b < bandCount; b++) {
      final v = ((db[b] - _topDb + _rangeDb) / _rangeDb).clamp(0.0, 1.0);
      bands[b] = v;
      if (b < 7) flux += math.max(0.0, v - _prev[b]);
      _prev[b] = v;
    }

    double avg(int a, int b) {
      var s = 0.0;
      for (var i = a; i < b; i++) {
        s += bands[i];
      }
      return s / (b - a);
    }

    _detectBeat(flux / 7);
    return SoundFrame(
      bands: bands,
      level: avg(0, bandCount),
      bass: avg(0, 7), // примерно до 200 Гц
      mid: avg(7, 17), // до 2 кГц
      treble: avg(17, bandCount),
      beat: _beat,
    );
  }

  /// Удар — низкие частоты выросли заметно сильнее обычного за последнюю секунду.
  void _detectBeat(double flux) {
    _sinceBeat++;
    _beat *= 0.86;
    if (_flux.length >= 12) {
      var mean = 0.0;
      for (final f in _flux) {
        mean += f;
      }
      mean /= _flux.length;
      var dev = 0.0;
      for (final f in _flux) {
        dev += (f - mean) * (f - mean);
      }
      dev = math.sqrt(dev / _flux.length);
      if (flux > 0.06 && flux > mean + 1.6 * dev && _sinceBeat > 9) {
        _beat = 1;
        _sinceBeat = 0;
      }
    }
    _flux.add(flux);
    if (_flux.length > 43) _flux.removeAt(0);
  }

  void _fft() {
    for (var i = 1, j = 0; i < size; i++) {
      var bit = size >> 1;
      for (; j & bit != 0; bit >>= 1) {
        j ^= bit;
      }
      j ^= bit;
      if (i < j) {
        final t = _re[i];
        _re[i] = _re[j];
        _re[j] = t;
      }
    }
    for (var len = 2; len <= size; len <<= 1) {
      final half = len >> 1;
      final step = size ~/ len;
      for (var i = 0; i < size; i += len) {
        for (var k = 0; k < half; k++) {
          final c = _cos[k * step];
          final s = _sin[k * step];
          final a = i + k;
          final b = a + half;
          final xr = _re[b] * c + _im[b] * s;
          final xi = _im[b] * c - _re[b] * s;
          _re[b] = _re[a] - xr;
          _im[b] = _im[a] - xi;
          _re[a] += xr;
          _im[a] += xi;
        }
      }
    }
  }
}
