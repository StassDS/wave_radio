import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../theme/theme_manager.dart';
import '../widgets/theme_decor.dart';
import 'home_shell.dart';

class WaveRadioApp extends StatelessWidget {
  const WaveRadioApp({super.key});

  @override
  Widget build(BuildContext context) {
    final t = context.watch<ThemeManager>().current;

    return MaterialApp(
      title: 'Волна',
      debugShowCheckedModeBanner: false,
      theme: t.toThemeData(),
      // Масштаб шрифта темы и фон (градиент, картинка) рисуются над/под навигатором.
      builder: (context, child) {
        final mq = MediaQuery.of(context);
        final content = MediaQuery(
          data: mq.copyWith(
            textScaler: TextScaler.linear(mq.textScaler.scale(1) * t.fontScale),
          ),
          child: child ?? const SizedBox.shrink(),
        );
        return Stack(
          fit: StackFit.expand,
          children: [ThemeBackdrop(theme: t), content],
        );
      },
      home: const HomeShell(),
    );
  }
}
