class GreenpacketD2Endpoints {
  static const Map<String, String> defaults = {
    'login': '/web/v1/user/login',
    'logout': '/web/v1/user/logout',
    'keepalive': '/web/v1/startup/usersstate',
    'device_info': '/web/v1/setting/deviceinfo',
    'product_info': '/web/v1/startup/productinfo',
    'wan_info': '/web/v1/dashboard/waninfo',
    'wan_status': '/web/v1/status/wanstatus',
    'wan_traffic': '/web/v1/setting/network/wan/gettraffic',
    'internet_info': '/web/v1/dashboard/internetinfo',
    'sim_info': '/web/v1/setting/network/pinmanagement/simcardinfo',
    'lte_signal': '/web/v1/engineermode/radio/radioparainfo',
    'radio_cells': '/web/v1/startup/radiocellsinfo',
    'devices': '/web/v1/setting/host/hostsinfo',
    'mac_filter': '/web/v1/setting/wlan/macfilter',
    'qos_limit': '/web/v1/setting/qos/config',
    'wifi_info': '/web/v1/dashboard/wirelessinfo',
    'wifi_config': '/web/v1/setting/wlan/wlanbasic',
    'mobile_data': '/web/v1/setting/network/ltesetting',
    'network_mode': '/web/v1/setting/network/wirelessnetworksetting/workmode',
    'band_lock': '/web/v1/setting/network/ltediscretebandsetting',
    'apn_config': '/web/v1/setting/network/apn/multi',
    'sms_info': '/web/v1/sms/inboxInfo',
    'sms_list': '/web/v1/sms/inbox?StartPos=0&ReadNum=25',
    'sms_action': '/web/v1/sms/send',
    'dns_config': '/web/v1/setting/network/lansetting',
    'dhcp_static': '/web/v1/setting/network/lansetting',
    'port_forward': '/web/v1/setting/firewall/portforwarding',
    'upnp': '/web/v1/setting/firewall/upnpsetting',
    'scheduled_reboot': '/web/v1/setting/system/maintenance/scheduledreboot/config',
    'reboot': '/web/v1/setting/system/maintenance/reboot',
  };

  /// Common probe paths across Greenpacket D2 / D2K / Y5 / H5 / OpenWrt / LTE CPE firmware builds.
  static const List<String> commonProbePaths = [
    '/',
    '/web/v1/startup/productinfo',
    '/web/v1/startup/webui/visibilityinfo',
    '/web/v1/user/login',
    '/web/v1/dashboard/waninfo',
    '/web/v1/setting/host/hostsinfo',
    '/web/v1/startup/radiocellsinfo',
    '/web/v1/setting/deviceinfo',
    '/web/v1/dashboard/wirelessinfo',
    '/ubus',
    '/cgi-bin/luci',
    '/cgi-bin/login.cgi',
    '/goform/goform_get_cmd_process',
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
