/// Насколько запись соответствует целому треку.
///  * [full]    — запись началась ровно на границе треков и закончилась на ней же;
///  * [partial] — началась или оборвалась посреди трека («неполный»);
///  * [unsplit] — станция не передаёт названия треков, поток записан одним файлом.
enum RecStatus { full, partial, unsplit }

/// Одна сохранённая запись. Хранится в recordings.json, а для mp3/aac те же
/// сведения (в том числе откуда записано) дублируются в ID3-тегах самого файла.
class Recording {
  Recording({
    required this.id,
    required this.path,
    required this.title,
    required this.artist,
    required this.station,
    required this.stationUrl,
    required this.stationId,
    required this.stationFavicon,
    required this.recordedAt,
    required this.durationMs,
    required this.sizeBytes,
    required this.status,
    this.coverPath,
    this.coverUrl,
  });

  final String id;
  final String path;

  /// Название трека (без исполнителя). У [RecStatus.unsplit] пустое.
  final String title;
  final String artist;

  /// Откуда записано: название станции, ссылка на поток, id в Radio Browser.
  final String station;
  final String stationUrl;
  final String stationId;
  final String stationFavicon;

  final DateTime recordedAt;
  final int durationMs;
  final int sizeBytes;
  final RecStatus status;

  /// Локальная копия обложки (если удалось скачать) и исходная ссылка.
  final String? coverPath;
  final String? coverUrl;

  String get displayTitle => title.isNotEmpty ? title : station;

  /// «Исполнитель — Трек» или просто название станции.
  String get fullName {
    if (title.isEmpty) return station;
    return artist.isEmpty ? title : '$artist — $title';
  }

  Duration get duration => Duration(milliseconds: durationMs);

  String? get cover => coverPath ?? coverUrl;

  String get statusLabel => switch (status) {
        RecStatus.full => 'полный',
        RecStatus.partial => 'неполный',
        RecStatus.unsplit => 'без разделения',
      };

  Map<String, dynamic> toJson() => {
        'id': id,
        'path': path,
        'title': title,
        'artist': artist,
        'station': station,
        'stationUrl': stationUrl,
        'stationId': stationId,
        'stationFavicon': stationFavicon,
        'recordedAt': recordedAt.toIso8601String(),
        'durationMs': durationMs,
        'sizeBytes': sizeBytes,
        'status': status.name,
        'coverPath': coverPath,
        'coverUrl': coverUrl,
      };

  factory Recording.fromJson(Map<String, dynamic> j) => Recording(
        id: (j['id'] ?? '').toString(),
        path: (j['path'] ?? '').toString(),
        title: (j['title'] ?? '').toString(),
        artist: (j['artist'] ?? '').toString(),
        station: (j['station'] ?? '').toString(),
        stationUrl: (j['stationUrl'] ?? '').toString(),
        stationId: (j['stationId'] ?? '').toString(),
        stationFavicon: (j['stationFavicon'] ?? '').toString(),
        recordedAt:
            DateTime.tryParse((j['recordedAt'] ?? '').toString()) ?? DateTime.now(),
        durationMs: j['durationMs'] is num ? (j['durationMs'] as num).toInt() : 0,
        sizeBytes: j['sizeBytes'] is num ? (j['sizeBytes'] as num).toInt() : 0,
        status: RecStatus.values.firstWhere(
          (s) => s.name == j['status'],
          orElse: () => RecStatus.partial,
        ),
        coverPath: j['coverPath']?.toString(),
        coverUrl: j['coverUrl']?.toString(),
      );
}
