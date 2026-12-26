import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../services/app_settings.dart';
import '../services/player_service.dart';
import '../theme/radio_theme.dart';
import '../theme/theme_manager.dart';
import '../services/mini_window.dart';
import '../widgets/mini_player.dart';
import '../widgets/mini_window_view.dart';
import '../widgets/update_dialog.dart';
import '../widgets/now_playing_panel.dart';
import '../widgets/theme_decor.dart';
import 'catalog_page.dart';
import 'devices_page.dart';
import 'library_page.dart';
import '../services/notification_permission.dart';
import 'recordings_page.dart';
import 'scene_screen.dart';
import 'rollback_page.dart';
import 'visualizers_page.dart';
import '../visualizer/visualizer_background.dart';
import 'settings_page.dart';
import 'theme_editor_page.dart';
import 'themes_page.dart';

enum AppView { library, discover, recordings, rollback, visualizers, devices, themes, themeEditor, settings }

/// Каркас приложения.
/// Широкий экран (Linux, планшет): список слева + панель «Сейчас играет» справа.
/// Узкий (телефон): список + мини-плеер внизу, раскрывающийся в шторку.
class HomeShell extends StatefulWidget {
  const HomeShell({super.key});

  @override
  State<HomeShell> createState() => _HomeShellState();
}

class _HomeShellState extends State<HomeShell> {
  AppView _view = AppView.library;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      // Android 13+: без разрешения на уведомления нет мини-плеера в шторке.
      // Запрашиваем, когда окно уже на экране (раньше система молча отказывала).
      unawaited(ensureNotificationPermission());
      if (mounted && context.read<AppSettings>().checkUpdates) {
        checkForUpdates(context);
      }
    });
  }

  WaveTheme? _editSource;
  String? _editReplaceId;
  int _editorGen = 0;

  void _go(AppView v) {
    if (_view == AppView.themeEditor && v != AppView.themeEditor) {
      context.read<ThemeManager>().setPreview(null);
    }
    if (v == AppView.devices) context.read<PlayerService>().cast.scan();
    setState(() => _view = v);
  }

  void _openEditor(WaveTheme source, {String? replaceId}) {
    setState(() {
      _editSource = source;
      _editReplaceId = replaceId;
      _editorGen++;
    });
    _go(AppView.themeEditor);
  }

  AppView _backTarget() {
    if (_view == AppView.themeEditor) return AppView.themes;
    if (_view == AppView.visualizers) return AppView.settings;
    if ((_view == AppView.themes || _view == AppView.devices) && _cameFromSettings) {
      return AppView.settings;
    }
    return AppView.library;
  }

  PreferredSizeWidget _appBar() {
    final isLibrary = _view == AppView.library;
    final title = switch (_view) {
      AppView.library => 'Волна',
      AppView.discover => 'Каталог',
      AppView.recordings => 'Записи',
      AppView.rollback => 'Откат',
      AppView.visualizers => 'Визуализаторы',
      AppView.devices => 'Устройства',
      AppView.themes => 'Темы',
      AppView.themeEditor => 'Редактор темы',
      AppView.settings => 'Настройки',
    };

    return AppBar(
      centerTitle: true,
      leading: isLibrary
          ? IconButton(
              tooltip: 'Найти станции',
              icon: const Icon(Icons.add),
              onPressed: () => _go(AppView.discover),
            )
          : IconButton(
              tooltip: 'Назад',
              icon: const Icon(Icons.arrow_back),
              onPressed: () => _go(_backTarget()),
            ),
      title: Text(title, style: const TextStyle(fontWeight: FontWeight.w700)),
      actions: [
        IconButton(
          tooltip: 'Визуализатор на весь экран',
          icon: const Icon(Icons.auto_awesome),
          onPressed: () => SceneScreen.open(context),
        ),
        if (MiniWindow.supported)
          IconButton(
            tooltip: 'Мини-плеер',
            icon: const Icon(Icons.picture_in_picture_alt_outlined),
            onPressed: () => context.read<MiniWindow>().enter(),
          ),
        if (isLibrary) ...[
          IconButton(
            tooltip: 'Устройства',
            icon: const Icon(Icons.devices_other),
            onPressed: () {
              _cameFromSettings = false;
              _go(AppView.devices);
            },
          ),
          PopupMenuButton<String>(
            clipBehavior: Clip.antiAlias,
            icon: const Icon(Icons.menu),
            onSelected: (v) {
              switch (v) {
                case 'discover':
                  _go(AppView.discover);
                case 'recordings':
                  _go(AppView.recordings);
                case 'rollback':
                  _go(AppView.rollback);
                case 'themes':
                  _cameFromSettings = false;
                  _go(AppView.themes);
                case 'settings':
                  _go(AppView.settings);
              }
            },
            itemBuilder: (_) => const [
              PopupMenuItem(value: 'discover', child: Text('Каталог станций')),
              PopupMenuItem(value: 'recordings', child: Text('Записи')),
              PopupMenuItem(value: 'rollback', child: Text('Откат')),
              PopupMenuItem(value: 'themes', child: Text('Темы')),
              PopupMenuItem(value: 'settings', child: Text('Настройки')),
            ],
          ),
        ],
        const SizedBox(width: 4),
      ],
    );
  }

  bool _cameFromSettings = false;

  Widget _main() {
    return Scaffold(
      appBar: _appBar(),
      body: IndexedStack(
        index: _view.index,
        children: [
          LibraryPage(onDiscover: () => _go(AppView.discover)),
          const CatalogPage(),
          const RecordingsPage(),
          const RollbackPage(),
          const VisualizersPage(),
          const DevicesPage(),
          ThemesPage(onEdit: _openEditor),
          _editSource == null
              ? const SizedBox.shrink()
              : _view == AppView.themeEditor
                  ? ThemeEditorPage(
                      key: ValueKey(_editorGen),
                      source: _editSource!,
                      replaceId: _editReplaceId,
                      onClose: () => _go(AppView.themes),
                    )
                  : const SizedBox.shrink(),
          SettingsPage(
            onOpenVisualizers: () => _go(AppView.visualizers),
            onOpenDevices: () {
              _cameFromSettings = true;
              _go(AppView.devices);
            },
            onOpenThemes: () {
              _cameFromSettings = true;
              _go(AppView.themes);
            },
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = context.watch<ThemeManager>().current;
    final wide = MediaQuery.sizeOf(context).width >= 800;
    if (context.watch<MiniWindow>().active) return const MiniWindowView();

    Widget body;
    if (wide) {
      body = ThemeObjects(
        child: Scaffold(
          body: Row(
            children: [
              Expanded(child: _main()),
              SizedBox(
                width: 360,
                child: ColoredBox(
                  color: theme.surface,
                  child: const SafeArea(child: NowPlayingPanel()),
                ),
              ),
            ],
          ),
        ),
      );
    } else {
      body = Scaffold(
        body: Column(
          children: [
            // объекты темы стоят над мини-плеером, а не прячутся за ним
            Expanded(child: ThemeObjects(child: _main())),
            const MiniPlayer(),
          ],
        ),
      );
    }

    // Визуализатор: фон за интерфейсом, поверх него прозрачные экраны.
    final showVis = context.watch<AppSettings>().visualizerEnabled;
    if (showVis) {
      final base = Theme.of(context);
      body = Stack(
        children: [
          Positioned.fill(child: ColoredBox(color: base.scaffoldBackgroundColor)),
          const Positioned.fill(child: VisualizerBackground()),
          Theme(
            data: base.copyWith(scaffoldBackgroundColor: Colors.transparent),
            child: body,
          ),
        ],
      );
    }

    // Кнопка «назад» на Android возвращает на предыдущий экран.
    return PopScope(
      canPop: _view == AppView.library,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) return;
        _go(_backTarget());
      },
      child: body,
    );
  }
}
