import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import 'package:wakelock_plus/wakelock_plus.dart';

import '../models/station.dart';
import '../services/app_settings.dart';
import '../services/crash_log.dart';
import '../services/device_kind.dart';
import '../services/favorites_store.dart';
import '../services/mini_window.dart';
import '../services/player_service.dart';
import '../services/window_chrome.dart';
import '../visualizer/live_sound.dart';
import '../visualizer/scenes/scene.dart';
import '../visualizer/scenes/scene_renderer.dart';
import '../widgets/now_playing_art.dart';
import '../widgets/now_playing_panel.dart';
import '../widgets/tv.dart';

/// Визуализатор на весь экран. Плеер вызывается поверх нажатием, движением
/// мыши или любой кнопкой пульта и сам прячется.
class SceneScreen extends StatefulWidget {
  const SceneScreen({super.key});

  /// Экран открыт: фон темы под ним можно не рисовать.
  static final ValueNotifier<bool> visible = ValueNotifier(false);

  static Future<void> open(BuildContext context) async {
    if (visible.value) return;
    visible.value = true;
    final player = context.read<PlayerService>();
    final nav = Navigator.of(context, rootNavigator: true);
    try {
      await _fullScreen(true);
      player.needSound();
      await nav.push(PageRouteBuilder<void>(
        transitionDuration: const Duration(milliseconds: 350),
        pageBuilder: (_, __, ___) => const SceneScreen(),
        transitionsBuilder: (_, a, __, child) => FadeTransition(opacity: a, child: child),
      ));
    } finally {
      visible.value = false;
      await _fullScreen(false);
    }
  }

  static Future<void> _fullScreen(bool on) async {
    try {
      if (Platform.isAndroid) {
        await WindowChrome.setImmersive(on);
      } else {
        await MiniWindow.setFullScreen(on);
      }
    } catch (e, st) {
      CrashLog.error(e, st, where: 'scene full screen');
    }
  }

  @override
  State<SceneScreen> createState() => _SceneScreenState();
}

class _SceneScreenState extends State<SceneScreen>
    with SingleTickerProviderStateMixin, WidgetsBindingObserver {
  static const _hideAfter = Duration(seconds: 4);
  static const _fade = 0.45;

  /// Числа в шейдерах теряют точность, если сцена идёт слишком долго.
  static const _restartAfter = 1500.0;

  late final Ticker _ticker = createTicker(_onTick);
  late final PlayerService _player = context.read<PlayerService>();
  late final AppSettings _settings = context.read<AppSettings>();
  late final LiveSound _sound = LiveSound(_player);
  final Map<String, SceneBudget> _budgets = {};
  final ValueNotifier<int> _frame = ValueNotifier(0);
  final FocusNode _keys = FocusNode(debugLabel: 'scene');
  final FocusScopeNode _barFocus = FocusScopeNode(debugLabel: 'scene player');
  final FocusNode _playFocus = FocusNode(debugLabel: 'scene play');

  SceneRenderer? _renderer;
  late VisualScene _wanted = VisualScene.byId(_settings.sceneId);
  bool _loading = false;
  bool _failed = false;
  double _light = 0;
  double _pending = 0;
  int _skipped = 0;
  double _refreshRate = 60;
  double _nextShuffle = 60;
  Duration _last = Duration.zero;
  Size _physical = Size.zero;
  List<Color> _colors = const [];

  bool _bar = true;
  bool _awake = false;
  bool _sheet = false;
  Timer? _hide;
  Offset? _mouse;

  SceneBudget _budgetFor(VisualScene s) => _budgets[s.id] ??= SceneBudget(
        quality: _settings.sceneQuality,
        mobile: Platform.isAndroid,
        tv: DeviceKind.isTv,
        // след прошлых кадров гаснет по кадрам: реже рисовать нельзя
        canSave: !s.feedback,
      );

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _player.addListener(_onPlayer);
    _settings.addListener(_onSettings);
    _run(true);
    _onPlayer();
    _load();
    _armHide();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _player.removeListener(_onPlayer);
    _settings.removeListener(_onSettings);
    _hide?.cancel();
    _run(false);
    _keepAwake(false);
    _ticker.dispose();
    _renderer?.dispose();
    _frame.dispose();
    _keys.dispose();
    _playFocus.dispose();
    _barFocus.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) => _run(
      state == AppLifecycleState.resumed || state == AppLifecycleState.inactive);

  void _run(bool on) {
    _sound.listen(on);
    if (on && !_ticker.isActive) {
      _last = Duration.zero;
      _ticker.start();
    } else if (!on) {
      _ticker.stop();
    }
  }

  /// Экран не гаснет, только пока играет музыка.
  void _onPlayer() => _keepAwake(_player.isActive);

  void _keepAwake(bool on) {
    if (on == _awake) return;
    _awake = on;
    WakelockPlus.toggle(enable: on).catchError((Object e, StackTrace st) {
      CrashLog.error(e, st, where: 'wakelock');
    });
  }

  void _onSettings() {
    _budgets.removeWhere((_, b) => b.quality != _settings.sceneQuality);
    _wanted = VisualScene.byId(_settings.sceneId);
  }

  // ------------------------------------------------------------------
  // Сцена
  // ------------------------------------------------------------------

  Future<void> _load() async {
    if (_loading) return;
    _loading = true;
    final scene = _wanted;
    SceneRenderer? next;
    try {
      next = await SceneRenderer.load(scene);
    } catch (e, st) {
      CrashLog.error(e, st, where: 'scene ${scene.id}');
    }
    _loading = false;
    if (!mounted) {
      next?.dispose();
      return;
    }
    setState(() {
      _failed = next == null;
      if (next == null) return;
      _renderer?.dispose();
      _renderer = next;
      _nextShuffle = 60;
    });
  }

  void _onTick(Duration d) {
    final real = (d - _last).inMicroseconds / 1e6;
    final dt = real.clamp(0.0, 0.1);
    _last = d;
    _sound.tick(dt);
    final r = _renderer;
    if (r == null || _physical.isEmpty) return;
    final s = _sound.value;

    // старая сцена гаснет, новая разгорается
    final leaving = r.scene != _wanted || r.age > _restartAfter;
    _light = (_light + (leaving ? -dt : dt) / _fade).clamp(0.0, 1.0);
    if (leaving && _light == 0 && !_failed) unawaited(_load());

    if (_settings.sceneShuffle && !leaving && r.age > _nextShuffle && _player.playing) {
      // смена в удар, но не дольше чем через 15 секунд ожидания
      if (s.beat > 0.7 || r.age > _nextShuffle + 15) _shuffle();
    }

    final budget = _budgetFor(r.scene)..frame(real);
    _pending += dt;
    if (++_skipped < _every(r.scene) * (budget.saving ? 2 : 1)) return;
    final step = _pending;
    _pending = 0;
    _skipped = 0;
    final (w, h) = budget.fit(_physical.width, _physical.height);
    r.advance(s, step);
    r.render(_settings.sceneThemeColors ? _colors : r.scene.colors, w, h,
        lite: budget.saving);
    _frame.value++;
  }

  /// На быстрых экранах (120–240 Гц) сцена рисуется через кадр и реже: так
  /// видеокарта не греется зря, а след «Плазмы» гаснет с одной скоростью.
  int _every(VisualScene s) =>
      _settings.sceneQuality == SceneQuality.high && !s.feedback
          ? 1
          : math.max(1, (_refreshRate / 60 + 0.05).floor());

  void _shuffle() {
    final n = 1 + math.Random().nextInt(VisualScene.all.length - 1);
    _settings.setSceneId(_wanted.step(n).id);
  }

  void _step(int by) {
    _failed = false;
    _settings.setSceneId(_wanted.step(by).id);
    if (_renderer == null) unawaited(_load());
  }

  // ------------------------------------------------------------------
  // Плеер поверх сцены
  // ------------------------------------------------------------------

  void _armHide() {
    _hide?.cancel();
    _hide = Timer(_hideAfter, () {
      if (mounted && !_sheet) _showBar(false);
    });
  }

  void _showBar(bool on) {
    if (on) _armHide();
    if (_bar == on) return;
    setState(() => _bar = on);
    // с пульта сразу попадаем на кнопку «Играть»
    if (on) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || !_bar) return;
        if (_playFocus.canRequestFocus) {
          _playFocus.requestFocus();
        } else {
          _barFocus.nextFocus(); // включать нечего, «Играть» недоступна
        }
      });
    } else {
      _keys.requestFocus();
    }
  }

  void _onHover(PointerEvent e) {
    // система шлёт событие и без движения, когда под курсором меняется картинка
    final moved = _mouse == null || (e.position - _mouse!).distance > 3;
    if (_mouse == null) {
      _mouse = e.position;
      return;
    }
    if (!moved) return;
    _mouse = e.position;
    _showBar(true);
  }

  KeyEventResult _onKey(FocusNode node, KeyEvent e) {
    if (e is KeyUpEvent) return KeyEventResult.ignored;
    final k = e.logicalKey;
    if (k == LogicalKeyboardKey.escape || k == LogicalKeyboardKey.f11) {
      Navigator.of(context).maybePop();
      return KeyEventResult.handled;
    }
    if (_bar) {
      _armHide();
      return KeyEventResult.ignored;
    }
    if (k == LogicalKeyboardKey.arrowRight) {
      _step(1);
    } else if (k == LogicalKeyboardKey.arrowLeft) {
      _step(-1);
    } else if (k == LogicalKeyboardKey.space) {
      if (e is KeyDownEvent) unawaited(_player.toggle());
    } else if (k == LogicalKeyboardKey.enter ||
        k == LogicalKeyboardKey.select ||
        k == LogicalKeyboardKey.arrowUp ||
        k == LogicalKeyboardKey.arrowDown) {
      _showBar(true);
    } else {
      return KeyEventResult.ignored;
    }
    return KeyEventResult.handled;
  }

  /// Соседняя станция из избранного.
  void _station(int by) {
    final next = context.read<FavoritesStore>().neighbour(_player.current?.id, by);
    if (next != null) unawaited(_player.play(next));
  }

  Future<void> _openPlayer() async {
    _sheet = true;
    await showNowPlayingSheet(context);
    _sheet = false;
    if (mounted) _armHide();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context).colorScheme;
    _colors = [theme.primary, theme.secondary, theme.tertiary];
    _refreshRate = View.of(context).display.refreshRate;
    final dpr = MediaQuery.devicePixelRatioOf(context);
    final base = ThemeData(
      colorScheme: ColorScheme.fromSeed(
          seedColor: theme.primary, brightness: Brightness.dark),
      fontFamily: Theme.of(context).textTheme.bodyMedium?.fontFamily,
    );
    final dark = DeviceKind.isTv ? tvTheme(base) : base;

    return Theme(
      data: dark,
      child: Focus(
        focusNode: _keys,
        autofocus: true,
        onKeyEvent: _onKey,
        child: Material(
          color: Colors.black,
          child: MouseRegion(
            cursor: _bar ? MouseCursor.defer : SystemMouseCursors.none,
            onHover: _onHover,
            child: Stack(
              fit: StackFit.expand,
              children: [
                GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: () => _showBar(!_bar),
                  onHorizontalDragEnd: (d) {
                    final v = d.primaryVelocity ?? 0;
                    if (v.abs() > 200) _step(v < 0 ? 1 : -1);
                  },
                  child: LayoutBuilder(builder: (_, c) {
                    _physical = c.biggest * dpr;
                    return RepaintBoundary(
                      child: CustomPaint(
                        size: Size.infinite,
                        painter: _ScenePainter(this, _frame),
                      ),
                    );
                  }),
                ),
                if (_failed)
                  const Center(
                    child: Padding(
                      padding: EdgeInsets.all(32),
                      child: Text(
                        'Эта сцена не запустилась на вашей видеокарте. '
                        'Попробуйте другую.',
                        textAlign: TextAlign.center,
                      ),
                    ),
                  ),
                IgnorePointer(
                  ignoring: !_bar,
                  child: ExcludeFocus(
                    excluding: !_bar,
                    child: AnimatedOpacity(
                      opacity: _bar ? 1 : 0,
                      duration: const Duration(milliseconds: 250),
                      child: Listener(
                        onPointerDown: (_) => _armHide(),
                        onPointerMove: (_) => _armHide(),
                        child: FocusScope(
                          node: _barFocus,
                          child: SceneControls(
                            onStep: _step,
                            onStation: _station,
                            onOpenPlayer: _openPlayer,
                            playFocus: _playFocus,
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _ScenePainter extends CustomPainter {
  _ScenePainter(this.state, Listenable repaint) : super(repaint: repaint);

  final _SceneScreenState state;

  @override
  void paint(Canvas canvas, Size size) {
    state._renderer?.paint(canvas, Offset.zero & size, state._light);
  }

  @override
  bool shouldRepaint(_ScenePainter old) => true;
}

/// Кнопки поверх сцены: сверху выбор сцены, снизу плеер.
class SceneControls extends StatelessWidget {
  const SceneControls({
    super.key,
    required this.onStep,
    required this.onStation,
    required this.onOpenPlayer,
    this.playFocus,
  });

  final void Function(int) onStep;
  final void Function(int) onStation;
  final VoidCallback onOpenPlayer;
  final FocusNode? playFocus;

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        _shade(top: true, child: _sceneRow(context)),
        const Spacer(),
        _shade(top: false, child: _playerRow(context)),
      ],
    );
  }

  Widget _shade({required bool top, required Widget child}) => DecoratedBox(
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: top ? Alignment.topCenter : Alignment.bottomCenter,
            end: top ? Alignment.bottomCenter : Alignment.topCenter,
            colors: const [Color(0xCC000000), Color(0x00000000)],
          ),
        ),
        child: SafeArea(
          top: top,
          bottom: !top,
          child: Padding(
            padding: DeviceKind.isTv
                ? EdgeInsets.fromLTRB(36, top ? 24 : 48, 36, top ? 48 : 26)
                : EdgeInsets.fromLTRB(12, top ? 10 : 36, 12, top ? 36 : 14),
            child: child,
          ),
        ),
      );

  Widget _sceneRow(BuildContext context) {
    final s = context.watch<AppSettings>();
    return Row(
      children: [
        IconButton(
          tooltip: 'Закрыть',
          onPressed: () => Navigator.of(context).maybePop(),
          icon: const Icon(Icons.close),
        ),
        Expanded(
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              IconButton(
                tooltip: 'Предыдущая сцена',
                onPressed: () => onStep(-1),
                icon: const Icon(Icons.chevron_left),
              ),
              Flexible(
                child: SizedBox(
                  width: 110,
                  child: Text(
                    VisualScene.byId(s.sceneId).name,
                    textAlign: TextAlign.center,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontWeight: FontWeight.w700),
                  ),
                ),
              ),
              IconButton(
                tooltip: 'Следующая сцена',
                onPressed: () => onStep(1),
                icon: const Icon(Icons.chevron_right),
              ),
            ],
          ),
        ),
        IconButton(
          tooltip: s.sceneShuffle ? 'Не менять сцены' : 'Менять сцены самому',
          isSelected: s.sceneShuffle,
          onPressed: () => s.setSceneShuffle(!s.sceneShuffle),
          icon: const Icon(Icons.shuffle),
        ),
        IconButton(
          tooltip: s.sceneThemeColors ? 'Цвета сцены' : 'Цвета темы',
          isSelected: s.sceneThemeColors,
          onPressed: () => s.setSceneThemeColors(!s.sceneThemeColors),
          icon: const Icon(Icons.palette_outlined),
          selectedIcon: const Icon(Icons.palette),
        ),
      ],
    );
  }

  Widget _playerRow(BuildContext context) {
    final player = context.watch<PlayerService>();
    final hasFavorites = context.select<FavoritesStore, bool>((f) => f.items.isNotEmpty);
    final station = player.current;
    final scheme = Theme.of(context).colorScheme;

    return LayoutBuilder(builder: (context, c) {
      final wide = c.maxWidth >= 620;
      final info = _info(context, player, station, wide ? 72 : 56);
      final buttons = Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          IconButton(
            tooltip: 'Предыдущая станция из избранного',
            onPressed: hasFavorites ? () => onStation(-1) : null,
            icon: const Icon(Icons.skip_previous_rounded),
          ),
          const SizedBox(width: 6),
          _play(player, scheme, hasFavorites),
          const SizedBox(width: 6),
          IconButton(
            tooltip: 'Следующая станция из избранного',
            onPressed: hasFavorites ? () => onStation(1) : null,
            icon: const Icon(Icons.skip_next_rounded),
          ),
        ],
      );
      if (!wide) {
        return Column(
          mainAxisSize: MainAxisSize.min,
          children: [info, const SizedBox(height: 10), buttons],
        );
      }
      return Row(
        children: [
          Expanded(child: info),
          const SizedBox(width: 16),
          buttons,
          // на телевизоре громкость меняет сам пульт
          if (!DeviceKind.isTv) ...[
            const SizedBox(width: 12),
            const Icon(Icons.volume_up, size: 20),
            SizedBox(
              width: 150,
              child: Slider(
                value: player.volume.clamp(0.0, 100.0).toDouble(),
                max: 100,
                onChanged: player.setVolume,
              ),
            ),
          ],
        ],
      );
    });
  }

  Widget _play(PlayerService player, ColorScheme scheme, bool hasFavorites) {
    final loading = (player.buffering && !player.playing) || player.reconnecting;
    return IconButton.filled(
      focusNode: playFocus,
      tooltip: player.isActive ? 'Остановить' : 'Играть',
      iconSize: 32,
      onPressed: player.current != null
          ? player.toggle
          : (hasFavorites ? () => onStation(1) : null),
      icon: loading
          ? SizedBox(
              width: 32,
              height: 32,
              child: Padding(
                padding: const EdgeInsets.all(4),
                child: CircularProgressIndicator(strokeWidth: 2.5, color: scheme.onPrimary),
              ),
            )
          : Icon(player.isLocal
              ? (player.playing ? Icons.pause_rounded : Icons.play_arrow_rounded)
              : (player.isActive ? Icons.stop_rounded : Icons.play_arrow_rounded)),
    );
  }

  Widget _info(BuildContext context, PlayerService player, Station? station,
      double art) {
    if (station == null) {
      return const Text('Станция не выбрана', textAlign: TextAlign.center);
    }
    return InkWell(
      onTap: onOpenPlayer,
      borderRadius: BorderRadius.circular(12),
      child: Row(
        children: [
          NowPlayingArt(
            station: station,
            coverUrl: player.coverUrl,
            size: art,
            radius: 10,
            fallbackIcon: player.isLocal ? Icons.music_note : Icons.radio,
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  player.statusText,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700),
                ),
                const SizedBox(height: 2),
                Text(
                  station.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(color: Colors.white70),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
