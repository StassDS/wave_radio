import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;
import 'package:package_info_plus/package_info_plus.dart';
import 'package:path_provider/path_provider.dart';

import 'crash_log.dart';

/// Откуда брать обновления. Исходники могут жить в ЗАКРЫТОМ репозитории, а
/// собранные файлы workflow выкладывает в отдельный ОТКРЫТЫЙ репозиторий
/// только с релизами (см. docs/UPDATES.md). Приложение не хранит токенов.
const kUpdateRepo = 'StassDS/wave_radio';

class UpdateInfo {
  UpdateInfo({
    required this.version,
    required this.notes,
    required this.pageUrl,
    required this.assetUrl,
    required this.assetName,
    this.apiAssetUrl,
  });

  final String version;
  final String notes;
  final String pageUrl;

  /// Прямая ссылка на файл для этой платформы (null — файла нет в релизе).
  final String? assetUrl;
  final String? assetName;

  /// Адрес файла через API (нужен для закрытых репозиториев с токеном).
  final String? apiAssetUrl;
}

class UpdateService {
  /// Задаются из настроек. Пустой repo — значение kUpdateRepo.
  /// Токен нужен только если репозиторий релизов закрытый (достаточно права
  /// Contents: Read-only). Для открытого репозитория оставьте пустым.
  static String repo = '';
  static String token = '';

  /// Принимает "владелец/репозиторий", а также ссылки вида
  /// git@github.com:владелец/репо.git и https://github.com/владелец/репо.
  static String get _repo {
    var r = repo.trim().isEmpty ? kUpdateRepo : repo.trim();
    r = r
        .replaceFirst(RegExp(r'^(git@github\.com:|https?://(www\.)?github\.com/)'), '')
        .replaceFirst(RegExp(r'\.git$'), '')
        .replaceAll(RegExp(r'/+$'), '');
    return r;
  }

  static Map<String, String> get _auth =>
      token.trim().isEmpty ? const {} : {'Authorization': 'Bearer ${token.trim()}'};

  /// Версия установленного приложения, например "0.3.0".
  static Future<String> currentVersion() async =>
      (await PackageInfo.fromPlatform()).version;

  /// Новее ли [a], чем [b] (сравнение по числам "1.2.3", суффиксы игнорируются).
  static bool isNewer(String a, String b) {
    List<int> parse(String v) => [
          for (final p in v.replaceFirst(RegExp(r'^[vV]'), '').split(RegExp(r'[+-]')).first.split('.'))
            int.tryParse(p) ?? 0,
        ];
    final x = parse(a), y = parse(b);
    for (var i = 0; i < 3; i++) {
      final xi = i < x.length ? x[i] : 0;
      final yi = i < y.length ? y[i] : 0;
      if (xi != yi) return xi > yi;
    }
    return false;
  }

  /// Возвращает описание новой версии или null, если обновлений нет/сеть недоступна.
  static Future<UpdateInfo?> check() async {
    if (_repo.startsWith('ВАШ_')) return null; // репозиторий не настроен
    try {
      final r = await http
          .get(
            Uri.parse('https://api.github.com/repos/$_repo/releases/latest'),
            headers: {'Accept': 'application/vnd.github+json', ..._auth},
          )
          .timeout(const Duration(seconds: 10));
      if (r.statusCode != 200) return null;
      final j = jsonDecode(utf8.decode(r.bodyBytes)) as Map<String, dynamic>;
      final tag = (j['tag_name'] ?? '').toString();
      final current = await currentVersion();
      if (!isNewer(tag, current)) return null;

      String? url, name, api;
      for (final a in (j['assets'] as List? ?? const [])) {
        final n = (a['name'] ?? '').toString();
        // среди нескольких APK универсальный подходит любому телефону
        if (_matches(n) && (name == null || n.endsWith('-android.apk'))) {
          url = a['browser_download_url']?.toString();
          name = n;
          api = a['url']?.toString();
        }
      }
      return UpdateInfo(
        version: tag.replaceFirst(RegExp(r'^[vV]'), ''),
        notes: (j['body'] ?? '').toString(),
        pageUrl: (j['html_url'] ?? '').toString(),
        assetUrl: url,
        assetName: name,
        apiAssetUrl: api,
      );
    } catch (e) {
      CrashLog.write('update check: $e');
      return null;
    }
  }

  static bool _matches(String name) {
    final n = name.toLowerCase();
    if (Platform.isAndroid) return n.endsWith('.apk');
    if (Platform.isWindows) return n.endsWith('.zip') && n.contains('windows');
    if (Platform.isLinux) return n.endsWith('.appimage');
    return false;
  }

  /// Можно ли поставить обновление самим приложением (Android — только вручную).
  static bool get canSelfUpdate {
    if (Platform.isWindows) return true;
    if (Platform.isLinux) return (Platform.environment['APPIMAGE'] ?? '').isNotEmpty;
    return false;
  }

  /// Скачивает и устанавливает обновление. После успеха приложение
  /// перезапускается (функция не возвращается). Бросает исключение при ошибке.
  static Future<void> install(
    UpdateInfo info,
    void Function(double?) onProgress,
  ) async {
    final url = info.assetUrl;
    if (url == null) throw 'В релизе нет файла для этой системы';

    final dir = await getTemporaryDirectory();
    final file = File(
        '${dir.path}${Platform.pathSeparator}wave_update_${info.assetName}');
    final priv = token.trim().isNotEmpty && info.apiAssetUrl != null;
    await _download(
      priv ? info.apiAssetUrl! : url,
      file,
      onProgress,
      priv ? {'Accept': 'application/octet-stream', ..._auth} : const {},
    );

    if (Platform.isLinux) {
      final target = Platform.environment['APPIMAGE']!;
      final staged = File('$target.new');
      await file.copy(staged.path);
      await file.delete();
      await Process.run('chmod', ['755', staged.path]);
      await staged.rename(target); // запущенный AppImage можно заменить переименованием
      CrashLog.write('update: заменён $target, перезапуск');
      // Запускаем уже после выхода этого процесса (sleep) и с окружением без
      // путей старого AppImage: иначе новый образ наследует LD_LIBRARY_PATH,
      // APPDIR и т. п. от старого, который к тому моменту уже размонтирован.
      await Process.start(
        '/bin/sh',
        ['-c', 'sleep 1; exec "\$0"', target],
        environment: _cleanEnv(),
        includeParentEnvironment: false,
        mode: ProcessStartMode.detached,
      );
      exit(0);
    }

    if (Platform.isWindows) {
      final exe = Platform.resolvedExecutable;
      final appDir = File(exe).parent.path;
      final unpack = '${dir.path}\\wave_update_dir';
      String psQuote(String s) => s.replaceAll("'", "''");
      final bat = File('${dir.path}\\wave_update.bat');
      await bat.writeAsString([
        '@echo off',
        'chcp 65001 >nul', // пути с кириллицей: файл записан в UTF-8
        'ping -n 4 127.0.0.1 >nul',
        'rmdir /s /q "$unpack" 2>nul',
        'powershell -NoProfile -Command "Expand-Archive -Force -LiteralPath \'${psQuote(file.path)}\' -DestinationPath \'${psQuote(unpack)}\'"',
        'xcopy /E /Y /Q "$unpack\\*" "$appDir\\" >nul',
        'start "" "$exe"',
        'rmdir /s /q "$unpack" 2>nul',
        'del "${file.path}" 2>nul',
        '(goto) 2>nul & del "%~f0"',
      ].join('\r\n'));
      await Process.start('cmd', ['/c', bat.path], mode: ProcessStartMode.detached);
      exit(0);
    }

    throw 'Автоматическое обновление не поддерживается';
  }

  /// Окружение без следов текущего AppImage (APPDIR и пути внутри него).
  static Map<String, String> _cleanEnv() {
    final env = Map<String, String>.from(Platform.environment);
    final appDir = env['APPDIR'] ?? '';
    for (final k in ['APPDIR', 'APPIMAGE', 'ARGV0', 'OWD', 'APPIMAGE_EXTRACT_AND_RUN']) {
      env.remove(k);
    }
    if (appDir.isNotEmpty) {
      for (final k in env.keys.toList()) {
        final parts = env[k]!.split(':').where((p) => !p.startsWith(appDir)).toList();
        if (parts.isEmpty) {
          env.remove(k);
        } else {
          env[k] = parts.join(':');
        }
      }
    }
    return env;
  }

  static Future<void> _download(
    String url,
    File out,
    void Function(double?) onProgress,
    Map<String, String> headers,
  ) async {
    final client = http.Client();
    try {
      final req = http.Request('GET', Uri.parse(url))..headers.addAll(headers);
      final resp = await client.send(req);
      if (resp.statusCode != 200) throw 'Ошибка загрузки: ${resp.statusCode}';
      final total = resp.contentLength;
      var got = 0;
      final sink = out.openWrite();
      try {
        await for (final chunk in resp.stream) {
          sink.add(chunk);
          got += chunk.length;
          onProgress(total == null || total == 0 ? null : got / total);
        }
      } finally {
        await sink.close();
      }
    } finally {
      client.close();
    }
  }
}
