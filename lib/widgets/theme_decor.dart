import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:provider/provider.dart';

import '../theme/radio_theme.dart';
import '../theme/theme_drawing.dart';
import '../theme/theme_images.dart';
import '../theme/theme_manager.dart';
import 'theme_painters.dart';

/// За сколько адаптивная тема переходит к цветам новой обложки.
const kAdaptiveFade = Duration(milliseconds: 900);

/// Фон всего окна: цвет или градиент темы и картинка поверх них.
class ThemeBackdrop extends StatelessWidget {
  const ThemeBackdrop({super.key, required this.theme});

  final WaveTheme theme;

  @override
  Widget build(BuildContext context) {
    final bg = theme.backgroundImage;
    final provider = bg == null ? null : context.watch<ThemeManager>().image(theme, bg.src);

    Widget? picture;
    if (bg != null && provider != null) {
      picture = Image(
        image: provider,
        width: double.infinity,
        height: double.infinity,
        alignment: themeAnchors[bg.anchor]!,
        fit: switch (bg.fit) {
          'contain' => BoxFit.contain,
          'fill' => BoxFit.fill,
          'tile' => BoxFit.none,
          _ => BoxFit.cover,
        },
        repeat: bg.fit == 'tile' ? ImageRepeat.repeat : ImageRepeat.noRepeat,
        gaplessPlayback: true,
        excludeFromSemantics: true,
        errorBuilder: (_, __, ___) => const SizedBox.shrink(),
      );
      if (bg.blur > 0) {
        picture = ClipRect(
          child: ImageFiltered(
            imageFilter: ui.ImageFilter.blur(
              sigmaX: bg.blur,
              sigmaY: bg.blur,
              tileMode: TileMode.clamp,
            ),
            child: picture,
          ),
        );
      }
      if (bg.opacity < 1) picture = Opacity(opacity: bg.opacity, child: picture);
    }

    return RepaintBoundary(
      child: AnimatedContainer(
        duration: theme.adaptive ? kAdaptiveFade : Duration.zero,
        decoration: BoxDecoration(
          color: theme.background,
          gradient: theme.hasGradient
              ? LinearGradient(
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                  colors: theme.gradient,
                )
              : null,
        ),
        child: picture ?? const SizedBox.expand(),
      ),
    );
  }
}

/// Отступы списка с запасом снизу под картинки темы, стоящие поверх интерфейса:
/// последние строки можно прокрутить выше них.
EdgeInsets themedListPadding(BuildContext context, EdgeInsets base) {
  final window = MediaQuery.sizeOf(context);
  var extra = 0.0;
  for (final o in context.watch<ThemeManager>().current.objects) {
    if (o.front && o.anchor.startsWith('bottom')) {
      extra = math.max(extra, o.reservedHeight(window));
    }
  }
  return base.copyWith(bottom: base.bottom + extra);
}

/// Частицы, картинки и рисунки темы под содержимым [child] и поверх него.
class ThemeObjects extends StatefulWidget {
  const ThemeObjects({super.key, required this.child});

  final Widget child;

  @override
  State<ThemeObjects> createState() => _ThemeObjectsState();
}

class _ThemeObjectsState extends State<ThemeObjects> with SingleTickerProviderStateMixin {
  /// Секунды с начала показа — общие часы всех рисунков темы.
  final _time = ValueNotifier<double>(0);
  late final Ticker _ticker;
  double _before = 0;

  @override
  void initState() {
    super.initState();
    _ticker = createTicker((d) => _time.value = _before + d.inMicroseconds / 1e6);
  }

  @override
  void dispose() {
    _ticker.dispose();
    _time.dispose();
    super.dispose();
  }

  void _run(bool on) {
    if (on == _ticker.isActive) return;
    if (on) {
      _before = _time.value;
      _ticker.start();
    } else {
      _ticker.stop();
    }
  }

  @override
  Widget build(BuildContext context) {
    final manager = context.watch<ThemeManager>();
    final theme = manager.current;
    final window = MediaQuery.sizeOf(context);
    // без движущихся объектов программа не рисует лишних кадров
    _run(theme.isAnimated && !MediaQuery.disableAnimationsOf(context));

    Widget? object(ThemeObject o) {
      if (o.src case final src?) {
        final image = manager.image(theme, src);
        return image == null ? null : _ObjectImage(object: o, image: image);
      }
      return _ObjectDrawing(object: o, theme: theme, time: _time);
    }

    Widget layer(bool front) => Positioned.fill(
          child: IgnorePointer(
            child: ClipRect(
              child: LayoutBuilder(
                builder: (_, box) => Stack(
                  children: [
                    for (final p in theme.particles)
                      if (p.front == front)
                        Positioned.fill(
                          child: RepaintBoundary(
                            child: _ParticlesLayer(
                              effect: p,
                              theme: theme,
                              time: _time,
                              image: p.src == null ? null : manager.image(theme, p.src!),
                            ),
                          ),
                        ),
                    for (final o in theme.objects)
                      if (o.front == front)
                        if (object(o) case final child?)
                          Positioned.fromRect(
                            rect: o.rect(box.biggest, window),
                            child: _Animated(object: o, time: _time, child: child),
                          ),
                  ],
                ),
              ),
            ),
          ),
        );

    // Слои есть всегда: иначе при смене темы экран создавался бы заново.
    return Stack(
      children: [
        layer(false),
        Positioned.fill(child: widget.child),
        layer(true),
      ],
    );
  }
}

/// Прозрачность, отражение и движение объекта целиком.
class _Animated extends StatelessWidget {
  const _Animated({required this.object, required this.time, required this.child});

  final ThemeObject object;
  final ValueListenable<double> time;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final o = object;
    final inner = RepaintBoundary(child: Transform.flip(flipX: o.flip, child: child));
    final animation = o.animation;
    if (animation == null) return Opacity(opacity: o.opacity, child: inner);
    // объект у края качается и растёт от своего края, а не отрывается от него
    final pivot = animation.type == 'spin' ? Alignment.center : themeAnchors[o.anchor]!;
    return LayoutBuilder(
      builder: (_, box) => AnimatedBuilder(
        animation: time,
        child: inner,
        builder: (_, child) {
          final p = animation.at(time.value);
          return Opacity(
            opacity: (o.opacity * p.alpha).clamp(0, 1),
            child: Transform(
              alignment: pivot,
              transform: Matrix4.translationValues(0, p.dy * box.maxHeight, 0)
                ..rotateZ(p.angle)
                ..scaleByDouble(p.scale, p.scale, 1, 1),
              child: child,
            ),
          );
        },
      ),
    );
  }
}

/// Выравнивание внутри объекта. Отражение меняет стороны местами, а картинка
/// должна остаться у своего края.
Alignment _inside(ThemeObject o) {
  final a = themeAnchors[o.anchor]!;
  return o.flip ? Alignment(-a.x, a.y) : a;
}

class _ObjectImage extends StatelessWidget {
  const _ObjectImage({required this.object, required this.image});

  final ThemeObject object;
  final ImageProvider image;

  @override
  Widget build(BuildContext context) => Image(
        image: image,
        width: double.infinity,
        height: double.infinity,
        fit: BoxFit.contain,
        alignment: _inside(object),
        filterQuality: FilterQuality.medium,
        gaplessPlayback: true,
        excludeFromSemantics: true,
        errorBuilder: (_, __, ___) => const SizedBox.shrink(),
      );
}

class _ObjectDrawing extends StatelessWidget {
  const _ObjectDrawing({required this.object, required this.theme, required this.time});

  final ThemeObject object;
  final WaveTheme theme;
  final ValueListenable<double> time;

  @override
  Widget build(BuildContext context) => CustomPaint(
        size: Size.infinite,
        painter: DrawingPainter(
          parts: object.draw,
          theme: theme,
          alignment: _inside(object),
          time: time,
        ),
      );
}

/// Частицы. Если это картинка, следит за её загрузкой и сменой кадров.
class _ParticlesLayer extends StatefulWidget {
  const _ParticlesLayer({
    required this.effect,
    required this.theme,
    required this.time,
    required this.image,
  });

  final ThemeParticles effect;
  final WaveTheme theme;
  final ValueListenable<double> time;
  final ImageProvider? image;

  @override
  State<_ParticlesLayer> createState() => _ParticlesLayerState();
}

class _ParticlesLayerState extends State<_ParticlesLayer> {
  ImageStream? _stream;
  ImageInfo? _info;
  late final _listener = ImageStreamListener(
    (info, _) => setState(() {
      _info?.dispose();
      _info = info;
    }),
    onError: (_, __) {}, // испорченный файл: частиц просто нет
  );

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _resolve();
  }

  @override
  void didUpdateWidget(_ParticlesLayer old) {
    super.didUpdateWidget(old);
    if (old.image != widget.image) _resolve();
  }

  void _resolve() {
    final next = widget.image?.resolve(createLocalImageConfiguration(context));
    if (next?.key == _stream?.key) return;
    _stream?.removeListener(_listener);
    _info?.dispose();
    _info = null;
    _stream = next?..addListener(_listener);
  }

  @override
  void dispose() {
    _stream?.removeListener(_listener);
    _info?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => CustomPaint(
        size: Size.infinite,
        painter: ParticlesPainter(
          effect: widget.effect,
          theme: widget.theme,
          time: widget.time,
          image: _info?.image,
        ),
      );
}
