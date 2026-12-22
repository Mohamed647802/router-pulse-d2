import 'dart:convert';
import 'package:crypto/crypto.dart';
import 'package:dio/dio.dart';

import '../core/utils/dio_http_config.dart';
import '../core/utils/formatters.dart';
import '../models/connected_device.dart';
import '../models/lte_signal_info.dart';
import '../models/network_tools_models.dart';
import '../models/router_capabilities.dart';
import '../models/router_profile.dart';
import '../models/router_status.dart';
import '../models/sms_message.dart';
import '../models/wifi_config.dart';
import 'greenpacket_d2_endpoints.dart';
import 'router_driver.dart';
import 'telnet_router_helper.dart';

/// Real HTTP/HTTPS + Optional Telnet Driver for Vodafone Greenpacket D2-220G1.
/// Supports customizable endpoint overrides via Endpoint Inspector to adapt cleanly
/// to any Vodafone / Greenpacket firmware build without recompiling.
class GreenpacketD2Driver implements RouterDriver {
  @override
  final RouterProfile profile;

  final GreenpacketD2Endpoints endpoints;
  late final Dio _dio;

  String? _sessionCookie;
  String? _csrfToken;
  String? _lastUsername;
  String? _lastPassword;
  String? _telnetPassword;
  bool _authenticated = false;
  bool _telnetAvailable = false;

  RouterCapabilities _capabilities = const RouterCapabilities(
    macFiltering: FeatureSupport.native,
    perDeviceSpeedLimit: FeatureSupport.unsupported,
    perDeviceTraffic: FeatureSupport.unsupported,
    lteBandLock: FeatureSupport.viaTelnet,
    smsInbox: FeatureSupport.native,
    guestWifi: FeatureSupport.native,
    dualBandWifi: FeatureSupport.native,
    dnsSettings: FeatureSupport.native,
    portForwarding: FeatureSupport.native,
    staticDhcp: FeatureSupport.native,
    parentalSchedule: FeatureSupport.native,
    notes: 'Probed dynamically from D2-220G1 firmware & optional Telnet bridge.',
  );

  final List<EndpointLogEntry> _logs = [];

  GreenpacketD2Driver({
    required this.profile,
    Map<String, String>? endpointOverrides,
  }) : endpoints = GreenpacketD2Endpoints(overrides: endpointOverrides) {
    _dio = Dio(
      BaseOptions(
        baseUrl: profile.baseUrl,
        connectTimeout: const Duration(seconds: 7),
        receiveTimeout: const Duration(seconds: 8),
        followRedirects: true,
        validateStatus: (status) => status != null && status < 500,
        headers: {
          'Accept': 'application/json, text/plain, */*',
          'X-Requested-With': 'XMLHttpRequest',
        },
      ),
    );
    configureLocalRouterDio(_dio, allowSelfSignedCert: true);
  }

  @override
  bool get isDemo => false;

  @override
  bool get isAuthenticated => _authenticated;

  @override
  RouterCapabilities get capabilities => _capabilities;

  @override
  List<EndpointLogEntry> get inspectorLogs => List.unmodifiable(_logs);

  void _recordLog({
    required String method,
    required String path,
    int? statusCode,
    required int durationMs,
    required bool success,
    required String snippet,
  }) {
    _logs.insert(
      0,
      EndpointLogEntry(
        timestamp: DateTime.now(),
        method: method,
        path: path,
        statusCode: statusCode,
        durationMs: durationMs,
        success: success,
        snippet: snippet.length > 220 ? '${snippet.substring(0, 220)}...' : snippet,
      ),
    );
    if (_logs.length > 100) {
      _logs.removeLast();
    }
  }

  Map<String, dynamic> _authHeaders() => {
        'Cookie': ?_sessionCookie,
        'X-CSRF-Token': ?_csrfToken,
        'Referer': '${profile.baseUrl}/',
      };

  void _captureSessionHeaders(Response<dynamic> res) {
    final setCookies = res.headers['set-cookie'];
    if (setCookies != null && setCookies.isNotEmpty) {
      _sessionCookie = setCookies
          .map((c) => c.split(';').first.trim())
          .where((c) => c.isNotEmpty)
          .join('; ');
    }
    final tokenHeader = res.headers.value('x-csrf-token') ??
        res.headers.value('__requestverificationtoken');
    if (tokenHeader != null && tokenHeader.isNotEmpty) {
      _csrfToken = tokenHeader;
    }
  }

  Future<Response<dynamic>> _request(
    String method,
    String path, {
    Object? data,
    Map<String, dynamic>? queryParameters,
    bool retryOnAuthFailure = true,
  }) async {
    final sw = Stopwatch()..start();
    try {
      final response = await _dio.request<dynamic>(
        path,
        data: data,
        queryParameters: queryParameters,
        options: Options(method: method, headers: _authHeaders()),
      );
      sw.stop();
      _captureSessionHeaders(response);
      final bodyStr = response.data?.toString() ?? '';
      final ok = (response.statusCode ?? 0) >= 200 &&
          (response.statusCode ?? 0) < 400;
      _recordLog(
        method: method,
        path: path,
        statusCode: response.statusCode,
        durationMs: sw.elapsedMilliseconds,
        success: ok,
        snippet: bodyStr,
      );

      // Automatic session re-login if router expired the session
      if (retryOnAuthFailure &&
          (response.statusCode == 401 || response.statusCode == 403) &&
          _lastUsername != null &&
          _lastPassword != null) {
        final relogin = await login(
          username: _lastUsername!,
          password: _lastPassword!,
          telnetPassword: _telnetPassword,
        );
        if (relogin.success) {
          return await _request(
            method,
            path,
            data: data,
            queryParameters: queryParameters,
            retryOnAuthFailure: false,
          );
        }
      }
      return response;
    } catch (e) {
      sw.stop();
      _recordLog(
        method: method,
        path: path,
        statusCode: null,
        durationMs: sw.elapsedMilliseconds,
        success: false,
        snippet: e.toString(),
      );
      rethrow;
    }
  }

  Map<String, dynamic> _parseMap(dynamic raw) {
    if (raw is Map<String, dynamic>) return raw;
    if (raw is Map) {
      return raw.map((k, v) => MapEntry(k.toString(), v));
    }
    if (raw is String) {
      final trimmed = raw.trim();
      if (trimmed.startsWith('{') || trimmed.startsWith('[')) {
        try {
          final decoded = jsonDecode(trimmed);
          if (decoded is Map<String, dynamic>) return decoded;
          if (decoded is List) return {'items': decoded};
        } catch (_) {}
      }
      // Fallback parser for Greenpacket `key=value` or `var key = "val";` payloads
      final map = <String, dynamic>{};
      for (final line in trimmed.split('\n')) {
        final kv = RegExp(r'''^\s*(?:var\s+)?([A-Za-z0-9_.\-]+)\s*[:=]\s*["']?([^"';\r\n]+)["']?''')
            .firstMatch(line);
        if (kv != null) {
          map[kv.group(1)!] = kv.group(2)!.trim();
        }
      }
      return map;
    }
    return {};
  }

  int _intVal(Map<String, dynamic> m, List<String> keys, {int fallback = 0}) {
    for (final k in keys) {
      final v = m[k];
      if (v is int) return v;
      if (v is num) return v.round();
      if (v is String) {
        final cleaned = v.replaceAll(RegExp(r'[^0-9\-]'), '');
        final parsed = int.tryParse(cleaned);
        if (parsed != null) return parsed;
      }
    }
    return fallback;
  }

  double _doubleVal(
    Map<String, dynamic> m,
    List<String> keys, {
    double fallback = 0.0,
  }) {
    for (final k in keys) {
      final v = m[k];
      if (v is num) return v.toDouble();
      if (v is String) {
        final cleaned = v.replaceAll(RegExp(r'[^0-9.\-]'), '');
        final parsed = double.tryParse(cleaned);
        if (parsed != null) return parsed;
      }
    }
    return fallback;
  }

  String _strVal(
    Map<String, dynamic> m,
    List<String> keys, {
    String fallback = '',
  }) {
    for (final k in keys) {
      final v = m[k];
      if (v != null && v.toString().trim().isNotEmpty) {
        return v.toString().trim();
      }
    }
    return fallback;
  }

  @override
  Future<DriverActionResult> login({
    required String username,
    required String password,
    String? telnetPassword,
  }) async {
    _lastUsername = username;
    _lastPassword = password;
    _telnetPassword = telnetPassword;

    try {
      // 1) Fetch landing page first to pick up initial cookie / CSRF token if present
      try {
        final landing = await _request('GET', '/', retryOnAuthFailure: false);
        final html = landing.data?.toString() ?? '';
        final csrfMatch = RegExp(
          r'''name=["'](?:csrf_token|token|__RequestVerificationToken)["']\s+value=["']([^"']+)["']''',
          caseSensitive: false,
        ).firstMatch(html);
        if (csrfMatch != null) {
          _csrfToken = csrfMatch.group(1);
        }
      } catch (_) {
        // Proceed directly to login endpoint
      }

      final hashedSha = sha256.convert(utf8.encode(password)).toString();
      final hashedBase64 = base64Encode(utf8.encode(password));

      final payload = {
        'username': username,
        'user': username,
        'password': password,
        'passwd': password,
        'password_sha256': hashedSha,
        'password_b64': hashedBase64,
        'action': 'login',
      };

      final res = await _request(
        'POST',
        endpoints['login'],
        data: FormData.fromMap(payload),
        retryOnAuthFailure: false,
      );

      final parsed = _parseMap(res.data);
      final rawText = res.data?.toString().toLowerCase() ?? '';
      final explicitFail = parsed['result'] == 'fail' ||
          parsed['status'] == 'error' ||
          rawText.contains('invalid password') ||
          rawText.contains('login failed') ||
          res.statusCode == 401;

      if ((res.statusCode == 200 || res.statusCode == 302) && !explicitFail) {
        _authenticated = true;
        await _detectRuntimeCapabilities();
        return DriverActionResult.ok(
          'تم الاتصال بنجاح براوتر Vodafone D2-220G1',
          'Connected successfully to Vodafone D2-220G1',
        );
      }

      _authenticated = false;
      return DriverActionResult.fail(
        'فشل تسجيل الدخول (تأكد من اسم المستخدم وكلمة المرور أو استخدم أداة فحص Endpoints لضبط رابط الدخول).',
        'Login failed. Verify credentials or use Endpoint Inspector to match your firmware login URL.',
      );
    } on DioException catch (e) {
      _authenticated = false;
      return DriverActionResult.fail(
        'تعذر الوصول للراوتر على ${profile.baseUrl} — تأكد من اتصالك بواي فاي الراوتر. (${e.message ?? e.type.name})',
        'Could not reach router at ${profile.baseUrl}. Ensure you are connected to the router Wi-Fi. (${e.message ?? e.type.name})',
      );
    } catch (e) {
      _authenticated = false;
      return DriverActionResult.fail(
        'حدث خطأ أثناء الاتصال: $e',
        'Connection error: $e',
      );
    }
  }

  Future<void> _detectRuntimeCapabilities() async {
    // Probe whether QoS endpoint exists natively
    bool nativeQos = false;
    try {
      final q = await _request('GET', endpoints['qos_limit'], retryOnAuthFailure: false);
      nativeQos = q.statusCode == 200 &&
          !(q.data?.toString().toLowerCase().contains('not found') ?? false);
    } catch (_) {}

    // Probe optional Telnet bridge if enabled by user
    _telnetAvailable = false;
    if (profile.enableTelnet) {
      _telnetAvailable = await TelnetRouterHelper.isPortReachable(
        profile.host,
        profile.telnetPort,
      );
    }

    _capabilities = _capabilities.copyWith(
      perDeviceSpeedLimit: nativeQos
          ? FeatureSupport.native
          : (_telnetAvailable
              ? FeatureSupport.viaTelnet
              : FeatureSupport.unsupported),
      perDeviceTraffic: _telnetAvailable
          ? FeatureSupport.viaTelnet
          : FeatureSupport.unsupported,
      lteBandLock: _telnetAvailable
          ? FeatureSupport.viaTelnet
          : FeatureSupport.native,
      notes: _telnetAvailable
          ? 'HTTP API + Telnet (${profile.telnetPort}) active.'
          : 'HTTP API active. Enable Telnet in profile if firmware lacks native QoS/Band Lock.',
    );
  }

  @override
  Future<void> logout() async {
    try {
      await _request('POST', endpoints['logout'], retryOnAuthFailure: false);
    } catch (_) {}
    _sessionCookie = null;
    _csrfToken = null;
    _authenticated = false;
  }

  @override
  Future<bool> keepSessionAlive() async {
    if (!_authenticated) return false;
    try {
      final res = await _request('GET', endpoints['keepalive']);
      return res.statusCode == 200;
    } catch (_) {
      return false;
    }
  }

  @override
  Future<RouterStatus> fetchStatus() async {
    final res = await _request('GET', endpoints['status']);
    final m = _parseMap(res.data);

    final rxBytes = _intVal(m, ['wan_rx_bytes', 'rx_bytes', 'total_rx', 'DownBytes']);
    final txBytes = _intVal(m, ['wan_tx_bytes', 'tx_bytes', 'total_tx', 'UpBytes']);
    final uptimeSec = _intVal(m, ['uptime', 'sys_uptime', 'wan_uptime'], fallback: 0);

    return RouterStatus(
      isOnline: _strVal(m, ['wan_status', 'internet_status', 'status'], fallback: 'connected')
              .toLowerCase() !=
          'disconnected',
      modelName: _strVal(m, ['model', 'device_name', 'product_name'], fallback: 'Vodafone D2-220G1'),
      firmwareVersion: _strVal(m, ['fw_version', 'firmware', 'sw_version'], fallback: 'GP-D2-220G1'),
      serialNumber: _strVal(m, ['sn', 'serial_number'], fallback: 'N/A'),
      wanIp: _strVal(m, ['wan_ip', 'ip_address', 'lte_ip'], fallback: '—'),
      gatewayIp: profile.host,
      uptime: Duration(seconds: uptimeSec),
      rxSpeedMbps: _doubleVal(m, ['rx_rate_mbps', 'down_speed', 'rx_speed']) ,
      txSpeedMbps: _doubleVal(m, ['tx_rate_mbps', 'up_speed', 'tx_speed']),
      totalRxBytes: rxBytes,
      totalTxBytes: txBytes,
      operatorName: _strVal(m, ['operator', 'plmn_name', 'isp'], fallback: 'Vodafone EG'),
      networkType: _strVal(m, ['network_type', 'rat', 'sysmode'], fallback: '4G LTE'),
      simStatus: _strVal(m, ['sim_status', 'sim_state'], fallback: 'Ready'),
      imei: _strVal(m, ['imei'], fallback: '—'),
      mobileDataEnabled:
          _strVal(m, ['mobile_data', 'lte_enable'], fallback: '1') != '0',
      connectedDevicesCount: _intVal(m, ['client_count', 'connected_clients']),
      unreadSmsCount: _intVal(m, ['sms_unread', 'unread_sms']),
      primaryDns: _strVal(m, ['dns1', 'primary_dns'], fallback: '1.1.1.1'),
      secondaryDns: _strVal(m, ['dns2', 'secondary_dns'], fallback: '1.0.0.1'),
      upnpEnabled: _strVal(m, ['upnp', 'upnp_enable'], fallback: '0') == '1',
    );
  }

  @override
  Future<LteSignalInfo> fetchLteSignal() async {
    final res = await _request('GET', endpoints['lte_signal']);
    final m = _parseMap(res.data);
    return LteSignalInfo(
      rsrp: _intVal(m, ['rsrp', 'lte_rsrp'], fallback: -90),
      rsrq: _intVal(m, ['rsrq', 'lte_rsrq'], fallback: -11),
      sinr: _doubleVal(m, ['sinr', 'snr', 'lte_sinr'], fallback: 12.0),
      rssi: _intVal(m, ['rssi', 'lte_rssi'], fallback: -68),
      cellId: _strVal(m, ['cell_id', 'cellid', 'eci'], fallback: '—'),
      pci: _strVal(m, ['pci', 'phy_cell_id'], fallback: '—'),
      currentBand: _strVal(m, ['band', 'lte_band'], fallback: 'B3'),
      earfcn: _strVal(m, ['earfcn', 'dl_earfcn'], fallback: '—'),
      networkMode: _strVal(m, ['network_mode', 'prefer_mode'], fallback: 'AUTO'),
      apnName: _strVal(m, ['apn', 'apn_name'], fallback: 'internet.vodafone.net'),
      apnUsername: _strVal(m, ['apn_user'], fallback: 'internet'),
      apnProtocol: _strVal(m, ['apn_proto', 'pdp_type'], fallback: 'IPv4v6'),
      roamingEnabled: _strVal(m, ['roaming'], fallback: '0') == '1',
    );
  }

  @override
  Future<List<ConnectedDevice>> fetchConnectedDevices() async {
    final res = await _request('GET', endpoints['devices']);
    final m = _parseMap(res.data);
    final blocked = (await fetchBlockedMacs())
        .map(Formatters.normalizeMac)
        .toSet();

    final rawList = (m['devices'] ?? m['clients'] ?? m['items'] ?? m['dhcp_list'] ?? []) as List<dynamic>;
    final devices = <ConnectedDevice>[];
    bool hasPerClientTraffic = false;

    for (final item in rawList) {
      if (item is! Map) continue;
      final map = item.map((k, v) => MapEntry(k.toString(), v));
      final mac = Formatters.normalizeMac(
        _strVal(map, ['mac', 'mac_addr', 'MacAddress']),
      );
      if (mac.isEmpty) continue;

      final rx = map.containsKey('rx_bytes') ? _intVal(map, ['rx_bytes']) : null;
      final tx = map.containsKey('tx_bytes') ? _intVal(map, ['tx_bytes']) : null;
      if (rx != null || tx != null) hasPerClientTraffic = true;

      devices.add(
        ConnectedDevice(
          mac: mac,
          ip: _strVal(map, ['ip', 'ip_addr', 'IpAddress'], fallback: '—'),
          hostname: _strVal(map, ['hostname', 'name', 'HostName'], fallback: 'Device'),
          connectionType: _strVal(map, ['interface', 'band', 'conn_type'], fallback: 'Wi-Fi'),
          signalDbm: _intVal(map, ['rssi', 'signal'], fallback: -60),
          isOnline: _strVal(map, ['active', 'online', 'status'], fallback: '1') != '0',
          isBlocked: blocked.contains(mac),
          rxBytes: rx,
          txBytes: tx,
          currentSpeedMbps: map.containsKey('speed_mbps')
              ? _doubleVal(map, ['speed_mbps'])
              : null,
        ),
      );
    }

    if (hasPerClientTraffic) {
      _capabilities = _capabilities.copyWith(
        perDeviceTraffic: FeatureSupport.native,
      );
    }

    return devices;
  }

  @override
  Future<List<String>> fetchBlockedMacs() async {
    try {
      final res = await _request('GET', endpoints['mac_filter']);
      final m = _parseMap(res.data);
      final list = (m['blacklist'] ?? m['blocked_macs'] ?? m['items'] ?? []) as List<dynamic>;
      return list
          .map((e) => e is Map ? (e['mac']?.toString() ?? '') : e.toString())
          .map(Formatters.normalizeMac)
          .where((e) => e.isNotEmpty)
          .toList();
    } catch (_) {
      return [];
    }
  }

  @override
  Future<DriverActionResult> blockDevice(String mac, {String? deviceName}) async {
    final cleanMac = Formatters.normalizeMac(mac);
    try {
      final res = await _request(
        'POST',
        endpoints['mac_filter'],
        data: FormData.fromMap({
          'action': 'add_blacklist',
          'mode': 'blacklist',
          'enable': '1',
          'mac': cleanMac,
          'comment': ?deviceName,
        }),
      );
      if ((res.statusCode ?? 0) >= 200 && (res.statusCode ?? 0) < 400) {
        return DriverActionResult.ok(
          'تم حظر الجهاز ($cleanMac) بنجاح',
          'Device ($cleanMac) blocked successfully',
        );
      }
      return DriverActionResult.fail(
        'رفض الراوتر طلب الحظر (كود ${res.statusCode}). تحقق من رابط mac_filter في فاحص API.',
        'Router rejected block request (HTTP ${res.statusCode}). Verify mac_filter path in Endpoint Inspector.',
      );
    } catch (e) {
      return DriverActionResult.fail('خطأ أثناء الحظر: $e', 'Block failed: $e');
    }
  }

  @override
  Future<DriverActionResult> unblockDevice(String mac) async {
    final cleanMac = Formatters.normalizeMac(mac);
    try {
      final res = await _request(
        'POST',
        endpoints['mac_filter'],
        data: FormData.fromMap({
          'action': 'del_blacklist',
          'mac': cleanMac,
        }),
      );
      if ((res.statusCode ?? 0) >= 200 && (res.statusCode ?? 0) < 400) {
        return DriverActionResult.ok(
          'تم فك حظر الجهاز ($cleanMac)',
          'Device ($cleanMac) unblocked',
        );
      }
      return DriverActionResult.fail(
        'تعذر فك الحظر (كود ${res.statusCode})',
        'Failed to unblock (HTTP ${res.statusCode})',
      );
    } catch (e) {
      return DriverActionResult.fail('خطأ: $e', 'Error: $e');
    }
  }

  @override
  Future<DriverActionResult> setDeviceSpeedLimit({
    required String mac,
    required String ip,
    double? downloadMbps,
    double? uploadMbps,
  }) async {
    // 1) Try native QoS endpoint if firmware exposes it
    if (_capabilities.perDeviceSpeedLimit == FeatureSupport.native) {
      try {
        final res = await _request(
          'POST',
          endpoints['qos_limit'],
          data: FormData.fromMap({
            'action': (downloadMbps == null && uploadMbps == null) ? 'delete' : 'set',
            'mac': Formatters.normalizeMac(mac),
            'ip': ip,
            'down_kbps': downloadMbps != null ? (downloadMbps * 1000).round() : 0,
            'up_kbps': uploadMbps != null ? (uploadMbps * 1000).round() : 0,
          }),
        );
        if (res.statusCode == 200) {
          return DriverActionResult.ok(
            'تم تطبيق حد السرعة الحقيقي عبر QoS الراوتر',
            'Speed limit applied via native router QoS',
          );
        }
      } catch (_) {}
    }

    // 2) Try genuine Linux `tc` via Telnet if enabled and reachable
    if (profile.enableTelnet && _telnetAvailable) {
      final cmd = TelnetRouterHelper.buildTcSpeedLimitCommand(
        ip: ip,
        downloadMbps: downloadMbps,
        uploadMbps: uploadMbps,
      );
      final res = await TelnetRouterHelper.executeCommand(
        host: profile.host,
        port: profile.telnetPort,
        username: profile.telnetUsername,
        password: _telnetPassword ?? _lastPassword ?? '',
        command: cmd,
      );
      if (res.success) {
        return DriverActionResult.ok(
          'تم تطبيق تحديد السرعة الحقيقي عبر Linux tc (Telnet)',
          'Genuine speed limit applied via Linux tc over Telnet',
        );
      }
      return DriverActionResult.fail(
        'فشل تنفيذ أمر tc عبر Telnet: ${res.error ?? res.output}',
        'Telnet tc command failed: ${res.error ?? res.output}',
      );
    }

    return DriverActionResult.fail(
      'سوفتوير هذا الراوتر لا يوفّر QoS لكل جهاز عبر صفحة الويب. فعّل Telnet في إعدادات الراوتر لتحديد السرعة الحقيقي عبر Linux tc.',
      'This firmware does not expose per-device QoS over HTTP. Enable Telnet in profile settings for real Linux tc throttling.',
    );
  }

  @override
  Future<WifiConfig> fetchWifiConfig() async {
    final res = await _request('GET', endpoints['wifi_config']);
    final m = _parseMap(res.data);
    return WifiConfig(
      ssid24: _strVal(m, ['ssid', 'ssid_24g', 'wlan_ssid'], fallback: 'Vodafone_4G_Home'),
      password24: _strVal(m, ['password', 'psk_24g', 'wlan_key'], fallback: ''),
      hidden24: _strVal(m, ['hidden', 'hide_ssid_24g'], fallback: '0') == '1',
      enabled24: _strVal(m, ['enable_24g', 'wlan_enable'], fallback: '1') != '0',
      channel24: _strVal(m, ['channel_24g', 'channel'], fallback: 'Auto'),
      securityMode: _strVal(m, ['security', 'auth_mode'], fallback: 'WPA2-PSK'),
      maxClients: _intVal(m, ['max_clients', 'max_sta'], fallback: 32),
      wpsEnabled: _strVal(m, ['wps_enable', 'wps'], fallback: '0') == '1',
      dualBandSupported: m.containsKey('ssid_5g') || m.containsKey('enable_5g'),
      ssid5: _strVal(m, ['ssid_5g'], fallback: ''),
      password5: _strVal(m, ['psk_5g'], fallback: ''),
      hidden5: _strVal(m, ['hide_ssid_5g'], fallback: '0') == '1',
      enabled5: _strVal(m, ['enable_5g'], fallback: '1') != '0',
      channel5: _strVal(m, ['channel_5g'], fallback: 'Auto'),
      guestEnabled: _strVal(m, ['guest_enable'], fallback: '0') == '1',
      guestSsid: _strVal(m, ['guest_ssid'], fallback: 'Vodafone_Guest'),
      guestPassword: _strVal(m, ['guest_key'], fallback: ''),
    );
  }

  @override
  Future<DriverActionResult> updateWifiConfig(WifiConfig config) async {
    try {
      final res = await _request(
        'POST',
        endpoints['wifi_config'],
        data: FormData.fromMap({
          'action': 'save',
          'ssid_24g': config.ssid24,
          'psk_24g': config.password24,
          'hide_ssid_24g': config.hidden24 ? '1' : '0',
          'enable_24g': config.enabled24 ? '1' : '0',
          'channel_24g': config.channel24,
          'security': config.securityMode,
          'max_clients': config.maxClients.toString(),
          'wps_enable': config.wpsEnabled ? '1' : '0',
          if (config.dualBandSupported) ...{
            'ssid_5g': config.ssid5,
            'psk_5g': config.password5,
            'hide_ssid_5g': config.hidden5 ? '1' : '0',
            'enable_5g': config.enabled5 ? '1' : '0',
            'channel_5g': config.channel5,
          },
          'guest_enable': config.guestEnabled ? '1' : '0',
          'guest_ssid': config.guestSsid,
          'guest_key': config.guestPassword,
        }),
      );
      if (res.statusCode == 200) {
        return DriverActionResult.ok(
          'تم حفظ إعدادات الواي فاي وتطبيقها على الراوتر',
          'Wi-Fi settings saved and applied to router',
        );
      }
      return DriverActionResult.fail(
        'لم يستجب الراوتر لحفظ الواي فاي (كود ${res.statusCode})',
        'Router rejected Wi-Fi update (HTTP ${res.statusCode})',
      );
    } catch (e) {
      return DriverActionResult.fail('خطأ: $e', 'Error: $e');
    }
  }

  @override
  Future<DriverActionResult> setMobileDataEnabled(bool enabled) async {
    try {
      final res = await _request(
        'POST',
        endpoints['mobile_data'],
        data: FormData.fromMap({'mobile_data': enabled ? '1' : '0'}),
      );
      return res.statusCode == 200
          ? DriverActionResult.ok(
              enabled ? 'تم تشغيل بيانات الشريحة' : 'تم إيقاف بيانات الشريحة',
              enabled ? 'Mobile data enabled' : 'Mobile data disabled',
            )
          : DriverActionResult.fail('فشل التعديل (${res.statusCode})', 'Update failed (${res.statusCode})');
    } catch (e) {
      return DriverActionResult.fail('خطأ: $e', 'Error: $e');
    }
  }

  @override
  Future<DriverActionResult> setNetworkMode(String mode) async {
    try {
      final res = await _request(
        'POST',
        endpoints['network_mode'],
        data: FormData.fromMap({'network_mode': mode}),
      );
      return res.statusCode == 200
          ? DriverActionResult.ok('تم تحديث وضع الشبكة إلى $mode', 'Network mode set to $mode')
          : DriverActionResult.fail('فشل تغيير وضع الشبكة', 'Failed to change network mode');
    } catch (e) {
      return DriverActionResult.fail('خطأ: $e', 'Error: $e');
    }
  }

  @override
  Future<DriverActionResult> setLteBandLock(List<String> bands) async {
    if (profile.enableTelnet && _telnetAvailable) {
      final cmd = TelnetRouterHelper.buildBandLockCommand(bands);
      final res = await TelnetRouterHelper.executeCommand(
        host: profile.host,
        port: profile.telnetPort,
        username: profile.telnetUsername,
        password: _telnetPassword ?? _lastPassword ?? '',
        command: cmd,
      );
      return res.success
          ? DriverActionResult.ok(
              bands.isEmpty ? 'تم إعادة الترددات للوضع التلقائي' : 'تم تثبيت الترددات (${bands.join(', ')}) عبر Telnet',
              bands.isEmpty ? 'LTE bands reset to Auto' : 'Locked LTE bands (${bands.join(', ')}) via Telnet',
            )
          : DriverActionResult.fail('فشل Telnet Band Lock: ${res.error}', 'Telnet band lock failed: ${res.error}');
    }
    try {
      final res = await _request(
        'POST',
        endpoints['band_lock'],
        data: FormData.fromMap({'bands': bands.join(',')}),
      );
      return res.statusCode == 200
          ? DriverActionResult.ok('تم تطبيق تثبيت الترددات', 'LTE band lock updated')
          : DriverActionResult.fail(
              'السوفتوير يتطلب تفعيل Telnet لتثبيت الترددات على D2-220G1',
              'This firmware requires Telnet enabled for LTE band locking on D2-220G1',
            );
    } catch (e) {
      return DriverActionResult.fail('خطأ: $e', 'Error: $e');
    }
  }

  @override
  Future<DriverActionResult> updateApn({
    required String apnName,
    required String username,
    required String protocol,
  }) async {
    try {
      final res = await _request(
        'POST',
        endpoints['apn_config'],
        data: FormData.fromMap({
          'apn': apnName,
          'apn_user': username,
          'apn_proto': protocol,
        }),
      );
      return res.statusCode == 200
          ? DriverActionResult.ok('تم تحديث إعدادات APN بنجاح', 'APN updated successfully')
          : DriverActionResult.fail('تعذر تحديث APN', 'Failed to update APN');
    } catch (e) {
      return DriverActionResult.fail('خطأ: $e', 'Error: $e');
    }
  }

  @override
  Future<List<SmsMessage>> fetchSmsInbox() async {
    try {
      final res = await _request('GET', endpoints['sms_list']);
      final m = _parseMap(res.data);
      final raw = (m['messages'] ?? m['sms_list'] ?? m['items'] ?? []) as List<dynamic>;
      return raw.whereType<Map>().map((item) {
        final map = item.map((k, v) => MapEntry(k.toString(), v));
        return SmsMessage(
          id: _strVal(map, ['id', 'index'], fallback: DateTime.now().millisecondsSinceEpoch.toString()),
          sender: _strVal(map, ['sender', 'number', 'from'], fallback: 'Vodafone'),
          body: _strVal(map, ['content', 'body', 'text'], fallback: ''),
          timestamp: DateTime.tryParse(_strVal(map, ['date', 'timestamp'])) ?? DateTime.now(),
          isUnread: _strVal(map, ['unread', 'status']) == '1' || _strVal(map, ['status']) == 'unread',
        );
      }).toList();
    } catch (_) {
      return [];
    }
  }

  @override
  Future<DriverActionResult> deleteSms(String id) async {
    try {
      final res = await _request(
        'POST',
        endpoints['sms_action'],
        data: FormData.fromMap({'action': 'delete', 'id': id}),
      );
      return res.statusCode == 200
          ? DriverActionResult.ok('تم حذف الرسالة', 'SMS deleted')
          : DriverActionResult.fail('فشل حذف الرسالة', 'Failed to delete SMS');
    } catch (e) {
      return DriverActionResult.fail('خطأ: $e', 'Error: $e');
    }
  }

  @override
  Future<DriverActionResult> sendSms(String to, String body) async {
    try {
      final res = await _request(
        'POST',
        endpoints['sms_action'],
        data: FormData.fromMap({'action': 'send', 'number': to, 'content': body}),
      );
      return res.statusCode == 200
          ? DriverActionResult.ok('تم إرسال الرسالة من الشريحة', 'SMS sent via router SIM')
          : DriverActionResult.fail('فشل إرسال الرسالة', 'Failed to send SMS');
    } catch (e) {
      return DriverActionResult.fail('خطأ: $e', 'Error: $e');
    }
  }

  @override
  Future<DriverActionResult> updateDns(String primary, String secondary) async {
    try {
      final res = await _request(
        'POST',
        endpoints['dns_config'],
        data: FormData.fromMap({
          'dns_mode': 'manual',
          'dns1': primary,
          'dns2': secondary,
        }),
      );
      return res.statusCode == 200
          ? DriverActionResult.ok('تم تحديث DNS إلى $primary / $secondary', 'DNS updated to $primary / $secondary')
          : DriverActionResult.fail('تعذر تحديث DNS', 'Failed to update DNS');
    } catch (e) {
      return DriverActionResult.fail('خطأ: $e', 'Error: $e');
    }
  }

  @override
  Future<List<StaticDhcpLease>> fetchStaticDhcpLeases() async {
    try {
      final res = await _request('GET', endpoints['dhcp_static']);
      final m = _parseMap(res.data);
      final raw = (m['leases'] ?? m['items'] ?? []) as List<dynamic>;
      return raw
          .whereType<Map>()
          .map((e) => StaticDhcpLease.fromJson(e.map((k, v) => MapEntry(k.toString(), v))))
          .toList();
    } catch (_) {
      return [];
    }
  }

  @override
  Future<DriverActionResult> saveStaticDhcpLease(StaticDhcpLease lease) async {
    try {
      final res = await _request(
        'POST',
        endpoints['dhcp_static'],
        data: FormData.fromMap({'action': 'add', ...lease.toJson()}),
      );
      return res.statusCode == 200
          ? DriverActionResult.ok('تم تثبيت الـ IP للجهاز', 'Static DHCP lease saved')
          : DriverActionResult.fail('فشل حفظ التثبيت', 'Failed to save lease');
    } catch (e) {
      return DriverActionResult.fail('خطأ: $e', 'Error: $e');
    }
  }

  @override
  Future<DriverActionResult> deleteStaticDhcpLease(String mac) async {
    try {
      final res = await _request(
        'POST',
        endpoints['dhcp_static'],
        data: FormData.fromMap({'action': 'delete', 'mac': mac}),
      );
      return res.statusCode == 200
          ? DriverActionResult.ok('تم حذف حجز الـ IP', 'Static lease deleted')
          : DriverActionResult.fail('فشل الحذف', 'Delete failed');
    } catch (e) {
      return DriverActionResult.fail('خطأ: $e', 'Error: $e');
    }
  }

  @override
  Future<List<PortForwardRule>> fetchPortForwardRules() async {
    try {
      final res = await _request('GET', endpoints['port_forward']);
      final m = _parseMap(res.data);
      final raw = (m['rules'] ?? m['items'] ?? []) as List<dynamic>;
      return raw
          .whereType<Map>()
          .map((e) => PortForwardRule.fromJson(e.map((k, v) => MapEntry(k.toString(), v))))
          .toList();
    } catch (_) {
      return [];
    }
  }

  @override
  Future<DriverActionResult> savePortForwardRule(PortForwardRule rule) async {
    try {
      final res = await _request(
        'POST',
        endpoints['port_forward'],
        data: FormData.fromMap({'action': 'add', ...rule.toJson()}),
      );
      return res.statusCode == 200
          ? DriverActionResult.ok('تمت إضافة قاعدة فتح المنفذ', 'Port forwarding rule added')
          : DriverActionResult.fail('فشل حفظ القاعدة', 'Failed to save rule');
    } catch (e) {
      return DriverActionResult.fail('خطأ: $e', 'Error: $e');
    }
  }

  @override
  Future<DriverActionResult> deletePortForwardRule(String id) async {
    try {
      final res = await _request(
        'POST',
        endpoints['port_forward'],
        data: FormData.fromMap({'action': 'delete', 'id': id}),
      );
      return res.statusCode == 200
          ? DriverActionResult.ok('تم حذف القاعدة', 'Rule deleted')
          : DriverActionResult.fail('فشل الحذف', 'Delete failed');
    } catch (e) {
      return DriverActionResult.fail('خطأ: $e', 'Error: $e');
    }
  }

  @override
  Future<DriverActionResult> setUpnpEnabled(bool enabled) async {
    try {
      final res = await _request(
        'POST',
        endpoints['upnp'],
        data: FormData.fromMap({'enable': enabled ? '1' : '0'}),
      );
      return res.statusCode == 200
          ? DriverActionResult.ok(
              enabled ? 'تم تفعيل UPnP' : 'تم تعطيل UPnP',
              enabled ? 'UPnP enabled' : 'UPnP disabled',
            )
          : DriverActionResult.fail('فشل التعديل', 'Failed to update UPnP');
    } catch (e) {
      return DriverActionResult.fail('خطأ: $e', 'Error: $e');
    }
  }

  @override
  Future<DriverActionResult> rebootRouter() async {
    try {
      final res = await _request(
        'POST',
        endpoints['reboot'],
        data: FormData.fromMap({'action': 'reboot'}),
      );
      if (res.statusCode == 200) {
        return DriverActionResult.ok(
          'جاري إعادة تشغيل الراوتر (يستغرق 45-60 ثانية)...',
          'Router is rebooting (takes 45-60 seconds)...',
        );
      }
      return DriverActionResult.fail('تعذر إرسال أمر إعادة التشغيل', 'Reboot request failed');
    } catch (e) {
      return DriverActionResult.fail('خطأ: $e', 'Error: $e');
    }
  }

  @override
  Future<List<EndpointLogEntry>> probeRouterEndpoints() async {
    final results = <EndpointLogEntry>[];
    for (final path in GreenpacketD2Endpoints.commonProbePaths) {
      final sw = Stopwatch()..start();
      try {
        final res = await _dio.get<dynamic>(
          path,
          options: Options(
            headers: _authHeaders(),
            receiveTimeout: const Duration(seconds: 3),
            sendTimeout: const Duration(seconds: 3),
          ),
        );
        sw.stop();
        final body = res.data?.toString() ?? '';
        final entry = EndpointLogEntry(
          timestamp: DateTime.now(),
          method: 'PROBE',
          path: path,
          statusCode: res.statusCode,
          durationMs: sw.elapsedMilliseconds,
          success: res.statusCode == 200,
          snippet: body.length > 160 ? '${body.substring(0, 160)}...' : body,
        );
        results.add(entry);
        _logs.insert(0, entry);
      } catch (e) {
        sw.stop();
        final entry = EndpointLogEntry(
          timestamp: DateTime.now(),
          method: 'PROBE',
          path: path,
          statusCode: null,
          durationMs: sw.elapsedMilliseconds,
          success: false,
          snippet: e.toString(),
        );
        results.add(entry);
        _logs.insert(0, entry);
      }
    }
    return results;
  }
}
