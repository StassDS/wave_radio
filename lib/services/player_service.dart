import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:media_kit/media_kit.dart';
import 'package:path_provider/path_provider.dart';

import '../audio/orphans.dart';
import '../audio/sound_tap.dart';
import '../models/recording.dart';
import '../models/station.dart';
import '../models/track_entry.dart';
import 'app_settings.dart';
import 'cast/cast_controller.dart';
import 'cast/cast_discovery.dart';
import 'cover_service.dart';
import 'crash_log.dart';
import 'icy_text.dart';
import 'notification_permission.dart';
import 'recordings_store.dart';
import 'rollback_store.dart';
import 'stream_recorder.dart';

/// Обёртка над media_kit (libmpv): воспроизведение потока и сохранённых
/// записей, громкость, ICY-метаданные, обложки, история, таймер сна, запись
/// эфира с нарезкой по трекам и автоматическое переподключение.
class PlayerService extends ChangeNotifier {
  PlayerService(this.settings, this._covers, this.recordings, this.rollback) {
    volume = settings.volume;
    _player.setVolume(volume);
    unawaited(MpvOrphans.add(_player));

    _subs.addAll([
      _player.stream.playing.listen(_onPlaying),
      _player.stream.buffering.listen(_onBuffering),
      _player.stream.volume.listen((v) {
        if (cast.connected || _ducked) return;
        volume = v;
        notifyListeners();
      }),
      _player.stream.error.listen(_onError),
      _player.stream.completed.listen((v) {
        // у плейлистов (.m3u/.pls) «завершено» приходит при раскрытии списка,
        // до начала звука — это не обрыв, переподключаться не нужно
        if (v && !isLocal && !cast.connected && _sessionPlayed) {
          _sessionPlayed = false;
          _maybeReconnect();
        }
      }),
      // сообщения libmpv (предупреждения и ошибки) — в журнал
      _player.stream.log.listen(
        (l) => CrashLog.write('mpv[${l.prefix}] ${l.text.trim()}'),
      ),
      // положение и длительность нужны только для сохранённых записей;
      // они в отдельных ValueNotifier, чтобы не перерисовывать всё приложение
      _player.stream.position.listen((d) {
        if (isLocal) {
          position.value = d;
        } else if (d > Duration.zero && _opened && ++_positionTicks >= 2) {
          _onAudible();
        }
      }),
      _player.stream.duration.listen((d) {
        if (isLocal && d > Duration.zero) duration.value = d;
      }),
    ]);

    _prevCover = settings.coverArt;
    _rollbackWasOn = settings.rollbackEnabled;
    _visWasOn = settings.visualizerEnabled;
    _normalizeWas = settings.normalizeVolume;
    settings.addListener(_onSettingsChanged);
    cast.addListener(_onCast);
    _observeMetadata();
    _probed = _probeNormalize();
  }

  late final Future<void> _probed;

  final AppSettings settings;
  final CoverService _covers;
  final RecordingsStore recordings;
  final RollbackStore rollback;
  Timer? _rollbackTimer;
  bool _rollbackWasOn = false;
  bool _visWasOn = false;
  bool _normalizeWas = false;

  /// Вывод звука на Chromecast / колонки Google Cast.
  final CastController cast = CastController();
  final Player _player = Player(
    configuration: const PlayerConfiguration(logLevel: MPVLogLevel.warn),
  );
  final List<StreamSubscription<dynamic>> _subs = [];

  late final StreamRecorder recorder = StreamRecorder(
    store: recordings,
    settings: settings,
    audioExt: _audioExt,
    recordDir: recordDirectory,
    rollback: rollback,
    entryFor: _entryFor,
    onChanged: () {
      _updateTicker();
      notifyListeners();
    },
  );

  NativePlayer? get _native {
    final p = _player.platform;
    return p is NativePlayer ? p : null;
  }

  @visibleForTesting
  NativePlayer? get debugNativePlayer => _native;

  /// Спектр и удары того, что сейчас звучит, — для визуализаторов.
  late final SoundTap sound = SoundTap(() => _native);

  // --- состояние, которое читает интерфейс ---
  Station? current;
  bool playing = false;
  bool buffering = false;
  bool reconnecting = false;
  String? nowPlaying;

  /// Ссылка (http) или путь к файлу обложки.
  String? coverUrl;
  String? error;
  double volume = 100;
  final List<TrackEntry> history = [];

  // воспроизведение сохранённой записи
  bool isLocal = false;
  Recording? currentRecording;
  final ValueNotifier<Duration> position = ValueNotifier(Duration.zero);
  final ValueNotifier<Duration> duration = ValueNotifier(Duration.zero);

  // таймер сна
  DateTime? sleepEndsAt;

  // запись эфира (состояние живёт в [recorder])
  /// Пользователь включил запись (в режиме отката фоновая запись не считается).
  bool get recording => recorder.wanted && recorder.keep;
  DateTime? get recordStarted => recorder.startedAt;
  String? get recordMessage => recorder.message;
  int get recordedCount => recorder.savedCount;

  bool get isActive => playing || buffering || reconnecting;

  Duration get sleepRemaining {
    final end = sleepEndsAt;
    if (end == null) return Duration.zero;
    final d = end.difference(DateTime.now());
    return d.isNegative ? Duration.zero : d;
  }

  Duration get recordElapsed => recordStarted == null
      ? Duration.zero
      : DateTime.now().difference(recordStarted!);

  /// Трек, разделённый на название и исполнителя. Станции пишут их одной
  /// строкой; без разделителя вся строка считается названием.
  static ({String title, String? artist}) splitTrack(String track) {
    final i = track.indexOf(' - ');
    if (i <= 0 || track.substring(i + 3).trim().isEmpty) return (title: track, artist: null);
    return (title: track.substring(i + 3).trim(), artist: track.substring(0, i).trim());
  }

  String get statusText {
    if (isLocal) {
      if (error != null) return 'Ошибка воспроизведения';
      if (buffering && !playing) return 'Загрузка…';
      final from = currentRecording?.station ?? '';
      return playing ? 'Запись · $from' : 'Пауза';
    }
    if (cast.connected) {
      final n = cast.device?.name ?? 'Chromecast';
      if (error != null) return 'Ошибка на «$n»';
      if (buffering && !playing) return 'Подключение к «$n»…';
      if (playing) return nowPlaying ?? 'Играет на «$n»';
      return 'Остановлено · «$n»';
    }
    if (reconnecting) return 'Переподключение…';
    if (error != null) return 'Ошибка воспроизведения';
    if (nowPlaying != null && (playing || buffering)) return nowPlaying!;
    if (buffering && !playing) return 'Подключение…';
    if (playing) return 'В эфире';
    return 'Остановлено';
  }

  // --- внутренние поля ---
  bool _wantPlaying = false;
  int _reconnectAttempt = 0;
  Timer? _reconnectTimer;

  /// Срабатывает, если звука нет слишком долго (сервер молчит или поток завис).
  Timer? _watchdog;
  static const _silenceLimit = Duration(seconds: 25);

  /// media_kit сообщает «играет» сразу при открытии, ещё до соединения.
  bool _engineOn = false;

  /// Новый поток открыт. Первое событие положения после этого может ещё
  /// относиться к предыдущей станции, поэтому ждём второе.
  bool _opened = false;
  int _positionTicks = 0;

  /// Станция хотя бы раз зазвучала после того, как её включили.
  bool _everPlayed = false;
  bool _ducked = false;
  Timer? _ticker;
  int _coverToken = 0;
  bool _prevCover = true;

  /// Текущее соединение дало звук (а не только открывается).
  bool _sessionPlayed = false;
  int _openToken = 0;
  Future<void> _openChain = Future<void>.value();
  // что уже установлено в libmpv: по умолчанию мы его параметров не трогаем
  BufferMode _appliedBuffer = BufferMode.normal;
  String _appliedAf = '';

  /// Цепочка аудиофильтров libmpv: нормализация громкости.
  String _afChain() {
    final parts = <String>[
      if (settings.normalizeVolume && normalizeSupported) 'loudnorm=I=-16:LRA=11:TP=-1.5',
    ];
    return parts.join(',');
  }

  /// Умеет ли libmpv выравнивать громкость. В библиотеках media_kit для Windows
  /// и Android фильтра loudnorm нет, в системном libmpv на Linux он есть.
  bool normalizeSupported = true;

  Future<void> _probeNormalize() async {
    final p = _player.platform;
    if (p is! NativePlayer) return;
    try {
      await p.setProperty('af', 'loudnorm');
      normalizeSupported = (await p.getProperty('af')).contains('loudnorm');
      await p.setProperty('af', '');
    } catch (e) {
      normalizeSupported = false;
      CrashLog.write('loudnorm: $e');
    }
    notifyListeners();
  }

  static const _backoff = [2, 4, 8, 15, 30, 60];

  // ------------------------------------------------------------------
  // Воспроизведение радио
  // ------------------------------------------------------------------

  Future<void> play(Station station) async {
    unawaited(ensureNotificationPermission()); // мини-плеер в шторке (Android 13+)
    await _stopRecorderFully();
    isLocal = false;
    currentRecording = null;
    current = station;
    nowPlaying = null;
    coverUrl = null;
    error = null;
    reconnecting = false;
    playing = false;
    _sessionPlayed = false;
    _everPlayed = false;
    _wantPlaying = true;
    _reconnectAttempt = 0;
    _reconnectTimer?.cancel();
    settings.saveLastStation(station);
    if (cast.connected) {
      await _castPlay(station);
      return;
    }
    await _open(station);
  }

  /// Открытия выполняются строго по очереди: libmpv нельзя просить открыть
  /// второй поток, пока не завершилась загрузка первого. Если за время ожидания
  /// запросили другую станцию, устаревший запрос пропускается.
  Future<void> _open(Station s) {
    final token = ++_openToken;
    _opened = false;
    _sessionPlayed = false;
    playing = false;
    buffering = true;
    error = null;
    _armWatchdog();
    notifyListeners();
    _openChain = _openChain.then((_) async {
      if (token != _openToken) return;
      try {
        // запись идёт ДО открытия потока: если упадёт сам libmpv,
        // в журнале останется станция, на которой это случилось
        CrashLog.write('подключение: ${s.name} | ${s.url}');
        await _applyAudioOptions();
        if (token != _openToken) return;
        final relayed = settings.soundAnalysis;
        final url = relayed ? await sound.prepareRadio(s.url) : s.url;
        if (token != _openToken) return;
        await _player.open(
          Media(url, httpHeaders: const {'User-Agent': 'WaveRadio/0.3'}),
        );
        if (token != _openToken) return;
        if (relayed) sound.startRadio();
        _positionTicks = 0;
        _opened = true;
      } catch (e, st) {
        CrashLog.error(e, st, where: 'open ${s.name}');
        if (token != _openToken) return;
        error = e.toString();
        buffering = false;
        notifyListeners();
        _maybeReconnect();
      }
    });
    return _openChain;
  }

  /// Радио: «пауза» = отключиться, «играть» = подключиться заново, чтобы не
  /// слушать устаревший буфер. Сохранённая запись: настоящая пауза/продолжение.
  Future<void> toggle() async {
    final s = current;
    if (s == null) return;

    if (cast.connected && !isLocal) {
      if (isActive) {
        _wantPlaying = false;
        cast.stopMedia();
        playing = false;
        buffering = false;
        notifyListeners();
      } else {
        await _castPlay(s);
      }
      return;
    }

    if (isLocal) {
      final end = duration.value;
      if (!playing &&
          end > Duration.zero &&
          position.value >= end - const Duration(milliseconds: 500)) {
        await _player.seek(Duration.zero);
      }
      await _player.playOrPause();
      return;
    }

    if (isActive) {
      final token = ++_openToken;
      _wantPlaying = false;
      _cancelTimers();
      reconnecting = false;
      await _stopRecorderFully();
      // пока сохранялась запись, могли включить другую станцию
      if (token != _openToken) return;
      // именно stop, а не pause: иначе libmpv продолжает качать поток
      await _player.stop();
      if (token != _openToken) return;
      sound.stop();
      playing = false;
      buffering = false;
      notifyListeners();
    } else {
      await play(s);
    }
  }

  Future<void> stop() async {
    final token = ++_openToken;
    _wantPlaying = false;
    _cancelTimers();
    reconnecting = false;
    await _stopRecorderFully();
    if (token != _openToken) return;
    if (cast.connected) cast.stopMedia();
    await _player.stop();
    if (token != _openToken) return;
    sound.stop();
    playing = false;
    current = null;
    currentRecording = null;
    isLocal = false;
    nowPlaying = null;
    coverUrl = null;
    error = null;
    buffering = false;
    position.value = Duration.zero;
    duration.value = Duration.zero;
    notifyListeners();
  }

  /// Временно приглушает звук (навигатор, уведомление), не меняя настройку.
  void setDucked(bool on) {
    if (_ducked == on || (on && cast.connected)) return;
    _ducked = on;
    _player.setVolume(on ? settings.volume * 0.3 : settings.volume);
  }

  Future<void> setVolume(double v) {
    final value = v.clamp(0.0, 100.0).toDouble();
    if (cast.connected) {
      cast.setVolume(value / 100);
      volume = value;
      notifyListeners();
      return Future<void>.value();
    }
    _ducked = false;
    settings.saveVolume(value);
    return _player.setVolume(value);
  }

  /// Вызывается при запуске: если включено «продолжать с последней станции».
  Future<void> resumeIfNeeded() async {
    final s = settings.lastStation;
    if (settings.resumeOnStart && s != null) await play(s);
  }

  void clearHistory() {
    history.clear();
    notifyListeners();
  }

  // ------------------------------------------------------------------
  // Сохранённые записи
  // ------------------------------------------------------------------

  Future<void> playRecording(Recording r) async {
    await _stopRecorderFully();
    if (cast.connected) await stopCasting(resumeLocal: false);
    final token = ++_openToken; // отменяем ожидающие открытия потоков
    _cancelTimers();
    _wantPlaying = false;
    reconnecting = false;
    isLocal = true;
    currentRecording = r;
    current = Station(
      id: 'rec:${r.id}',
      name: r.displayTitle,
      url: r.path,
    );
    nowPlaying = null;
    coverUrl = r.cover;
    error = null;
    buffering = true;
    position.value = Duration.zero;
    duration.value = r.duration;
    notifyListeners();
    try {
      CrashLog.write('воспроизведение записи: ${r.path}');
      sound.stop();
      await _player.open(Media(r.path));
      if (token == _openToken) sound.startFile(r.path);
    } catch (e, st) {
      CrashLog.error(e, st, where: 'playRecording');
      if (token != _openToken) return;
      error = e.toString();
      buffering = false;
      notifyListeners();
    }
  }

  Future<void> seek(Duration d) {
    final end = duration.value;
    var target = d < Duration.zero ? Duration.zero : d;
    if (end > Duration.zero && target > end) target = end;
    position.value = target;
    return _player.seek(target);
  }

  Future<void> seekBy(Duration delta) => seek(position.value + delta);

  // ------------------------------------------------------------------
  // Chromecast
  // ------------------------------------------------------------------

  String? get castDeviceName => cast.connected ? cast.device?.name : null;
  bool get isCasting => cast.connected;
  bool _castWas = false;

  /// Перенести звук на Chromecast. Если играет станция, она продолжится там.
  Future<void> castTo(CastDevice d) async {
    final s = current;
    final wasRadio = s != null && !isLocal && isActive;
    _openToken++;
    _cancelTimers();
    reconnecting = false;
    await _stopRecorderFully();
    try {
      await _player.stop();
    } catch (_) {}
    sound.stop();
    playing = false;
    buffering = false;
    error = null;
    notifyListeners();
    try {
      await cast.connect(d);
    } catch (e) {
      error = 'Не удалось подключиться к «${d.name}»: $e';
      CrashLog.write('cast: подключение к ${d.name}: $e');
      notifyListeners();
      return;
    }
    _castWas = true;
    if (wasRadio) await _castPlay(s);
    notifyListeners();
  }

  /// Вернуть звук на это устройство. Станция, если играла, продолжится здесь.
  Future<void> stopCasting({bool resumeLocal = true}) async {
    final s = current;
    final was = isActive && !isLocal;
    _castWas = false;
    await cast.disconnect(stopApp: true);
    volume = settings.volume; // у Chromecast была своя громкость
    playing = false;
    buffering = false;
    notifyListeners();
    if (resumeLocal && s != null && !isLocal && was) await play(s);
  }

  Future<void> _castPlay(Station s) async {
    current = s;
    isLocal = false;
    error = null;
    buffering = true;
    _wantPlaying = true;
    notifyListeners();
    try {
      await cast.load(s, coverUrl: (coverUrl ?? '').startsWith('http') ? coverUrl : null);
    } catch (e) {
      CrashLog.write('cast: ${s.name}: $e');
      error = 'Не удалось запустить на «${cast.device?.name ?? 'устройстве'}»: $e';
      buffering = false;
      notifyListeners();
    }
  }

  void _onCast() {
    if (!cast.connected) {
      if (_castWas) {
        // связь с устройством потеряна
        _castWas = false;
        volume = settings.volume;
        playing = false;
        buffering = false;
      }
      // список найденных устройств и ход поиска тоже показываются через плеер
      notifyListeners();
      return;
    }
    switch (cast.playerState) {
      case 'PLAYING':
        playing = true;
        buffering = false;
        error = null;
      case 'BUFFERING':
      case 'LOADING':
        buffering = true;
      default: // PAUSED, IDLE
        if (!buffering || cast.idleReason != null) {
          playing = false;
          buffering = false;
        }
        if (cast.idleReason == 'ERROR') {
          error = 'Устройство не смогло воспроизвести поток';
        }
    }
    final v = cast.volume;
    if (v != null) volume = v * 100;
    notifyListeners();
  }

  // ------------------------------------------------------------------
  // Автопереподключение
  // ------------------------------------------------------------------

  void _cancelTimers() {
    _reconnectTimer?.cancel();
    _watchdog?.cancel();
  }

  void _armWatchdog() {
    _watchdog?.cancel();
    if (!_wantPlaying) return;
    final token = _openToken;
    _watchdog = Timer(_silenceLimit, () {
      if (!_wantPlaying || isLocal || cast.connected || token != _openToken) return;
      CrashLog.write('нет звука ${_silenceLimit.inSeconds} с: ${current?.name}');
      _fail('Станция не отвечает');
    });
  }

  void _onPlaying(bool v) {
    if (cast.connected) return; // звук идёт на другом устройстве
    _engineOn = v;
    if (isLocal) {
      playing = v;
      if (v) error = null;
    } else if (!v) {
      playing = false;
    }
    // «играет» для радио выставляет _onAudible, когда действительно пошёл звук
    notifyListeners();
  }

  void _onBuffering(bool v) {
    if (cast.connected) return;
    if (isLocal) {
      buffering = v;
    } else {
      // пока звук не пошёл, это всё ещё подключение
      buffering = _wantPlaying && !reconnecting && (v || !_sessionPlayed);
      if (_sessionPlayed) {
        if (v) {
          _armWatchdog();
        } else {
          _watchdog?.cancel();
        }
      }
    }
    notifyListeners();
  }

  /// Пошёл звук радиостанции.
  void _onAudible() {
    if (_sessionPlayed || isLocal || cast.connected) return;
    if (!_wantPlaying || !_engineOn) return;
    _sessionPlayed = true;
    _everPlayed = true;
    _reconnectAttempt = 0;
    _cancelTimers();
    reconnecting = false;
    playing = true;
    buffering = false;
    error = null;
    // поток вернулся после обрыва — продолжаем запись новым фрагментом
    final s = current;
    if (s != null && recorder.wanted && !recorder.hasSegment) {
      recorder.resume(s, title: nowPlaying, entry: _entryFor(nowPlaying));
    }
    _scheduleRollback();
    notifyListeners();
  }

  void _onError(String e) {
    if (e.isEmpty || cast.connected) return;
    if (!isLocal) {
      // После stop() приходят запоздалые ошибки прежнего потока.
      if (!_wantPlaying) return;
      // Битый кадр посреди эфира — не обрыв: настоящий обрыв даст completed
      // или тишину, за которой следит _watchdog.
      if (_sessionPlayed ||
          e.startsWith('Error decoding') ||
          e.startsWith('Option ')) {
        return;
      }
      _fail(e);
      return;
    }
    error = e;
    buffering = false;
    notifyListeners();
  }

  void _fail(String e) {
    error = e;
    playing = false;
    buffering = false;
    _sessionPlayed = false;
    notifyListeners();
    if (recorder.wanted) recorder.suspend();
    _maybeReconnect();
  }

  void _maybeReconnect() {
    final s = current;
    if (isLocal || !_wantPlaying || s == null) return;
    if (_reconnectTimer?.isActive ?? false) return;
    _watchdog?.cancel();
    if (recorder.wanted) recorder.suspend();
    playing = false;
    buffering = false;
    // Станция, которая уже играла, могла пропасть из-за сети: пробуем дальше
    // раз в минуту. Ни разу не ответившую после всех попыток бросаем.
    final giveUp = _reconnectAttempt >= _backoff.length && !_everPlayed;
    if (!settings.autoReconnect || giveUp) {
      reconnecting = false;
      _wantPlaying = false;
      error ??= 'Поток прервался';
      unawaited(_stopRecorderFully());
      unawaited(_player.stop());
      sound.stop();
      notifyListeners();
      return;
    }
    final delay = _backoff[math.min(_reconnectAttempt, _backoff.length - 1)];
    _reconnectAttempt++;
    reconnecting = true;
    notifyListeners();
    _reconnectTimer = Timer(Duration(seconds: delay), () {
      reconnecting = false;
      if (_wantPlaying && current?.id == s.id) _open(s);
    });
  }

  // ------------------------------------------------------------------
  // Параметры звука
  // ------------------------------------------------------------------

  /// Меняет параметры libmpv только если настройка действительно изменилась.
  /// При значениях по умолчанию (обычный буфер, без выравнивания) libmpv
  /// не трогается вообще.
  Future<void> _applyAudioOptions() async {
    final p = _player.platform;
    if (p is! NativePlayer) return;
    await _probed;
    try {
      if (_appliedBuffer != settings.bufferMode) {
        final secs = switch (settings.bufferMode) {
          BufferMode.low => 3,
          BufferMode.normal => 10,
          BufferMode.high => 30,
        };
        await p.setProperty('cache-secs', '$secs');
        await p.setProperty('demuxer-readahead-secs', '$secs');
        _appliedBuffer = settings.bufferMode;
      }
      final af = _afChain();
      if (_appliedAf != af) {
        await p.setProperty('af', af);
        _appliedAf = af;
      }
    } catch (e) {
      CrashLog.write('параметры libmpv не применены: $e');
    }
  }

  void _onSettingsChanged() {
    if (_visWasOn != settings.visualizerEnabled) {
      _visWasOn = settings.visualizerEnabled;
      if (settings.visualizerEnabled) needSound();
    }
    if (_rollbackWasOn != settings.rollbackEnabled) {
      _rollbackWasOn = settings.rollbackEnabled;
      if (settings.rollbackEnabled) {
        _scheduleRollback();
      } else if (recorder.wanted && !recorder.keep) {
        unawaited(recorder.stop());
      }
    }
    if (_normalizeWas != settings.normalizeVolume) {
      _normalizeWas = settings.normalizeVolume;
      if (!cast.connected) unawaited(_applyAudioOptions());
    }
    unawaited(rollback.trim());
    if (_prevCover != settings.coverArt) {
      _prevCover = settings.coverArt;
      if (isLocal) return;
      if (!settings.coverArt) {
        coverUrl = null;
        notifyListeners();
      } else if (nowPlaying != null && history.isNotEmpty) {
        _loadCover(nowPlaying!, history.first);
      }
    }
  }

  /// Визуализатору нужен настоящий звук. В первый раз станцию проще открыть
  /// заново, через ретранслятор; дальше все станции сразу идут через него.
  /// Во время записи не трогаем: звук подключится со следующей станцией.
  void needSound() {
    if (!settings.soundAnalysis) settings.setSoundAnalysis(true);
    final s = current;
    if (isLocal || s == null || !playing || cast.connected || recording) return;
    if (!sound.hasRadio) unawaited(_open(s));
  }

  // ------------------------------------------------------------------
  // Метаданные и обложки
  // ------------------------------------------------------------------

  TrackEntry? _entryFor(String? title) {
    if (title == null) return null;
    for (final e in history) {
      if (e.title == title) return e;
    }
    return null;
  }

  Future<void> _observeMetadata() async {
    final platform = _player.platform;
    if (platform is! NativePlayer) return;
    try {
      await platform.observeProperty('metadata', (_) async {
        if (isLocal) return;
        try {
          final title = fixIcyEncoding(
            await platform.getProperty('metadata/by-key/icy-title'),
          ).trim();
          if (title.isEmpty || title == nowPlaying) return;
          nowPlaying = title;
          coverUrl = null;
          final entry = TrackEntry(
            title: title,
            station: current?.name ?? '',
            time: DateTime.now(),
          );
          history.insert(0, entry);
          if (history.length > 50) history.removeLast();
          notifyListeners();
          _loadCover(title, entry);
          recorder.onTitle(title, entry);
        } catch (_) {
          // у станции нет ICY-тегов — это нормально
        }
      });
    } catch (_) {}
  }

  Future<void> _loadCover(String title, TrackEntry entry) async {
    if (!settings.coverArt) return;
    final token = ++_coverToken;
    final url = await _covers.find(title);
    if (url == null) return;
    entry.coverUrl = url;
    if (token == _coverToken && nowPlaying == title && settings.coverArt) {
      coverUrl = url;
    }
    notifyListeners();
  }

  // ------------------------------------------------------------------
  // Таймер сна
  // ------------------------------------------------------------------

  void setSleepTimer(Duration? d) {
    sleepEndsAt = d == null ? null : DateTime.now().add(d);
    _updateTicker();
    notifyListeners();
  }

  void _updateTicker() {
    final need = sleepEndsAt != null || recording;
    if (need && _ticker == null) {
      _ticker = Timer.periodic(const Duration(seconds: 1), _tick);
    } else if (!need) {
      _ticker?.cancel();
      _ticker = null;
    }
  }

  void _tick(Timer _) {
    final end = sleepEndsAt;
    if (end != null && !DateTime.now().isBefore(end)) {
      sleepEndsAt = null;
      _updateTicker();
      if (isActive) toggle();
    }
    notifyListeners();
  }

  // ------------------------------------------------------------------
  // Запись эфира: папка, управление, связь с libmpv
  // ------------------------------------------------------------------

  Future<Directory> recordDirectory() async {
    var path = settings.recordDir.trim();
    if (path.isEmpty) {
      if (Platform.isAndroid) {
        final base = await getExternalStorageDirectory() ??
            await getApplicationDocumentsDirectory();
        path = '${base.path}/records';
      } else {
        path = settings.defaultRecordDir;
        if (path.isEmpty) {
          path = '${(await getApplicationDocumentsDirectory()).path}/records';
        }
      }
    }
    final dir = Directory(path);
    if (!await dir.exists()) await dir.create(recursive: true);
    return dir;
  }

  /// Полностью останавливает запись, в том числе фоновую запись отката
  /// (при смене станции, паузе, переходе к сохранённой записи).
  Future<void> _stopRecorderFully() async {
    _rollbackTimer?.cancel();
    if (recorder.wanted) {
      await recorder.stop();
      _updateTicker();
    }
  }

  /// Запускает фоновую запись для «Отката» через пару секунд после начала
  /// звука: к этому времени mpv уже знает формат потока.
  void _scheduleRollback() {
    _rollbackTimer?.cancel();
    if (!settings.rollbackEnabled) return;
    _rollbackTimer = Timer(const Duration(seconds: 2), () async {
      final s = current;
      if (!settings.rollbackEnabled ||
          s == null ||
          isLocal ||
          cast.connected ||
          !playing ||
          recorder.wanted ||
          _player.platform is! NativePlayer) {
        return;
      }
      try {
        await recorder.start(
          s,
          title: nowPlaying,
          entry: _entryFor(nowPlaying),
          keepTracks: false,
        );
      } catch (e, st) {
        CrashLog.error(e, st, where: 'rollback start');
      }
    });
  }

  Future<void> startRecording() async {
    final s = current;
    if (cast.connected) {
      recorder.message = 'Запись недоступна, пока звук идёт на Chromecast';
      notifyListeners();
      return;
    }
    if (isLocal || s == null || !playing) {
      recorder.message = 'Сначала включите станцию';
      notifyListeners();
      return;
    }
    if (_player.platform is! NativePlayer) {
      recorder.message = 'Запись недоступна на этой платформе';
      notifyListeners();
      return;
    }
    if (recorder.wanted) {
      recorder.beginKeep(); // фоновая запись отката уже идёт — просто сохраняем треки
    } else {
      await recorder.start(s, title: nowPlaying, entry: _entryFor(nowPlaying));
    }
    _updateTicker();
    notifyListeners();
  }

  Future<void> stopRecording() async {
    if (settings.rollbackEnabled && recorder.wanted) {
      await recorder.endKeep(); // откат продолжает писать в буфер
    } else {
      await recorder.stop();
    }
    _updateTicker();
    notifyListeners();
  }

  /// Расширение файла берём по реальному кодеку потока, а не по данным каталога.
  Future<String?> _audioExt() async {
    final p = _player.platform;
    if (p is! NativePlayer) return null;
    try {
      final codec = (await p.getProperty('audio-codec-name')).trim().toLowerCase();
      switch (codec) {
        case 'mp3':
          return 'mp3';
        case 'aac':
          return 'aac';
        case 'opus':
          return 'opus';
        case 'vorbis':
          return 'ogg';
        case 'flac':
          return 'flac';
      }
    } catch (_) {}
    return null;
  }

  /// Закрытие программы: дописать и сохранить то, что сейчас записывается.
  Future<void> shutdown() async {
    _openToken++;
    _wantPlaying = false;
    _cancelTimers();
    await settings.flush();
    await _stopRecorderFully();
    await recorder.idle();
  }

  @override
  void dispose() {
    settings.removeListener(_onSettingsChanged);
    cast.removeListener(_onCast);
    cast.dispose();
    _cancelTimers();
    _rollbackTimer?.cancel();
    sound.dispose();
    _ticker?.cancel();
    for (final s in _subs) {
      s.cancel();
    }
    position.dispose();
    duration.dispose();
    unawaited(MpvOrphans.remove(_player));
    _player.dispose();
    super.dispose();
  }
}
