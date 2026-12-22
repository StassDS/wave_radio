/// Запись в истории треков (то, что станция передала в ICY-метаданных).
class TrackEntry {
  TrackEntry({
    required this.title,
    required this.station,
    required this.time,
    this.coverUrl,
  });

  final String title;
  final String station;
  final DateTime time;
  String? coverUrl;
}
