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
        gatewayIp: '192.168.0.1',
        deviceIp: null,
        wifiSsid: null,
      );
    }
    try {
      String? gw;
      String? ip;
      String? rawSsid;
      String? bssid;

      try {
        gw = await _info.getWifiGatewayIP().timeout(const Duration(seconds: 2));
      } catch (_) {}
      try {
        ip = await _info.getWifiIP().timeout(const Duration(seconds: 2));
      } catch (_) {}
      try {
        rawSsid = await _info.getWifiName().timeout(const Duration(seconds: 2));
      } catch (_) {}
      try {
        bssid = await _info.getWifiBSSID().timeout(const Duration(seconds: 2));
      } catch (_) {}

      final cleanSsid = rawSsid?.replaceAll('"', '');
      final validGw =
          (gw != null && gw.isNotEmpty && gw != '0.0.0.0') ? gw : '192.168.0.1';
      final validIp = (ip != null && ip.isNotEmpty && ip != '0.0.0.0') ? ip : null;
      return LocalNetworkInfo(
        gatewayIp: validGw,
        deviceIp: validIp,
        wifiSsid: (cleanSsid != null &&
                cleanSsid.isNotEmpty &&
                cleanSsid != '<unknown ssid>')
            ? cleanSsid
            : null,
        wifiBssid: bssid,
      );
    } catch (_) {
      return const LocalNetworkInfo(gatewayIp: '192.168.0.1');
    }
  }
}
