import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../device_kind.dart';
import 'protocol.dart';

/// Привязанное устройство: общий секрет и последний известный адрес.
class PairedDevice {
  PairedDevice({
    required this.id,
    required this.name,
    required this.platform,
    required this.secret,
    this.host = '',
    this.port = kSyncPort,
  });

  final String id;
  String name;
  final String platform;
  final String secret;
  String host;
  int port;

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'platform': platform,
        'secret': secret,
        'host': host,
        'port': port,
      };

  factory PairedDevice.fromJson(Map<String, dynamic> j) => PairedDevice(
        id: (j['id'] ?? '').toString(),
        name: (j['name'] ?? '').toString(),
        platform: (j['platform'] ?? '').toString(),
        secret: (j['secret'] ?? '').toString(),
        host: (j['host'] ?? '').toString(),
        port: j['port'] is num ? (j['port'] as num).toInt() : kSyncPort,
      );
}

/// Устройство, замеченное в сети (ещё не обязательно привязанное).
class FoundDevice {
  FoundDevice({
    required this.id,
    required this.name,
    required this.platform,
    required this.host,
    required this.port,
    required this.seen,
  });

  final String id;
  final String name;
  final String platform;
  final String host;
  final int port;
  DateTime seen;
}

String platformName() {
  if (DeviceKind.isTv) return 'tv';
  if (Platform.isAndroid) return 'android';
  if (Platform.isWindows) return 'windows';
  if (Platform.isLinux) return 'linux';
  return Platform.operatingSystem;
}

/// Своя личность устройства и список привязанных. Хранится в SharedPreferences.
class DeviceRegistry extends ChangeNotifier {
  DeviceRegistry(this._prefs) {
    var id = _prefs.getString('device_id') ?? '';
    if (id.isEmpty) {
      id = randomHex(8);
      _prefs.setString('device_id', id);
    }
    myId = id;
    myName = _prefs.getString('device_name') ?? _defaultName(id);
    try {
      final data = jsonDecode(_prefs.getString('device_paired') ?? '[]');
      if (data is List) {
        for (final e in data) {
          if (e is Map) {
            final d = PairedDevice.fromJson(Map<String, dynamic>.from(e));
            if (d.id.isNotEmpty && d.secret.isNotEmpty) _paired.add(d);
          }
        }
      }
    } catch (_) {}
  }

  final SharedPreferences _prefs;
  late final String myId;
  late String myName;
  final List<PairedDevice> _paired = [];

  List<PairedDevice> get paired => List.unmodifiable(_paired);

  PairedDevice? byId(String id) {
    for (final d in _paired) {
      if (d.id == id) return d;
    }
    return null;
  }

  static String _defaultName(String id) {
    var host = '';
    try {
      host = Platform.localHostname;
    } catch (_) {}
    if (host.isEmpty || host == 'localhost') {
      host = DeviceKind.isTv
          ? 'Телевизор'
          : Platform.isAndroid
              ? 'Телефон'
              : 'Компьютер';
    }
    return '$host ${id.substring(0, 3)}';
  }

  void rename(String name) {
    final n = name.trim();
    if (n.isEmpty) return;
    myName = n;
    _prefs.setString('device_name', n);
    notifyListeners();
  }

  void upsert(PairedDevice d) {
    final i = _paired.indexWhere((e) => e.id == d.id);
    if (i >= 0) {
      _paired[i] = d;
    } else {
      _paired.add(d);
    }
    _save();
  }

  void remove(String id) {
    _paired.removeWhere((e) => e.id == id);
    _save();
  }

  void touch(PairedDevice d, {String? host, int? port, String? name}) {
    var changed = false;
    if (host != null && host != d.host) {
      d.host = host;
      changed = true;
    }
    if (port != null && port != d.port) {
      d.port = port;
      changed = true;
    }
    if (name != null && name.isNotEmpty && name != d.name) {
      d.name = name;
      changed = true;
    }
    if (changed) _save();
  }

  void _save() {
    _prefs.setString(
      'device_paired',
      jsonEncode(_paired.map((d) => d.toJson()).toList()),
    );
    notifyListeners();
  }
}
