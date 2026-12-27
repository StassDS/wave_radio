import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../services/device_kind.dart';
import '../theme/theme_manager.dart';
import '../widgets/theme_decor.dart';
import '../widgets/tv.dart';
import 'home_shell.dart';
import 'scene_screen.dart';

class WaveRadioApp extends StatelessWidget {
  const WaveRadioApp({super.key});

  static final _tvFocus = TvFocusObserver();

  @override
  Widget build(BuildContext context) {
    final t = context.watch<ThemeManager>().current;

    return MaterialApp(
      title: 'Волна',
      debugShowCheckedModeBanner: false,
      theme: DeviceKind.isTv ? tvTheme(t.toThemeData()) : t.toThemeData(),
      // у адаптивной темы цвета переливаются вместе со сменой обложки
      themeAnimationDuration: t.adaptive ? kAdaptiveFade : kThemeAnimationDuration,
      navigatorObservers: [_tvFocus],
      // Масштаб шрифта темы и фон (градиент, картинка) рисуются над/под навигатором.
      builder: (context, child) {
        final mq = MediaQuery.of(context);
        final content = MediaQuery(
          data: mq.copyWith(
            // на телевизоре бегунки занимают только «влево» и «вправо»,
            // иначе из них не выйти пультом
            navigationMode:
                DeviceKind.isTv ? NavigationMode.directional : mq.navigationMode,
            textScaler: TextScaler.linear(mq.textScaler.scale(1) * t.fontScale),
          ),
          child: child ?? const SizedBox.shrink(),
        );
        return Stack(
          fit: StackFit.expand,
          children: [
            // под полноэкранным визуализатором фон не виден, но рисовался бы
            ValueListenableBuilder<bool>(
              valueListenable: SceneScreen.visible,
              builder: (_, hidden, __) =>
                  hidden ? const ColoredBox(color: Colors.black) : ThemeBackdrop(theme: t),
            ),
            TvScope(child: content),
          ],
        );
      },
      home: const HomeShell(),
    );
  }
}
