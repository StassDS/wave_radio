import 'dart:convert';
import 'dart:math';

import 'package:crypto/crypto.dart';

/// Порт HTTP/WebSocket-сервера устройства и порт UDP-маячков для поиска в сети.
const kSyncPort = 48730;
const kBeaconPort = 48731;

String randomHex(int bytes) {
  final r = Random.secure();
  return List.generate(bytes, (_) => r.nextInt(256).toRadixString(16).padLeft(2, '0'))
      .join();
}

/// Случайный числовой код привязки из [digits] цифр.
String randomCode(int digits) {
  final r = Random.secure();
  return List.generate(digits, (_) => r.nextInt(10)).join();
}

String hmacHex(String key, String data) =>
    Hmac(sha256, utf8.encode(key)).convert(utf8.encode(data)).toString();

String sha256Hex(List<int> data) => sha256.convert(data).toString();

bool constantTimeEquals(String a, String b) {
  if (a.length != b.length) return false;
  var diff = 0;
  for (var i = 0; i < a.length; i++) {
    diff |= a.codeUnitAt(i) ^ b.codeUnitAt(i);
  }
  return diff == 0;
}

/// Подпись запроса: HMAC-SHA256 от метода, пути, времени и хэша тела.
String signRequest({
  required String secret,
  required String method,
  required String path,
  required int ts,
  required List<int> body,
}) =>
    hmacHex(secret, '$method\n$path\n$ts\n${sha256Hex(body)}');

/// Подпись ответа: привязана к подписи запроса, поэтому её нельзя подменить.
String signResponse(String secret, String requestSig, List<int> body) =>
    hmacHex(secret, 'R|$requestSig|${sha256Hex(body)}');

// --- привязка по коду ---

String pairProofClient(String code, String id, String nonceC) =>
    hmacHex(code, 'C|$id|$nonceC');

String pairProofServer(String code, String id, String nonceC, String nonceS) =>
    hmacHex(code, 'S|$id|$nonceC|$nonceS');

/// Общий секрет, который получат оба устройства.
String pairSecret(String code, String clientId, String serverId, String nonceC, String nonceS) =>
    hmacHex(code, 'K|$clientId|$serverId|$nonceC|$nonceS');
