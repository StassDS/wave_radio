import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:url_launcher/url_launcher.dart';

import '../services/app_settings.dart';
import '../services/update_service.dart';

/// Проверка обновлений. [manual] — нажата кнопка: сообщать и об отсутствии
/// обновлений, и игнорировать «пропустить эту версию».
Future<void> checkForUpdates(BuildContext context, {bool manual = false}) async {
  final settings = context.read<AppSettings>();
  final messenger = ScaffoldMessenger.of(context);
  final info = await UpdateService.check();
  if (!context.mounted) return;
  if (info == null) {
    if (manual) {
      messenger.showSnackBar(
        const SnackBar(content: Text('Обновлений нет или сервер недоступен')),
      );
    }
    return;
  }
  if (!manual && settings.skippedVersion == info.version) return;
  await showDialog<void>(
    context: context,
    barrierDismissible: false,
    builder: (_) => _UpdateDialog(info: info, settings: settings),
  );
}

class _UpdateDialog extends StatefulWidget {
  const _UpdateDialog({required this.info, required this.settings});

  final UpdateInfo info;
  final AppSettings settings;

  @override
  State<_UpdateDialog> createState() => _UpdateDialogState();
}

class _UpdateDialogState extends State<_UpdateDialog> {
  bool _busy = false;
  double? _progress;
  String? _error;

  Future<void> _open(String url) async {
    final ok = await launchUrl(Uri.parse(url), mode: LaunchMode.externalApplication);
    if (!ok && mounted) setState(() => _error = 'Не удалось открыть ссылку');
  }

  Future<void> _install() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await UpdateService.install(widget.info, (p) {
        if (mounted) setState(() => _progress = p);
      });
    } catch (e) {
      if (mounted) {
        setState(() {
          _busy = false;
          _error = e.toString();
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final info = widget.info;
    final auto = UpdateService.canSelfUpdate && info.assetUrl != null;
    final link = info.assetUrl ?? info.pageUrl;

    return AlertDialog(
      title: const Text('Есть новая версия'),
      content: SizedBox(
        width: 420,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('Версия ${info.version}',
                  style: const TextStyle(fontWeight: FontWeight.w700)),
              if (info.notes.trim().isNotEmpty) ...[
                const SizedBox(height: 8),
                Text(info.notes.trim()),
              ],
              if (_busy) ...[
                const SizedBox(height: 16),
                LinearProgressIndicator(value: _progress),
                const SizedBox(height: 6),
                const Text('Загрузка… приложение перезапустится само'),
              ],
              if (_error != null) ...[
                const SizedBox(height: 12),
                Text(_error!, style: const TextStyle(color: Colors.redAccent)),
              ],
            ],
          ),
        ),
      ),
      actions: _busy
          ? const []
          : [
              TextButton(
                onPressed: () {
                  widget.settings.setSkippedVersion(info.version);
                  Navigator.pop(context);
                },
                child: const Text('Пропустить'),
              ),
              TextButton(
                onPressed: () => Navigator.pop(context),
                child: const Text('Позже'),
              ),
              if (auto)
                FilledButton(onPressed: _install, child: const Text('Обновить'))
              else
                FilledButton(
                  onPressed: () => _open(link),
                  child: const Text('Скачать'),
                ),
            ],
    );
  }
}
