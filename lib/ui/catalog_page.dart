import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../models/station.dart';
import '../services/device_kind.dart';
import '../services/radio_browser_api.dart';
import '../widgets/add_station_dialog.dart';
import '../widgets/station_views.dart';

class CatalogPage extends StatefulWidget {
  const CatalogPage({super.key});

  @override
  State<CatalogPage> createState() => _CatalogPageState();
}

class _CatalogPageState extends State<CatalogPage> {
  static const _tags = [
    'pop', 'rock', 'jazz', 'electronic', 'classical', 'news', 'hiphop', 'ambient',
  ];

  static const _countries = <String, String?>{
    'Все страны': null,
    'Россия': 'RU',
    'Франция': 'FR',
    'Германия': 'DE',
    'США': 'US',
    'Великобритания': 'GB',
    'Украина': 'UA',
  };

  final _controller = TextEditingController();
  Timer? _debounce;
  String? _tag;
  String? _country;
  List<Station> _stations = const [];
  bool _loading = false;
  String? _error;
  int _requestId = 0;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _controller.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final id = ++_requestId;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final result = await context.read<RadioBrowserApi>().search(
            query: _controller.text,
            tag: _tag,
            countryCode: _country,
          );
      if (!mounted || id != _requestId) return;
      setState(() {
        _stations = result;
        _loading = false;
      });
    } catch (e) {
      if (!mounted || id != _requestId) return;
      setState(() {
        _error = 'Не удалось загрузить станции.\nПроверьте интернет и повторите.';
        _loading = false;
      });
    }
  }

  void _onQueryChanged(String _) {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 450), _load);
  }

  /// На телевизоре поле ввода открывается отдельно: иначе клавиатура
  /// выскакивала бы каждый раз, когда пульт проходит мимо поиска.
  Widget _tvSearch() => Align(
        alignment: Alignment.centerLeft,
        child: FilledButton.tonalIcon(
          onPressed: () async {
            final q = await showDialog<String>(
              context: context,
              builder: (ctx) => _SearchDialog(text: _controller.text),
            );
            if (q == null || !mounted) return;
            _controller.text = q;
            unawaited(_load());
          },
          icon: const Icon(Icons.search),
          label: Text(
            _controller.text.isEmpty ? 'Поиск станции' : _controller.text,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
        ),
      );

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 12, 12, 8),
          child: Row(
            children: [
              Expanded(
                child: DeviceKind.isTv ? _tvSearch() : TextField(
                  controller: _controller,
                  onChanged: _onQueryChanged,
                  textInputAction: TextInputAction.search,
                  decoration: InputDecoration(
                    hintText: 'Поиск станции',
                    prefixIcon: const Icon(Icons.search),
                    suffixIcon: _controller.text.isEmpty
                        ? null
                        : IconButton(
                            icon: const Icon(Icons.close),
                            onPressed: () {
                              _controller.clear();
                              _load();
                            },
                          ),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              DropdownButtonHideUnderline(
                child: DropdownButton<String?>(
                  value: _country,
                  borderRadius: BorderRadius.circular(12),
                  items: [
                    for (final e in _countries.entries)
                      DropdownMenuItem<String?>(
                        value: e.value,
                        child: Text(e.key),
                      ),
                  ],
                  onChanged: (v) {
                    setState(() => _country = v);
                    _load();
                  },
                ),
              ),
            ],
          ),
        ),
        SizedBox(
          height: 44,
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 12),
            itemCount: _tags.length + 1,
            separatorBuilder: (_, __) => const SizedBox(width: 8),
            itemBuilder: (_, i) {
              if (i == 0) {
                return ActionChip(
                  avatar: const Icon(Icons.add, size: 18),
                  label: const Text('Своя станция'),
                  tooltip: 'Добавить станцию по ссылке на поток',
                  onPressed: () => showAddStationDialog(context),
                );
              }
              final tag = _tags[i - 1];
              return ChoiceChip(
                label: Text(tag),
                selected: _tag == tag,
                onSelected: (sel) {
                  setState(() => _tag = sel ? tag : null);
                  _load();
                },
              );
            },
          ),
        ),
        Expanded(child: _buildResults(context)),
      ],
    );
  }

  Widget _buildResults(BuildContext context) {
    if (_loading && _stations.isEmpty) {
      return const Center(child: CircularProgressIndicator());
    }
    if (_error != null) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(_error!, textAlign: TextAlign.center),
            const SizedBox(height: 12),
            FilledButton.icon(
              onPressed: _load,
              icon: const Icon(Icons.refresh),
              label: const Text('Повторить'),
            ),
          ],
        ),
      );
    }
    if (_stations.isEmpty) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Text('Ничего не найдено'),
            const SizedBox(height: 8),
            TextButton.icon(
              onPressed: () => showAddStationDialog(context),
              icon: const Icon(Icons.add),
              label: const Text('Добавить свою станцию'),
            ),
          ],
        ),
      );
    }
    return Stack(
      children: [
        StationCollection(stations: _stations),
        if (_loading) const LinearProgressIndicator(minHeight: 2),
      ],
    );
  }
}

class _SearchDialog extends StatefulWidget {
  const _SearchDialog({required this.text});

  final String text;

  @override
  State<_SearchDialog> createState() => _SearchDialogState();
}

class _SearchDialogState extends State<_SearchDialog> {
  late final _text = TextEditingController(text: widget.text);

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
        title: const Text('Поиск станции'),
        content: SizedBox(
          width: 420,
          child: TextField(
            controller: _text,
            autofocus: true,
            textInputAction: TextInputAction.search,
            onSubmitted: (v) => Navigator.pop(context, v.trim()),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, ''),
            child: const Text('Очистить'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, _text.text.trim()),
            child: const Text('Найти'),
          ),
        ],
      );
}
