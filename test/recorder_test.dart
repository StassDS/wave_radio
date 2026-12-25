import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:wave_radio/models/recording.dart';

import 'support/harness.dart';

void main() {
  final skip = findLibmpv() == null ? 'libmpv не найден' : null;

  test('запись режется по трекам, файл проигрывается и удаляется', () async {
    final rig = await Rig.create();
    final p = rig.player;
    await p.play(rig.station('ok'));
    expect(await eventually(() => p.nowPlaying != null && p.playing), isTrue);
    await p.startRecording();
    expect(p.recording, isTrue, reason: '${p.recordMessage}');
    await pause(11500);
    rig.radio.title = utf8.encode('Artist Two - Second Song');
    expect(await eventually(() => p.nowPlaying == 'Artist Two - Second Song'), isTrue);
    await pause(11500);

    // закрытие программы посреди записи: последний трек не теряется
    await p.shutdown();
    expect(rig.recordings.items, hasLength(2), reason: '${p.recordMessage}');
    final second = rig.recordings.items.first;
    final first = rig.recordings.items.last;
    expect(first.title, 'First Song');
    expect(first.artist, 'Artist One');
    expect(second.title, 'Second Song');
    expect(second.status, RecStatus.partial);
    for (final r in [first, second]) {
      final bytes = File(r.path).readAsBytesSync();
      expect(bytes.sublist(0, 3), 'ID3'.codeUnits);
      expect(bytes.length, greaterThan(100000));
    }

    await p.playRecording(first);
    expect(await eventually(() => p.playing && p.position.value.inMilliseconds > 300), isTrue);
    await p.seek(const Duration(seconds: 6));
    expect(await eventually(() => p.position.value.inSeconds >= 6), isTrue);
    await p.stop();
    await rig.recordings.remove(first);
    expect(File(first.path).existsSync(), isFalse);
    expect(rig.recordings.wasRemoved(first.id), isTrue);
    await rig.close();
  }, skip: skip, timeout: const Timeout(Duration(seconds: 90)));

  test('откат пишет сам, трек переносится в «Записи»', () async {
    final rig = await Rig.create(prefs: {'rollback_enabled': true});
    final p = rig.player;
    await p.play(rig.station('ok'));
    expect(await eventually(() => p.recorder.hasSegment), isTrue);
    expect(p.recording, isFalse);
    await pause(11500);
    await p.toggle();
    expect(await eventually(() => rig.rollback.items.isNotEmpty, seconds: 5), isTrue);
    expect(rig.recordings.items, isEmpty);
    expect(await p.recorder.promote(rig.rollback.items.first), isTrue);
    expect(rig.rollback.items, isEmpty);
    expect(File(rig.recordings.items.single.path).existsSync(), isTrue);
    await rig.close();
  }, skip: skip, timeout: const Timeout(Duration(seconds: 90)));

  test('при включённом откате «стоп» сохраняет начатый трек', () async {
    final rig = await Rig.create(prefs: {'rollback_enabled': true});
    final p = rig.player;
    await p.play(rig.station('ok'));
    expect(await eventually(() => p.recorder.hasSegment), isTrue);
    await p.startRecording();
    await pause(11500);
    await p.stopRecording();
    expect(p.recording, isFalse);
    expect(await eventually(() => rig.recordings.items.isNotEmpty, seconds: 5), isTrue);
    expect(rig.recordings.items.single.title, 'First Song');
    expect(File(rig.recordings.items.single.path).existsSync(), isTrue);
    expect(p.recorder.hasSegment, isTrue, reason: 'буфер отката пишется дальше');
    await rig.close();
  }, skip: skip, timeout: const Timeout(Duration(seconds: 90)));
}
