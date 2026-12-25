import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:wave_radio/theme/radio_theme.dart';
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
              BackgroundImageEditor(draft: draft, change: change),
              ObjectsEditor(draft: draft, change: change),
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
    await tester.pumpWidget(const SizedBox());
  });
}
