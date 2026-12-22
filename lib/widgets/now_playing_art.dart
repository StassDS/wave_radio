import 'dart:io';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../models/station.dart';
import '../theme/theme_manager.dart';
import 'station_logo.dart';

/// Обложка «Сейчас играет»: если нашлась обложка трека — показываем её,
/// иначе логотип станции. Логотип станции на обложку не накладывается:
/// когда обложка есть, он показывается рядом с названием станции.
///
/// [coverUrl] может быть http-ссылкой или путём к локальному файлу
/// (у сохранённых записей).
class NowPlayingArt extends StatelessWidget {
  const NowPlayingArt({
    super.key,
    required this.station,
    required this.coverUrl,
    required this.size,
    this.radius,
    this.flush = false,
    this.fallbackIcon = Icons.radio,
  });

  final Station station;
  final String? coverUrl;
  final double size;
  final double? radius;
  final bool flush;
  final IconData fallbackIcon;

  @override
  Widget build(BuildContext context) {
    final theme = context.watch<ThemeManager>().current;
    final r = radius ?? (theme.radius * 0.6).clamp(0.0, 24.0).toDouble();
    final cover = coverUrl;

    final logo = StationLogo(
      station: station,
      size: size,
      radius: r,
      flush: flush,
      icon: fallbackIcon,
    );
    if (cover == null || cover.isEmpty) return logo;

    final isUrl = cover.startsWith('http');
    final Widget image = isUrl
        ? Image.network(
            cover,
            width: size,
            height: size,
            fit: BoxFit.cover,
            errorBuilder: (_, __, ___) => logo,
            loadingBuilder: (_, child, progress) =>
                progress == null ? child : logo,
          )
        : Image.file(
            File(cover),
            width: size,
            height: size,
            fit: BoxFit.cover,
            errorBuilder: (_, __, ___) => logo,
          );

    return ClipRRect(
      borderRadius: flush ? BorderRadius.zero : BorderRadius.circular(r),
      child: image,
    );
  }
}
