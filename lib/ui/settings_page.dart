import '../services/discord_presence.dart';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../services/app_settings.dart';
import '../services/crash_log.dart';
import '../services/player_service.dart';
import '../theme/theme_manager.dart';
import '../services/update_service.dart';
import '../widgets/theme_decor.dart';
import '../widgets/update_dialog.dart';

class SettingsPage extends StatelessWidget {
  const SettingsPage({
    super.key,
    required this.onOpenThemes,
    required this.onOpenDevices,
    required this.onOpenVisualizers,
  });

  final VoidCallback onOpenThemes;
  final VoidCallback onOpenDevices;
  final VoidCallback onOpenVisualizers;

  @override
  Widget build(BuildContext context) {
    final s = context.watch<AppSettings>();
    final themeName = context.watch<ThemeManager>().current.name;
    final player = context.read<PlayerService>();
    final normalizeSupported =
        context.select<PlayerService, bool>((p) => p.normalizeSupported);
    final muted = Theme.of(context).colorScheme.onSurfaceVariant;

    Widget section(String title) => Padding(
          padding: const EdgeInsets.fromLTRB(8, 18, 8, 8),
          child: Text(
            title,
            style: TextStyle(
              color: Theme.of(context).colorScheme.primary,
              fontWeight: FontWeight.w700,
              fontSize: 13,
            ),
          ),
        );

    return ListView(
      padding: themedListPadding(context, const EdgeInsets.fromLTRB(12, 0, 12, 24)),
      children: [
        section('Воспроизведение'),
        Card(
          clipBehavior: Clip.antiAlias,
          child: Column(
            children: [
              SwitchListTile(
                title: const Text('Автопереподключение'),
                subtitle: const Text('Если поток оборвался, подключаться заново'),
                value: s.autoReconnect,
                onChanged: s.setAutoReconnect,
              ),
              ListTile(
                title: const Text('Буфер'),
                subtitle: const Text('Больше — устойчивее к обрывам, меньше — быстрее старт'),
                trailing: DropdownButton<BufferMode>(
                  borderRadius: BorderRadius.circular(12),
                  value: s.bufferMode,
                  underline: const SizedBox.shrink(),
                  items: const [
                    DropdownMenuItem(value: BufferMode.low, child: Text('Малый')),
                    DropdownMenuItem(value: BufferMode.normal, child: Text('Обычный')),
                    DropdownMenuItem(value: BufferMode.high, child: Text('Большой')),
                  ],
                  onChanged: (m) {
                    if (m != null) s.setBufferMode(m);
                  },
                ),
              ),
              SwitchListTile(
                title: const Text('Выравнивание громкости'),
                subtitle: Text(
                  normalizeSupported
                      ? 'Одинаковая громкость у разных станций'
                      : 'Недоступно: в библиотеке звука для этой системы нет нужного фильтра',
                ),
                value: s.normalizeVolume && normalizeSupported,
                onChanged: normalizeSupported ? s.setNormalizeVolume : null,
              ),
              SwitchListTile(
                title: const Text('Продолжать с последней станции'),
                subtitle: const Text('Включать её автоматически при запуске'),
                value: s.resumeOnStart,
                onChanged: s.setResumeOnStart,
              ),
            ],
          ),
        ),
        section('Обложки'),
        Card(
          clipBehavior: Clip.antiAlias,
          child: SwitchListTile(
            title: const Text('Обложки треков'),
            subtitle: const Text(
              'Ищутся в iTunes и Deezer по названию трека. '
              'Наружу уходит только название трека.',
            ),
            value: s.coverArt,
            onChanged: s.setCoverArt,
          ),
        ),
        section('Запись эфира'),
        Card(
          clipBehavior: Clip.antiAlias,
          child: Column(
            children: [
              SwitchListTile(
                title: const Text('Сохранять неполные треки'),
                subtitle: const Text(
                  'Запись разбивается на треки. Если её включили посреди трека '
                  'или поток оборвался, фрагмент сохраняется с пометкой '
                  '«неполный». Выключено: такие фрагменты удаляются.',
                ),
                value: s.saveIncomplete,
                onChanged: s.setSaveIncomplete,
              ),
              ListTile(
            title: const Text('Папка для записей'),
            subtitle: FutureBuilder<Directory>(
              future: player.recordDirectory(),
              builder: (context, snap) => Text(
                s.recordDir.isNotEmpty
                    ? s.recordDir
                    : (snap.data?.path ?? '…'),
                style: TextStyle(color: muted),
              ),
            ),
            trailing: const Icon(Icons.edit_outlined),
            onTap: () => _editRecordDir(context, s),
              ),
            ],
          ),
        ),
        section('Откат'),
        Card(
          clipBehavior: Clip.antiAlias,
          child: Column(
            children: [
              SwitchListTile(
                title: const Text('Постоянно записывать эфир'),
                subtitle: const Text(
                  'Пока играет станция, программа пишет эфир в буфер и режет '
                  'его по трекам. Любой недавний трек можно сохранить во '
                  'вкладке «Откат», в том числе после перезапуска программы. '
                  'Запись идёт отдельным соединением: трафик удваивается.',
                ),
                value: s.rollbackEnabled,
                onChanged: s.setRollbackEnabled,
              ),
              ListTile(
                title: const Text('Размер буфера'),
                subtitle: const Text(
                  'Когда место кончается, удаляются самые старые треки.',
                ),
                trailing: DropdownButton<int>(
                  borderRadius: BorderRadius.circular(12),
                  value: const [256, 512, 1024, 2048, 5120, 10240, 20480]
                          .contains(s.rollbackMb)
                      ? s.rollbackMb
                      : 1024,
                  onChanged: (v) {
                    if (v != null) s.setRollbackMb(v);
                  },
                  items: const [
                    DropdownMenuItem(value: 256, child: Text('256 МБ')),
                    DropdownMenuItem(value: 512, child: Text('512 МБ')),
                    DropdownMenuItem(value: 1024, child: Text('1 ГБ')),
                    DropdownMenuItem(value: 2048, child: Text('2 ГБ')),
                    DropdownMenuItem(value: 5120, child: Text('5 ГБ')),
                    DropdownMenuItem(value: 10240, child: Text('10 ГБ')),
                    DropdownMenuItem(value: 20480, child: Text('20 ГБ')),
                  ],
                ),
              ),
            ],
          ),
        ),
        if (DiscordPresence.supported) ...[
          section('Discord'),
          Card(
            clipBehavior: Clip.antiAlias,
            child: Column(
              children: [
                SwitchListTile(
                  title: const Text('Показывать в профиле Discord'),
                  subtitle: Text(
                    'Статус «Слушает …»: трек и станция. Нужен запущенный Discord '
                    'и свой Application ID (см. docs/DISCORD.md).'
                    '${context.read<DiscordPresence>().status.isEmpty ? '' : '\n${context.read<DiscordPresence>().status}'}',
                  ),
                  value: s.discordEnabled,
                  onChanged: s.setDiscordEnabled,
                ),
                ListTile(
                  title: const Text('Application ID'),
                  subtitle: Text(
                    s.discordAppId.isEmpty ? 'не задан' : s.discordAppId,
                    style: TextStyle(color: muted),
                  ),
                  trailing: const Icon(Icons.edit_outlined),
                  onTap: () async {
                    final ctl = TextEditingController(text: s.discordAppId);
                    final v = await showDialog<String>(
                      context: context,
                      builder: (ctx) => AlertDialog(
                        title: const Text('Discord Application ID'),
                        content: TextField(
                          controller: ctl,
                          autofocus: true,
                          keyboardType: TextInputType.number,
                          decoration: const InputDecoration(
                            hintText: 'например 123456789012345678',
                          ),
                        ),
                        actions: [
                          TextButton(
                              onPressed: () => Navigator.pop(ctx),
                              child: const Text('Отмена')),
                          FilledButton(
                              onPressed: () => Navigator.pop(ctx, ctl.text),
                              child: const Text('Сохранить')),
                        ],
                      ),
                    );
                    if (v != null) s.setDiscordAppId(v);
                  },
                ),
              ],
            ),
          ),
        ],
        section('Внешний вид'),
        Card(
          clipBehavior: Clip.antiAlias,
          child: Column(
            children: [
              ListTile(
                title: const Text('Тема оформления'),
                subtitle: Text(themeName),
                trailing: const Icon(Icons.chevron_right),
                onTap: onOpenThemes,
              ),
              ListTile(
                title: const Text('Визуализаторы'),
                subtitle: Text(s.visualizerEnabled ? 'Включены' : 'Анимация на фоне, пока играет музыка'),
                trailing: const Icon(Icons.chevron_right),
                onTap: onOpenVisualizers,
              ),
              if (Platform.isLinux)
                SwitchListTile(
                  title: const Text('Цвет заголовка окна по теме'),
                  subtitle: const Text('Заголовок окна в GNOME окрашивается в цвета темы'),
                  value: s.syncWindowChrome,
                  onChanged: s.setSyncWindowChrome,
                ),
            ],
          ),
        ),
        section('Данные'),
        Card(
          clipBehavior: Clip.antiAlias,
          child: Column(
            children: [
              ListTile(
                title: const Text('Очистить историю треков'),
                leading: const Icon(Icons.delete_outline),
                onTap: () {
                  player.clearHistory();
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(content: Text('История очищена')),
                  );
                },
              ),
              ListTile(
                leading: const Icon(Icons.bug_report_outlined),
                title: const Text('Журнал ошибок'),
                subtitle: SelectableText(CrashLog.path ?? 'недоступен'),
                trailing: IconButton(
                  tooltip: 'Очистить журнал',
                  icon: const Icon(Icons.delete_outline),
                  onPressed: () {
                    CrashLog.clear();
                    ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(content: Text('Журнал очищен')),
                    );
                  },
                ),
              ),
            ],
          ),
        ),
        section('Устройства'),
        Card(
          clipBehavior: Clip.antiAlias,
          child: Column(
            children: [
              SwitchListTile(
                title: const Text('Автосинхронизация'),
                subtitle: const Text('Избранное, темы и записи между привязанными устройствами'),
                value: s.syncAuto,
                onChanged: s.setSyncAuto,
              ),
              SwitchListTile(
                title: const Text('Синхронизировать избранное'),
                value: s.syncFavorites,
                onChanged: s.setSyncFavorites,
              ),
              SwitchListTile(
                title: const Text('Синхронизировать свои темы'),
                value: s.syncThemes,
                onChanged: s.setSyncThemes,
              ),
              SwitchListTile(
                title: const Text('Синхронизировать записи'),
                subtitle: const Text('Файлы копируются целиком'),
                value: s.syncRecordings,
                onChanged: s.setSyncRecordings,
              ),
              ListTile(
                leading: const Icon(Icons.devices_other),
                title: const Text('Устройства, пульт и Chromecast'),
                trailing: const Icon(Icons.chevron_right),
                onTap: onOpenDevices,
              ),
            ],
          ),
        ),
        section('Обновления'),
        Card(
          clipBehavior: Clip.antiAlias,
          child: Column(
            children: [
              SwitchListTile(
                title: const Text('Проверять при запуске'),
                subtitle: const Text('Покажет окно, если вышла новая версия'),
                value: s.checkUpdates,
                onChanged: s.setCheckUpdates,
              ),
              ListTile(
                leading: const Icon(Icons.link),
                title: const Text('Источник обновлений'),
                subtitle: Text(
                  s.updateRepo.isEmpty ? 'По умолчанию' : s.updateRepo,
                ),
                onTap: () => showUpdateSourceDialog(context),
              ),
              ListTile(
                leading: const Icon(Icons.system_update_alt),
                title: const Text('Проверить сейчас'),
                onTap: () => checkForUpdates(context, manual: true),
              ),
            ],
          ),
        ),
        section('О программе'),
        Card(
          clipBehavior: Clip.antiAlias,
          child: ListTile(
            leading: const Icon(Icons.info_outline),
            title: FutureBuilder<String>(
              future: UpdateService.currentVersion(),
              builder: (_, snap) => Text('Волна ${snap.data ?? ''}'.trim()),
            ),
            subtitle: const Text('Станции: radio-browser.info · Обложки: iTunes, Deezer'),
            onTap: () => showAboutDialog(
              context: context,
              applicationName: 'Волна',
              children: const [
                Text(
                  'Каталог станций предоставлен проектом Radio Browser '
                  '(radio-browser.info). Обложки треков ищутся через '
                  'публичные API iTunes и Deezer. Звук воспроизводит libmpv.',
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  Future<void> _editRecordDir(BuildContext context, AppSettings s) async {
    final controller = TextEditingController(text: s.recordDir);
    final result = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Папка для записей'),
        content: SizedBox(
          width: 460,
          child: TextField(
            controller: controller,
            decoration: const InputDecoration(
              hintText: 'Пусто — папка по умолчанию',
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, ''),
            child: const Text('По умолчанию'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Отмена'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, controller.text),
            child: const Text('Сохранить'),
          ),
        ],
      ),
    );
    if (result != null) s.setRecordDir(result);
  }
}
