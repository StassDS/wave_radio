import 'package:flutter/material.dart';

import '../services/cast/cast_discovery.dart';

/// Значок устройства по названию системы из [platformName].
IconData deviceIcon(String platform) => switch (platform) {
      'tv' => Icons.tv,
      'android' => Icons.smartphone,
      _ => Icons.computer,
    };

/// Значок Chromecast: телевизор или колонка.
IconData castIcon(CastDevice d, {required bool connected}) => connected
    ? Icons.cast_connected
    : (d.hasScreen ? Icons.tv : Icons.speaker_outlined);
