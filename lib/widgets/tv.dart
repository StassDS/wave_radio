import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../services/device_kind.dart';

bool _isOk(LogicalKeyboardKey k) =>
    k == LogicalKeyboardKey.select ||
    k == LogicalKeyboardKey.enter ||
    k == LogicalKeyboardKey.numpadEnter ||
    k == LogicalKeyboardKey.gameButtonA;

/// Правила пульта для всей программы. Стоит над навигатором, поэтому видит
/// кнопки раньше, чем поля ввода.
class TvScope extends StatelessWidget {
  const TvScope({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    if (!DeviceKind.isTv) return child;
    return MediaQuery(
      // ползунки занимают только «влево» и «вправо»
      data: MediaQuery.of(context).copyWith(navigationMode: NavigationMode.directional),
      child: Focus(
        canRequestFocus: false,
        skipTraversal: true,
        onKeyEvent: _onKey,
        child: child,
      ),
    );
  }

  static KeyEventResult _onKey(FocusNode node, KeyEvent e) {
    final k = e.logicalKey;
    // удержание «OK» не должно нажимать кнопку снова и снова
    if (e is KeyRepeatEvent && _isOk(k)) return KeyEventResult.handled;
    if (e is KeyUpEvent) return KeyEventResult.ignored;

    final focus = FocusManager.instance.primaryFocus;
    final inField = focus?.context?.findAncestorWidgetOfExactType<EditableText>() != null;
    if (!inField) return KeyEventResult.ignored;
    // из поля ввода стрелками вверх и вниз можно выйти, «OK» вызывает клавиатуру
    if (k == LogicalKeyboardKey.arrowUp || k == LogicalKeyboardKey.arrowDown) {
      focus!.focusInDirection(k == LogicalKeyboardKey.arrowUp
          ? TraversalDirection.up
          : TraversalDirection.down);
      return KeyEventResult.handled;
    }
    if (k == LogicalKeyboardKey.select) {
      SystemChannels.textInput.invokeMethod<void>('TextInput.show');
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }
}

/// В открытом окне или меню сразу выбран первый пункт.
class TvFocusObserver extends NavigatorObserver {
  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) {
    if (!DeviceKind.isTv || previousRoute == null) return;
    Future<void>.delayed(const Duration(milliseconds: 350), () {
      final f = FocusManager.instance.primaryFocus;
      if (route.isCurrent && f is FocusScopeNode) f.nextFocus();
    });
  }
}

/// Заметная подсветка выбранных кнопок: на телевизор смотрят издалека.
ThemeData tvTheme(ThemeData base) {
  final scheme = base.colorScheme;
  final ring = WidgetStateProperty.resolveWith<BorderSide?>((s) =>
      s.contains(WidgetState.focused) ? BorderSide(color: scheme.onSurface, width: 2.5) : null);
  final style = ButtonStyle(side: ring);
  return base.copyWith(
    focusColor: scheme.primary.withValues(alpha: 0.3),
    iconButtonTheme: IconButtonThemeData(style: style),
    filledButtonTheme: FilledButtonThemeData(style: style),
    textButtonTheme: TextButtonThemeData(style: style),
    // клавиатура занимает низ экрана и закрыла бы поле ввода в окне по центру
    dialogTheme: base.dialogTheme.copyWith(
      alignment: Alignment.topCenter,
      insetPadding: const EdgeInsets.symmetric(horizontal: 40, vertical: 20),
    ),
    chipTheme: base.chipTheme.copyWith(
      side: WidgetStateBorderSide.resolveWith((s) => s.contains(WidgetState.focused)
          ? BorderSide(color: scheme.onSurface, width: 2.5)
          : BorderSide.none),
    ),
  );
}

/// Карточка, которую выбирают пультом: рамка, «OK» и меню по удержанию «OK».
/// Кнопки внутри неё пульт пропускает. Не на телевизоре — просто [child].
class TvCard extends StatefulWidget {
  const TvCard({
    super.key,
    required this.child,
    required this.radius,
    this.onPress,
    this.onMenu,
  });

  final Widget child;
  final double radius;
  final VoidCallback? onPress;
  final VoidCallback? onMenu;

  @override
  State<TvCard> createState() => _TvCardState();
}

class _TvCardState extends State<TvCard> {
  bool _focused = false;
  bool _down = false;

  KeyEventResult _onKey(FocusNode node, KeyEvent e) {
    if (e.logicalKey == LogicalKeyboardKey.contextMenu && widget.onMenu != null) {
      if (e is KeyDownEvent) widget.onMenu!();
      return KeyEventResult.handled;
    }
    if (!_isOk(e.logicalKey) || widget.onPress == null) return KeyEventResult.ignored;
    if (e is KeyDownEvent) {
      _down = true;
    } else if (_down && e is KeyRepeatEvent && widget.onMenu != null) {
      _down = false;
      widget.onMenu!();
    } else if (_down && e is KeyUpEvent) {
      _down = false;
      widget.onPress!();
    }
    return KeyEventResult.handled;
  }

  @override
  Widget build(BuildContext context) {
    if (!DeviceKind.isTv) return widget.child;
    return Focus(
      onKeyEvent: _onKey,
      onFocusChange: (v) => setState(() {
        _focused = v;
        _down = false;
      }),
      child: Container(
        foregroundDecoration: _focused
            ? BoxDecoration(
                borderRadius: BorderRadius.circular(widget.radius),
                border: Border.all(
                    color: Theme.of(context).colorScheme.onSurface, width: 3),
              )
            : null,
        child: ExcludeFocus(child: widget.child),
      ),
    );
  }
}
