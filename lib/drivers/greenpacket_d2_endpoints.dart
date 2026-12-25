class GreenpacketD2Endpoints {
  static const Map<String, String> defaults = {
    'login': '/web/v1/user/login',
    'logout': '/web/v1/user/logout',
    'keepalive': '/web/v1/sms/inboxInfo',
    'device_info': '/web/v1/setting/deviceinfo',
    'product_info': '/web/v1/startup/productinfo',
    'wan_info': '/web/v1/dashboard/waninfo',
    'wan_status': '/web/v1/status/wanstatus',
    'wan_traffic': '/web/v1/setting/network/wan/gettraffic',
    'traffic_plan': '/web/v1/setting/network/wan/trafficdataconf',
    'clear_traffic': '/web/v1/setting/network/wan/cleartraffic',
    'internet_info': '/web/v1/dashboard/internetinfo',
    'wireless_info': '/web/v1/dashboard/wirelessinfo',
    'radio_ca': '/web/v1/dashboard/radio/cainfo',
    'sim_info': '/web/v1/setting/network/pinmanagement/simcardinfo',
    'lte_signal': '/web/v1/dashboard/internetinfo',
    'lte_engineer': '/web/v1/engineermode/radio/radioparainfo',
    'radio_cells': '/web/v1/startup/radiocellsinfo',
    'devices': '/web/v1/setting/host/hostsinfo',
    'wifi_lan_status': '/web/v1/status/wifiaplanstatus',
    'fw_mac_config': '/web/v1/setting/firewall/macblackwhileconfig',
    'mac_filter': '/web/v1/setting/firewall/macblackwhilefilter',
    'wifi_mac_filter': '/web/v1/setting/wifi/macfilterconfig',
    'qos_limit': '/web/v1/setting/qos/config',
    'wifi_info': '/web/v1/dashboard/wirelessinfo',
    'wifi_config': '/web/v1/setting/wifi/wlanapsetting',
    'wifi_security': '/web/v1/setting/wifi/wlanapsecurity',
    'wifi_para': '/web/v1/setting/wifi/wlanapsettingpara',
    'wifi_wps': '/web/v1/setting/wifi/wps',
    'mobile_data': '/web/v1/setting/network/ltesetting',
    'network_mode': '/web/v1/setting/network/wirelessnetworksetting/workmode',
    'preferred_modes': '/web/v1/setting/network/wirelessnetworksetting/preferredmode',
    'band_lock': '/web/v1/setting/network/ltediscretebandsetting',
    'apn_config': '/web/v1/setting/network/apn/multi',
    'apn_status': '/web/v1/setting/network/apn/multiapn/status',
    'sms_info': '/web/v1/sms/inboxInfo',
    'sms_list': '/web/v1/sms/inbox?StartPos=0&ReadNum=10',
    'sms_action': '/web/v1/sms/send',
    'dns_config': '/web/v1/setting/network/lan/lansetting/dns/configinfo',
    'lan_setting': '/web/v1/setting/network/lansetting',
    'dhcp_static': '/web/v1/setting/network/lansetting',
    'port_forward': '/web/v1/setting/firewall/portforwarding',
    'upnp': '/web/v1/setting/firewall/upnpsetting',
    'led_status': '/web/v1/setting/system/ledtimingstatus',
    'device_mgmt': '/web/v1/setting/system/devicemanagement/config',
    'scheduled_reboot': '/web/v1/setting/system/maintenance/scheduledreboot/config',
    'reboot': '/web/v1/setting/system/maintenance/reboot',
  };

  /// Verified probe paths across Vodafone Greenpacket D2-220G1 and similar CPE builds.
  static const List<String> commonProbePaths = [
    '/',
    '/web/v1/setting/deviceinfo',
    '/web/v1/dashboard/waninfo',
    '/web/v1/dashboard/internetinfo',
    '/web/v1/dashboard/wirelessinfo',
    '/web/v1/setting/network/wan/gettraffic',
    '/web/v1/setting/network/wan/trafficdataconf',
    '/web/v1/setting/host/hostsinfo',
    '/web/v1/status/wifiaplanstatus',
    '/web/v1/setting/wifi/wlanapsetting',
    '/web/v1/setting/wifi/wlanapsecurity',
    '/web/v1/setting/wifi/wps',
    '/web/v1/setting/firewall/macblackwhileconfig',
    '/web/v1/setting/firewall/macblackwhilefilter',
    '/web/v1/setting/firewall/upnpsetting',
    '/web/v1/setting/firewall/portforwarding',
    '/web/v1/setting/network/lan/lansetting/dns/configinfo',
    '/web/v1/setting/system/ledtimingstatus',
    '/web/v1/sms/inboxInfo',
    '/web/v1/sms/inbox?StartPos=0&ReadNum=10',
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
