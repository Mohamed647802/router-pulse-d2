import 'dart:math';

import '../core/utils/formatters.dart';
import '../models/connected_device.dart';
import '../models/lte_signal_info.dart';
import '../models/network_tools_models.dart';
import '../models/router_capabilities.dart';
import '../models/router_profile.dart';
import '../models/router_status.dart';
import '../models/sms_message.dart';
import '../models/wifi_config.dart';
import 'router_driver.dart';

/// Fully interactive stateful simulation of a Vodafone Greenpacket D2-220G1 router.
class DemoRouterDriver implements RouterDriver {
  @override
  final RouterProfile profile;

  final Random _rng = Random();
  bool _authenticated = false;
  DateTime _bootTime = DateTime.now().subtract(const Duration(days: 3, hours: 7, minutes: 42));

  // Simulated WAN traffic counters (~142.6 GB consumed in cycle so far)
  int _totalRxBytes = 126500000000;
  int _totalTxBytes = 16100000000;
  bool _mobileDataEnabled = true;
  String _primaryDns = '1.1.1.1';
  String _secondaryDns = '1.0.0.1';
  bool _upnpEnabled = false;
  bool _ledEnabled = true;
  bool _telnetEnabled = false;
  bool _telnetBridgeActive = false;
  bool _sshEnabled = false;
  int _sessionBytes = 128 * 1024 * 1024;

  @override
  bool get isTelnetBridgeActive => _telnetBridgeActive;

  LteSignalInfo _signal = const LteSignalInfo(
    rsrp: -83,
    rsrq: -9,
    sinr: 17.4,
    rssi: -61,
    cellId: '41892034',
    pci: '214',
    currentBand: 'B3 (1800 MHz)',
    earfcn: '1650',
    networkMode: '4G_ONLY',
    lockedBands: ['B3'],
    apnName: 'internet.vodafone.net',
    apnUsername: 'internet',
    apnProtocol: 'IPv4v6',
  );

  WifiConfig _wifi = const WifiConfig(
    ssid24: 'Vodafone_Home_4G',
    password24: 'VfHome#2026!',
    hidden24: false,
    enabled24: true,
    channel24: '6',
    securityMode: 'WPA2-PSK',
    maxClients: 32,
    wpsEnabled: true, // intentionally true in demo so Security Audit catches it!
    dualBandSupported: true,
    ssid5: 'Vodafone_Home_5G',
    password5: 'VfHome#2026!',
    hidden5: false,
    enabled5: true,
    channel5: '36',
    guestEnabled: false,
    guestSsid: 'Vodafone_Guest',
    guestPassword: 'Guest2026',
  );

  late List<ConnectedDevice> _devices;
  MacFilterMode _macFilterMode = MacFilterMode.blacklist;
  final Set<String> _blockedMacs = {'A4:83:E7:91:22:10'};
  final List<StaticDhcpLease> _staticLeases = [
    const StaticDhcpLease(
      mac: 'FC:F1:52:4A:88:11',
      ip: '192.168.1.50',
      label: 'PlayStation 5',
    ),
  ];
  final List<PortForwardRule> _portRules = [
    const PortForwardRule(
      id: 'pf_1',
      name: 'PS5 Remote Play',
      internalIp: '192.168.1.50',
      externalPort: 9295,
      internalPort: 9295,
      protocol: 'TCP/UDP',
    ),
  ];
  late List<SmsMessage> _smsInbox;
  final List<EndpointLogEntry> _logs = [];

  DemoRouterDriver({RouterProfile? profile})
      : profile = profile ??
            const RouterProfile(
              id: 'demo_d2',
              name: 'Vodafone D2-220G1 (Demo)',
              host: '192.168.1.1',
              username: 'admin',
              driverType: RouterDriverType.demo,
            ) {
    final now = DateTime.now();
    _devices = [
      ConnectedDevice(
        mac: 'BC:3D:85:14:9A:01',
        ip: '192.168.1.101',
        hostname: 'Galaxy-S24-Ultra',
        connectionType: 'Wi-Fi 5G',
        signalDbm: -48,
        isOnline: true,
        rxBytes: 34200000000,
        txBytes: 4100000000,
        currentSpeedMbps: 14.2,
        connectedSince: now.subtract(const Duration(hours: 6, minutes: 20)),
        isAdminDevice: true,
      ),
      ConnectedDevice(
        mac: 'F0:18:98:77:4C:22',
        ip: '192.168.1.102',
        hostname: 'iPhone-15-Pro',
        connectionType: 'Wi-Fi 5G',
        signalDbm: -55,
        isOnline: true,
        rxBytes: 28900000000,
        txBytes: 3200000000,
        currentSpeedMbps: 8.6,
        connectedSince: now.subtract(const Duration(hours: 4, minutes: 10)),
      ),
      ConnectedDevice(
        mac: 'A0:91:69:33:E1:80',
        ip: '192.168.1.104',
        hostname: 'LG-SmartTV-4K',
        connectionType: 'Wi-Fi 5G',
        signalDbm: -59,
        isOnline: true,
        rxBytes: 42500000000,
        txBytes: 1100000000,
        currentSpeedMbps: 18.4,
        downloadLimitMbps: 20.0,
        connectedSince: now.subtract(const Duration(hours: 2, minutes: 45)),
      ),
      ConnectedDevice(
        mac: 'FC:F1:52:4A:88:11',
        ip: '192.168.1.50',
        hostname: 'PlayStation-5',
        connectionType: 'LAN',
        signalDbm: -30,
        isOnline: true,
        rxBytes: 18400000000,
        txBytes: 2400000000,
        currentSpeedMbps: 6.1,
        connectedSince: now.subtract(const Duration(hours: 1, minutes: 15)),
      ),
      ConnectedDevice(
        mac: '64:CC:2E:88:12:45',
        ip: '192.168.1.108',
        hostname: 'Redmi-Note-13',
        connectionType: 'Wi-Fi 2.4G',
        signalDbm: -67,
        isOnline: true,
        rxBytes: 11200000000,
        txBytes: 1900000000,
        currentSpeedMbps: 3.4,
        downloadLimitMbps: 5.0,
        connectedSince: now.subtract(const Duration(minutes: 55)),
      ),
      ConnectedDevice(
        mac: 'D2:4F:11:AB:90:3C', // Randomized MAC!
        ip: '192.168.1.112',
        hostname: 'android-9b4e11',
        connectionType: 'Wi-Fi 2.4G',
        signalDbm: -74,
        isOnline: true,
        rxBytes: 3100000000,
        txBytes: 420000000,
        currentSpeedMbps: 1.9,
        connectedSince: now.subtract(const Duration(minutes: 14)),
      ),
      ConnectedDevice(
        mac: 'A4:83:E7:91:22:10',
        ip: '192.168.1.119',
        hostname: 'Unknown-iPad',
        connectionType: 'Wi-Fi 2.4G',
        signalDbm: -79,
        isOnline: false,
        isBlocked: true,
        rxBytes: 850000000,
        txBytes: 120000000,
        currentSpeedMbps: 0,
      ),
    ];

    _smsInbox = [
      SmsMessage(
        id: 'sms_1',
        sender: 'Vodafone',
        body:
            'عميلنا العزيز، تم استهلاك 50% من باقة Home Wireless Plus (300 GB). لمتابعة الاستهلاك وتجديد الباقة استخدم تطبيق أنا فودافون أو اطلب #2000*.',
        timestamp: now.subtract(const Duration(hours: 5)),
        isUnread: true,
      ),
      SmsMessage(
        id: 'sms_2',
        sender: 'Vodafone',
        body:
            'تم تجديد باقة Home Wireless 300GB بنجاح! استمتع بسرعة 4G+ حتى 100 ميجابت/ثانية طوال الشهر.',
        timestamp: now.subtract(const Duration(days: 12)),
        isUnread: false,
      ),
      SmsMessage(
        id: 'sms_3',
        sender: 'VF-Promo',
        body: 'احصل على 50 جيجا إضافية صالحة لمدة 30 يوم بـ 100 جنيه فقط!',
        timestamp: now.subtract(const Duration(days: 18)),
        isUnread: false,
      ),
    ];
  }

  void _log(String method, String path, String snippet) {
    _logs.insert(
      0,
      EndpointLogEntry(
        timestamp: DateTime.now(),
        method: method,
        path: path,
        statusCode: 200,
        durationMs: 18 + _rng.nextInt(35),
        success: true,
        snippet: '[DEMO] $snippet',
      ),
    );
    if (_logs.length > 80) _logs.removeLast();
  }

  @override
  bool get isDemo => true;

  @override
  bool get isAuthenticated => _authenticated;

  @override
  RouterCapabilities get capabilities => RouterCapabilities.fullDemo;

  @override
  List<EndpointLogEntry> get inspectorLogs => List.unmodifiable(_logs);

  @override
  Future<DriverActionResult> login({
    required String username,
    required String password,
    String? telnetPassword,
    bool forceLogin = false,
  }) async {
    await Future<void>.delayed(const Duration(milliseconds: 350));
    _authenticated = true;
    _log('POST', '/web/v1/user/login', '{"code":200,"data":{"Authorization":"demo-token"}}');
    return DriverActionResult.ok(
      'تم تشغيل الوضع التجريبي لراوتر Vodafone D2-220G1',
      'Demo mode active for Vodafone D2-220G1',
    );
  }

  @override
  Future<void> logout() async {
    _authenticated = false;
  }

  @override
  Future<bool> keepSessionAlive() async => _authenticated;

  @override
  Future<RouterStatus> fetchStatus({bool lightweight = false}) async {
    // Increment traffic realistically on each poll
    final rxSpeed = _mobileDataEnabled ? (22.0 + _rng.nextDouble() * 34.0) : 0.0;
    final txSpeed = _mobileDataEnabled ? (5.0 + _rng.nextDouble() * 11.0) : 0.0;
    final rxDelta = (rxSpeed * 125000).round();
    final txDelta = (txSpeed * 125000).round();
    _totalRxBytes += rxDelta;
    _totalTxBytes += txDelta;
    _sessionBytes += rxDelta + txDelta;

    _log('GET', '/cgi-bin/status.cgi', 'rx=${rxSpeed.toStringAsFixed(1)}Mbps tx=${txSpeed.toStringAsFixed(1)}Mbps');

    return RouterStatus(
      isOnline: _mobileDataEnabled,
      modelName: 'Vodafone Greenpacket D2-220G1',
      firmwareVersion: 'VF_EG_D2-220G1_V2.4.18',
      serialNumber: 'GP220G1EG849201',
      wanIp: _mobileDataEnabled ? '197.52.148.94' : '—',
      gatewayIp: profile.host,
      uptime: DateTime.now().difference(_bootTime),
      rxSpeedMbps: rxSpeed,
      txSpeedMbps: txSpeed,
      totalRxBytes: _totalRxBytes,
      totalTxBytes: _totalTxBytes,
      operatorName: 'Vodafone EG',
      networkType: _signal.networkMode == '3G_ONLY' ? '3G HSPA+' : '4G+ LTE-A',
      simStatus: 'Ready',
      imei: '864921054829104',
      mobileDataEnabled: _mobileDataEnabled,
      connectedDevicesCount: _devices.where((d) => d.isOnline && !d.isBlocked).length,
      unreadSmsCount: _smsInbox.where((s) => s.isUnread).length,
      primaryDns: _primaryDns,
      secondaryDns: _secondaryDns,
      upnpEnabled: _upnpEnabled,
      sessionBytes: _sessionBytes,
    );
  }

  @override
  Future<LteSignalInfo> fetchLteSignal({bool lightweight = false}) async {
    final jitterRsrp = (_signal.rsrp + (_rng.nextInt(5) - 2)).clamp(-115, -65);
    final jitterSinr = (_signal.sinr + (_rng.nextDouble() * 2.4 - 1.2)).clamp(-2.0, 28.0);
    final jitterRsrq = (_signal.rsrq + (_rng.nextInt(3) - 1)).clamp(-18, -5);
    _signal = _signal.copyWith(
      rsrp: jitterRsrp,
      sinr: double.parse(jitterSinr.toStringAsFixed(1)),
      rsrq: jitterRsrq,
      rssi: (jitterRsrp + 22).clamp(-95, -45),
    );
    return _signal;
  }

  @override
  Future<List<ConnectedDevice>> fetchConnectedDevices({bool lightweight = false}) async {
    _devices = _devices.map((d) {
      if (!d.isOnline || d.isBlocked || !_mobileDataEnabled) {
        return d.copyWith(currentSpeedMbps: 0);
      }
      final maxSpd = d.downloadLimitMbps ?? 25.0;
      final spd = (0.4 + _rng.nextDouble() * (maxSpd * 0.7)).clamp(0.2, maxSpd);
      final deltaRx = (spd * 40000).round();
      final deltaTx = (spd * 12000).round();
      return d.copyWith(
        currentSpeedMbps: double.parse(spd.toStringAsFixed(1)),
        rxBytes: (d.rxBytes ?? 0) + deltaRx,
        txBytes: (d.txBytes ?? 0) + deltaTx,
      );
    }).toList();
    return List.unmodifiable(_devices);
  }

  @override
  Future<List<String>> fetchBlockedMacs() async =>
      _macFilterMode == MacFilterMode.blacklist ? _blockedMacs.toList() : const [];

  @override
  Future<MacFilterState> fetchMacFilterState() async => MacFilterState(
        mode: _macFilterMode,
        macs: _blockedMacs.toList(),
        rawModeValue: _macFilterMode.name,
        source: 'firewall',
      );

  @override
  Future<DriverActionResult> applyMacFilter({
    required MacFilterMode mode,
    required List<String> macs,
    Map<String, String> macLabels = const {},
  }) async {
    final clean = <String>[];
    final seen = <String>{};
    for (final raw in macs) {
      final norm = Formatters.normalizeMac(raw);
      if (norm.isNotEmpty && seen.add(norm)) {
        clean.add(norm);
      }
    }
    _macFilterMode = mode;
    _blockedMacs
      ..clear()
      ..addAll(clean);

    _devices = _devices.map((d) {
      final inList = _blockedMacs.contains(d.normalizedMac);
      final blocked = switch (mode) {
        MacFilterMode.disabled => false,
        MacFilterMode.blacklist => inList,
        MacFilterMode.whitelist => !inList,
      };
      if (blocked) {
        return d.copyWith(isBlocked: true, isOnline: false, currentSpeedMbps: 0);
      }
      return d.copyWith(isBlocked: false, isOnline: true);
    }).toList();

    _log(
      'POST',
      '/web/v1/setting/firewall/macblackwhileconfig',
      'mode=${mode.name} macs=${clean.length}',
    );
    final labelAr = switch (mode) {
      MacFilterMode.disabled => 'تم إيقاف فلتر MAC (الكل مسموح)',
      MacFilterMode.blacklist => 'تم تطبيق القائمة السوداء (${clean.length} جهاز)',
      MacFilterMode.whitelist => 'تم تطبيق القائمة البيضاء (${clean.length} جهاز مسموح)',
    };
    final labelEn = switch (mode) {
      MacFilterMode.disabled => 'MAC filter disabled (all devices allowed)',
      MacFilterMode.blacklist => 'Blacklist applied (${clean.length} device(s))',
      MacFilterMode.whitelist => 'Whitelist applied (${clean.length} allowed device(s))',
    };
    return DriverActionResult.ok(labelAr, labelEn);
  }

  @override
  Future<DriverActionResult> blockDevice(String mac, {String? deviceName}) async {
    final clean = Formatters.normalizeMac(mac);
    if (_macFilterMode == MacFilterMode.whitelist) {
      final next = _blockedMacs.where((m) => m != clean).toList();
      await applyMacFilter(mode: MacFilterMode.whitelist, macs: next);
    } else {
      final next = {..._blockedMacs, clean}.toList();
      await applyMacFilter(mode: MacFilterMode.blacklist, macs: next);
    }
    _log('POST', '/cgi-bin/mac_filter.cgi', 'Blocked $clean');
    return DriverActionResult.ok(
      'تم حظر الجهاز ($clean) وتحديث فلتر MAC',
      'Device ($clean) blocked and MAC filter updated',
    );
  }

  @override
  Future<DriverActionResult> unblockDevice(String mac) async {
    final clean = Formatters.normalizeMac(mac);
    if (_macFilterMode == MacFilterMode.whitelist) {
      final next = {..._blockedMacs, clean}.toList();
      await applyMacFilter(mode: MacFilterMode.whitelist, macs: next);
    } else {
      final next = _blockedMacs.where((m) => m != clean).toList();
      final nextMode = _macFilterMode == MacFilterMode.disabled
          ? MacFilterMode.disabled
          : MacFilterMode.blacklist;
      await applyMacFilter(mode: nextMode, macs: next);
    }
    _log('POST', '/cgi-bin/mac_filter.cgi', 'Unblocked $clean');
    return DriverActionResult.ok(
      'تم فك حظر الجهاز ($clean)',
      'Device ($clean) unblocked',
    );
  }

  @override
  Future<DriverActionResult> setDeviceSpeedLimit({
    required String mac,
    required String ip,
    double? downloadMbps,
    double? uploadMbps,
  }) async {
    final clean = Formatters.normalizeMac(mac);
    _devices = _devices.map((d) {
      if (d.normalizedMac == clean) {
        return d.copyWith(
          downloadLimitMbps: downloadMbps,
          clearDownloadLimit: downloadMbps == null,
          uploadLimitMbps: uploadMbps,
          clearUploadLimit: uploadMbps == null,
        );
      }
      return d;
    }).toList();
    _log(
      'POST',
      '/cgi-bin/qos.cgi',
      'mac=$clean down=${downloadMbps ?? "unlimited"}Mbps',
    );
    return DriverActionResult.ok(
      downloadMbps == null
          ? 'تم إلغاء تحديد السرعة (سرعة مفتوحة)'
          : 'تم تحديد سرعة الجهاز إلى ${downloadMbps.toStringAsFixed(1)} Mbps',
      downloadMbps == null
          ? 'Speed limit removed (Unlimited)'
          : 'Device speed limited to ${downloadMbps.toStringAsFixed(1)} Mbps',
    );
  }

  @override
  Future<WifiConfig> fetchWifiConfig() async => _wifi;

  @override
  Future<DriverActionResult> updateWifiConfig(WifiConfig config) async {
    _wifi = config;
    _log('POST', '/cgi-bin/wifi_config.cgi', 'ssid=${config.ssid24} wps=${config.wpsEnabled}');
    return DriverActionResult.ok(
      'تم حفظ وتطبيق إعدادات الواي فاي بنجاح',
      'Wi-Fi configuration applied successfully',
    );
  }

  @override
  Future<DriverActionResult> setMobileDataEnabled(bool enabled) async {
    _mobileDataEnabled = enabled;
    _log('POST', '/cgi-bin/wan_lte.cgi', 'mobile_data=${enabled ? 1 : 0}');
    return DriverActionResult.ok(
      enabled ? 'تم تشغيل بيانات الشريحة 4G' : 'تم إيقاف بيانات الشريحة 4G',
      enabled ? '4G mobile data enabled' : '4G mobile data disabled',
    );
  }

  @override
  Future<DriverActionResult> setNetworkMode(String mode) async {
    _signal = _signal.copyWith(networkMode: mode);
    _log('POST', '/cgi-bin/lte_mode.cgi', 'mode=$mode');
    return DriverActionResult.ok(
      'تم تثبيت وضع الشبكة على $mode',
      'Network mode updated to $mode',
    );
  }

  @override
  Future<DriverActionResult> setLteBandLock(List<String> bands) async {
    final activeBand = bands.isEmpty ? 'B3 (1800 MHz) [Auto]' : '${bands.first} (Locked)';
    _signal = _signal.copyWith(lockedBands: bands, currentBand: activeBand);
    _log('POST', '/cgi-bin/lte_band.cgi', 'bands=${bands.join(",")}');
    return DriverActionResult.ok(
      bands.isEmpty
          ? 'تم إعادة الترددات إلى الوضع التلقائي'
          : 'تم تثبيت ترددات LTE: ${bands.join(', ')}',
      bands.isEmpty
          ? 'LTE bands reset to Auto'
          : 'Locked LTE bands: ${bands.join(', ')}',
    );
  }

  @override
  Future<DriverActionResult> updateApn({
    required String apnName,
    required String username,
    required String protocol,
  }) async {
    _signal = _signal.copyWith(
      apnName: apnName,
      apnUsername: username,
      apnProtocol: protocol,
    );
    _log('POST', '/cgi-bin/apn.cgi', 'apn=$apnName proto=$protocol');
    return DriverActionResult.ok('تم تحديث إعدادات APN', 'APN settings saved');
  }

  @override
  Future<List<SmsMessage>> fetchSmsInbox() async => List.unmodifiable(_smsInbox);

  @override
  Future<DriverActionResult> deleteSms(String id) async {
    _smsInbox = _smsInbox.where((s) => s.id != id).toList();
    return DriverActionResult.ok('تم حذف الرسالة', 'SMS deleted');
  }

  @override
  Future<DriverActionResult> sendSms(String to, String body) async {
    _smsInbox = [
      SmsMessage(
        id: 'sms_${DateTime.now().millisecondsSinceEpoch}',
        sender: 'To: $to',
        body: body,
        timestamp: DateTime.now(),
        isUnread: false,
      ),
      ..._smsInbox,
    ];
    return DriverActionResult.ok('تم إرسال الرسالة بنجاح', 'SMS sent successfully');
  }

  @override
  Future<DriverActionResult> updateDns(String primary, String secondary) async {
    _primaryDns = primary;
    _secondaryDns = secondary;
    _log('POST', '/cgi-bin/dns.cgi', 'dns1=$primary dns2=$secondary');
    return DriverActionResult.ok(
      'تم تطبيق DNS ($primary / $secondary) بنجاح',
      'DNS updated to $primary / $secondary',
    );
  }

  @override
  Future<List<StaticDhcpLease>> fetchStaticDhcpLeases() async =>
      List.unmodifiable(_staticLeases);

  @override
  Future<DriverActionResult> saveStaticDhcpLease(StaticDhcpLease lease) async {
    _staticLeases.removeWhere((e) => e.mac == lease.mac);
    _staticLeases.add(lease);
    return DriverActionResult.ok('تم تثبيت الـ IP بنجاح', 'Static IP lease saved');
  }

  @override
  Future<DriverActionResult> deleteStaticDhcpLease(String mac) async {
    _staticLeases.removeWhere((e) => e.mac == mac);
    return DriverActionResult.ok('تم حذف التثبيت', 'Static lease deleted');
  }

  @override
  Future<List<PortForwardRule>> fetchPortForwardRules() async =>
      List.unmodifiable(_portRules);

  @override
  Future<DriverActionResult> savePortForwardRule(PortForwardRule rule) async {
    _portRules.removeWhere((e) => e.id == rule.id);
    _portRules.add(rule);
    return DriverActionResult.ok('تم حفظ قاعدة فتح المنفذ', 'Port forwarding rule saved');
  }

  @override
  Future<DriverActionResult> deletePortForwardRule(String id) async {
    _portRules.removeWhere((e) => e.id == id);
    return DriverActionResult.ok('تم حذف القاعدة', 'Rule deleted');
  }

  @override
  Future<DriverActionResult> setUpnpEnabled(bool enabled) async {
    _upnpEnabled = enabled;
    return DriverActionResult.ok(
      enabled ? 'تم تفعيل UPnP' : 'تم إيقاف UPnP',
      enabled ? 'UPnP enabled' : 'UPnP disabled',
    );
  }

  @override
  Future<DriverActionResult> rebootRouter() async {
    _bootTime = DateTime.now();
    _log('POST', '/web/v1/setting/system/maintenance/reboot', '{"code":200}');
    return DriverActionResult.ok(
      'تم إرسال أمر إعادة تشغيل الراوتر (محاكاة: عاد للعمل)',
      'Router reboot initiated (Demo: back online)',
    );
  }

  @override
  Future<bool?> fetchRouterLedEnabled() async => _ledEnabled;

  @override
  Future<DriverActionResult> setRouterLedEnabled(bool enabled) async {
    _ledEnabled = enabled;
    _log('POST', '/web/v1/setting/system/ledtimingstatus', '{"LedEnable":${enabled ? 1 : 0}}');
    return DriverActionResult.ok(
      enabled ? 'تم تشغيل لمبات الراوتر' : 'تم إطفاء لمبات الراوتر',
      enabled ? 'Router LEDs turned on' : 'Router LEDs turned off',
    );
  }

  @override
  Future<DriverActionResult> clearTrafficStats() async {
    _totalRxBytes = 0;
    _totalTxBytes = 0;
    _log('DELETE', '/web/v1/setting/network/wan/cleartraffic', '{"code":200}');
    return DriverActionResult.ok(
      'تم تصفير عداد استهلاك الراوتر بنجاح',
      'Router traffic counters reset',
    );
  }

  @override
  Future<DriverActionResult> syncRouterQuotaPlan({
    required double totalGb,
    required int clearDay,
  }) async {
    _log(
      'POST',
      '/web/v1/setting/network/wan/trafficdataconf',
      '{"DataPlan":$totalGb,"ClearDate":$clearDay}',
    );
    return DriverActionResult.ok(
      'تمت مزامنة الباقة مع الراوتر',
      'Quota plan synced with router',
    );
  }

  @override
  Future<DriverActionResult> syncScheduledReboot({required bool enabled}) async {
    _log(
      'POST',
      '/web/v1/setting/system/maintenance/scheduledreboot/config',
      '{"Status":${enabled ? 1 : 0}}',
    );
    return DriverActionResult.ok(
      'تم حفظ جدولة إعادة التشغيل',
      'Scheduled reboot updated',
    );
  }

  @override
  Future<bool?> fetchRouterTelnetEnabled() async => _telnetEnabled;

  @override
  Future<DriverActionResult> setRouterTelnetEnabled(bool enabled) async {
    _telnetEnabled = enabled;
    _telnetBridgeActive = enabled;
    _log(
      'POST',
      '/web/v1/setting/system/devicemanagement/config',
      '{"TelnetServiceEnable":"${enabled ? 'Enable' : 'Disable'}"}',
    );
    return DriverActionResult.ok(
      enabled
          ? 'تم تفعيل خدمة Telnet المخفية في الراوتر (محاكاة LAN فقط)'
          : 'تم إيقاف خدمة Telnet في الراوتر',
      enabled
          ? 'Hidden router Telnet service enabled (Demo LAN-only)'
          : 'Router Telnet service disabled',
    );
  }

  @override
  Future<bool?> fetchRouterSshEnabled() async => _sshEnabled;

  @override
  Future<DriverActionResult> setRouterSshEnabled(bool enabled) async {
    _sshEnabled = enabled;
    _log(
      'POST',
      '/web/v1/setting/system/devicemanagement/config',
      '{"SSHServiceEnable":"${enabled ? 'Enable' : 'Disable'}"}',
    );
    return DriverActionResult.ok(
      enabled
          ? 'تم تفعيل خدمة SSH المحلية (محاكاة LAN منفذ 22)'
          : 'تم إيقاف خدمة SSH في الراوتر',
      enabled
          ? 'LAN SSH service enabled (Demo port 22)'
          : 'Router SSH service disabled',
    );
  }

  @override
  Future<DriverActionResult> activateTelnetBridge({
    required bool enabled,
    int port = 23,
    String username = 'root',
    String? password,
  }) async {
    if (!enabled) {
      _telnetBridgeActive = false;
      return DriverActionResult.ok(
        'تم إيقاف جسر Telnet في التطبيق',
        'Telnet bridge disabled in app',
      );
    }
    if (!_telnetEnabled) {
      return DriverActionResult.fail(
        'فعّل خدمة Telnet في الراوتر أولاً',
        'Enable Router Telnet Service first',
      );
    }
    _telnetBridgeActive = true;
    return DriverActionResult.ok(
      'تم اتصال جسر Telnet بنجاح (${profile.host}:$port)',
      'Telnet bridge connected (${profile.host}:$port)',
    );
  }

  @override
  void setLearnedMacSchemas(List<Map<String, dynamic>> schemas) {}

  @override
  Future<List<EndpointLogEntry>> probeRouterEndpoints() async {
    final samples = [
      ('/cgi-bin/login.cgi', 200, '{"status":"ready","model":"D2-220G1"}'),
      ('/cgi-bin/status.cgi', 200, '{"wan_status":"connected","operator":"Vodafone EG"}'),
      ('/cgi-bin/lte_status.cgi', 200, '{"rsrp":-83,"rsrq":-9,"sinr":17.4,"band":"B3"}'),
      ('/cgi-bin/dhcp_clients.cgi', 200, '{"devices":[...]}'),
      ('/cgi-bin/mac_filter.cgi', 200, '{"mode":"blacklist","items":1}'),
      ('/cgi-bin/qos.cgi', 200, '{"qos_enabled":true}'),
      ('/cgi-bin/wifi_config.cgi', 200, '{"ssid_24g":"Vodafone_Home_4G"}'),
      ('/cgi-bin/sms_list.cgi', 200, '{"unread":1,"total":3}'),
    ];
    final list = samples
        .map(
          (s) => EndpointLogEntry(
            timestamp: DateTime.now(),
            method: 'PROBE',
            path: s.$1,
            statusCode: s.$2,
            durationMs: 12 + _rng.nextInt(25),
            success: true,
            snippet: '[DEMO] ${s.$3}',
          ),
        )
        .toList();
    _logs.insertAll(0, list);
    return list;
  }
}
