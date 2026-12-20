/// Радиостанция. Используется и для каталога Radio Browser,
/// и для своих станций пользователя.
class Station {
  const Station({
    required this.id,
    required this.name,
    required this.url,
    this.country = '',
    this.countryCode = '',
    this.tags = const [],
    this.favicon = '',
    this.codec = '',
    this.bitrate = 0,
  });

  final String id;
  final String name;
  final String url;
  final String country;
  final String countryCode;
  final List<String> tags;
  final String favicon;
  final String codec;
  final int bitrate;

  bool get isCustom => id.startsWith('custom:');

  /// Пропускает только нормальные http(s)-ссылки. В базе станций встречаются
  /// пустые, относительные и просто мусорные адреса логотипов.
  static String cleanUrl(Object? v) {
    final s = (v ?? '').toString().trim();
    final u = Uri.tryParse(s);
    if (u == null || !(u.scheme == 'http' || u.scheme == 'https') || u.host.isEmpty) {
      return '';
    }
    return s;
  }

  factory Station.fromRadioBrowser(Map<String, dynamic> j) {
    final resolved = (j['url_resolved'] ?? '').toString();
    final url = resolved.isNotEmpty ? resolved : (j['url'] ?? '').toString();
    final tags = (j['tags'] ?? '')
        .toString()
        .split(',')
        .map((t) => t.trim())
        .where((t) => t.isNotEmpty)
        .take(3)
        .toList();
    return Station(
      id: (j['stationuuid'] ?? '').toString(),
      name: (j['name'] ?? '').toString().trim(),
      url: url,
      country: (j['country'] ?? '').toString(),
      countryCode: (j['countrycode'] ?? '').toString(),
      tags: tags,
      favicon: cleanUrl(j['favicon']),
      codec: (j['codec'] ?? '').toString(),
      bitrate: j['bitrate'] is num ? (j['bitrate'] as num).toInt() : 0,
    );
  }

  factory Station.fromJson(Map<String, dynamic> j) => Station(
        id: (j['id'] ?? '').toString(),
        name: (j['name'] ?? '').toString(),
        url: (j['url'] ?? '').toString(),
        country: (j['country'] ?? '').toString(),
        countryCode: (j['countryCode'] ?? '').toString(),
        tags: j['tags'] is List
            ? (j['tags'] as List).map((e) => e.toString()).toList()
            : const [],
        favicon: (j['favicon'] ?? '').toString(),
        codec: (j['codec'] ?? '').toString(),
        bitrate: j['bitrate'] is num ? (j['bitrate'] as num).toInt() : 0,
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'url': url,
        'country': country,
        'countryCode': countryCode,
        'tags': tags,
        'favicon': favicon,
        'codec': codec,
        'bitrate': bitrate,
      };

  /// Короткая строка под названием: «Германия · rock · MP3 128k».
  String get subtitle {
    final parts = <String>[
      if (country.isNotEmpty) country,
      if (tags.isNotEmpty) tags.first,
      if (codec.isNotEmpty)
        bitrate > 0 ? '$codec ${bitrate}k' : codec,
    ];
    return parts.isEmpty ? 'Своя станция' : parts.join(' · ');
  }
}
