import 'dart:async';
import 'dart:io';

import 'package:multicast_dns/multicast_dns.dart';

import '../crash_log.dart';

class CastDevice {
  CastDevice({
    required this.id,
    required this.name,
    required this.model,
    required this.host,
    required this.port,
    this.hasScreen = false,
  });

  final String id;
  final String name;
  final String model;
  final String host;
  final int port;

  /// Телевизор или приставка, а не колонка.
  final bool hasScreen;
}

/// Поиск Chromecast и колонок Google Cast в сети по mDNS (`_googlecast._tcp`).
class CastDiscovery {
  static Future<List<CastDevice>> scan({
    Duration timeout = const Duration(seconds: 4),
  }) async {
    final out = <String, CastDevice>{};
    try {
      // Без явного выбора система шлёт запрос только в одну сеть, и ею легко
      // оказывается VPN или виртуальный адаптер, а не домашняя. Поэтому ищем
      // через каждый адаптер отдельно.
      final interfaces = await usableInterfaces(InternetAddressType.IPv4);
      await Future.wait(interfaces.map((i) => _scanOn(i, timeout, out)));
      // приставка сама умеет Chromecast и нашла бы саму себя
      final own = {for (final i in interfaces) ...i.addresses.map((a) => a.address)};
      out.removeWhere((_, d) => own.contains(d.host));
    } catch (e) {
      CrashLog.write('cast: поиск устройств: $e');
    }
    final list = out.values.toList()..sort((a, b) => a.name.compareTo(b.name));
    return list;
  }

  static Future<void> _scanOn(
    NetworkInterface interface,
    Duration timeout,
    Map<String, CastDevice> out,
  ) async {
    final client = MDnsClient(
      rawDatagramSocketFactory: (
        dynamic host,
        int port, {
        bool reuseAddress = true,
        bool reusePort = false,
        int ttl = 1,
      }) async {
        final socket = await RawDatagramSocket.bind(
          host,
          port,
          reuseAddress: reuseAddress,
          reusePort: reusePort && !Platform.isWindows,
          ttl: ttl,
        );
        try {
          socket.setRawOption(_sendVia(interface));
        } catch (_) {
          socket.close();
          rethrow;
        }
        return socket;
      },
    );
    try {
      await client.start(
        interfacesFactory: (_) async => [interface],
        onError: (Object e) => CrashLog.write('cast: сеть: $e'),
      );
      final names = <String>{};
      await for (final PtrResourceRecord ptr in client.lookup<PtrResourceRecord>(
        ResourceRecordQuery.serverPointer('_googlecast._tcp.local'),
        timeout: timeout,
      )) {
        names.add(ptr.domainName);
      }
      await Future.wait(names.map((n) async {
        try {
          final d = await _resolve(client, n);
          if (d != null) out[d.id] = d;
        } catch (e) {
          CrashLog.write('cast: не удалось разобрать $n: $e');
        }
      }));
    } catch (e) {
      CrashLog.write('cast: поиск через ${interface.name}: $e');
    } finally {
      client.stop();
    }
  }

  /// Отправлять групповые запросы через этот адаптер.
  static RawSocketOption _sendVia(NetworkInterface i) => RawSocketOption(
        RawSocketOption.levelIPv4,
        RawSocketOption.IPv4MulticastInterface,
        i.addresses.first.rawAddress,
      );

  /// Адаптеры, на которых работает групповая рассылка. На Windows отключённый
  /// адаптер (Bluetooth, выключенный Wi-Fi) отвечает ошибкой, и без этой
  /// проверки из-за него срывался бы весь поиск.
  static Future<Iterable<NetworkInterface>> usableInterfaces(
    InternetAddressType type,
  ) async {
    final all = await NetworkInterface.list(includeLinkLocal: true, type: type);
    if (all.isEmpty) return all;
    final probe = await RawDatagramSocket.bind(
      type == InternetAddressType.IPv6
          ? InternetAddress.anyIPv6
          : InternetAddress.anyIPv4,
      0,
    );
    final group = InternetAddress(
      type == InternetAddressType.IPv6 ? 'ff02::fb' : '224.0.0.251',
    );
    final ok = <NetworkInterface>[];
    try {
      for (final i in all) {
        try {
          probe.joinMulticast(group, i);
          if (type == InternetAddressType.IPv4) probe.setRawOption(_sendVia(i));
          ok.add(i);
        } catch (_) {}
      }
    } finally {
      probe.close();
    }
    return ok;
  }

  static Future<CastDevice?> _resolve(MDnsClient client, String domain) async {
    const t = Duration(seconds: 3);
    String? host;
    var port = 8009;
    await for (final SrvResourceRecord srv in client.lookup<SrvResourceRecord>(
      ResourceRecordQuery.service(domain),
      timeout: t,
    )) {
      port = srv.port;
      await for (final IPAddressResourceRecord ip
          in client.lookup<IPAddressResourceRecord>(
        ResourceRecordQuery.addressIPv4(srv.target),
        timeout: t,
      )) {
        host = ip.address.address;
        break;
      }
      break;
    }
    if (host == null) return null;

    var name = domain.split('._googlecast').first;
    var model = '';
    var id = host;
    var hasScreen = false;
    await for (final TxtResourceRecord txt in client.lookup<TxtResourceRecord>(
      ResourceRecordQuery.text(domain),
      timeout: t,
    )) {
      for (final line in txt.text.split('\n')) {
        final i = line.indexOf('=');
        if (i < 0) continue;
        final k = line.substring(0, i);
        final v = line.substring(i + 1);
        if (k == 'fn' && v.isNotEmpty) name = v;
        if (k == 'md') model = v;
        // возможности устройства: младший бит — умеет показывать видео
        if (k == 'ca') hasScreen = (int.tryParse(v) ?? 0).isOdd;
        if (k == 'id' && v.isNotEmpty) id = v;
      }
      break;
    }
    return CastDevice(
        id: id, name: name, model: model, host: host, port: port, hasScreen: hasScreen);
  }
}
