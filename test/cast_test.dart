import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:multicast_dns/multicast_dns.dart';
import 'package:wave_radio/services/cast/cast_discovery.dart';

void main() {
  test('поиск Chromecast запускается при отключённых адаптерах', () async {
    final client = MDnsClient();
    await client.start(interfacesFactory: CastDiscovery.usableInterfaces);
    client.stop();
    final all = await NetworkInterface.list(includeLinkLocal: true, type: InternetAddressType.IPv4);
    final ok = await CastDiscovery.usableInterfaces(InternetAddressType.IPv4);
    expect(ok.length, lessThanOrEqualTo(all.length));
  });
}
