import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

const _nsConnection = 'urn:x-cast:com.google.cast.tp.connection';
const _nsHeartbeat = 'urn:x-cast:com.google.cast.tp.heartbeat';
const _nsReceiver = 'urn:x-cast:com.google.cast.receiver';
const _nsMedia = 'urn:x-cast:com.google.cast.media';

/// Идентификатор «Default Media Receiver» — встроенного приёмника Google,
/// который умеет проигрывать аудиопотоки по ссылке.
const kDefaultMediaReceiver = 'CC1AD845';

/// Одно сообщение протокола CASTV2.
class CastMsg {
  CastMsg(this.source, this.destination, this.namespace, this.payload);

  final String source;
  final String destination;
  final String namespace;
  final String payload;
}

// --- минимальный protobuf для CastMessage ---

Uint8List encodeCastMessage({
  required String source,
  required String destination,
  required String namespace,
  required String payload,
}) {
  final b = BytesBuilder();
  void varint(int v) {
    while (v > 0x7f) {
      b.addByte((v & 0x7f) | 0x80);
      v >>= 7;
    }
    b.addByte(v);
  }

  void str(int field, String s) {
    final bytes = utf8.encode(s);
    b.addByte((field << 3) | 2);
    varint(bytes.length);
    b.add(bytes);
  }

  b.addByte(0x08); // protocol_version = CASTV2_1_0
  b.addByte(0);
  str(2, source);
  str(3, destination);
  str(4, namespace);
  b.addByte(0x28); // payload_type = STRING
  b.addByte(0);
  str(6, payload);
  return b.toBytes();
}

CastMsg? decodeCastMessage(List<int> data) {
  var i = 0;
  int varint() {
    var shift = 0;
    var result = 0;
    while (i < data.length) {
      final byte = data[i++];
      result |= (byte & 0x7f) << shift;
      if (byte & 0x80 == 0) return result;
      shift += 7;
    }
    throw const FormatException('обрыв protobuf');
  }

  var source = '', dest = '', ns = '', payload = '';
  try {
    while (i < data.length) {
      final tag = varint();
      final field = tag >> 3;
      final wire = tag & 7;
      if (wire == 0) {
        varint();
      } else if (wire == 2) {
        final len = varint();
        final bytes = data.sublist(i, i + len);
        i += len;
        switch (field) {
          case 2:
            source = utf8.decode(bytes);
          case 3:
            dest = utf8.decode(bytes);
          case 4:
            ns = utf8.decode(bytes);
          case 6:
            payload = utf8.decode(bytes);
        }
      } else if (wire == 1) {
        i += 8;
      } else if (wire == 5) {
        i += 4;
      } else {
        return null;
      }
    }
  } catch (_) {
    return null;
  }
  return CastMsg(source, dest, ns, payload);
}

/// Соединение с одним Chromecast / колонкой Google Cast (TLS, порт 8009).
class CastSession {
  CastSession(this.host, this.port);

  final String host;
  final int port;

  SecureSocket? _sock;
  final List<int> _buf = [];
  Timer? _heartbeat;
  int _reqId = 0;
  final Map<int, Completer<Map<String, dynamic>>> _pending = {};
  Completer<void> _appReady = Completer<void>();
  String? _transportId;
  String? _sessionId;
  int? _mediaSessionId;
  bool _closed = false;

  /// Состояние плеера на устройстве: PLAYING, BUFFERING, PAUSED, IDLE.
  void Function(String state, String? idleReason)? onMediaState;
  void Function(double level)? onVolume;
  void Function()? onClosed;

  bool get connected => _sock != null && !_closed;

  Future<void> connect() async {
    _sock = await SecureSocket.connect(
      host,
      port,
      // у Chromecast самоподписанный сертификат устройства
      onBadCertificate: (_) => true,
      timeout: const Duration(seconds: 8),
    );
    _sock!.listen(_onData, onDone: _close, onError: (_) => _close());
    _send(_nsConnection, 'receiver-0', {'type': 'CONNECT'});
    _heartbeat = Timer.periodic(
      const Duration(seconds: 5),
      (_) => _send(_nsHeartbeat, 'receiver-0', {'type': 'PING'}),
    );
    _send(_nsReceiver, 'receiver-0', {'type': 'GET_STATUS', 'requestId': ++_reqId});
  }

  void _send(String ns, String dest, Map<String, dynamic> payload) {
    final s = _sock;
    if (s == null || _closed) return;
    final msg = encodeCastMessage(
      source: 'sender-0',
      destination: dest,
      namespace: ns,
      payload: jsonEncode(payload),
    );
    final header = ByteData(4)..setUint32(0, msg.length, Endian.big);
    s.add([...header.buffer.asUint8List(), ...msg]);
  }

  Future<Map<String, dynamic>> _call(
    String ns,
    String dest,
    Map<String, dynamic> payload, {
    Duration timeout = const Duration(seconds: 10),
  }) {
    final id = ++_reqId;
    final c = Completer<Map<String, dynamic>>();
    _pending[id] = c;
    _send(ns, dest, {...payload, 'requestId': id});
    return c.future.timeout(timeout, onTimeout: () {
      _pending.remove(id);
      throw TimeoutException('устройство не отвечает');
    });
  }

  void _onData(List<int> data) {
    _buf.addAll(data);
    while (_buf.length >= 4) {
      final len = ByteData.sublistView(Uint8List.fromList(_buf.sublist(0, 4)))
          .getUint32(0, Endian.big);
      if (len > 8 * 1024 * 1024) {
        _close();
        return;
      }
      if (_buf.length < 4 + len) return;
      final body = _buf.sublist(4, 4 + len);
      _buf.removeRange(0, 4 + len);
      final m = decodeCastMessage(body);
      if (m != null) _handle(m);
    }
  }

  void _handle(CastMsg m) {
    Map<String, dynamic> j;
    try {
      final d = jsonDecode(m.payload);
      if (d is! Map) return;
      j = Map<String, dynamic>.from(d);
    } catch (_) {
      return;
    }
    final type = (j['type'] ?? '').toString();

    if (m.namespace == _nsHeartbeat) {
      if (type == 'PING') _send(_nsHeartbeat, m.source, {'type': 'PONG'});
      return;
    }
    if (m.namespace == _nsConnection) {
      if (type == 'CLOSE') {
        if (m.source == 'receiver-0') {
          _close();
        } else {
          _appStopped();
        }
      }
      return;
    }

    if (m.namespace == _nsReceiver && type == 'RECEIVER_STATUS') {
      final st = j['status'];
      if (st is Map) {
        final vol = st['volume'];
        if (vol is Map && vol['level'] is num) {
          onVolume?.call((vol['level'] as num).toDouble());
        }
        Map? app;
        final apps = st['applications'];
        if (apps is List) {
          for (final a in apps) {
            if (a is Map && a['appId'] == kDefaultMediaReceiver) app = a;
          }
        }
        if (app != null) {
          if (_transportId == null) {
            _transportId = app['transportId']?.toString();
            _sessionId = app['sessionId']?.toString();
            if (_transportId != null) {
              _send(_nsConnection, _transportId!, {'type': 'CONNECT'});
              if (!_appReady.isCompleted) _appReady.complete();
            }
          }
        } else if (_transportId != null) {
          _appStopped();
        }
      }
    }

    if (m.namespace == _nsMedia && type == 'MEDIA_STATUS') {
      final list = j['status'];
      if (list is List && list.isNotEmpty && list.first is Map) {
        final s = list.first as Map;
        if (s['mediaSessionId'] is num) {
          _mediaSessionId = (s['mediaSessionId'] as num).toInt();
        }
        onMediaState?.call(
          (s['playerState'] ?? 'IDLE').toString(),
          s['idleReason']?.toString(),
        );
      }
    }

    final rid = j['requestId'];
    if (rid is num) {
      final c = _pending.remove(rid.toInt());
      if (c != null && !c.isCompleted) c.complete(j);
    }
  }

  void _appStopped() {
    _transportId = null;
    _sessionId = null;
    _mediaSessionId = null;
    _appReady = Completer<void>();
    onMediaState?.call('IDLE', null);
  }

  Future<void> _ensureApp() async {
    if (_transportId != null) return;
    if (_appReady.isCompleted) _appReady = Completer<void>();
    _send(_nsReceiver, 'receiver-0', {
      'type': 'LAUNCH',
      'appId': kDefaultMediaReceiver,
      'requestId': ++_reqId,
    });
    await _appReady.future.timeout(
      const Duration(seconds: 15),
      onTimeout: () => throw TimeoutException('не удалось запустить приёмник'),
    );
  }

  Future<void> load({
    required String url,
    required String contentType,
    required String title,
    String? artist,
    String? imageUrl,
  }) async {
    await _ensureApp();
    final r = await _call(
      _nsMedia,
      _transportId!,
      {
        'type': 'LOAD',
        'autoplay': true,
        'currentTime': 0,
        'media': {
          'contentId': url,
          'streamType': 'LIVE',
          'contentType': contentType,
          'metadata': {
            'metadataType': 3,
            'title': title,
            if (artist != null) 'artist': artist,
            if (imageUrl != null) 'images': [
              {'url': imageUrl},
            ],
          },
        },
      },
      timeout: const Duration(seconds: 25),
    );
    final type = (r['type'] ?? '').toString();
    if (type == 'LOAD_FAILED' || type == 'LOAD_CANCELLED' || type == 'INVALID_REQUEST') {
      throw StateError('устройство не смогло открыть поток ($type)');
    }
  }

  /// Остановить воспроизведение, оставив приёмник запущенным.
  void stopMedia() {
    final id = _mediaSessionId;
    final t = _transportId;
    if (id == null || t == null) return;
    _send(_nsMedia, t, {'type': 'STOP', 'mediaSessionId': id, 'requestId': ++_reqId});
  }

  /// Закрыть приложение на устройстве (оно вернётся к экрану ожидания).
  void stopApp() {
    final s = _sessionId;
    if (s == null) return;
    _send(_nsReceiver, 'receiver-0', {
      'type': 'STOP',
      'sessionId': s,
      'requestId': ++_reqId,
    });
  }

  void setVolume(double level) {
    _send(_nsReceiver, 'receiver-0', {
      'type': 'SET_VOLUME',
      'volume': {'level': level.clamp(0.0, 1.0)},
      'requestId': ++_reqId,
    });
  }

  void _close() {
    if (_closed) return;
    _closed = true;
    _heartbeat?.cancel();
    for (final c in _pending.values) {
      if (!c.isCompleted) c.completeError(const SocketException('соединение закрыто'));
    }
    _pending.clear();
    try {
      _sock?.destroy();
    } catch (_) {}
    onClosed?.call();
  }

  Future<void> disconnect({bool stopApplication = false}) async {
    if (stopApplication) stopApp();
    await Future<void>.delayed(const Duration(milliseconds: 150));
    onClosed = null;
    onMediaState = null;
    _close();
  }
}
