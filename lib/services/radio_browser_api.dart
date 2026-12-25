import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;

import '../models/station.dart';

/// Клиент открытой базы станций https://www.radio-browser.info
class RadioBrowserApi {
  // Несколько зеркал: если одно не отвечает, пробуем следующее.
  static const _hosts = [
    'de1.api.radio-browser.info',
    'de2.api.radio-browser.info',
    'fi1.api.radio-browser.info',
    'at1.api.radio-browser.info',
    'all.api.radio-browser.info',
  ];

  /// Зеркало, ответившее последним: с него и начинаем.
  int _good = 0;

  static const _headers = {'User-Agent': 'WaveRadio/0.1 (prototype)'};

  final http.Client _client = http.Client();

  Future<List<Station>> search({
    String query = '',
    String? tag,
    String? countryCode,
    int limit = 60,
  }) async {
    final params = <String, String>{
      'limit': '$limit',
      'hidebroken': 'true',
      'order': 'clickcount',
      'reverse': 'true',
      if (query.trim().isNotEmpty) 'name': query.trim(),
      if (tag != null) ...{'tag': tag, 'tagExact': 'true'},
      if (countryCode != null) 'countrycode': countryCode,
    };

    Object? lastError;
    for (var i = 0; i < _hosts.length; i++) {
      final index = (_good + i) % _hosts.length;
      final host = _hosts[index];
      try {
        final uri = Uri.https(host, '/json/stations/search', params);
        final res = await _client
            .get(uri, headers: _headers)
            .timeout(const Duration(seconds: 10));
        if (res.statusCode != 200) {
          throw HttpException('HTTP ${res.statusCode}');
        }
        final data = jsonDecode(utf8.decode(res.bodyBytes));
        if (data is! List) throw const FormatException('Неожиданный ответ');
        _good = index;
        return data
            .whereType<Map<String, dynamic>>()
            .map(Station.fromRadioBrowser)
            .where((s) => s.url.isNotEmpty && s.name.isNotEmpty)
            .toList();
      } catch (e) {
        lastError = e;
      }
    }
    throw lastError ?? Exception('Нет ответа от сервера');
  }

  /// Сообщаем базе о прослушивании (так формируется рейтинг популярности).
  void registerClick(String stationId) {
    if (stationId.isEmpty || stationId.startsWith('custom:')) return;
    final uri = Uri.https(_hosts[_good], '/json/url/$stationId');
    _client.get(uri, headers: _headers).catchError((_) => http.Response('', 500));
  }
}
