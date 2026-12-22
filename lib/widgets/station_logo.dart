import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../models/station.dart';
import '../theme/theme_manager.dart';

/// Логотип станции с запасной иконкой.
/// Если тема отключила `showArtwork`, всегда рисуется иконка.
///
/// [flush] — без скругления (для плотного прижатия к краю карточки),
/// [radius] — явное скругление, иначе берётся из темы.
class StationLogo extends StatelessWidget {
  const StationLogo({
    super.key,
    required this.station,
    this.size = 48,
    this.radius,
    this.flush = false,
    this.icon = Icons.radio,
  });

  final Station station;
  final double size;
  final double? radius;
  final bool flush;

  /// Иконка, когда логотипа нет (для записей — нота).
  final IconData icon;

  @override
  Widget build(BuildContext context) {
    final theme = context.watch<ThemeManager>().current;
    final scheme = Theme.of(context).colorScheme;
    final r = flush
        ? BorderRadius.zero
        : BorderRadius.circular(
            radius ?? (theme.radius * 0.6).clamp(0.0, 24.0).toDouble(),
          );

    Widget fallback() => Container(
          width: size,
          height: size,
          decoration: BoxDecoration(
            color: scheme.primary.withValues(alpha: 0.15),
            borderRadius: r,
          ),
          child: Icon(icon, color: scheme.primary, size: size * 0.5),
        );

    if (!theme.showArtwork || station.favicon.isEmpty) return fallback();

    return ClipRRect(
      borderRadius: r,
      child: Container(
        width: size,
        height: size,
        // светлая подложка: многие логотипы — PNG с прозрачным фоном
        color: Colors.white,
        child: Image.network(
          station.favicon,
          width: size,
          height: size,
          fit: BoxFit.cover,
          // огромные логотипы не распаковываем целиком (память)
          cacheWidth: (size * MediaQuery.devicePixelRatioOf(context)).round(),
          // svg/ico и «битые» ссылки просто заменяем иконкой
          errorBuilder: (_, __, ___) => fallback(),
          loadingBuilder: (_, child, progress) =>
              progress == null ? child : fallback(),
        ),
      ),
    );
  }
}
