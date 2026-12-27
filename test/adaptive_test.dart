import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:wave_radio/models/station.dart';
import 'package:wave_radio/services/favorites_store.dart';
import 'package:wave_radio/services/player_service.dart';
import 'package:wave_radio/theme/image_palette.dart';
import 'package:wave_radio/theme/radio_theme.dart';
import 'package:wave_radio/theme/theme_manager.dart';
import 'package:wave_radio/ui/theme_editor_page.dart';
import 'package:wave_radio/widgets/mini_player.dart';

import 'support/harness.dart';

double _contrast(Color a, Color b) {
  final x = a.computeLuminance(), y = b.computeLuminance();
  return (math.max(x, y) + 0.05) / (math.min(x, y) + 0.05);
}

ByteData _pixels(List<Color> colors) {
  final d = ByteData(colors.length * 40 * 4);
  for (var i = 0; i < colors.length * 40; i++) {
    final v = colors[i ~/ 40].toARGB32();
    d.setUint32(i * 4, (v << 8 | v >>> 24) & 0xFFFFFFFF);
  }
  return d;
}

void _readable(WaveTheme t, String why) {
  final backs = [t.background, t.solidSurface, ...t.gradient];
  for (final b in backs) {
    expect(_contrast(t.text, b), greaterThan(4.5), reason: 'текст, $why');
    expect(_contrast(t.textMuted, b), greaterThan(3.9), reason: 'подписи, $why');
    expect(_contrast(t.primary, b), greaterThan(3.9), reason: 'кнопки, $why');
  }
}

Future<File> _png(Directory dir, String name, Color c) async {
  final rec = ui.PictureRecorder();
  Canvas(rec).drawPaint(Paint()..color = c);
  final img = await rec.endRecording().toImage(80, 80);
  final data = await img.toByteData(format: ui.ImageByteFormat.png);
  return File('${dir.path}/$name').writeAsBytes(data!.buffer.asUint8List());
}

double _hue(Color c) => HSVColor.fromColor(c).hue;

void main() {
  test('с любой картинкой текст читается', () async {
    final pictures = {
      'красная': [Colors.red, Colors.black],
      'жёлтая': [Colors.yellow],
      'синяя': [const Color(0xFF0000FF), Colors.white],
      'пёстрая': [Colors.green, Colors.pink, Colors.orange, Colors.cyan],
      'чёрная': [Colors.black],
      'белая': [Colors.white],
      'серая': [const Color(0xFF808080), Colors.white, Colors.black],
    };
    for (final e in pictures.entries) {
      final p = (await ImagePalette.fromPixels(_pixels(e.value)))!;
      for (final dark in [true, false]) {
        final d = WaveTheme.fromJson('x', {'gradient': ['#000000', '#111111']}).toJson();
        p.apply(d, dark: dark);
        _readable(WaveTheme.fromJson('x', d), '${e.key}, ${dark ? 'тёмная' : 'светлая'}');
      }
    }
    final red = (await ImagePalette.fromPixels(_pixels([Colors.red])))!.colors(dark: true);
    final hue = _hue(WaveTheme.fromJson('x', {'colors': red}).primary);
    expect(hue < 40 || hue > 330, isTrue, reason: 'оттенок картинки сохранён');
    final grey = (await ImagePalette.fromPixels(_pixels([Colors.grey])))!.colors(dark: true);
    expect(HSVColor.fromColor(WaveTheme.fromJson('x', {'colors': grey}).primary).saturation,
        lessThan(0.15), reason: 'чёрно-белая остаётся серой');
    expect(await ImagePalette.fromPixels(ByteData(400)), isNull, reason: 'прозрачная');
  });

  test('цвета под фон: фон остаётся, остальное читается', () {
    for (final bg in ['#000000', '#101830', '#303060', '#7A1010', '#FFFFFF', '#FFE0B0', '#C0E0C0']) {
      for (final gradient in [null, [bg, bg == '#000000' ? '#20104A' : bg]]) {
        final d = WaveTheme.fromJson('x', {
          'colors': {'background': bg, 'surface': '#80FF00FF', 'text': bg},
          if (gradient != null) 'gradient': gradient,
        }).toJson();
        ImagePalette.applyToBackground(d);
        final t = WaveTheme.fromJson('x', d);
        expect(d['colors']['background'], bg);
        expect(d['gradient'], gradient);
        expect(d['colors']['surface'], startsWith('#80'), reason: 'прозрачность карточек остаётся');
        _readable(t, bg);
      }
    }
  });

  test('адаптивная тема меняется вместе с обложкой', () async {
    TestWidgetsFlutterBinding.ensureInitialized();
    final rig = await Rig.create();
    final m = ThemeManager(await SharedPreferences.getInstance());
    await m.reload();
    final red = await _png(rig.dir, 'red.png', const Color(0xFFD01010));
    final blue = await _png(rig.dir, 'blue.png', const Color(0xFF1030D0));
    Future<void> settle() => Future<void>.delayed(const Duration(milliseconds: 400));

    expect(m.themes.first.id, 'builtin:amoled.json', reason: 'тема по умолчанию прежняя');
    m.followCover(cover: red.path, station: 'a');
    await settle();
    expect(m.current.adaptive, isFalse);
    final before = m.current.primary;

    m.select('builtin:cover.json');
    await settle();
    final warm = m.current.primary;
    expect(warm, isNot(before));
    expect(_hue(warm) < 40 || _hue(warm) > 330, isTrue, reason: '$warm');
    expect(m.selected.primary, isNot(warm), reason: 'сам файл темы не меняется');
    expect(identical(m.current, m.current), isTrue);

    // обложка на миг пропала: цвета держатся; следующая — сразу
    m.followCover(cover: null, logo: '', station: 'a');
    await settle();
    expect(m.current.primary, warm);
    m.followCover(cover: blue.path, station: 'a');
    await settle();
    expect(_hue(m.current.primary), inInclusiveRange(200, 290));

    // другая станция без логотипа — цвета самой темы
    m.followCover(cover: null, logo: '', station: 'b');
    await settle();
    expect(m.current.primary, m.selected.primary);
    m.followCover(cover: '${rig.dir.path}/нет.png', station: 'b');
    await settle();
    expect(m.current.primary, m.selected.primary, reason: 'битая картинка не мешает');
    m.dispose();
    await rig.close();
  }, skip: findLibmpv() == null);

  test('строка трека делится на исполнителя и название', () {
    expect(PlayerService.splitTrack('A - B - C'), (title: 'B - C', artist: 'A'));
    expect(PlayerService.splitTrack('Новости'), (title: 'Новости', artist: null));
    expect(PlayerService.splitTrack('A - '), (title: 'A - ', artist: null));
  });

  testWidgets('мини-плеер и подбор цветов в редакторе', (tester) async {
    late Rig rig;
    late ThemeManager m;
    late SharedPreferences prefs;
    await tester.runAsync(() async {
      rig = await Rig.create();
      prefs = await SharedPreferences.getInstance();
      m = ThemeManager(prefs);
      await m.reload();
    });
    final fav = FavoritesStore(prefs);
    const s = Station(id: 's', name: 'Радио', url: 'http://x');
    rig.player
      ..current = s
      ..playing = true
      ..nowPlaying = 'Артист - Песня';
    Widget app(Widget child) => MultiProvider(
          providers: [
            ChangeNotifierProvider<ThemeManager>.value(value: m),
            ChangeNotifierProvider<FavoritesStore>.value(value: fav),
            ChangeNotifierProvider<PlayerService>.value(value: rig.player),
          ],
          child: MaterialApp(home: Scaffold(body: child)),
        );
    await tester.pumpWidget(app(const MiniPlayer()));
    expect(find.text('Песня'), findsOneWidget);
    expect(find.text('Артист · Радио'), findsOneWidget);
    await tester.tap(find.byTooltip('В избранное'));
    expect(fav.isFavorite('s'), isTrue);
    expect(fav.neighbour('s', 1), isNull, reason: 'станция одна');
    expect(fav.neighbour('другая', 1)?.id, 's');

    await tester.binding.setSurfaceSize(const Size(500, 2400));
    final source = WaveTheme.fromJson('user:t.json', {
      'name': 'T',
      'colors': {'background': '#402010', 'text': '#402010'},
    });
    await tester.pumpWidget(app(ThemeEditorPage(source: source, onClose: () {})));
    await tester.pump();
    await tester.tap(find.text('Под цвет фона'));
    await tester.pump();
    expect(m.current.background, source.background);
    _readable(m.current, 'редактор');
    await tester.tap(find.text('Всегда по обложке'));
    await tester.pump();
    expect(m.current.adaptive, isTrue);
    await tester.binding.setSurfaceSize(null);
    await tester.pumpWidget(const SizedBox());
    await tester.runAsync(rig.close);
  }, skip: findLibmpv() == null);
}
