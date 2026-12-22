class GreenpacketD2Endpoints {
  static const Map<String, String> defaults = {
    'login': '/cgi-bin/login.cgi',
    'logout': '/cgi-bin/logout.cgi',
    'keepalive': '/cgi-bin/session.cgi',
    'status': '/cgi-bin/status.cgi',
    'lte_signal': '/cgi-bin/lte_status.cgi',
    'devices': '/cgi-bin/dhcp_clients.cgi',
    'mac_filter': '/cgi-bin/mac_filter.cgi',
    'qos_limit': '/cgi-bin/qos.cgi',
    'wifi_config': '/cgi-bin/wifi_config.cgi',
    'mobile_data': '/cgi-bin/wan_lte.cgi',
    'network_mode': '/cgi-bin/lte_mode.cgi',
    'band_lock': '/cgi-bin/lte_band.cgi',
    'apn_config': '/cgi-bin/apn.cgi',
    'sms_list': '/cgi-bin/sms_list.cgi',
    'sms_action': '/cgi-bin/sms_action.cgi',
    'dns_config': '/cgi-bin/dns.cgi',
    'dhcp_static': '/cgi-bin/dhcp_static.cgi',
    'port_forward': '/cgi-bin/port_forward.cgi',
    'upnp': '/cgi-bin/upnp.cgi',
    'reboot': '/cgi-bin/reboot.cgi',
  };

  /// Common probe paths across Greenpacket D2 / D2K / LTE CPE firmware builds.
  static const List<String> commonProbePaths = [
    '/',
    '/index.html',
    '/login.html',
    '/cgi-bin/login.cgi',
    '/cgi-bin/status.cgi',
    '/cgi-bin/lte_status.cgi',
    '/cgi-bin/dhcp_clients.cgi',
    '/cgi-bin/wifi_config.cgi',
    '/cgi-bin/mac_filter.cgi',
    '/cgi-bin/qos.cgi',
    '/cgi-bin/sms_list.cgi',
    '/cgi-bin/sysinfo.cgi',
    '/cgi-bin/luci',
    '/api/status',
    '/api/system/status',
    '/action/login',
    '/goform/goform_get_cmd_process?cmd=network_type',
  ];

  final Map<String, String> _resolved;

  GreenpacketD2Endpoints({Map<String, String>? overrides})
      : _resolved = {
          ...defaults,
          ...?overrides,
        };

  String operator [](String key) => _resolved[key] ?? defaults[key] ?? '/';

  Map<String, String> get all => Map.unmodifiable(_resolved);
}
