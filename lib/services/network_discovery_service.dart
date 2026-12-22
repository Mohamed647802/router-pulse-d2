import 'package:flutter/foundation.dart';
import 'package:network_info_plus/network_info_plus.dart';

class LocalNetworkInfo {
  final String? gatewayIp;
  final String? deviceIp;
  final String? wifiSsid;
  final String? wifiBssid;

  const LocalNetworkInfo({
    this.gatewayIp,
    this.deviceIp,
    this.wifiSsid,
    this.wifiBssid,
  });
}

class NetworkDiscoveryService {
  final NetworkInfo _info = NetworkInfo();

  Future<LocalNetworkInfo> detectLocalNetwork() async {
    if (kIsWeb) {
      return const LocalNetworkInfo(
        gatewayIp: '192.168.1.1',
        deviceIp: null,
        wifiSsid: null,
      );
    }
    try {
      final gw = await _info.getWifiGatewayIP();
      final ip = await _info.getWifiIP();
      final rawSsid = await _info.getWifiName();
      final bssid = await _info.getWifiBSSID();
      final cleanSsid = rawSsid?.replaceAll('"', '');
      return LocalNetworkInfo(
        gatewayIp: (gw != null && gw.isNotEmpty) ? gw : '192.168.1.1',
        deviceIp: ip,
        wifiSsid: (cleanSsid != null && cleanSsid != '<unknown ssid>')
            ? cleanSsid
            : null,
        wifiBssid: bssid,
      );
    } catch (_) {
      return const LocalNetworkInfo(gatewayIp: '192.168.1.1');
    }
  }
}
