import 'package:flutter/material.dart';

import '../theme/radio_theme.dart';

/// Разбирает "#RRGGBB" или "#AARRGGBB" (решётка необязательна). null — ошибка.
Color? parseHexColor(String input) {
  var s = input.trim().replaceFirst('#', '');
  if (s.length == 6) s = 'FF$s';
  if (s.length != 8) return null;
  final n = int.tryParse(s, radix: 16);
  return n == null ? null : Color(n);
}

/// Диалог выбора цвета: ползунки оттенка, насыщенности, яркости и поле HEX.
/// Возвращает выбранный цвет или null, если диалог закрыт без выбора.
Future<Color?> showColorPickerDialog(
  BuildContext context, {
  required String title,
  required Color initial,
  bool allowAlpha = false,
}) {
  return showDialog<Color>(
    context: context,
    builder: (ctx) => _ColorPickerDialog(
      title: title,
      initial: initial,
      allowAlpha: allowAlpha,
    ),
  );
}

class _ColorPickerDialog extends StatefulWidget {
  const _ColorPickerDialog({
    required this.title,
    required this.initial,
    required this.allowAlpha,
  });

  final String title;
  final Color initial;
  final bool allowAlpha;

  @override
  State<_ColorPickerDialog> createState() => _ColorPickerDialogState();
}

class _ColorPickerDialogState extends State<_ColorPickerDialog> {
  late double _h;
  late double _s;
  late double _v;
  late double _a;
  late final TextEditingController _hex;
  String? _hexError;

  @override
  void initState() {
    super.initState();
    final hsv = HSVColor.fromColor(widget.initial);
    _h = hsv.hue;
    _s = hsv.saturation;
    _v = hsv.value;
    _a = widget.allowAlpha ? widget.initial.a : 1.0;
    _hex = TextEditingController(text: WaveTheme.hex(_color));
  }

  @override
  void dispose() {
    _hex.dispose();
    super.dispose();
  }

  Color get _color => HSVColor.fromAHSV(_a, _h, _s, _v).toColor();

  void _fromSliders(VoidCallback change) {
    setState(() {
      change();
      _hexError = null;
      _hex.text = WaveTheme.hex(_color);
    });
  }

  void _fromHex(String text) {
    final c = parseHexColor(text);
    if (c == null) {
      setState(() => _hexError = 'Формат: #RRGGBB');
      return;
    }
    final hsv = HSVColor.fromColor(c);
    setState(() {
      _hexError = null;
      _h = hsv.hue;
      _s = hsv.saturation;
      _v = hsv.value;
      if (widget.allowAlpha) _a = c.a;
    });
  }

  @override
  Widget build(BuildContext context) {
    Widget slider(String label, double value, double max, ValueChanged<double> on) {
      return Row(
        children: [
          SizedBox(width: 92, child: Text(label)),
          Expanded(
            child: Slider(value: value.clamp(0.0, max).toDouble(), max: max, onChanged: on),
          ),
        ],
      );
    }

    return AlertDialog(
      title: Text(widget.title),
      content: SizedBox(
        width: 380,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                height: 56,
                decoration: BoxDecoration(
                  color: _color,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: Colors.white24),
                ),
              ),
              const SizedBox(height: 8),
              slider('Оттенок', _h, 360, (v) => _fromSliders(() => _h = v)),
              slider('Насыщенность', _s, 1, (v) => _fromSliders(() => _s = v)),
              slider('Яркость', _v, 1, (v) => _fromSliders(() => _v = v)),
              if (widget.allowAlpha)
                slider('Прозрачность', _a, 1, (v) => _fromSliders(() => _a = v)),
              const SizedBox(height: 8),
              TextField(
                controller: _hex,
                onChanged: _fromHex,
                decoration: InputDecoration(
                  labelText: 'HEX',
                  errorText: _hexError,
                ),
              ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Отмена'),
        ),
        FilledButton(
          onPressed: _hexError == null ? () => Navigator.pop(context, _color) : null,
          child: const Text('Выбрать'),
        ),
      ],
    );
  }
}
