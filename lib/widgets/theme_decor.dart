import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../theme/radio_theme.dart';
import '../theme/theme_images.dart';
import '../theme/theme_manager.dart';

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
      child: DecoratedBox(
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

/// Картинки-объекты темы под содержимым [child] и поверх него.
class ThemeObjects extends StatelessWidget {
  const ThemeObjects({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final manager = context.watch<ThemeManager>();
    final theme = manager.current;
    final window = MediaQuery.sizeOf(context);

    Widget layer(bool front) => Positioned.fill(
          child: IgnorePointer(
            child: ClipRect(
              child: LayoutBuilder(
                builder: (_, box) => Stack(
                  children: [
                    for (final o in theme.objects)
                      if (o.front == front)
                        if (manager.image(theme, o.src) case final image?)
                          Positioned.fromRect(
                            rect: o.rect(box.biggest, window),
                            child: _ObjectImage(object: o, image: image),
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
        Positioned.fill(child: child),
        layer(true),
      ],
    );
  }
}

class _ObjectImage extends StatelessWidget {
  const _ObjectImage({required this.object, required this.image});

  final ThemeObject object;
  final ImageProvider image;

  @override
  Widget build(BuildContext context) {
    final a = themeAnchors[object.anchor]!;
    return RepaintBoundary(
      child: Opacity(
        opacity: object.opacity,
        child: Transform.flip(
          flipX: object.flip,
          child: Image(
            image: image,
            fit: BoxFit.contain,
            // отражение меняет стороны местами, а картинка должна остаться у края
            alignment: object.flip ? Alignment(-a.x, a.y) : a,
            filterQuality: FilterQuality.medium,
            gaplessPlayback: true,
            excludeFromSemantics: true,
            errorBuilder: (_, __, ___) => const SizedBox.shrink(),
          ),
        ),
      ),
    );
  }
}
