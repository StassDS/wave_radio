import 'dart:io';

import 'package:media_kit/media_kit.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:wave_radio/models/station.dart';
import 'package:wave_radio/services/app_settings.dart';
import 'package:wave_radio/services/cover_service.dart';
import 'package:wave_radio/services/player_service.dart';
import 'package:wave_radio/services/recordings_store.dart';
import 'package:wave_radio/services/rollback_store.dart';

import 'fake_radio.dart';

/// Тесты плеера идут с настоящим libmpv. Путь: переменная LIBMPV_PATH либо
/// библиотека из сборки Windows / системная в Linux.
String? findLibmpv() {
  final candidates = [
    Platform.environment['LIBMPV_PATH'] ?? '',
    'build/windows/x64/runner/Release/libmpv-2.dll',
    '/usr/lib/x86_64-linux-gnu/libmpv.so.2',
    '/usr/lib/libmpv.so.2',
    '/usr/lib64/libmpv.so.2',
  ];
  for (final c in candidates) {
    if (c.isNotEmpty && File(c).existsSync()) return File(c).absolute.path;
  }
  return null;
}

class _Paths extends PathProviderPlatform {
  _Paths(this.root);
  final String root;

  @override
  Future<String?> getApplicationSupportPath() async => root;
  @override
  Future<String?> getApplicationDocumentsPath() async => root;
  @override
  Future<String?> getTemporaryPath() async => root;
}

class Rig {
  Rig._(this.dir, this.radio, this.settings, this.recordings, this.rollback, this.player);

  final Directory dir;
  final FakeRadio radio;
  final AppSettings settings;
  final RecordingsStore recordings;
  final RollbackStore rollback;
  final PlayerService player;

  static Future<Rig> create({Map<String, Object> prefs = const {}}) async {
    final dir = await Directory.systemTemp.createTemp('wave_test_');
    PathProviderPlatform.instance = _Paths(dir.path);
    SharedPreferences.setMockInitialValues({
      'cover_art': false, // тестам не нужен интернет
      'record_dir': '${dir.path}${Platform.pathSeparator}rec',
      ...prefs,
    });
    MediaKit.ensureInitialized(libmpv: findLibmpv());
    final settings = AppSettings(await SharedPreferences.getInstance());
    final recordings = RecordingsStore();
    await recordings.load();
    final rollback = RollbackStore(settings);
    await rollback.load();
    final player = PlayerService(settings, CoverService(), recordings, rollback);
    final p = player.debugNativePlayer;
    if (p != null) await p.setProperty('ao', 'null'); // без звуковой карты
    return Rig._(dir, await FakeRadio.start(), settings, recordings, rollback, player);
  }

  Station station(String path) => Station(id: path, name: 'Тест $path', url: radio.url(path));

  Future<void> close() async {
    await player.stop();
    await radio.close();
  }
}

/// Ждёт выполнения условия; false — не дождались.
Future<bool> eventually(bool Function() ok, {int seconds = 15}) async {
  final end = DateTime.now().add(Duration(seconds: seconds));
  while (DateTime.now().isBefore(end)) {
    if (ok()) return true;
    await Future<void>.delayed(const Duration(milliseconds: 50));
  }
  return ok();
}

Future<void> pause(int ms) => Future<void>.delayed(Duration(milliseconds: ms));
