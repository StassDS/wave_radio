import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../models/station.dart';

/// Диалог с подробностями о станции.
Future<void> showStationInfo(BuildContext context, Station s) {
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

  final format = s.codec.isEmpty
      ? ''
      : (s.bitrate > 0 ? '${s.codec} · ${s.bitrate} kbps' : s.codec);

  return showDialog<void>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: Text(s.name),
      content: SizedBox(
        width: 420,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              row('Страна', s.country),
              row('Жанры', s.tags.join(', ')),
              row('Формат', format),
              row('Ссылка на поток', s.url, selectable: true),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () {
            Clipboard.setData(ClipboardData(text: s.url));
            Navigator.pop(ctx);
          },
          child: const Text('Копировать ссылку'),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(ctx),
          child: const Text('Закрыть'),
        ),
      ],
    ),
  );
}
