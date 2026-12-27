import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

class TvRailItem {
  const TvRailItem(this.icon, this.label, this.onPress, {this.selected = false});

  final IconData icon;
  final String label;
  final VoidCallback onPress;
  final bool selected;
}

/// Меню слева на телевизоре: узкое, а под пультом раскрывается с подписями.
/// Лежит поверх экрана, чтобы при раскрытии список не сдвигался.
class TvRail extends StatefulWidget {
  const TvRail({super.key, required this.items, required this.color});

  static const width = 60.0;

  final List<TvRailItem> items;
  final Color color;

  @override
  State<TvRail> createState() => _TvRailState();
}

class _TvRailState extends State<TvRail> {
  late final List<FocusNode> _nodes = [
    for (final i in widget.items) FocusNode(debugLabel: 'rail ${i.label}'),
  ];
  bool _open = false;

  @override
  void dispose() {
    for (final n in _nodes) {
      n.dispose();
    }
    super.dispose();
  }

  void _onFocus(bool on) {
    setState(() => _open = on);
    if (!on) return;
    // в меню попадаем на открытый раздел, а не на случайный пункт напротив
    final i = widget.items.indexWhere((e) => e.selected);
    if (i >= 0) _nodes[i].requestFocus();
  }

  /// Из меню выходят вправо: с крайнего пункта выбор не должен перескочить
  /// на случайную кнопку раздела.
  KeyEventResult _onKey(FocusNode node, KeyEvent e) {
    final k = e.logicalKey;
    final edge = (k == LogicalKeyboardKey.arrowDown && _nodes.last.hasFocus) ||
        (k == LogicalKeyboardKey.arrowUp && _nodes.first.hasFocus);
    return edge && e is! KeyUpEvent ? KeyEventResult.handled : KeyEventResult.ignored;
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Focus(
      canRequestFocus: false,
      skipTraversal: true,
      onFocusChange: _onFocus,
      onKeyEvent: _onKey,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 160),
        width: _open ? 208 : TvRail.width,
        clipBehavior: Clip.hardEdge,
        decoration: BoxDecoration(
          color: _open ? widget.color : Colors.transparent,
          borderRadius: BorderRadius.circular(16),
        ),
        child: SingleChildScrollView(
          padding: const EdgeInsets.symmetric(vertical: 6),
          child: Column(
            children: [
              for (final (i, e) in widget.items.indexed) _item(scheme, _nodes[i], e),
            ],
          ),
        ),
      ),
    );
  }

  Widget _item(ColorScheme scheme, FocusNode node, TvRailItem e) => Padding(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
        child: Material(
          color: e.selected ? scheme.primary.withValues(alpha: 0.22) : Colors.transparent,
          borderRadius: BorderRadius.circular(12),
          clipBehavior: Clip.antiAlias,
          child: Semantics(
            label: e.label,
            selected: e.selected,
            button: true,
            excludeSemantics: true,
            child: InkWell(
              focusNode: node,
              onTap: e.onPress,
              child: SizedBox(
                height: 46,
                child: OverflowBox(
                  alignment: Alignment.centerLeft,
                  minWidth: 196,
                  maxWidth: 196,
                  child: Row(
                    children: [
                      const SizedBox(width: 12),
                      Icon(e.icon,
                          size: 24, color: e.selected ? scheme.primary : scheme.onSurface),
                      const SizedBox(width: 14),
                      Expanded(
                        child: Text(
                          e.label,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontWeight: FontWeight.w600),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      );
}
