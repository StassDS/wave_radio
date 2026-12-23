import 'dart:async';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' show VoidCallback;

import 'package:http/http.dart' as http;

import '../models/recording.dart';
import '../models/station.dart';
import '../models/track_entry.dart';
import 'app_settings.dart';
import 'crash_log.dart';
import 'id3_tagger.dart';
import 'recordings_store.dart';
import 'rollback_store.dart';

/// Текущий фрагмент записи.
class _Segment {
  _Segment({
    required this.path,
    required this.ext,
    required this.station,
    required this.startedAt,
    required this.atBoundary,
    this.title,
    this.entry,
  });

  final String path;
  final String ext;
  final Station station;
  final DateTime startedAt;

  /// Начат ли фрагмент ровно на смене трека (а не «посреди» трека).
  final bool atBoundary;

  /// Название трека («Исполнитель - Трек»), null — пока неизвестно.
  String? title;
  TrackEntry? entry;
}

/// Запись эфира с нарезкой по трекам.
///
/// Поток пишет сам libmpv (`stream-record`). Когда станция присылает новое
/// название трека, мы переключаем запись на новый файл, а прежний сохраняем:
///  * «полный» — начался и закончился на границах треков;
///  * «неполный» — запись включили/выключили посреди трека или поток оборвался;
///  * «без разделения» — станция не передаёт названий, записан весь поток.
///
/// Точность границы — доли секунды: название приходит чуть позже первых пакетов
/// нового трека, поэтому в конец предыдущего файла может попасть начало следующего.
class StreamRecorder {
  StreamRecorder({
    required this.store,
    required this.settings,
    required this.setRecordFile,
    required this.audioExt,
    required this.recordDir,
    required this.rollback,
    required this.onChanged,
  });

  final RecordingsStore store;
  final RollbackStore rollback;
  final AppSettings settings;

  /// Включить запись в файл (пустая строка — остановить).
  final Future<void> Function(String path) setRecordFile;

  /// Расширение по реальному кодеку потока (mp3/aac/…), null — неизвестно.
  final Future<String?> Function() audioExt;
  final Future<Directory> Function() recordDir;
  final VoidCallback onChanged;

  /// Фрагменты короче этого не сохраняются (мусор на стыках).
  static const minSeconds = 10;

  /// Первое название, пришедшее в первые секунды, относится к текущему треку,
  /// а не является границей.
  static const _initialTitleWindow = Duration(seconds: 6);

  /// Идёт ли запись фрагментов (в режиме отката — постоянно, пока играет станция).
  bool wanted = false;

  /// Пользователь нажал «Запись»: завершённые треки сохраняются в «Записи».
  /// Без этого, при включённом откате, они уходят в буфер.
  bool keep = false;
  DateTime? keepSince;
  DateTime? startedAt;
  int savedCount = 0;
  String? message;

  _Segment? _seg;
  Future<void> _chain = Future<void>.value();

  bool get hasSegment => _seg != null;

  Future<void> _enqueue(Future<void> Function() job) {
    _chain = _chain.then((_) async {
      try {
        await job();
      } catch (e, st) {
        CrashLog.error(e, st, where: 'recorder');
      }
    });
    return _chain;
  }

  // ------------------------------------------------------------------
  // Управление
  // ------------------------------------------------------------------

  /// [keepTracks] = false: фоновая запись для «Отката» (треки идут в буфер).
  Future<void> start(
    Station s, {
    String? title,
    TrackEntry? entry,
    bool keepTracks = true,
  }) =>
      _enqueue(() async {
        if (wanted) return;
        wanted = true;
        keep = keepTracks;
        keepSince = keepTracks ? DateTime.now() : null;
        startedAt = DateTime.now();
        savedCount = 0;
        message = keepTracks ? 'Идёт запись…' : null;
        try {
          await _begin(s, atBoundary: false, title: title, entry: entry);
        } catch (e) {
          wanted = false;
          keep = false;
          startedAt = null;
          _seg = null;
          message = 'Не удалось начать запись: $e';
        }
        onChanged();
      });

  /// Включить сохранение в «Записи» для уже идущей фоновой записи (откат).
  void beginKeep() {
    if (!wanted) return;
    keep = true;
    keepSince = DateTime.now();
    savedCount = 0;
    message = 'Идёт запись…';
    onChanged();
  }

  /// Выключить сохранение в «Записи», оставив фоновую запись отката.
  void endKeep() {
    keep = false;
    keepSince = null;
    onChanged();
  }

  /// Пользователь остановил запись.
  Future<void> stop() => _enqueue(() async {
        wanted = false;
        final k = keep;
        keep = false;
        keepSince = null;
        final seg = _seg;
        _seg = null;
        if (seg != null) {
          final ended = DateTime.now();
          await _clear();
          _finalize(seg, endedAt: ended, endedAtBoundary: false, keepIt: k);
        }
        startedAt = null;
        onChanged();
      });

  /// Поток оборвался: сохраняем фрагмент как неполный, но запись «хотим» дальше.
  Future<void> suspend() => _enqueue(() async {
        final seg = _seg;
        if (!wanted || seg == null) return;
        _seg = null;
        final ended = DateTime.now();
        await _clear();
        _finalize(seg, endedAt: ended, endedAtBoundary: false, keepIt: keep);
        if (keep) message = 'Поток прервался, жду переподключения…';
        onChanged();
      });

  /// Поток снова пошёл: продолжаем запись новым фрагментом.
  Future<void> resume(Station s, {String? title, TrackEntry? entry}) =>
      _enqueue(() async {
        if (!wanted || _seg != null) return;
        try {
          await _begin(s, atBoundary: false, title: title, entry: entry);
          if (keep) message = 'Идёт запись…';
        } catch (e) {
          message = 'Не удалось продолжить запись: $e';
        }
        onChanged();
      });

  /// Станция прислала название трека.
  void onTitle(String title, TrackEntry entry) {
    if (!wanted) return;
    _enqueue(() async {
      final seg = _seg;
      if (seg == null) return;

      final sinceStart = DateTime.now().difference(seg.startedAt);
      if (seg.title == null && sinceStart < _initialTitleWindow) {
        // название того трека, который уже играет в момент включения записи
        seg.title = title;
        seg.entry = entry;
        return;
      }
      if (seg.title != null && _norm(seg.title!) == _norm(title)) return;

      // граница трека: новый файл открывается сразу, старый сохраняем
      final ended = DateTime.now();
      try {
        await _begin(seg.station, atBoundary: true, title: title, entry: entry);
      } catch (e) {
        message = 'Не удалось начать запись нового трека: $e';
        onChanged();
        return;
      }
      _finalize(seg, endedAt: ended, endedAtBoundary: true, keepIt: keep);
      onChanged();
    });
  }

  // ------------------------------------------------------------------
  // Фрагменты
  // ------------------------------------------------------------------

  Future<void> _begin(
    Station s, {
    required bool atBoundary,
    String? title,
    TrackEntry? entry,
  }) async {
    final ext = await audioExt() ?? _extFromStation(s);
    // при включённом откате фрагменты пишутся в буфер, оттуда же их забирает «Запись»
    final dir = settings.rollbackEnabled ? await rollback.directory() : await recordDir();
    // временное скрытое имя; настоящее появится при сохранении, когда будет
    // известно, полный фрагмент или нет
    final path = '${dir.path}${Platform.pathSeparator}'
        '.wave-rec-${DateTime.now().microsecondsSinceEpoch}.$ext';
    await setRecordFile(path);
    _seg = _Segment(
      path: path,
      ext: ext,
      station: s,
      startedAt: DateTime.now(),
      atBoundary: atBoundary,
      title: title,
      entry: entry,
    );
  }

  Future<void> _clear() async {
    try {
      await setRecordFile('');
    } catch (_) {}
  }

  void _finalize(
    _Segment seg, {
    required DateTime endedAt,
    required bool endedAtBoundary,
    required bool keepIt,
  }) {
    unawaited(_finalizeAsync(seg, endedAt, endedAtBoundary, keepIt));
  }

  Future<void> _finalizeAsync(
    _Segment seg,
    DateTime endedAt,
    bool endedAtBoundary,
    bool keepIt,
  ) async {
    try {
      // libmpv закрывает файл в своём потоке — даём ему время
      await Future<void>.delayed(const Duration(milliseconds: 900));

      final file = File(seg.path);
      if (!await file.exists()) {
        CrashLog.write('запись: файл ${seg.path} не создан');
        message = 'Запись не создалась: этот формат потока не поддерживает запись';
        onChanged();
        return;
      }
      final size = await file.length();
      final seconds = endedAt.difference(seg.startedAt).inSeconds;

      final RecStatus status;
      if (seg.title == null) {
        status = RecStatus.unsplit;
      } else if (seg.atBoundary && endedAtBoundary) {
        status = RecStatus.full;
      } else {
        status = RecStatus.partial;
      }

      CrashLog.write('запись: фрагмент ${seg.ext} ${seconds}с ${size}Б '
          'статус=${status.name} keep=$keepIt откат=${settings.rollbackEnabled}');
      final tooShort = seconds < minSeconds || size < 4096;
      if (tooShort) {
        await _tryDelete(file);
        return;
      }

      final fullTitle = seg.title;
      final coverUrl = settings.coverArt ? seg.entry?.coverUrl : null;

      // откат: трек уходит в буфер, пока пользователь не нажал «Запись»
      if (settings.rollbackEnabled && !keepIt) {
        final parsed = _parseTitle(fullTitle);
        final id = DateTime.now().microsecondsSinceEpoch.toString();
        final dest = '${file.parent.path}${Platform.pathSeparator}$id.${seg.ext}';
        await _rename(file, dest);
        await rollback.add(
          Recording(
            id: id,
            path: dest,
            title: parsed.title,
            artist: parsed.artist,
            station: seg.station.name,
            stationUrl: seg.station.url,
            stationId: seg.station.id,
            stationFavicon: seg.station.favicon,
            recordedAt: seg.startedAt,
            durationMs: endedAt.difference(seg.startedAt).inMilliseconds,
            sizeBytes: await File(dest).length(),
            status: status,
            coverUrl: coverUrl,
          ),
        );
        return;
      }

      if (status == RecStatus.partial && !settings.saveIncomplete) {
        await _tryDelete(file);
        return;
      }

      await _saveToLibrary(
        file,
        fullTitle: fullTitle,
        station: seg.station.name,
        stationUrl: seg.station.url,
        stationId: seg.station.id,
        stationFavicon: seg.station.favicon,
        ext: seg.ext,
        startedAt: seg.startedAt,
        durationMs: endedAt.difference(seg.startedAt).inMilliseconds,
        status: status,
        coverUrl: coverUrl,
      );
    } catch (e, st) {
      CrashLog.error(e, st, where: 'finalize');
      message = 'Не удалось сохранить фрагмент: $e';
      onChanged();
    }
  }

  /// Сохраняет трек из буфера отката в «Записи». Файл при этом переносится.
  Future<bool> promote(Recording r) async {
    try {
      final file = File(r.path);
      if (!await file.exists()) return false;
      final ext = r.path.contains('.') ? r.path.split('.').last : 'mp3';
      await _saveToLibrary(
        file,
        fullTitle: r.title.isEmpty
            ? null
            : (r.artist.isEmpty ? r.title : '${r.artist} - ${r.title}'),
        station: r.station,
        stationUrl: r.stationUrl,
        stationId: r.stationId,
        stationFavicon: r.stationFavicon,
        ext: ext,
        startedAt: r.recordedAt,
        durationMs: r.durationMs,
        status: r.status,
        coverUrl: r.coverUrl,
      );
      await rollback.remove(r, deleteFile: false);
      return true;
    } catch (e, st) {
      CrashLog.error(e, st, where: 'promote');
      return false;
    }
  }

  /// Теги, обложка, понятное имя файла и запись в список «Записи».
  Future<void> _saveToLibrary(
    File file, {
    required String? fullTitle,
    required String station,
    required String stationUrl,
    required String stationId,
    required String stationFavicon,
    required String ext,
    required DateTime startedAt,
    required int durationMs,
    required RecStatus status,
    required String? coverUrl,
  }) async {
    final parsed = _parseTitle(fullTitle);
    final suffix = switch (status) {
      RecStatus.full => '',
      RecStatus.partial => ' [неполный]',
      RecStatus.unsplit => ' [без разделения]',
    };
    final base = _clip(
      fullTitle != null
          ? _safe(fullTitle)
          : '${_safe(station)} - ${_stamp(startedAt)}',
      120,
    );
    final id = DateTime.now().microsecondsSinceEpoch.toString();

    // обложка: скачиваем копию (для списка записей и для тега)
    Uint8List? coverBytes;
    String? coverPath;
    if (coverUrl != null && store.coverDirPath != null) {
      coverBytes = await _download(coverUrl);
      if (coverBytes != null) {
        final png = coverBytes.length > 4 &&
            coverBytes[0] == 0x89 &&
            coverBytes[1] == 0x50;
        coverPath = '${store.coverDirPath}${Platform.pathSeparator}'
            '$id.${png ? 'png' : 'jpg'}';
        try {
          await File(coverPath).writeAsBytes(coverBytes);
        } catch (_) {
          coverPath = null;
        }
      }
    }

    // ID3-тег с указанием, откуда записан трек (mp3 и aac)
    if (ext == 'mp3' || ext == 'aac') {
      try {
        await Id3Tagger.write(
          file,
          Id3Info(
            title: parsed.title.isEmpty ? null : parsed.title,
            artist: parsed.artist.isEmpty ? null : parsed.artist,
            album: station,
            year: startedAt.year.toString(),
            comment: 'Записано с радиостанции «$station» '
                '($stationUrl). Статус: ${_statusText(status)}.',
            extra: {
              'SOURCE_STATION': station,
              'SOURCE_URL': stationUrl,
              'RECORDING_STATUS': status.name,
              'RECORDED_AT': startedAt.toIso8601String(),
            },
            cover: coverBytes,
          ),
        );
      } catch (e, st) {
        CrashLog.error(e, st, where: 'ID3');
      }
    }

    final target = await recordDir();
    final finalPath = await _uniquePath(target.path, '$base$suffix', ext);
    await _rename(file, finalPath);

    await store.add(
      Recording(
        id: id,
        path: finalPath,
        title: parsed.title,
        artist: parsed.artist,
        station: station,
        stationUrl: stationUrl,
        stationId: stationId,
        stationFavicon: stationFavicon,
        recordedAt: startedAt,
        durationMs: durationMs,
        sizeBytes: await File(finalPath).length(),
        status: status,
        coverPath: coverPath,
        coverUrl: coverUrl,
      ),
    );
    savedCount++;
    message = 'Сохранено: ${fullTitle ?? station} (${_statusText(status)})';
    onChanged();
  }

  // ------------------------------------------------------------------
  // Вспомогательное
  // ------------------------------------------------------------------

  static String _statusText(RecStatus s) => switch (s) {
        RecStatus.full => 'полный',
        RecStatus.partial => 'неполный',
        RecStatus.unsplit => 'без разделения',
      };

  static ({String artist, String title}) _parseTitle(String? full) {
    if (full == null) return (artist: '', title: '');
    final i = full.indexOf(' - ');
    if (i > 0) {
      return (
        artist: full.substring(0, i).trim(),
        title: full.substring(i + 3).trim(),
      );
    }
    return (artist: '', title: full.trim());
  }

  static String _norm(String s) =>
      s.toLowerCase().replaceAll(RegExp(r'\s+'), ' ').trim();

  static String _safe(String name) {
    var s = name.replaceAll(RegExp(r'[\\/:*?"<>|\u0000-\u001f]'), '_').trim();
    s = s.replaceFirst(RegExp(r'^\.+'), '');
    return s.isEmpty ? 'radio' : s;
  }

  static String _clip(String s, int max) =>
      s.runes.length <= max ? s : String.fromCharCodes(s.runes.take(max));

  static String _stamp(DateTime t) {
    String two(int v) => v.toString().padLeft(2, '0');
    return '${t.year}-${two(t.month)}-${two(t.day)} '
        '${two(t.hour)}-${two(t.minute)}-${two(t.second)}';
  }

  static String _extFromStation(Station s) {
    switch (s.codec.toLowerCase()) {
      case 'aac':
      case 'aac+':
        return 'aac';
      case 'ogg':
      case 'vorbis':
        return 'ogg';
      case 'opus':
        return 'opus';
      case 'flac':
        return 'flac';
      case 'mp3':
        return 'mp3';
    }
    final m = RegExp(r'\.(mp3|aac|ogg|opus|flac)(\?|$)', caseSensitive: false)
        .firstMatch(s.url);
    return m == null ? 'mp3' : m.group(1)!.toLowerCase();
  }

  static Future<String> _uniquePath(String dir, String base, String ext) async {
    final sep = Platform.pathSeparator;
    var path = '$dir$sep$base.$ext';
    var n = 2;
    while (await File(path).exists()) {
      path = '$dir$sep$base ($n).$ext';
      n++;
    }
    return path;
  }

  /// На Windows файл может быть ещё занят mpv — несколько попыток.
  static Future<void> _rename(File file, String to) async {
    for (var attempt = 0; attempt < 6; attempt++) {
      try {
        await file.rename(to);
        return;
      } on FileSystemException {
        await Future<void>.delayed(const Duration(milliseconds: 300));
      }
    }
    await file.copy(to);
    await _tryDelete(file);
  }

  static Future<void> _tryDelete(File f) async {
    try {
      if (await f.exists()) await f.delete();
    } catch (_) {}
  }

  static Future<Uint8List?> _download(String url) async {
    try {
      final res = await http
          .get(Uri.parse(url), headers: const {'User-Agent': 'WaveRadio/0.3'})
          .timeout(const Duration(seconds: 10));
      if (res.statusCode != 200) return null;
      final bytes = res.bodyBytes;
      if (bytes.isEmpty || bytes.length > 3 * 1024 * 1024) return null;
      return bytes;
    } catch (_) {
      return null;
    }
  }
}
