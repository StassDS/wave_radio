import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:wave_radio/theme/radio_theme.dart';
import 'package:wave_radio/theme/theme_drawing.dart';
import 'package:wave_radio/theme/theme_images.dart';
import 'package:wave_radio/theme/theme_manager.dart';
import 'package:wave_radio/widgets/theme_decor.dart';
import 'package:wave_radio/widgets/theme_images_editor.dart';

class _Paths extends PathProviderPlatform {
  _Paths(this.root);
  final String root;

  @override
  Future<String?> getApplicationSupportPath() async => root;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  Future<(ThemeManager, Directory)> create() async {
    final dir = await Directory.systemTemp.createTemp('wave_theme_');
    PathProviderPlatform.instance = _Paths(dir.path);
    SharedPreferences.setMockInitialValues({});
    final m = ThemeManager(await SharedPreferences.getInstance());
    await m.init();
    return (m, dir);
  }

  WaveTheme theme(Map<String, dynamic> j) => WaveTheme.fromJson('user:t.json', {'name': 'T', ...j});

  test('имя картинки не выводит за пределы папки тем', () {
    for (final ok in ['a.png', 'Мой фон.JPG', 'dance.gif']) {
      expect(safeImageName(ok), ok);
    }
    for (final bad in [null, 5, '', '.gif', 'a', 'a.svg', 'a.exe', '../a.png', r'..\a.png', '/a.png', 'C:a.png', 'x/a.png']) {
      expect(safeImageName(bad), isNull, reason: '$bad');
      expect(ThemeManager.safeThemeName('${bad ?? ''}'), isNull, reason: '$bad');
    }
    expect(ThemeManager.safeThemeName('t.json'), 't.json');
  });

  test('неверные поля заменяются значениями по умолчанию, лишнее отбрасывается', () {
    final t = theme({
      'backgroundImage': {'src': 'a.png', 'fit': 'zoom', 'opacity': 7, 'blur': 'x', 'anchor': 1},
      'objects': [
        {'src': 'b.gif', 'anchor': 'nowhere', 'size': 99, 'x': -3, 'layer': 'front'},
        {'src': '../b.gif'},
        'мусор',
        for (var i = 0; i < 20; i++) {'src': 'c$i.png'},
      ],
    });
    expect(t.backgroundImage!.toJson(),
        {'src': 'a.png', 'fit': 'cover', 'anchor': 'center', 'opacity': 1.0, 'blur': 0.0});
    expect(t.objects, hasLength(ThemeObject.maxCount));
    final o = t.objects.first;
    expect((o.anchor, o.size, o.x, o.front), ('bottomLeft', 1.0, -0.5, true));
    // сохранение из редактора ничего не теряет
    expect(WaveTheme.fromJson('x', t.toJson()).toJson(), t.toJson());
    expect(theme({}).hasBackdrop, isFalse);
    expect(theme({}).toJson().containsKey('objects'), isFalse);
  });

  test('объект стоит у своего угла и меняется вместе с окном', () {
    ThemeObject o(String a, [double x = 0]) =>
        ThemeObject.parse({'src': 'a.gif', 'anchor': a, 'size': 0.5, 'maxWidth': 0.25, 'x': x})!;
    for (final w in const [Size(1000, 600), Size(400, 800)]) {
      final r = o('bottomLeft').rect(w, w);
      expect((r.left, r.bottom, r.height, r.width), (0, w.height, w.height / 2, w.width / 4));
      expect(o('topRight', 0.1).rect(w, w).topRight, Offset(w.width * 0.9, 0));
    }
  });

  test('контуры SVG: все команды, сокращения и ошибки', () {
    void same(String a, String b) {
      final x = parseThemePath(a)!.getBounds(), y = parseThemePath(b)!.getBounds();
      for (final (p, q) in [(x.left, y.left), (x.top, y.top), (x.right, y.right), (x.bottom, y.bottom)]) {
        expect(p, moreOrLessEquals(q, epsilon: 0.01), reason: '$a / $b');
      }
    }

    same('M10 10 30 10 30 40z', 'M10,10L30,10L30,40Z');
    same('m10 10h20v30z', 'M10 10H30V40Z');
    same('M0 0l10-5.5.5 3', 'M0 0L10 -5.5L10.5 -2.5');
    same('M0 0a5 5 0 0110 0', 'M0 0A5 5 0 0 1 10 0');
    same('M0 0C0 10 10 10 10 0S20-10 20 0', 'M0 0C0 10 10 10 10 0C10 -10 20 -10 20 0');
    same('M0 0Q5 10 10 0T20 0', 'M0 0Q5 10 10 0Q15 -10 20 0');
    for (final bad in ['', 'L1 1', 'M1', 'M1 1X', 'M1 1Z5', 'M0 0A5 5 0 2 1 9 9', '5 5', 'M1e99 0', 'M0 0${'L1 1' * 1200}', 7]) {
      expect(parseThemePath(bad), isNull, reason: '$bad');
    }
    for (final e in themeShapes.entries) {
      // getBounds считает и опорные точки дуг, поэтому идём по самой линии
      for (final m in parseThemePath(e.value.$1)!.computeMetrics()) {
        for (var d = 0.0; d <= m.length; d += 1) {
          final p = m.getTangentForOffset(d)!.position;
          expect(const Rect.fromLTRB(-0.5, -0.5, 100.5, 100.5).contains(p), isTrue, reason: '${e.key} $p');
        }
      }
    }
  });

  test('частицы и рисунки: значения по умолчанию, пределы и сохранение', () {
    final t = theme({
      'particles': [
        {'shape': 'star', 'count': 9999, 'size': [50, 5], 'direction': 'мимо', 'colors': ['red', 'primary', '#FF0000']},
        {'src': 'leaf.png'},
        {'shape': 'нет такой'},
        {'path': 'мусор'},
        for (var i = 0; i < 9; i++) {'path': 'M0 0L9 9', 'stroke': 3},
      ],
      'objects': [
        {'draw': [{'shape': 'heart', 'animation': {'type': 'pulse', 'speed': 99}}, {'path': 'M'}, 1]},
        {'draw': []},
      ],
    });
    expect(t.particles, hasLength(ThemeParticles.maxLayers));
    final p = t.particles.first;
    expect((p.count, p.minSize, p.maxSize, p.direction), (200, 5.0, 50.0, 'down'));
    expect(p.colors, ['primary', '#FF0000']);
    expect(t.drawColor('primary'), t.primary);
    expect(t.objects.single.draw.single.animation!.speed, 5);
    expect(t.images, {'leaf.png'});
    expect((t.isAnimated, theme({'objects': [{'src': 'a.gif'}]}).isAnimated), (true, false));
    expect(jsonEncode(WaveTheme.fromJson('x', t.toJson()).toJson()), jsonEncode(t.toJson()));
  });

  test('частицы летят в свою сторону и не покидают окно', () {
    const w = Size(800, 600);
    for (final d in themeDirections.entries) {
      final p = ThemeParticles.parse({'shape': 'circle', 'direction': d.key, 'speed': 0.1, 'sway': 0, 'size': [4, 10]})!;
      var forward = 0;
      for (var i = 0; i < p.count; i++) {
        for (final t in [0.0, 7.3, 100000.0]) {
          final c = p.at(i, t, w).center;
          expect(const Rect.fromLTRB(-80, -80, 880, 680).contains(c), isTrue, reason: '${d.key} $c');
        }
        final step = p.at(i, 1.01, w).center - p.at(i, 1, w).center;
        if (step.dx * d.value.dx + step.dy * d.value.dy > 0) forward++;
      }
      // одна-две в этот миг могут перескочить через край
      if (d.key != 'none') expect(forward, greaterThanOrEqualTo(p.count - 2), reason: d.key);
    }
  });

  testWidgets('кадры идут, только пока в теме есть движение', (tester) async {
    late ThemeManager m;
    await tester.runAsync(() async => (m, _) = await create());
    Widget app({bool still = false}) => ChangeNotifierProvider<ThemeManager>.value(
          value: m,
          child: MaterialApp(
            home: MediaQuery(
              data: MediaQueryData(size: const Size(800, 600), disableAnimations: still),
              child: const ThemeObjects(child: SizedBox.expand()),
            ),
          ),
        );
    Future<bool> moving() async {
      await tester.pump(const Duration(seconds: 1));
      await tester.pump(const Duration(seconds: 1));
      return tester.binding.hasScheduledFrame;
    }

    await tester.pumpWidget(app());
    m.setPreview({'name': 'T'});
    expect(await moving(), isFalse);
    m.setPreview({'name': 'T', 'particles': [{'shape': 'star'}, {'src': 'asuka_dance.gif', 'layer': 'front'}]});
    expect(await moving(), isTrue);
    await tester.pumpWidget(app(still: true)); // «Уменьшить движение» в системе
    m.setPreview({'name': 'T', 'particles': [{'shape': 'star'}]});
    expect(await moving(), isFalse);
    m.setPreview(null);
    m.select('builtin:winter.json');
    await tester.pumpWidget(app());
    expect(await moving(), isTrue);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });

  test('встроенная тема с анимацией и картинки из папки', () async {
    final (m, dir) = await create();
    final asuka = m.themes.firstWhere((t) => t.id == 'builtin:asuka.json');
    expect(asuka.objects.single.anchor, 'bottomLeft');
    for (final t in m.themes) {
      expect(m.missingImages(t), isEmpty, reason: t.id);
    }

    final gif = await File('assets/themes/images/asuka_dance.gif').readAsBytes();
    final name = await m.addImage('Мой Танец!.GIF', gif);
    expect(name, 'мой_танец.gif');
    expect(await m.addImage('Мой Танец!.GIF', gif), name); // повторно не копируется
    expect(await m.addImage('мой танец.gif', gif.sublist(1)), 'мой_танец_2.gif');
    await expectLater(m.addImage('a.svg', gif), throwsFormatException);

    // в синхронизацию идут темы и только нужные им картинки
    expect(await m.saveTheme({'name': 'T', 'objects': [{'src': name}, {'src': 'нет.png'}]}), isNull);
    expect(m.missingImages(m.selected), ['нет.png']);
    expect([for (final e in await m.exportUserThemes()) e['file']]..sort(), ['t.json', name]);
    expect(await m.readThemeFile(name), gif);

    // замена файла под тем же именем даёт другую картинку
    final before = m.image(m.selected, name);
    await m.writeSyncedTheme(name, gif.sublist(2), 1000000);
    expect(m.image(m.selected, name), isNot(before));
    m.dispose();
    await dir.delete(recursive: true);
  });

  testWidgets('гифка движется в левом нижнем углу и пропускает нажатия', (tester) async {
    // анимация, начатая в другом тесте, осталась на его часах
    imageCache
      ..clear()
      ..clearLiveImages();
    late ThemeManager m;
    await tester.runAsync(() async => (m, _) = await create());
    m.setPreview({
      'name': 'T',
      'objects': [
        {'src': 'asuka_dance.gif', 'size': 0.5, 'layer': 'front'},
      ],
    });
    var taps = 0;
    await tester.runAsync(() async {
      await tester.pumpWidget(ChangeNotifierProvider<ThemeManager>.value(
        value: m,
        child: MaterialApp(
          home: ThemeObjects(
            child: GestureDetector(onTap: () => taps++, child: const ColoredBox(color: Colors.black)),
          ),
        ),
      ));
      final frames = <int>{};
      for (var i = 0; i < 40 && frames.length < 3; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 50));
        await tester.pump(const Duration(milliseconds: 100));
        final raw = tester.widget<RawImage>(find.byType(RawImage)).image;
        if (raw != null) {
          final b = (await raw.toByteData())!;
          frames.add(Object.hashAll(b.buffer.asUint8List()));
        }
      }
      expect(frames.length, greaterThanOrEqualTo(3));
    });
    final r = tester.getRect(find.byType(RawImage));
    expect(r.bottomLeft, const Offset(0, 600));
    expect(r.height, 300);
    // под картинкой в списках есть запас: последнюю строку можно прокрутить выше
    late EdgeInsets padding;
    await tester.pumpWidget(ChangeNotifierProvider<ThemeManager>.value(
      value: m,
      child: MaterialApp(
        home: ThemeObjects(
          child: GestureDetector(
            onTap: () => taps++,
            child: Builder(builder: (c) {
              padding = themedListPadding(c, const EdgeInsets.all(12));
              return const ColoredBox(color: Colors.black);
            }),
          ),
        ),
      ),
    ));
    expect(padding, const EdgeInsets.fromLTRB(12, 12, 12, 312));
    await tester.tapAt(const Offset(60, 500));
    expect(taps, 1);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('редактор показывает и меняет картинки темы', (tester) async {
    late ThemeManager m;
    await tester.runAsync(() async => (m, _) = await create());
    tester.view
      ..devicePixelRatio = 1
      ..physicalSize = const Size(360, 5000);
    addTearDown(tester.view.reset);
    final draft = jsonDecode(jsonEncode(theme({
      'backgroundImage': {'src': 'asuka_dance.gif'},
      'objects': [
        {'src': 'asuka_dance.gif'},
      ],
    }).toJson())) as Map<String, dynamic>;
    await tester.pumpWidget(ChangeNotifierProvider<ThemeManager>.value(
      value: m,
      child: MaterialApp(
        home: Scaffold(
          body: StatefulBuilder(builder: (_, setState) {
            void change(VoidCallback f) => setState(f);
            return ListView(children: [
              BackgroundImageEditor(draft: draft, change: change, onAdded: (_) {}),
              ObjectsEditor(draft: draft, change: change, onAdded: (_) {}),
              ParticlesEditor(draft: draft, change: change),
            ]);
          }),
        ),
      ),
    ));
    await tester.tap(find.text('Поверх интерфейса'));
    await tester.pump();
    expect(theme(draft).objects.single.front, isTrue);
    await tester.tap(find.byTooltip('Удалить объект'));
    await tester.tap(find.byTooltip('Убрать картинку'));
    await tester.pump();
    expect(jsonEncode(draft), isNot(contains('src')));

    Future<void> choose(String now, String next) async {
      await tester.tap(find.text(now).last);
      await tester.pumpAndSettle();
      await tester.tap(find.text(next).last);
      await tester.pumpAndSettle();
    }

    await tester.tap(find.text('Добавить фигуру'));
    await tester.pumpAndSettle();
    await choose('Звезда', 'Снежинка');
    await choose('Вращение', 'Пульсация');
    var o = theme(draft).objects.single;
    expect((o.draw.single.figure.source, o.draw.single.figure.stroke, o.animation!.type), ('snowflake', 6, 'pulse'));
    await choose('Пульсация', 'Нет');
    o = theme(draft).objects.single;
    expect(o.animation, isNull);

    await tester.tap(find.text('Добавить частицы'));
    await tester.pumpAndSettle();
    await choose('Вверх', 'Вниз влево');
    await tester.tap(find.byIcon(Icons.clear).first); // убрать первый из двух цветов
    await tester.pumpAndSettle();
    final p = theme(draft).particles.single;
    expect((p.direction, p.colors.length), ('downLeft', 1));
    expect(theme(draft).toJson()['particles'], draft['particles']);
    await tester.tap(find.byTooltip('Удалить частицы'));
    await tester.pump();
    expect(draft.containsKey('particles'), isFalse);
    await tester.pumpWidget(const SizedBox());
  });
}
