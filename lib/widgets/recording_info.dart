import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../models/recording.dart';

String formatDuration(Duration d) {
  String two(int v) => v.toString().padLeft(2, '0');
  final h = d.inHours;
  final m = two(d.inMinutes.remainder(60));
  final s = two(d.inSeconds.remainder(60));
  return h > 0 ? '$h:$m:$s' : '$m:$s';
}

String formatSize(int bytes) {
  if (bytes >= 1024 * 1024) return '${(bytes / 1024 / 1024).toStringAsFixed(1)} МБ';
  return '${(bytes / 1024).round()} КБ';
}

String formatDateTime(DateTime t) {
  String two(int v) => v.toString().padLeft(2, '0');
  return '${two(t.day)}.${two(t.month)}.${t.year} ${two(t.hour)}:${two(t.minute)}';
}

/// Сведения о записи: главное — откуда она записана.
Future<void> showRecordingInfo(BuildContext context, Recording r) {
  Widget row(String label, String value, {bool selectable = false}) {
    if (value.isEmpty) return const SizedBox.shrink();
    final muted = Theme.of(context).colorScheme.onSurfaceVariant;
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(label, style: TextStyle(fontSize: 12, color: muted)),
          const SizedBox(height: 2),
          selectable ? SelectableText(value) : Text(value),
        ],
      ),
    );
  }

  final note = switch (r.status) {
    RecStatus.full => 'Трек записан целиком: от начала до конца.',
    RecStatus.partial =>
      'Запись началась или закончилась посреди трека, начало или конец могут отсутствовать.',
    RecStatus.unsplit =>
      'Станция не передаёт названия треков, поэтому поток записан одним файлом.',
  };

  return showDialog<void>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: Text(r.displayTitle),
      content: SizedBox(
        width: 460,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              row('Записано с радиостанции', r.station),
              row('Ссылка на поток', r.stationUrl, selectable: true),
              row('Исполнитель', r.artist),
              row('Статус', '${r.statusLabel}. $note'),
              row('Записано', formatDateTime(r.recordedAt)),
              row('Длительность', formatDuration(r.duration)),
              row('Размер', formatSize(r.sizeBytes)),
              row('Файл', r.path, selectable: true),
              Text(
                r.path.toLowerCase().endsWith('.mp3') ||
                        r.path.toLowerCase().endsWith('.aac')
                    ? 'Источник также записан в ID3-теги файла (альбом, комментарий, SOURCE_URL).'
                    : 'Для этого формата источник хранится только в списке записей приложения.',
                style: TextStyle(
                  fontSize: 12,
                  color: Theme.of(context).colorScheme.onSurfaceVariant,
                ),
              ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () {
            Clipboard.setData(ClipboardData(text: r.path));
            Navigator.pop(ctx);
          },
          child: const Text('Копировать путь'),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(ctx),
          child: const Text('Закрыть'),
        ),
      ],
    ),
  );
}
