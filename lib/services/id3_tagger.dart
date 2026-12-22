import 'dart:io';
import 'dart:typed_data';

/// Что записать в ID3-тег.
class Id3Info {
  const Id3Info({
    this.title,
    this.artist,
    this.album,
    this.year,
    this.comment,
    this.extra = const {},
    this.cover,
  });

  final String? title;
  final String? artist;

  /// Мы пишем сюда название радиостанции — так плеер покажет, откуда трек.
  final String? album;
  final String? year;
  final String? comment;

  /// Произвольные пары «имя → значение» (кадры TXXX).
  final Map<String, String> extra;
  final Uint8List? cover;
}

/// Минимальный писатель ID3v2.3 для mp3 и aac (ADTS).
/// Кириллица сохраняется (UTF-16 с BOM). Уже существующий ID3-тег в начале
/// файла (его добавляет сам muxer mpv) заменяется нашим.
class Id3Tagger {
  static Future<void> write(File file, Id3Info info) async {
    final tag = build(info);
    final skip = await _existingTagLength(file);
    final tmp = File('${file.path}.tagging');
    final sink = tmp.openWrite();
    try {
      sink.add(tag);
      await sink.addStream(file.openRead(skip));
      await sink.flush();
      await sink.close();
    } catch (_) {
      try {
        await sink.close();
      } catch (_) {}
      if (await tmp.exists()) await tmp.delete();
      rethrow;
    }
    try {
      await tmp.rename(file.path);
    } on FileSystemException {
      // на Windows замена существующего файла может не пройти
      await file.delete();
      await tmp.rename(file.path);
    }
  }

  /// Длина уже имеющегося ID3v2-тега в начале файла (0, если его нет).
  static Future<int> _existingTagLength(File file) async {
    final raf = await file.open();
    try {
      final head = await raf.read(10);
      if (head.length < 10) return 0;
      final isId3 = head[0] == 0x49 && head[1] == 0x44 && head[2] == 0x33;
      if (!isId3 || head[3] < 2 || head[3] > 4) return 0;
      final size = (head[6] << 21) | (head[7] << 14) | (head[8] << 7) | head[9];
      final footer = (head[5] & 0x10) != 0 ? 10 : 0;
      final total = 10 + size + footer;
      return total <= await raf.length() ? total : 0;
    } finally {
      await raf.close();
    }
  }

  /// Собирает готовый тег (заголовок + кадры). Открыт для проверки в тестах.
  static Uint8List build(Id3Info i) {
    final frames = BytesBuilder();

    void text(String id, String? value) {
      if (value == null || value.isEmpty) return;
      frames.add(_frame(id, [1, ..._utf16(value)]));
    }

    text('TIT2', i.title);
    text('TPE1', i.artist);
    text('TALB', i.album);
    text('TYER', i.year);

    for (final e in i.extra.entries) {
      frames.add(_frame('TXXX', [
        1,
        ..._utf16(e.key),
        0, 0,
        ..._utf16(e.value),
      ]));
    }

    final comment = i.comment;
    if (comment != null && comment.isNotEmpty) {
      frames.add(_frame('COMM', [
        1,
        0x58, 0x58, 0x58, // язык «XXX» — не указан
        ..._utf16(''),
        0, 0,
        ..._utf16(comment),
      ]));
    }

    final cover = i.cover;
    if (cover != null && cover.isNotEmpty) {
      final png = cover.length > 4 &&
          cover[0] == 0x89 &&
          cover[1] == 0x50 &&
          cover[2] == 0x4E &&
          cover[3] == 0x47;
      final mime = (png ? 'image/png' : 'image/jpeg').codeUnits;
      frames.add(_frame('APIC', [
        0, // кодировка описания: ISO-8859-1
        ...mime,
        0,
        3, // тип: обложка (front cover)
        0, // пустое описание
        ...cover,
      ]));
    }

    final body = frames.toBytes();
    final header = <int>[
      0x49, 0x44, 0x33, // "ID3"
      3, 0, // версия 2.3.0
      0, // флаги
      (body.length >> 21) & 0x7F,
      (body.length >> 14) & 0x7F,
      (body.length >> 7) & 0x7F,
      body.length & 0x7F,
    ];
    return Uint8List.fromList([...header, ...body]);
  }

  static List<int> _frame(String id, List<int> data) => [
        ...id.codeUnits,
        (data.length >> 24) & 0xFF,
        (data.length >> 16) & 0xFF,
        (data.length >> 8) & 0xFF,
        data.length & 0xFF,
        0, 0, // флаги кадра
        ...data,
      ];

  /// UTF-16LE с меткой порядка байтов (BOM), как требует ID3v2.3.
  static List<int> _utf16(String s) {
    final out = <int>[0xFF, 0xFE];
    for (final unit in s.codeUnits) {
      out
        ..add(unit & 0xFF)
        ..add(unit >> 8);
    }
    return out;
  }
}
