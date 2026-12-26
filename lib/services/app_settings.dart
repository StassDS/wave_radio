import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../models/station.dart';

/// Размер буфера потока: меньше — быстрее старт, больше — устойчивее к обрывам.
enum BufferMode { low, normal, high }

/// Чёткость полноэкранного визуализатора: авто подстраивается под видеокарту.
enum SceneQuality { auto, low, high }

/// Пользовательские настройки. Хранятся в SharedPreferences.
class AppSettings extends ChangeNotifier {
  AppSettings(this._prefs) {
    coverArt = _prefs.getBool('cover_art') ?? true;
    autoReconnect = _prefs.getBool('auto_reconnect') ?? true;
    normalizeVolume = _prefs.getBool('normalize_volume') ?? false;
    resumeOnStart = _prefs.getBool('resume_on_start') ?? false;
    syncWindowChrome = _prefs.getBool('sync_window_chrome') ?? true;
    saveIncomplete = _prefs.getBool('save_incomplete') ?? true;
    updateRepo = _prefs.getString('update_repo') ?? '';
    updateToken = _prefs.getString('update_token') ?? '';
    checkUpdates = _prefs.getBool('check_updates') ?? true;
    rollbackEnabled = _prefs.getBool('rollback_enabled') ?? false;
    visualizerEnabled = _prefs.getBool('visualizer_enabled') ?? false;
    sceneId = _prefs.getString('scene_id') ?? 'tunnel';
    sceneThemeColors = _prefs.getBool('scene_theme_colors') ?? false;
    sceneShuffle = _prefs.getBool('scene_shuffle') ?? false;
    sceneQuality = SceneQuality.values.asNameMap()[_prefs.getString('scene_quality')] ??
        SceneQuality.auto;
    soundAnalysis = _prefs.getBool('sound_analysis') ?? visualizerEnabled;
    visualizerId = _prefs.getString('visualizer_id') ?? 'bars';
    discordEnabled = _prefs.getBool('discord_enabled') ?? false;
    discordAppId = _prefs.getString('discord_app_id') ?? '';
    rollbackMb = _prefs.getInt('rollback_mb') ?? 1024;
    syncAuto = _prefs.getBool('sync_auto') ?? true;
    syncFavorites = _prefs.getBool('sync_favorites') ?? true;
    syncThemes = _prefs.getBool('sync_themes') ?? true;
    syncRecordings = _prefs.getBool('sync_recordings') ?? false;
    skippedVersion = _prefs.getString('skipped_version') ?? '';
    bufferMode =
        BufferMode.values[(_prefs.getInt('buffer_mode') ?? 1).clamp(0, 2).toInt()];
    recordDir = _prefs.getString('record_dir') ?? '';
    volume = _prefs.getDouble('volume') ?? 100;

    final raw = _prefs.getString('last_station');
    if (raw != null) {
      try {
        lastStation = Station.fromJson(jsonDecode(raw) as Map<String, dynamic>);
      } catch (_) {}
    }
  }

  final SharedPreferences _prefs;

  bool coverArt = true;
  bool autoReconnect = true;
  bool normalizeVolume = false;
  bool resumeOnStart = false;
  bool syncWindowChrome = true;

  /// Сохранять ли «неполные» треки (запись началась/оборвалась посреди трека).
  bool saveIncomplete = true;
  bool checkUpdates = true;

  /// «Откат»: постоянная запись эфира в буфер ограниченного размера.
  bool rollbackEnabled = false;

  /// Визуализатор на фоне.
  bool visualizerEnabled = false;
  String visualizerId = 'bars';

  /// Полноэкранный визуализатор: сцена, цвета темы вместо своих, смена сцен.
  String sceneId = 'tunnel';
  bool sceneThemeColors = false;
  bool sceneShuffle = false;
  SceneQuality sceneQuality = SceneQuality.auto;

  /// Визуализатором хотя бы раз пользовались: станции открываются через
  /// ретранслятор, чтобы звук для анализа был под рукой без переподключения.
  bool soundAnalysis = false;

  /// Discord Rich Presence (Linux и Windows).
  bool discordEnabled = false;
  String discordAppId = '';
  int rollbackMb = 1024;

  /// Синхронизация между привязанными устройствами (что именно переносить).
  bool syncAuto = true;
  bool syncFavorites = true;
  bool syncThemes = true;
  bool syncRecordings = false;
  String updateRepo = '';
  String updateToken = '';
  String skippedVersion = '';
  BufferMode bufferMode = BufferMode.normal;

  /// Пустая строка — папка по умолчанию.
  String recordDir = '';
  double volume = 100;
  Station? lastStation;

  void setCoverArt(bool v) => _setBool('cover_art', v, () => coverArt = v);

  void setAutoReconnect(bool v) =>
      _setBool('auto_reconnect', v, () => autoReconnect = v);

  void setNormalizeVolume(bool v) =>
      _setBool('normalize_volume', v, () => normalizeVolume = v);

  void setResumeOnStart(bool v) =>
      _setBool('resume_on_start', v, () => resumeOnStart = v);

  void setSyncWindowChrome(bool v) =>
      _setBool('sync_window_chrome', v, () => syncWindowChrome = v);

  void setSaveIncomplete(bool v) =>
      _setBool('save_incomplete', v, () => saveIncomplete = v);

  void setVisualizerEnabled(bool v) =>
      _setBool('visualizer_enabled', v, () => visualizerEnabled = v);

  void setVisualizerId(String id) {
    visualizerId = id;
    _prefs.setString('visualizer_id', id);
    notifyListeners();
  }

  void setSceneId(String id) {
    sceneId = id;
    _prefs.setString('scene_id', id);
    notifyListeners();
  }

  void setSceneThemeColors(bool v) =>
      _setBool('scene_theme_colors', v, () => sceneThemeColors = v);

  void setSceneShuffle(bool v) =>
      _setBool('scene_shuffle', v, () => sceneShuffle = v);

  void setSceneQuality(SceneQuality v) {
    sceneQuality = v;
    _prefs.setString('scene_quality', v.name);
    notifyListeners();
  }

  void setSoundAnalysis(bool v) =>
      _setBool('sound_analysis', v, () => soundAnalysis = v);

  void setDiscordEnabled(bool v) =>
      _setBool('discord_enabled', v, () => discordEnabled = v);

  void setDiscordAppId(String id) {
    discordAppId = id.trim();
    _prefs.setString('discord_app_id', discordAppId);
    notifyListeners();
  }

  void setRollbackEnabled(bool v) =>
      _setBool('rollback_enabled', v, () => rollbackEnabled = v);

  void setRollbackMb(int mb) {
    rollbackMb = mb;
    _prefs.setInt('rollback_mb', mb);
    notifyListeners();
  }

  void setSyncAuto(bool v) => _setBool('sync_auto', v, () => syncAuto = v);

  void setSyncFavorites(bool v) =>
      _setBool('sync_favorites', v, () => syncFavorites = v);

  void setSyncThemes(bool v) => _setBool('sync_themes', v, () => syncThemes = v);

  void setSyncRecordings(bool v) =>
      _setBool('sync_recordings', v, () => syncRecordings = v);

  void setCheckUpdates(bool v) =>
      _setBool('check_updates', v, () => checkUpdates = v);

  void setUpdateSource(String repo, String token) {
    updateRepo = repo.trim();
    updateToken = token.trim();
    _prefs.setString('update_repo', updateRepo);
    _prefs.setString('update_token', updateToken);
    skippedVersion = '';
    notifyListeners();
  }

  void setSkippedVersion(String v) {
    skippedVersion = v;
    _prefs.setString('skipped_version', v);
    notifyListeners();
  }

  void setBufferMode(BufferMode m) {
    bufferMode = m;
    _prefs.setInt('buffer_mode', m.index);
    notifyListeners();
  }

  void setRecordDir(String path) {
    recordDir = path.trim();
    _prefs.setString('record_dir', recordDir);
    notifyListeners();
  }

  /// Громкость и последняя станция сохраняются без перерисовки интерфейса.
  /// Ползунок присылает десятки значений в секунду — на диск идёт последнее.
  void saveVolume(double v) {
    volume = v;
    _volumeTimer?.cancel();
    _volumeTimer = Timer(const Duration(milliseconds: 400), flush);
  }

  Timer? _volumeTimer;

  /// Записать отложенное (громкость) немедленно.
  Future<void> flush() async {
    if (_volumeTimer == null) return;
    _volumeTimer!.cancel();
    _volumeTimer = null;
    await _prefs.setDouble('volume', volume);
  }

  void saveLastStation(Station s) {
    lastStation = s;
    _prefs.setString('last_station', jsonEncode(s.toJson()));
  }

  /// Папка записей по умолчанию для десктопа (на Android выбирается отдельно).
  String get defaultRecordDir {
    final home =
        Platform.environment['HOME'] ?? Platform.environment['USERPROFILE'] ?? '';
    if (home.isEmpty) return '';
    final sep = Platform.pathSeparator;
    return '$home${sep}Music${sep}WaveRadio';
  }

  void _setBool(String key, bool value, void Function() assign) {
    assign();
    _prefs.setBool(key, value);
    notifyListeners();
  }
}
