import 'dart:async';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/painting.dart';
import 'package:material_color_utilities/material_color_utilities.dart';

import 'radio_theme.dart';

/// Цвета картинки: из них получаются цвета темы. Яркость (`tone`) каждого цвета
/// задана, от картинки берутся только оттенок и насыщенность, поэтому текст
/// читается при любой обложке.
class ImagePalette {
  const ImagePalette._(this.main, this.accent, this.tone);

  final Hct main;
  final Hct accent;

  /// Средняя яркость картинки: 0 — чёрная, 100 — белая.
  final double tone;

  bool get isLight => tone > 62;

  static const _side = 64;

  /// null — картинка не загрузилась или полностью прозрачная.
  static Future<ImagePalette?> of(ImageProvider provider) async {
    final image = await _load(provider);
    if (image == null) return null;
    try {
      final rec = ui.PictureRecorder();
      Canvas(rec).drawImageRect(
        image,
        Rect.fromLTWH(0, 0, image.width.toDouble(), image.height.toDouble()),
        const Rect.fromLTWH(0, 0, _side + 0.0, _side + 0.0),
        Paint()..filterQuality = FilterQuality.medium,
      );
      final pic = rec.endRecording();
      final small = await pic.toImage(_side, _side);
      pic.dispose();
      final data = await small.toByteData(format: ui.ImageByteFormat.rawStraightRgba);
      small.dispose();
      return data == null ? null : await fromPixels(data);
    } catch (_) {
      return null;
    } finally {
      image.dispose();
    }
  }

  static Future<ImagePalette?> fromPixels(ByteData rgba) async {
    final pixels = <int>[];
    var tone = 0.0;
    for (var i = 0; i + 3 < rgba.lengthInBytes; i += 4) {
      if (rgba.getUint8(i + 3) < 128) continue; // прозрачное не считаем
      final c = 0xFF000000 |
          rgba.getUint8(i) << 16 |
          rgba.getUint8(i + 1) << 8 |
          rgba.getUint8(i + 2);
      pixels.add(c);
      tone += ColorUtils.lstarFromArgb(c);
    }
    if (pixels.isEmpty) return null;
    final counts = (await QuantizerCelebi().quantize(pixels, 64)).colorToCount;
    if (counts.isEmpty) return null;
    final common = counts.entries.reduce((a, b) => b.value > a.value ? b : a).key;
    final best = Score.score(counts, desired: 4, fallbackColorARGB: common);
    final main = Hct.fromInt(best.first);
    var accent = Hct.from((main.hue + 50) % 360, main.chroma, main.tone);
    for (final c in best.skip(1)) {
      final h = Hct.fromInt(c);
      if (MathUtils.differenceDegrees(h.hue, main.hue) > 25) {
        accent = h;
        break;
      }
    }
    return ImagePalette._(main, accent, tone / pixels.length);
  }

  /// Чёрно-белые картинки остаются серыми, у цветных акцент всегда заметный.
  static double _vivid(Hct c) => c.chroma < 10 ? c.chroma : c.chroma.clamp(42.0, 84.0);

  /// Цвета темы под эту картинку: ключи и запись как в `colors` файла темы.
  Map<String, String> colors({required bool dark}) {
    String at(Hct c, double chroma, double tone) => WaveTheme.hex(
        Color(Hct.from(c.hue, chroma < c.chroma ? chroma : c.chroma, tone).toInt()));
    String accentAt(Hct c, double tone) =>
        WaveTheme.hex(Color(Hct.from(c.hue, _vivid(c), tone).toInt()));
    return dark
        ? {
            'background': at(main, 14, 6),
            'surface': at(main, 18, 13),
            'primary': accentAt(main, 74),
            'secondary': accentAt(accent, 80),
            'text': at(main, 6, 94),
            'textMuted': at(main, 14, 70),
          }
        : {
            'background': at(main, 10, 95),
            'surface': at(main, 4, 99),
            'primary': accentAt(main, 42),
            'secondary': accentAt(accent, 38),
            'text': at(main, 12, 12),
            'textMuted': at(main, 14, 40),
          };
  }

  /// Градиент фона: от `background` к цвету картинки.
  List<String> gradient({required bool dark}) => [
        colors(dark: dark)['background']!,
        WaveTheme.hex(Color(Hct.from(
          main.hue,
          main.chroma < 34 ? main.chroma : 34,
          dark ? 20 : 86,
        ).toInt())),
      ];

  /// Меняет цвета описания темы [draft]. Прозрачность карточек остаётся.
  void apply(Map<String, dynamic> draft, {required bool dark}) {
    final old = draft['colors'];
    final surface = old is Map ? old['surface'] : null;
    final next = <String, dynamic>{...colors(dark: dark)};
    if (surface is String && surface.replaceFirst('#', '').length == 8) {
      next['surface'] =
          '#${surface.replaceFirst('#', '').substring(0, 2)}${(next['surface'] as String).substring(1)}';
    }
    draft['colors'] = next;
    draft['brightness'] = dark ? 'dark' : 'light';
    if (draft['gradient'] is List) draft['gradient'] = gradient(dark: dark);
  }

  /// Подбирает остальные цвета [draft] под его же фон: сам фон не меняется.
  static void applyToBackground(Map<String, dynamic> draft) {
    final old = draft['colors'] as Map;
    final gradient = draft['gradient'];
    Hct read(Object? hex) => Hct.fromInt(
        WaveTheme.fromJson('x', {'colors': {'primary': hex}}).primary.toARGB32() | 0xFF000000);
    final back = [
      if (gradient is List && gradient.isNotEmpty) ...gradient.map(read) else read(old['background']),
    ];
    final tone = back.fold(0.0, (s, c) => s + c.tone) / back.length;
    final dark = tone < 55;
    // оттенок даёт самый насыщенный цвет фона; у серого фона его нет,
    // тогда остаётся оттенок прежнего основного цвета
    var main = back.reduce((a, b) => b.chroma > a.chroma ? b : a);
    if (main.chroma < 6) main = read(old['primary']);
    final p = ImagePalette._(main, Hct.from((main.hue + 50) % 360, main.chroma, main.tone), tone);
    final bg = old['background'];
    p.apply(draft, dark: dark);
    final c = draft['colors'] as Map<String, dynamic>;
    c['background'] = bg;
    if (gradient != null) draft['gradient'] = gradient;

    String retone(String key, double t) {
      final h = read(c[key]);
      return WaveTheme.hex(Color(Hct.from(h.hue, h.chroma, t).toInt()));
    }

    // на фоне средней яркости цветам нужен больший отрыв
    final deep = dark ? back.map((c) => c.tone).reduce((a, b) => a > b ? a : b) : 100.0;
    final pale = dark ? 0.0 : back.map((c) => c.tone).reduce((a, b) => a < b ? a : b);
    if (dark && deep > 20) {
      c['text'] = retone('text', 99);
      c['textMuted'] = retone('textMuted', (deep + 52).clamp(70, 92));
      c['primary'] = retone('primary', (deep + 52).clamp(74, 92));
    } else if (!dark && pale < 90) {
      c['text'] = retone('text', 3);
      c['textMuted'] = retone('textMuted', (pale - 52).clamp(8, 40));
      c['primary'] = retone('primary', (pale - 52).clamp(8, 42));
    }
  }

  static Future<ui.Image?> _load(ImageProvider provider) async {
    final done = Completer<ui.Image?>();
    final stream = provider.resolve(ImageConfiguration.empty);
    final listener = ImageStreamListener(
      (info, _) {
        // у GIF кадров много, нужен первый
        if (!done.isCompleted) done.complete(info.image.clone());
        info.dispose();
      },
      onError: (_, __) {
        if (!done.isCompleted) done.complete(null);
      },
    );
    stream.addListener(listener);
    try {
      return await done.future.timeout(const Duration(seconds: 20), onTimeout: () => null);
    } finally {
      stream.removeListener(listener);
    }
  }
}
