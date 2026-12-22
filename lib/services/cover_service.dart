import 'dart:convert';

import 'package:http/http.dart' as http;

/// Поиск обложки трека по названию из ICY-метаданных («Исполнитель - Трек»).
/// Сначала iTunes Search API, затем Deezer. Ключи не нужны.
/// Результат принимается только если исполнитель и трек действительно совпали —
/// иначе радио-заставки получали бы случайные обложки.
class CoverService {
  final http.Client _client = http.Client();
  final Map<String, String?> _cache = {};

  static const _headers = {'User-Agent': 'WaveRadio/0.2 (prototype)'};

  Future<String?> find(String title) async {
    final key = title.toLowerCase().trim();
    if (key.isEmpty) return null;
    if (_cache.containsKey(key)) return _cache[key];

    try {
      final url = await _itunes(title) ?? await _deezer(title);
      if (_cache.length > 200) _cache.remove(_cache.keys.first);
      _cache[key] = url;
      return url;
    } catch (_) {
      // сеть недоступна — не кэшируем, попробуем в следующий раз
      return null;
    }
  }

  Future<String?> _itunes(String title) async {
    final uri = Uri.https('itunes.apple.com', '/search', {
      'term': title,
      'entity': 'song',
      'limit': '5',
    });
    final res =
        await _client.get(uri, headers: _headers).timeout(const Duration(seconds: 8));
    if (res.statusCode != 200) return null;
    final data = jsonDecode(utf8.decode(res.bodyBytes));
    final results = data is Map ? data['results'] : null;
    if (results is! List) return null;

    for (final r in results.whereType<Map>()) {
      if (_matches(title, '${r['artistName']}', '${r['trackName']}')) {
        final art = r['artworkUrl100']?.toString() ?? '';
        if (art.isNotEmpty) return art.replaceAll('100x100bb', '600x600bb');
      }
    }
    return null;
  }

  Future<String?> _deezer(String title) async {
    final uri = Uri.https('api.deezer.com', '/search', {
      'q': title,
      'limit': '5',
    });
    final res =
        await _client.get(uri, headers: _headers).timeout(const Duration(seconds: 8));
    if (res.statusCode != 200) return null;
    final data = jsonDecode(utf8.decode(res.bodyBytes));
    final results = data is Map ? data['data'] : null;
    if (results is! List) return null;

    for (final r in results.whereType<Map>()) {
      final artist = r['artist'] is Map ? '${(r['artist'] as Map)['name']}' : '';
      if (_matches(title, artist, '${r['title']}')) {
        final album = r['album'];
        if (album is Map) {
          final art = (album['cover_xl'] ?? album['cover_big'] ?? '').toString();
          if (art.isNotEmpty) return art;
        }
      }
    }
    return null;
  }

  static String _norm(String s) => s
      .toLowerCase()
      .replaceAll(RegExp(r'\(.*?\)|\[.*?\]'), ' ')
      .replaceAll(RegExp(r'[^\p{L}\p{N}]+', unicode: true), ' ')
      .trim();

  static bool _pairMatches(
    String artistPart,
    String trackPart,
    String resArtist,
    String resTrack,
  ) {
    final a = _norm(artistPart);
    final t = _norm(trackPart);
    final ra = _norm(resArtist);
    final rt = _norm(resTrack);
    if (t.isEmpty || rt.isEmpty || ra.isEmpty) return false;

    final trackOk = rt.contains(t) || t.contains(rt);
    final tokens = a.split(' ').where((w) => w.length >= 3).toList();
    final artistOk = tokens.isEmpty ? ra.contains(a) : tokens.any(ra.contains);
    return trackOk && artistOk;
  }

  static bool _matches(String title, String resArtist, String resTrack) {
    final i = title.indexOf(' - ');
    if (i <= 0) {
      // нет разделителя — название трека должно целиком входить в строку
      final rt = _norm(resTrack);
      return rt.isNotEmpty && _norm(title).contains(rt);
    }
    final left = title.substring(0, i);
    final right = title.substring(i + 3);
    // станции пишут и «Артист - Трек», и «Трек - Артист»
    return _pairMatches(left, right, resArtist, resTrack) ||
        _pairMatches(right, left, resArtist, resTrack);
  }
}
