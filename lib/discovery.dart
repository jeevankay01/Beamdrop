// Finds other BeamDrop devices with Bonjour / DNS-SD. No server, no typed addresses.
import 'dart:async';
import 'dart:io';

import 'package:bonsoir/bonsoir.dart';
import 'package:flutter/foundation.dart';

const _type = '_beamdrop._tcp';

class Peer {
  Peer(this.name, this.hosts, this.port);
  final String name;
  final List<String> hosts;
  final int port;

  /// Returns the first address that actually accepts a connection.
  Future<String> reachableHost() async {
    for (final host in hosts) {
      try {
        final s = await Socket.connect(host, port, timeout: const Duration(seconds: 2));
        s.destroy();
        return host;
      } catch (_) {}
    }
    throw const SocketException('Device is not reachable');
  }
}

class Discovery extends ChangeNotifier {
  Discovery(this.id);
  final String id;
  final Map<String, Peer> _peers = {};
  BonsoirBroadcast? _broadcast;
  BonsoirDiscovery? _discovery;
  StreamSubscription<BonsoirDiscoveryEvent>? _events;

  List<Peer> get peers => _peers.values.toList()..sort((a, b) => a.name.compareTo(b.name));

  Future<void> start(String deviceName, int port) async {
    final interfaces = await NetworkInterface.list(type: InternetAddressType.IPv4);
    final ips = [for (final n in interfaces) for (final a in n.addresses) a.address];

    _broadcast = BonsoirBroadcast(
      service: BonsoirService(
        name: 'BeamDrop-$id',
        type: _type,
        port: port,
        attributes: {'id': id, 'name': deviceName, 'ips': ips.take(6).join(',')},
      ),
    );
    await _broadcast!.ready;
    await _broadcast!.start();

    final discovery = _discovery = BonsoirDiscovery(type: _type);
    await discovery.ready;
    _events = discovery.eventStream!.listen((event) {
      final service = event.service;
      if (service == null) return;
      switch (event.type) {
        case BonsoirDiscoveryEventType.discoveryServiceFound:
          service.resolve(discovery.serviceResolver);
        case BonsoirDiscoveryEventType.discoveryServiceResolved:
          final other = service.attributes['id'];
          if (other == null || other == id) return;
          final resolved = service as ResolvedBonsoirService;
          final hosts = [
            ...?service.attributes['ips']?.split(',').where((s) => s.isNotEmpty),
            if (resolved.host != null) resolved.host!,
          ];
          _peers[service.name] = Peer(service.attributes['name'] ?? 'Unknown', hosts, service.port);
          notifyListeners();
        case BonsoirDiscoveryEventType.discoveryServiceLost:
          _peers.remove(service.name);
          notifyListeners();
        default:
          break;
      }
    });
    await discovery.start();
  }

  Future<void> stop() async {
    await _events?.cancel();
    await _discovery?.stop();
    await _broadcast?.stop();
    _peers.clear();
    notifyListeners();
  }
}
