import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../models/station.dart';

/// Избранные и добавленные вручную станции. Хранится в SharedPreferences.
///
/// Для синхронизации между устройствами у каждой станции есть метка времени
/// добавления, а у удалённых хранится «надгробие» со временем удаления:
/// при слиянии побеждает более позднее действие.
class FavoritesStore extends ChangeNotifier {
  FavoritesStore(this._prefs);

  final SharedPreferences _prefs;
  static const _key = 'favorites_v1';
  static const _stampKey = 'favorites_stamps';
  static const _removedKey = 'favorites_removed';

  final List<Station> _items = [];
  final Map<String, int> _stamps = {};
  final Map<String, int> _removed = {};

  /// Вызывается при изменении пользователем (не при слиянии с другого
  /// устройства) — по нему запускается синхронизация.
  VoidCallback? onLocalChange;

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
    _readMap(_stampKey, _stamps);
    _readMap(_removedKey, _removed);
  }

  void _readMap(String key, Map<String, int> into) {
    into.clear();
    try {
      final data = jsonDecode(_prefs.getString(key) ?? '{}');
      if (data is Map) {
        data.forEach((k, v) {
          if (v is num) into[k.toString()] = v.toInt();
        });
      }
    } catch (_) {}
  }

  bool isFavorite(String id) => _items.any((s) => s.id == id);

  /// Соседняя станция в избранном по кругу: [by] = 1 — следующая, -1 — прошлая.
  /// null — переключаться не на что.
  Station? neighbour(String? id, int by) {
    if (_items.isEmpty) return null;
    final now = _items.indexWhere((s) => s.id == id);
    if (now >= 0 && _items.length == 1) return null;
    return _items[now < 0 ? (by > 0 ? 0 : _items.length - 1) : (now + by) % _items.length];
  }

  int _now() => DateTime.now().millisecondsSinceEpoch;

  void toggle(Station s) {
    if (isFavorite(s.id)) {
      _items.removeWhere((e) => e.id == s.id);
      _stamps.remove(s.id);
      _removed[s.id] = _now();
    } else {
      _items.insert(0, s);
      _stamps[s.id] = _now();
      _removed.remove(s.id);
    }
    _save(local: true);
  }

  void add(Station s) {
    if (isFavorite(s.id)) return;
    _items.insert(0, s);
    _stamps[s.id] = _now();
    _removed.remove(s.id);
    _save(local: true);
  }

  // --- синхронизация ---

  /// Состояние для отправки на другое устройство.
  Map<String, dynamic> exportState() => {
        'items': [
          for (final s in _items) {...s.toJson(), 'stamp': _stamps[s.id] ?? 0},
        ],
        'removed': _removed,
      };

  /// Сливает состояние другого устройства. Возвращает true, если что-то
  /// изменилось здесь.
  bool mergeRemote(Map<String, dynamic> remote) {
    var changed = false;

    final remoteRemoved = <String, int>{};
    final rr = remote['removed'];
    if (rr is Map) {
      rr.forEach((k, v) {
        if (v is num) remoteRemoved[k.toString()] = v.toInt();
      });
    }

    // удаления с другого устройства
    remoteRemoved.forEach((id, t) {
      if ((_removed[id] ?? 0) < t) _removed[id] = t;
      if (isFavorite(id) && (_stamps[id] ?? 0) < t) {
        _items.removeWhere((e) => e.id == id);
        _stamps.remove(id);
        changed = true;
      }
    });

    // добавления с другого устройства
    final ri = remote['items'];
    if (ri is List) {
      for (final e in ri) {
        if (e is! Map) continue;
        final j = Map<String, dynamic>.from(e);
        final st = Station.fromJson(j);
        if (st.id.isEmpty || st.url.isEmpty) continue;
        final stamp = j['stamp'] is num ? (j['stamp'] as num).toInt() : 0;
        if (isFavorite(st.id)) {
          if (stamp > (_stamps[st.id] ?? 0)) _stamps[st.id] = stamp;
          continue;
        }
        if ((_removed[st.id] ?? 0) > stamp) continue; // здесь удалено позже
        _items.add(st);
        _stamps[st.id] = stamp;
        _removed.remove(st.id);
        changed = true;
      }
    }

    if (changed) {
      _items.sort((a, b) => (_stamps[b.id] ?? 0).compareTo(_stamps[a.id] ?? 0));
      _save(local: false);
    } else {
      _persist();
    }
    return changed;
  }

  void _persist() {
    _prefs.setStringList(_key, _items.map((s) => jsonEncode(s.toJson())).toList());
    _prefs.setString(_stampKey, jsonEncode(_stamps));
    _prefs.setString(_removedKey, jsonEncode(_removed));
  }

  void _save({required bool local}) {
    _persist();
    notifyListeners();
    if (local) onLocalChange?.call();
  }
}
