import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'theme_drawing.dart';
import 'theme_images.dart';

enum StationView { list, grid }

enum PlayerBarStyle { docked, floating }

/// Тема приложения, описанная JSON-файлом.
///
/// Тема управляет не только цветами, но и формой, шрифтом и раскладкой
/// (список/сетка, плеер прижатый или плавающий, показ логотипов).
/// Любое отсутствующее поле заменяется значением по умолчанию,
/// поэтому «неполная» тема не ломает приложение.
class WaveTheme {
  const WaveTheme({
    required this.id,
    required this.name,
    required this.author,
    required this.brightness,
    required this.background,
    required this.surface,
    required this.primary,
    required this.secondary,
    required this.text,
    required this.textMuted,
    required this.gradient,
    required this.backgroundImage,
    required this.objects,
    required this.particles,
    required this.radius,
    required this.fontScale,
    required this.fontFamily,
    required this.stationView,
    required this.playerBar,
    required this.showArtwork,
    required this.adaptive,
    required this.builtIn,
    required this.raw,
  });

  final String id;
  final String name;
  final String author;
  final Brightness brightness;
  final Color background;
  final Color surface;
  final Color primary;
  final Color secondary;
  final Color text;
  final Color textMuted;
  final List<Color> gradient;
  final ThemeBackgroundImage? backgroundImage;
  final List<ThemeObject> objects;
  final List<ThemeParticles> particles;
  final double radius;
  final double fontScale;
  final String? fontFamily;
  final StationView stationView;
  final PlayerBarStyle playerBar;
  final bool showArtwork;

  /// Цвета берутся с обложки; записанные в теме — пока обложки нет.
  final bool adaptive;
  final bool builtIn;
  final Map<String, dynamic> raw;

  bool get hasGradient => gradient.length >= 2;

  /// За экранами что-то нарисовано, поэтому сами экраны прозрачные.
  bool get hasBackdrop =>
      hasGradient ||
      backgroundImage != null ||
      objects.isNotEmpty ||
      particles.isNotEmpty;

  /// Нужно ли перерисовывать тему каждый кадр (GIF двигаются сами).
  bool get isAnimated => particles.isNotEmpty || objects.any((o) => o.isAnimated);

  /// Цвет из рисунка темы: имя цвета темы или запись `#RRGGBB`.
  Color drawColor(String c) => switch (c) {
        'background' => background,
        'surface' => surface,
        'primary' => primary,
        'secondary' => secondary,
        'text' => text,
        'textMuted' => textMuted,
        _ => _colorOrNull(c) ?? primary,
      };

  /// Имена файлов всех картинок темы.
  Set<String> get images => {
        if (backgroundImage != null) backgroundImage!.src,
        for (final o in objects)
          if (o.src case final s?) s,
        for (final p in particles)
          if (p.src case final s?) s,
      };

  /// Непрозрачная версия поверхности — для шторок, диалогов и меню.
  Color get solidSurface => Color.alphaBlend(surface, background);

  /// Запасная тема, если не удалось загрузить ни одной.
  factory WaveTheme.fallback() => WaveTheme.fromJson(
        'fallback',
        {'name': 'Стандартная', 'author': 'Wave Radio'},
        builtIn: true,
      );

  factory WaveTheme.fromJson(
    String id,
    Map<String, dynamic> j, {
    bool builtIn = false,
  }) {
    final dark = (j['brightness'] ?? 'dark').toString() != 'light';
    final c = _map(j['colors']);
    final shape = _map(j['shape']);
    final typo = _map(j['typography']);
    final layout = _map(j['layout']);

    final gradient = <Color>[
      if (j['gradient'] is List)
        for (final g in j['gradient'] as List)
          if (_colorOrNull(g) != null) _colorOrNull(g)!,
    ];

    final family = typo['fontFamily'];

    return WaveTheme(
      id: id,
      name: (j['name'] ?? id).toString(),
      author: (j['author'] ?? '').toString(),
      brightness: dark ? Brightness.dark : Brightness.light,
      background: _color(c['background'], dark ? 0xFF101216 : 0xFFF4F5F8),
      surface: _color(c['surface'], dark ? 0xFF1A1D24 : 0xFFFFFFFF),
      primary: _color(c['primary'], 0xFF6C8CFF),
      secondary: _color(c['secondary'], 0xFF8EE3C8),
      text: _color(c['text'], dark ? 0xFFE8EAF0 : 0xFF1B1E27),
      textMuted: _color(c['textMuted'], dark ? 0xFF8A90A0 : 0xFF6B7280),
      gradient: gradient,
      backgroundImage: ThemeBackgroundImage.parse(j['backgroundImage']),
      objects: ThemeObject.parseList(j['objects']),
      particles: ThemeParticles.parseList(j['particles']),
      radius: _num(shape['radius'], 16).clamp(0, 40).toDouble(),
      fontScale: _num(typo['fontScale'], 1).clamp(0.8, 1.4).toDouble(),
      fontFamily: family is String && family.isNotEmpty ? family : null,
      stationView: layout['stationView'] == 'grid'
          ? StationView.grid
          : StationView.list,
      playerBar: layout['playerBar'] == 'floating'
          ? PlayerBarStyle.floating
          : PlayerBarStyle.docked,
      showArtwork: layout['showArtwork'] is bool
          ? layout['showArtwork'] as bool
          : true,
      adaptive: j['adaptive'] == true,
      builtIn: builtIn,
      raw: j,
    );
  }

  /// Верхний край окна: под цвет подбираются значки строки состояния.
  Color get topColor => (hasGradient ? gradient.first : background).withValues(alpha: 1);

  /// Системные панели Android.
  SystemUiOverlayStyle get systemBars {
    final dark = ThemeData.estimateBrightnessForColor(topColor) == Brightness.dark;
    final icons = dark ? Brightness.light : Brightness.dark;
    return SystemUiOverlayStyle(
      statusBarColor: Colors.transparent,
      statusBarIconBrightness: icons,
      statusBarBrightness: dark ? Brightness.dark : Brightness.light,
      systemNavigationBarColor: solidSurface.withValues(alpha: 1),
      systemNavigationBarIconBrightness: icons,
      systemNavigationBarDividerColor: Colors.transparent,
    );
  }

  ThemeData toThemeData() {
    final scheme = ColorScheme(
      brightness: brightness,
      primary: primary,
      onPrimary: _on(primary),
      secondary: secondary,
      onSecondary: _on(secondary),
      error: const Color(0xFFE5677B),
      onError: Colors.black,
      surface: surface,
      onSurface: text,
      onSurfaceVariant: textMuted,
      outline: textMuted.withValues(alpha: 0.5),
    );

    final base = ThemeData(
      useMaterial3: true,
      brightness: brightness,
      colorScheme: scheme,
      fontFamily: fontFamily,
    );

    final shape = RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(radius),
    );

    return base.copyWith(
      scaffoldBackgroundColor: hasBackdrop ? Colors.transparent : background,
      canvasColor: surface,
      textTheme: base.textTheme.apply(
        bodyColor: text,
        displayColor: text,
      ),
      appBarTheme: AppBarTheme(
        backgroundColor: Colors.transparent,
        elevation: 0,
        scrolledUnderElevation: 0,
        // сама панель прозрачная, и Flutter счёл бы её тёмной
        systemOverlayStyle: systemBars,
        foregroundColor: text,
      ),
      cardTheme: CardThemeData(
        color: surface,
        elevation: 0,
        margin: EdgeInsets.zero,
        shape: shape,
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: surface,
        hintStyle: TextStyle(color: textMuted),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(radius),
          borderSide: BorderSide.none,
        ),
      ),
      chipTheme: ChipThemeData(
        backgroundColor: surface,
        selectedColor: primary.withValues(alpha: 0.28),
        side: BorderSide.none,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(radius.clamp(0, 20).toDouble()),
        ),
        labelStyle: TextStyle(color: text),
      ),
      navigationBarTheme: NavigationBarThemeData(
        backgroundColor: surface,
        indicatorColor: primary.withValues(alpha: 0.25),
        labelTextStyle: WidgetStatePropertyAll(
          TextStyle(color: text, fontSize: 12),
        ),
      ),
      navigationRailTheme: NavigationRailThemeData(
        backgroundColor: surface,
        indicatorColor: primary.withValues(alpha: 0.25),
        selectedIconTheme: IconThemeData(color: primary),
        unselectedIconTheme: IconThemeData(color: textMuted),
      ),
      bottomSheetTheme: BottomSheetThemeData(
        backgroundColor: solidSurface,
        modalBackgroundColor: solidSurface,
      ),
      dialogTheme: DialogThemeData(
        backgroundColor: solidSurface,
        shape: shape,
      ),
      popupMenuTheme: PopupMenuThemeData(
        color: solidSurface,
        shape: shape,
      ),
      dividerColor: textMuted.withValues(alpha: 0.2),
    );
  }

  /// Полное описание темы (все поля, без пропусков) — для редактора и экспорта.
  Map<String, dynamic> toJson() => {
        'name': name,
        'author': author,
        'brightness': brightness == Brightness.dark ? 'dark' : 'light',
        if (adaptive) 'adaptive': true,
        'colors': {
          'background': hex(background),
          'surface': hex(surface),
          'primary': hex(primary),
          'secondary': hex(secondary),
          'text': hex(text),
          'textMuted': hex(textMuted),
        },
        if (hasGradient) 'gradient': [for (final g in gradient) hex(g)],
        if (backgroundImage != null) 'backgroundImage': backgroundImage!.toJson(),
        if (objects.isNotEmpty) 'objects': [for (final o in objects) o.toJson()],
        if (particles.isNotEmpty) 'particles': [for (final p in particles) p.toJson()],
        'shape': {'radius': radius},
        'typography': {'fontScale': fontScale, 'fontFamily': fontFamily},
        'layout': {
          'stationView': stationView == StationView.grid ? 'grid' : 'list',
          'playerBar':
              playerBar == PlayerBarStyle.floating ? 'floating' : 'docked',
          'showArtwork': showArtwork,
        },
      };

  /// "#RRGGBB" для непрозрачных цветов и "#AARRGGBB" для полупрозрачных.
  static String hex(Color c) {
    final v = c.toARGB32();
    final s = v.toRadixString(16).padLeft(8, '0').toUpperCase();
    return (v >>> 24) == 0xFF ? '#${s.substring(2)}' : '#$s';
  }

  static Map<String, dynamic> _map(dynamic v) =>
      v is Map ? Map<String, dynamic>.from(v) : <String, dynamic>{};

  static double _num(dynamic v, double d) => v is num ? v.toDouble() : d;

  static Color _color(dynamic v, int fallback) =>
      _colorOrNull(v) ?? Color(fallback);

  /// Понимает "#RRGGBB" и "#AARRGGBB".
  static Color? _colorOrNull(dynamic v) {
    if (v is! String) return null;
    var s = v.trim().replaceFirst('#', '');
    if (s.length == 6) s = 'FF$s';
    if (s.length != 8) return null;
    final n = int.tryParse(s, radix: 16);
    return n == null ? null : Color(n);
  }

  static Color _on(Color c) =>
      ThemeData.estimateBrightnessForColor(c) == Brightness.dark
          ? Colors.white
          : Colors.black;
}
