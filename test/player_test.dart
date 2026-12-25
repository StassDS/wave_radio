import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';

import 'support/harness.dart';

void main() {
  final skip = findLibmpv() == null ? 'libmpv не найден' : null;
  late Rig rig;

  setUp(() async => rig = await Rig.create());
  tearDown(() => rig.close());

  test('станция играет, название трека видно, стоп закрывает соединение', () async {
    final p = rig.player;
    await p.play(rig.station('ok'));
    expect(p.playing, isFalse, reason: 'сразу после открытия звука ещё нет');
    expect(await eventually(() => p.playing), isTrue);
    expect(await eventually(() => p.nowPlaying == 'Artist One - First Song'), isTrue);
    expect(p.error, isNull);

    await p.toggle();
    expect(p.isActive, isFalse);
    expect(await eventually(() => rig.radio.listeners == 0, seconds: 5), isTrue,
        reason: 'после остановки поток не должен качаться');
    await pause(2500);
    expect(rig.radio.count('ok'), 1, reason: 'после остановки не переподключаемся');
  }, skip: skip);

  test('название трека в windows-1251 читается', () async {
    // «Кино - Группа крови»
    rig.radio.title = [
      0xCA, 0xE8, 0xED, 0xEE, 0x20, 0x2D, 0x20, 0xC3, 0xF0, 0xF3, 0xEF, 0xEF, //
      0xE0, 0x20, 0xEA, 0xF0, 0xEE, 0xE2, 0xE8,
    ];
    await rig.player.play(rig.station('ok'));
    await eventually(() => rig.player.nowPlaying != null);
    expect(rig.player.nowPlaying, 'Кино - Группа крови');

    rig.radio.title = utf8.encode('Земфира - Искала');
    await eventually(() => rig.player.nowPlaying != 'Кино - Группа крови');
    expect(rig.player.nowPlaying, 'Земфира - Искала');
  }, skip: skip);

  test('недоступная станция: не «В эфире», паузы между попытками растут', () async {
    final p = rig.player;
    final claimed = <bool>[];
    p.addListener(() => claimed.add(p.playing));
    await p.play(rig.station('404'));
    await pause(9000); // попытки: сразу, +2 с, ещё +4 с, следующая ещё +8 с
    expect(claimed, isNot(contains(true)));
    expect(p.reconnecting, isTrue);
    expect(rig.radio.count('404'), 3);
  }, skip: skip);

  test('после обрыва эфир возвращается сам', () async {
    final p = rig.player;
    await p.play(rig.station('drop'));
    expect(await eventually(() => p.playing), isTrue);
    expect(await eventually(() => p.reconnecting, seconds: 12), isTrue);
    expect(await eventually(() => p.playing, seconds: 8), isTrue);
    expect(rig.radio.count('drop'), greaterThanOrEqualTo(2));
  }, skip: skip);

  test('быстрое переключение: играет последняя выбранная станция', () async {
    final p = rig.player;
    p.play(rig.station('hang'));
    p.play(rig.station('404'));
    await p.play(rig.station('ok'));
    expect(await eventually(() => p.playing), isTrue);
    expect(p.current?.id, 'ok');
    expect(p.error, isNull);
  }, skip: skip);
}
