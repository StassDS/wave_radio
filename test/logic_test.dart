import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:wave_radio/models/station.dart';
import 'package:wave_radio/services/atomic_file.dart';
import 'package:wave_radio/services/discord_presence.dart';
import 'package:wave_radio/services/favorites_store.dart';
import 'package:wave_radio/services/icy_text.dart';
import 'package:wave_radio/services/update_service.dart';

void main() {
  test('кодировка названий: чинит cp1251 и не трогает остальное', () {
    expect(fixIcyEncoding('Êèíî - Ãðóïïà êðîâè'), 'Кино - Группа крови');
    expect(fixIcyEncoding('ÄÄÒ - Îñåíü'), 'ДДТ - Осень');
    for (final s in [
      'Beyoncé - Déjà Vu',
      'Motörhead - Ace of Spades',
      'Sigur Rós - Ágætis byrjun',
      'Mylène Farmer - Désenchantée',
      'Кино - Группа крови',
      'Björk - Jóga',
      '',
    ]) {
      expect(fixIcyEncoding(s), s);
    }
  });

  test('одновременные сохранения не портят файл', () async {
    final dir = await Directory.systemTemp.createTemp('wave_atomic_');
    final f = File('${dir.path}/x.json');
    await Future.wait([
      for (var i = 0; i < 30; i++)
        AtomicFile.write(f, jsonEncode(List.filled((30 - i) * 200, i))),
    ]);
    expect(jsonDecode(f.readAsStringSync()), List.filled(200, 29));
    await dir.delete(recursive: true);
  });

  test('слияние избранного: побеждает последнее действие', () async {
    SharedPreferences.setMockInitialValues({});
    final a = FavoritesStore(await SharedPreferences.getInstance())..load();
    const s = Station(id: 'x', name: 'X', url: 'http://x');
    a.add(s);
    expect(a.mergeRemote({'items': [], 'removed': {'x': 1}}), isFalse);
    expect(a.isFavorite('x'), isTrue);
    final later = DateTime.now().millisecondsSinceEpoch + 1000;
    expect(a.mergeRemote({'items': [], 'removed': {'x': later}}), isTrue);
    expect(a.isFavorite('x'), isFalse);
  });

  test('сравнение версий', () {
    expect(UpdateService.isNewer('v0.3.10', '0.3.9'), isTrue);
    expect(UpdateService.isNewer('0.3.4', '0.3.4'), isFalse);
    expect(UpdateService.isNewer('0.3', '0.3.1'), isFalse);
  });

  test('картинки для Discord: обложка, логотип, запасная', () {
    const c = 'https://a.b/cover.jpg', l = 'http://a.b/logo.png';
    expect(DiscordPresence.assets(cover: c, logo: l, station: 'Радио'),
        {'large_image': c, 'small_image': l, 'small_text': 'Радио'});
    expect(DiscordPresence.assets(cover: c, logo: '', station: 'Радио'), {'large_image': c});
    expect(DiscordPresence.assets(logo: l, station: 'Радио'), {'large_image': l});
    for (final bad in ['', r'C:\covers\1.jpg', '/home/a/1.jpg', 'https://a.b/x.svg', 'https://a.b/${'x' * 260}']) {
      expect(DiscordPresence.assets(cover: bad, logo: bad, station: 'Радио'), {'large_image': 'logo'});
    }
  });
}
