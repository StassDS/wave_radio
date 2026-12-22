import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../models/station.dart';

/// Избранные и добавленные вручную станции. Хранится в SharedPreferences.
class FavoritesStore extends ChangeNotifier {
  FavoritesStore(this._prefs);

  final SharedPreferences _prefs;
  static const _key = 'favorites_v1';

  final List<Station> _items = [];
  List<Station> get items => List.unmodifiable(_items);

  void load() {
    final raw = _prefs.getStringList(_key) ?? const [];
    _items.clear();
    for (final s in raw) {
      try {
        _items.add(Station.fromJson(jsonDecode(s) as Map<String, dynamic>));
      } catch (_) {
        // битая запись — пропускаем
      }
    }
  }

  bool isFavorite(String id) => _items.any((s) => s.id == id);

  void toggle(Station s) {
    if (isFavorite(s.id)) {
      _items.removeWhere((e) => e.id == s.id);
    } else {
      _items.insert(0, s);
    }
    _save();
  }

  void add(Station s) {
    if (isFavorite(s.id)) return;
    _items.insert(0, s);
    _save();
  }

  void _save() {
    _prefs.setStringList(_key, _items.map((s) => jsonEncode(s.toJson())).toList());
    notifyListeners();
  }
}
