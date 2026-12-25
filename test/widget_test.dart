import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:router_pulse/app.dart';
import 'package:router_pulse/core/storage/local_storage_service.dart';
import 'package:router_pulse/core/utils/formatters.dart';
import 'package:router_pulse/core/utils/oui_vendor_lookup.dart';
import 'package:router_pulse/drivers/demo_router_driver.dart';
import 'package:router_pulse/drivers/greenpacket_d2_driver.dart';
import 'package:router_pulse/drivers/telnet_router_helper.dart';
import 'package:router_pulse/models/network_tools_models.dart';
import 'package:router_pulse/models/quota_config.dart';
import 'package:router_pulse/models/router_profile.dart';
import 'package:router_pulse/models/wifi_config.dart';
import 'package:router_pulse/providers/app_controller.dart';
import 'package:router_pulse/services/network_discovery_service.dart';
import 'package:router_pulse/services/security_audit_service.dart';
import 'package:router_pulse/ui/screens/devices_screen.dart';
import 'package:router_pulse/ui/screens/quota_manager_screen.dart';
import 'package:router_pulse/ui/screens/router_webview_screen.dart';
import 'package:router_pulse/ui/screens/wifi_screen.dart';
import 'package:router_pulse/ui/widgets/wifi_qr_dialog.dart';

class _TestNetworkDiscovery extends NetworkDiscoveryService {
  @override
  Future<LocalNetworkInfo> detectLocalNetwork() async {
    return const LocalNetworkInfo(
      gatewayIp: '192.168.0.1',
      deviceIp: '192.168.0.101',
      wifiSsid: 'Vodafone_Home_4G',
    );
  }
}

class _TestStorage extends LocalStorageService {
  final Map<String, String> _secrets = {};

  @override
  Future<void> saveRouterPassword(String profileId, String password) async {
    _secrets['pass_$profileId'] = password;
  }

  @override
  Future<String?> getRouterPassword(String profileId) async =>
      _secrets['pass_$profileId'];

  @override
  Future<void> saveTelnetPassword(String profileId, String password) async {
    _secrets['telnet_$profileId'] = password;
  }

  @override
  Future<String?> getTelnetPassword(String profileId) async =>
      _secrets['telnet_$profileId'];

  @override
  Future<void> saveAppPin(String pin) async {
    _secrets['pin'] = pin;
  }

  @override
  Future<String?> getAppPin() async => _secrets['pin'];

  @override
  Future<void> saveWifiQrPassword(
    String profileId,
    String key,
    String password,
  ) async {
    _secrets['wifi_qr_${profileId}_$key'] = password;
  }

  @override
  Future<String?> getWifiQrPassword(String profileId, String key) async =>
      _secrets['wifi_qr_${profileId}_$key'];
}

class _MockAdapter implements HttpClientAdapter {
  final Future<ResponseBody> Function(RequestOptions options) handler;
  final List<String> requestedPaths = [];

  _MockAdapter(this.handler);

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) {
    requestedPaths.add('${options.method} ${options.uri.path}');
    return handler(options);
  }

  @override
  void close({bool force = false}) {}
}

ResponseBody _jsonResponse(Map<String, dynamic> body, {int status = 200}) {
  return ResponseBody.fromString(
    jsonEncode(body),
    status,
    headers: {
      Headers.contentTypeHeader: [Headers.jsonContentType],
    },
  );
}

ResponseBody _htmlResponse(String html, {int status = 200}) {
  return ResponseBody.fromString(
    html,
    status,
    headers: {
      Headers.contentTypeHeader: ['text/html'],
    },
  );
}

void main() {
  group('GreenpacketD2Driver parsers & login validation', () {
    test('parseTrafficBytes parses human-readable GB/MB/KB/TB strings', () {
      expect(
        GreenpacketD2Driver.parseTrafficBytes('46.744GB'),
        closeTo(46.744 * 1024 * 1024 * 1024, 1024),
      );
      expect(
        GreenpacketD2Driver.parseTrafficBytes('512 MB'),
        512 * 1024 * 1024,
      );
      expect(GreenpacketD2Driver.parseTrafficBytes('800KB'), 800 * 1024);
      expect(
        GreenpacketD2Driver.parseTrafficBytes('1.5 TB'),
        (1.5 * 1024 * 1024 * 1024 * 1024).round(),
      );
      expect(GreenpacketD2Driver.parseTrafficBytes('-'), 0);
    });

    test('parseUptimeDuration parses Greenpacket duration strings and clock format', () {
      expect(
        GreenpacketD2Driver.parseUptimeDuration('4days 19hours 6mins'),
        const Duration(days: 4, hours: 19, minutes: 6),
      );
      expect(
        GreenpacketD2Driver.parseUptimeDuration('02:15:30'),
        const Duration(hours: 2, minutes: 15, seconds: 30),
      );
      expect(
        GreenpacketD2Driver.parseUptimeDuration(3600),
        const Duration(hours: 1),
      );
    });

    test('logs in with Greenpacket /web/v1/ JSON envelope and Authorization token', () async {
      final adapter = _MockAdapter((opts) async {
        if (opts.uri.path == '/web/v1/user/login') {
          return _jsonResponse({
            'code': 200,
            'msg': 'ok',
            'data': {'Authorization': 'gp-secret-token'},
          });
        }
        return _jsonResponse({'code': 404, 'msg': 'not found'}, status: 404);
      });
      final dio = Dio(BaseOptions(validateStatus: (s) => s != null && s < 600))
        ..httpClientAdapter = adapter;

      final drv = GreenpacketD2Driver(
        profile: const RouterProfile(
          id: 't1',
          name: 'D2',
          host: '192.168.0.1',
          useHttps: true,
          username: 'Vodafone',
        ),
        dio: dio,
      );

      final res = await drv.login(username: 'Vodafone', password: 'secret');
      expect(res.success, isTrue);
      expect(drv.isAuthenticated, isTrue);
      expect(adapter.requestedPaths.first, 'POST /web/v1/user/login');
    });

    test('detects active session conflict on Greenpacket /web/v1/ login', () async {
      final adapter = _MockAdapter((opts) async {
        if (opts.uri.path == '/web/v1/user/login') {
          return _jsonResponse({
            'code': 1002,
            'msg': 'Another user is already logged in',
          });
        }
        return _jsonResponse({'code': 404}, status: 404);
      });
      final dio = Dio(BaseOptions(validateStatus: (s) => s != null && s < 600))
        ..httpClientAdapter = adapter;

      final drv = GreenpacketD2Driver(
        profile: const RouterProfile(
          id: 't2',
          name: 'D2',
          host: '192.168.0.1',
          useHttps: true,
          username: 'Vodafone',
        ),
        dio: dio,
      );

      final res = await drv.login(username: 'Vodafone', password: 'secret');
      expect(res.success, isFalse);
      expect(res.sessionConflict, isTrue);
      expect(drv.isAuthenticated, isFalse);
    });

    test('stops immediately on wrong-password JSON error without retrying other endpoints', () async {
      final adapter = _MockAdapter((opts) async {
        return _jsonResponse({
          'code': 401,
          'msg': 'Invalid password',
        });
      });
      final dio = Dio(BaseOptions(validateStatus: (s) => s != null && s < 600))
        ..httpClientAdapter = adapter;

      final drv = GreenpacketD2Driver(
        profile: const RouterProfile(
          id: 't3',
          name: 'D2',
          host: '192.168.0.1',
          useHttps: true,
          username: 'Vodafone',
        ),
        dio: dio,
      );

      final res = await drv.login(username: 'Vodafone', password: 'wrong');
      expect(res.success, isFalse);
      expect(res.sessionConflict, isFalse);
      expect(res.messageEn, contains('Invalid password'));
      expect(adapter.requestedPaths, ['POST /web/v1/user/login']);
    });

    test('never false-positives on plain 200 OK HTML login page', () async {
      final adapter = _MockAdapter((opts) async {
        return _htmlResponse('<html><body><form>Login</form></body></html>');
      });
      final dio = Dio(BaseOptions(validateStatus: (s) => s != null && s < 600))
        ..httpClientAdapter = adapter;

      final drv = GreenpacketD2Driver(
        profile: const RouterProfile(
          id: 't4',
          name: 'D2',
          host: '192.168.0.1',
          useHttps: true,
          username: 'Vodafone',
        ),
        dio: dio,
      );

      final res = await drv.login(username: 'Vodafone', password: 'secret');
      expect(res.success, isFalse);
      expect(drv.isAuthenticated, isFalse);
    });
  });

  group('GreenpacketD2Driver v1.2.0 exact D2-220G1 schemas', () {
    test('parses live deviceinfo, waninfo, gettraffic, dns, upnp, and sms count', () async {
      String? seenAuthHeader;
      final adapter = _MockAdapter((opts) async {
        seenAuthHeader ??= opts.headers['Authorization']?.toString();
        switch (opts.uri.path) {
          case '/web/v1/setting/deviceinfo':
            return _jsonResponse({
              'code': 200,
              'msg': 'ok',
              'data': {
                'ProductModel': 'D2-220G1',
                'SoftwareVersion': 'GP-V2.1.4',
                'SerialNumber': 'SN12345',
                'IMEI': '860000000000001',
                'IpAddress': '192.168.0.1',
                'RunningTime': '1days 0hours 0mins',
              },
            });
          case '/web/v1/dashboard/waninfo':
            return _jsonResponse({
              'code': 200,
              'msg': 'ok',
              'data': {
                'IpAddress': '197.52.10.20',
                'ConnectionUptimeSec': 7200,
                'DnsServer': '163.121.128.134,163.121.128.135',
              },
            });
          case '/web/v1/setting/network/wan/gettraffic':
            return _jsonResponse({
              'code': 200,
              'msg': 'ok',
              'data': {
                'MonthlyRecvDataUsage': '10.5GB',
                'MonthlyTreanDataUsage': '2.5GB',
                'CurrentRecvVolume': '10MB',
                'CurrentTreanVolume': '2MB',
              },
            });
          case '/web/v1/dashboard/wirelessinfo':
            return _jsonResponse({
              'code': 200,
              'msg': 'ok',
              'data': {
                'SimCardStatus': 'Ready',
                'DataChannelStatus': 'Connected',
              },
            });
          case '/web/v1/setting/network/lan/lansetting/dns/configinfo':
            return _jsonResponse({
              'code': 200,
              'msg': 'ok',
              'data': {
                'DnsMode': 'Manual',
                'PrimaryDns': '1.1.1.1',
                'SecondaryDns': '1.0.0.1',
              },
            });
          case '/web/v1/setting/firewall/upnpsetting':
            return _jsonResponse({
              'code': 200,
              'msg': 'ok',
              'data': {'UPnPServiceEnable': 'Enable'},
            });
          case '/web/v1/sms/inboxInfo':
            return _jsonResponse({
              'code': 200,
              'msg': 'ok',
              'data': {'TotalMsgNum': 12, 'UnreadMsgNum': 1},
            });
          case '/web/v1/dashboard/internetinfo':
            return _jsonResponse({
              'code': 200,
              'msg': 'ok',
              'data': {
                'Status': 'Connected',
                'Operator': 'Vodafone EG',
                'WorkMode': 'LTE',
                'Band': '3',
                'CellId': '111',
                'ECellId': '123456',
                'RSRP': '-88',
                'RSRQ': '-9',
                'SINR': '14',
              },
            });
          case '/web/v1/dashboard/radio/cainfo':
            return _jsonResponse({'code': 200, 'msg': 'ok', 'data': {'Items': []}});
          case '/web/v1/setting/system/ledtimingstatus':
            return _jsonResponse({
              'code': 200,
              'msg': 'ok',
              'data': {'LedEnable': 'Enable'},
            });
          case '/web/v1/sms/inbox':
            final start = int.tryParse(opts.uri.queryParameters['StartPos'] ?? '0') ?? 0;
            final count = start == 0 ? 10 : 2;
            return _jsonResponse({
              'code': 200,
              'msg': 'ok',
              'data': {
                'ItemNum': count,
                'ItemList': List.generate(
                  count,
                  (i) => {
                    'Index': start + i + 1,
                    'From': 'Vodafone',
                    'Content': 'Message ${start + i + 1}',
                    'Date': '2026-12-25 04:00:00',
                    'ReadFlag': i == 0 && start == 0 ? 0 : 1,
                  },
                ),
              },
            });
          default:
            return _jsonResponse({'code': 200, 'msg': 'ok', 'data': {}});
        }
      });

      final dio = Dio(BaseOptions(validateStatus: (s) => s != null && s < 600))
        ..httpClientAdapter = adapter;

      final drv = GreenpacketD2Driver(
        profile: const RouterProfile(
          id: 'live1',
          name: 'D2',
          host: '192.168.0.1',
          useHttps: true,
          username: 'Vodafone',
        ),
        dio: dio,
      );
      drv.adoptAuthenticatedSession(
        baseUrl: 'https://192.168.0.1',
        authToken: 'webview-session-token',
      );
      expect(drv.isAuthenticated, isTrue);

      final status = await drv.fetchStatus();
      expect(seenAuthHeader, 'webview-session-token');
      expect(status.modelName, 'D2-220G1');
      expect(status.gatewayIp, '192.168.0.1');
      expect(status.wanIp, '197.52.10.20');
      expect(status.uptime, const Duration(seconds: 7200));
      expect(status.totalRxBytes, closeTo(10.5 * 1024 * 1024 * 1024, 1024));
      expect(status.totalTxBytes, closeTo(2.5 * 1024 * 1024 * 1024, 1024));
      expect(status.primaryDns, '1.1.1.1');
      expect(status.secondaryDns, '1.0.0.1');
      expect(status.upnpEnabled, isTrue);
      expect(status.unreadSmsCount, 1);

      final lte = await drv.fetchLteSignal();
      expect(lte.rsrp, -88);
      expect(lte.rsrq, -9);
      expect(lte.sinr, 14);
      expect(lte.currentBand, 'B3');
      expect(lte.cellId, '123456');
      expect(status.operatorName, 'Vodafone EG');
      expect(lte.networkMode, isNotEmpty);

      final sms = await drv.fetchSmsInbox();
      expect(sms.length, 12);
      expect(adapter.requestedPaths.where((p) => p == 'GET /web/v1/sms/inbox').length, 2);

      final led = await drv.fetchRouterLedEnabled();
      expect(led, isTrue);
    });
  });

  group('QuotaConfig flexible billing cycle math', () {
    test('automatically computes active cycle, remaining GB, daily budget, and alerts', () {
      final config = QuotaConfig(
        totalPackageGb: 300,
        cycleStartDate: DateTime(2026, 10, 5),
        cycleLengthDays: 30,
        baselineWanBytes: 10 * 1024 * 1024 * 1024, // 10 GB baseline
        manualOffsetGb: 200, // calibrated at 200 GB used
      );

      // 70 days after Oct 5 -> 2 full 30-day cycles elapsed -> active start is Dec 4
      final now = DateTime(2026, 12, 14);
      expect(config.activeCycleStart(now), DateTime(2026, 12, 4));
      expect(config.activeCycleEnd(now), DateTime(2027, 1, 3));
      expect(config.daysRemaining(now), 20);

      // Router counter increased by 50 GB since baseline -> 200 + 50 = 250 GB used
      final currentBytes = 60 * 1024 * 1024 * 1024;
      expect(config.computeUsedGb(currentBytes), closeTo(250.0, 0.01));
      expect(config.computeRemainingGb(currentBytes), closeTo(50.0, 0.01));
      expect(config.recommendedDailyGb(currentBytes, now), closeTo(2.5, 0.01));
      expect(config.activeAlertLevel(currentBytes), '80%');
    });
  });

  group('OuiVendorLookup', () {
    test('identifies known vendor and detects randomized MAC addresses', () {
      expect(OuiVendorLookup.lookupVendor('BC:3D:85:14:9A:01'), 'Samsung');
      expect(OuiVendorLookup.lookupVendor('F0:18:98:77:4C:22'), 'Apple');
      expect(OuiVendorLookup.isRandomizedMac('D2:4F:11:AB:90:3C'), isTrue);
      expect(OuiVendorLookup.isRandomizedMac('BC:3D:85:14:9A:01'), isFalse);
    });
  });

  group('SecurityAuditService', () {
    test('flags WPS enabled and weak admin password', () {
      final report = SecurityAuditService.evaluate(
        wifi: const WifiConfig(
          ssid24: 'Vodafone_4G',
          password24: '12345678',
          wpsEnabled: true,
        ),
        status: null,
        devices: const [],
        adminPasswordUsed: 'admin',
        appLockEnabled: false,
      );
      expect(report.score, lessThan(60));
      expect(report.items.any((i) => i.id == 'wps'), isTrue);
      expect(report.items.any((i) => i.id == 'admin_default'), isTrue);
    });
  });

  group('DemoRouterDriver stateful controls', () {
    test('blocks/unblocks device and applies QoS speed cap', () async {
      final driver = DemoRouterDriver();
      final login = await driver.login(username: 'admin', password: 'demo');
      expect(login.success, isTrue);

      final devices = await driver.fetchConnectedDevices();
      final target = devices.firstWhere((d) => !d.isAdminDevice && !d.isBlocked);

      final blockRes = await driver.blockDevice(target.mac);
      expect(blockRes.success, isTrue);
      final afterBlock = await driver.fetchConnectedDevices();
      expect(
        afterBlock.firstWhere((d) => d.normalizedMac == target.normalizedMac).isBlocked,
        isTrue,
      );

      final unblockRes = await driver.unblockDevice(target.mac);
      expect(unblockRes.success, isTrue);

      final qosRes = await driver.setDeviceSpeedLimit(
        mac: target.mac,
        ip: target.ip,
        downloadMbps: 5.0,
      );
      expect(qosRes.success, isTrue);
      final afterQos = await driver.fetchConnectedDevices();
      expect(
        afterQos.firstWhere((d) => d.normalizedMac == target.normalizedMac).downloadLimitMbps,
        5.0,
      );
    });
  });

  testWidgets('RouterPulseApp boots to Login and navigates Demo Mode tabs', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final controller = AppController(
      storage: _TestStorage(),
      discovery: _TestNetworkDiscovery(),
    );
    await controller.init();

    await tester.pumpWidget(RouterPulseApp(controller: controller));
    await tester.pump(const Duration(milliseconds: 300));

    expect(find.text('RouterPulse D2'), findsOneWidget);

    await tester.runAsync(() => controller.launchDemoMode());
    await tester.pump(const Duration(milliseconds: 300));

    expect(find.byType(NavigationBar), findsOneWidget);
    expect(find.text('المتصلين'), findsWidgets);

    // Switch to Devices tab
    await tester.tap(find.byIcon(Icons.devices_outlined));
    await tester.pump(const Duration(milliseconds: 200));
    expect(find.text('Galaxy-S24-Ultra'), findsOneWidget);

    // Switch to Wi-Fi tab
    await tester.tap(find.byIcon(Icons.wifi_outlined));
    await tester.pump(const Duration(milliseconds: 200));
    expect(find.text('QR'), findsOneWidget);

    // Switch to 4G LTE Signal tab
    await tester.tap(find.byIcon(Icons.cell_tower_outlined));
    await tester.pump(const Duration(milliseconds: 200));
    expect(find.text('RSRP'), findsOneWidget);

    // Switch to Tools tab
    await tester.tap(find.byIcon(Icons.tune_outlined));
    await tester.pump(const Duration(milliseconds: 200));
    expect(find.text('فحص أمان الشبكة'), findsOneWidget);

    await tester.runAsync(() => controller.disconnect());
    await tester.pump();
  });

  group('v1.3.0 root-cause regression tests', () {
    test('fresh-install loadProfiles is mutable and adoptWebViewSession succeeds', () async {
      SharedPreferences.setMockInitialValues({});
      final controller = AppController(
        storage: _TestStorage(),
        discovery: _TestNetworkDiscovery(),
      );
      await controller.init();

      final res = await controller.adoptWebViewSession(
        host: '192.168.0.1',
        useHttps: true,
        authToken: 'tok123',
      );
      expect(res.success, isTrue);
      expect(controller.isLoggedIn, isTrue);
      expect(controller.activeProfile.host, '192.168.0.1');
      expect(controller.activeProfile.useHttps, isTrue);

      // Verify profile persisted cleanly
      final reloaded = controller.storage.loadProfiles();
      expect(reloaded.isNotEmpty, isTrue);
      expect(reloaded.first.host, '192.168.0.1');

      await controller.disconnect();
    });

    test('fresh-install connect handles unreachable host without UnsupportedError', () async {
      SharedPreferences.setMockInitialValues({});
      final controller = AppController(
        storage: _TestStorage(),
        discovery: _TestNetworkDiscovery(),
      );
      await controller.init();

      final res = await controller.connect(
        profile: controller.activeProfile.copyWith(host: '127.0.0.1'),
        username: 'Vodafone',
        password: 'wrong',
        rememberCredentials: false,
      );
      expect(res.success, isFalse);
      expect(controller.loading, isFalse);
      expect(controller.lastError, isNotNull);
      expect(controller.lastError, isNot(contains('Unsupported')));
      await controller.disconnect();
    });

    testWidgets('adoptWebViewSession pops pushed route and renders HomeShell', (tester) async {
      SharedPreferences.setMockInitialValues({});
      final controller = AppController(
        storage: _TestStorage(),
        discovery: _TestNetworkDiscovery(),
      );
      await controller.init();

      await tester.pumpWidget(RouterPulseApp(controller: controller));
      await tester.pump(const Duration(milliseconds: 200));
      expect(find.text('RouterPulse D2'), findsOneWidget);

      // Push a simulated WebView route on top of LoginScreen
      final navState = tester.state<NavigatorState>(find.byType(Navigator));
      navState.push(
        MaterialPageRoute<void>(
          builder: (ctx) => Scaffold(
            body: Center(
              child: FilledButton(
                onPressed: () async {
                  final res = await controller.adoptWebViewSession(
                    host: '192.168.0.1',
                    useHttps: true,
                    authToken: 'live-session-tok',
                  );
                  if (res.success && ctx.mounted) {
                    Navigator.of(ctx).popUntil((r) => r.isFirst);
                  }
                },
                child: const Text('Adopt Session'),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Adopt Session'), findsOneWidget);

      await tester.runAsync(() async {
        await tester.tap(find.text('Adopt Session'));
        await Future<void>.delayed(const Duration(milliseconds: 100));
      });
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.byType(NavigationBar), findsOneWidget);

      await tester.runAsync(() => controller.disconnect());
      await tester.pump();
    });

    testWidgets('WifiScreen renders non-standard router securityMode and channels without asserting', (tester) async {
      SharedPreferences.setMockInitialValues({});
      final controller = AppController(
        storage: _TestStorage(),
        discovery: _TestNetworkDiscovery(),
      );
      await controller.init();
      await tester.runAsync(() async {
        await controller.launchDemoMode();
        await controller.updateWifi(
          const WifiConfig(
            ssid24: 'Vodafone_D2',
            password24: 'StrongPass123!',
            securityMode: 'WPA-PSK/WPA2-PSK',
            channel24: '7',
            channel5: '153',
            dualBandSupported: true,
          ),
        );
      });

      await tester.pumpWidget(
        ChangeNotifierProvider<AppController>.value(
          value: controller,
          child: const MaterialApp(
            locale: Locale('ar'),
            supportedLocales: [Locale('ar'), Locale('en')],
            localizationsDelegates: [
              GlobalMaterialLocalizations.delegate,
              GlobalWidgetsLocalizations.delegate,
              GlobalCupertinoLocalizations.delegate,
            ],
            home: Scaffold(body: WifiScreen()),
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 200));

      expect(find.text('WPA-PSK/WPA2-PSK'), findsOneWidget);
      expect(find.text('7'), findsOneWidget);
      await tester.scrollUntilVisible(
        find.text('153'),
        300,
        scrollable: find.byType(Scrollable).first,
      );
      expect(find.text('153'), findsOneWidget);

      await tester.runAsync(() => controller.disconnect());
      await tester.pump();
    });
  });

  group('v1.4.0 hidden Telnet toggle & bridge tests', () {
    test('GreenpacketD2Driver reads and toggles TelnetServiceEnable strictly LAN-only', () async {
      final server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(server.close);

      String telnetState = 'Disable';
      Map<String, dynamic>? postedBody;
      final adapter = _MockAdapter((opts) async {
        if (opts.uri.path == '/web/v1/setting/system/devicemanagement/config') {
          if (opts.method == 'GET') {
            return _jsonResponse({
              'code': 200,
              'msg': 'ok',
              'data': {
                'TelnetServiceEnable': telnetState,
                'SSHServiceEnable': 'Disable',
                'HttpFromWANEnable': 'Disable',
                'SSHFromWANEnable': 'Disable',
              },
            });
          }
          if (opts.method == 'POST') {
            postedBody = opts.data is Map
                ? (opts.data as Map).map((k, v) => MapEntry(k.toString(), v))
                : jsonDecode(opts.data.toString()) as Map<String, dynamic>;
            telnetState = postedBody!['TelnetServiceEnable']?.toString() ?? telnetState;
            return _jsonResponse({'code': 200, 'msg': 'ok', 'data': {}});
          }
        }
        return _jsonResponse({'code': 200, 'msg': 'ok', 'data': {}});
      });

      final dio = Dio(BaseOptions(validateStatus: (s) => s != null && s < 600))
        ..httpClientAdapter = adapter;

      final drv = GreenpacketD2Driver(
        profile: RouterProfile(
          id: 'telnet_t1',
          name: 'D2',
          host: '127.0.0.1',
          useHttps: true,
          username: 'Vodafone',
          telnetPort: server.port,
        ),
        dio: dio,
      );
      drv.adoptAuthenticatedSession(
        baseUrl: 'https://127.0.0.1',
        authToken: 'tok-telnet',
      );

      final initial = await drv.fetchRouterTelnetEnabled();
      expect(initial, isFalse);

      final res = await drv.setRouterTelnetEnabled(true);
      expect(res.success, isTrue);
      expect(postedBody, isNotNull);
      expect(postedBody!['TelnetServiceEnable'], 'Enable');
      expect(postedBody!['HttpFromWANEnable'], 'Disable');
      expect(postedBody!['SSHFromWANEnable'], 'Disable');
    });

    test('AppController toggles hidden Telnet and activates bridge in Demo Mode', () async {
      SharedPreferences.setMockInitialValues({});
      final controller = AppController(
        storage: _TestStorage(),
        discovery: _TestNetworkDiscovery(),
      );
      await controller.init();
      await controller.launchDemoMode();

      expect(controller.routerTelnetEnabled, isFalse);
      expect(controller.isTelnetBridgeActive, isFalse);

      final res = await controller.toggleRouterTelnet(true);
      expect(res.success, isTrue);
      expect(controller.routerTelnetEnabled, isTrue);
      expect(controller.isTelnetBridgeActive, isTrue);

      await controller.disconnect();
    });
  });

  group('v2.0.0 stability, quota, MAC filter, Wi-Fi QR, and Telnet accounting', () {
    test('QuotaConfig multi-day sum, range sum, todayUsageGb, and daily limit check', () {
      final today = DateTime(2026, 12, 25);
      final q = QuotaConfig(
        totalPackageGb: 300,
        cycleStartDate: DateTime(2026, 12, 1),
        dailyUsageGb: const {
          '2026-12-20': 2.5,
          '2026-12-22': 4.0,
          '2026-12-24': 3.5,
          '2026-12-25': 6.0,
        },
        dailyLimitEnabled: true,
        dailyLimitGb: 5.0,
      );

      expect(q.todayUsageGb(today), closeTo(6.0, 0.001));
      expect(q.isDailyLimitReached(today), isTrue);
      expect(q.sumSelectedDaysGb(['2026-12-20', '2026-12-24']), closeTo(6.0, 0.001));
      expect(
        q.entriesInRange(DateTime(2026, 12, 21), DateTime(2026, 12, 24)).length,
        2,
      );
      expect(
        q.sumRangeGb(DateTime(2026, 12, 22), DateTime(2026, 12, 25)),
        closeTo(13.5, 0.001),
      );
    });

    test('WifiConfig.qrPayload formats WPA, nopass, hidden, and escapes special chars', () {
      const cfg = WifiConfig(
        ssid24: 'Home;WiFi:1',
        password24: r'P@ss\word,1"',
        hidden24: false,
      );
      expect(
        cfg.qrPayload(),
        r'WIFI:T:WPA;S:Home\;WiFi\:1;P:P@ss\\word\,1\";;',
      );

      const openCfg = WifiConfig(ssid24: 'GuestNet', password24: '');
      final openPayload = openCfg.qrPayload();
      expect(openPayload, 'WIFI:T:nopass;S:GuestNet;;');
      expect(openPayload, isNot(contains('P:;')));
      expect(openPayload, isNot(contains('H:false;')));

      const hiddenCfg = WifiConfig(
        ssid24: 'HiddenNet',
        password24: 'secret123',
        hidden24: true,
      );
      expect(hiddenCfg.qrPayload(), 'WIFI:T:WPA;S:HiddenNet;P:secret123;H:true;;');
    });

    test('TelnetRouterHelper builds non-destructive RP_ACCT command and parses iptables output', () {
      final cmd = TelnetRouterHelper.buildPerIpAccountingCommand(['192.168.0.101', '192.168.0.102']);
      expect(cmd, contains('iptables -N RP_ACCT'));
      expect(cmd, contains('-j RETURN'));
      expect(cmd, isNot(contains('-j DROP')));
      expect(cmd, contains('RP_OK'));

      const sample = '''
Chain RP_ACCT (1 references)
 pkts bytes target     prot opt in     out     source               destination
  120  1048576 RETURN  all  --  *      *       0.0.0.0/0            192.168.0.101
   45   262144 RETURN  all  --  *      *       192.168.0.101        0.0.0.0/0
  200  2097152 RETURN  all  --  *      *       0.0.0.0/0            192.168.0.102
''';
      final parsed = TelnetRouterHelper.parseIptablesAccounting(
        sample,
        {'192.168.0.101', '192.168.0.102'},
      );
      expect(parsed['192.168.0.101']!.rx, 1048576);
      expect(parsed['192.168.0.101']!.tx, 262144);
      expect(parsed['192.168.0.102']!.rx, 2097152);
      expect(parsed['192.168.0.102']!.tx, 0);
    });

    test('GreenpacketD2Driver preserves sticky caches on transient empty responses', () async {
      bool failAll = false;
      final adapter = _MockAdapter((opts) async {
        if (failAll) {
          return _jsonResponse({'code': 200, 'msg': 'ok', 'data': {}});
        }
        switch (opts.uri.path) {
          case '/web/v1/setting/deviceinfo':
            return _jsonResponse({
              'code': 200,
              'msg': 'ok',
              'data': {'ProductModel': 'D2-220G1', 'IpAddress': '192.168.0.1'},
            });
          case '/web/v1/dashboard/waninfo':
            return _jsonResponse({
              'code': 200,
              'msg': 'ok',
              'data': {'IpAddress': '197.52.88.10', 'ConnectionUptimeSec': 3600},
            });
          case '/web/v1/setting/network/wan/gettraffic':
            return _jsonResponse({
              'code': 200,
              'msg': 'ok',
              'data': {
                'MonthlyRecvDataUsage': '20GB',
                'MonthlyTreanDataUsage': '5GB',
              },
            });
          case '/web/v1/dashboard/internetinfo':
            return _jsonResponse({
              'code': 200,
              'msg': 'ok',
              'data': {'Status': 'Connected', 'RSRP': '-82', 'SINR': '18'},
            });
          case '/web/v1/setting/host/hostsinfo':
            return _jsonResponse({
              'code': 200,
              'msg': 'ok',
              'data': {
                'OnlineItems': [
                  {
                    'MacAddress': 'BC:3D:85:14:9A:01',
                    'IpAddress': '192.168.0.101',
                    'HostName': 'MyPhone',
                  },
                ],
                'OfflineItems': [],
              },
            });
          default:
            return _jsonResponse({'code': 200, 'msg': 'ok', 'data': {}});
        }
      });

      final dio = Dio(BaseOptions(validateStatus: (s) => s != null && s < 600))
        ..httpClientAdapter = adapter;
      final drv = GreenpacketD2Driver(
        profile: const RouterProfile(
          id: 'cache_t1',
          name: 'D2',
          host: '192.168.0.1',
          useHttps: true,
          username: 'Vodafone',
        ),
        dio: dio,
      );
      drv.adoptAuthenticatedSession(baseUrl: 'https://192.168.0.1', authToken: 'tok');

      final st1 = await drv.fetchStatus();
      final sig1 = await drv.fetchLteSignal();
      final devs1 = await drv.fetchConnectedDevices();
      expect(st1.wanIp, '197.52.88.10');
      expect(sig1.rsrp, -82);
      expect(devs1.length, 1);

      failAll = true;
      final st2 = await drv.fetchStatus(lightweight: true);
      final sig2 = await drv.fetchLteSignal();
      final devs2 = await drv.fetchConnectedDevices();
      expect(st2.wanIp, '197.52.88.10');
      expect(st2.totalWanBytes, st1.totalWanBytes);
      expect(sig2.rsrp, -82);
      expect(devs2.length, 1);
      expect(devs2.first.hostname, 'MyPhone');
    });

    test('GreenpacketD2Driver applyMacFilter updates list BEFORE mode and syncs Wi-Fi filter', () async {
      final postOrder = <String>[];
      String fwMode = 'Disable';
      List<dynamic> fwItems = [];
      List<dynamic> wifiSettings = [
        {'Band': '2.4G', 'FilterMode': 'Disable', 'MacList': <String>[]},
      ];

      final adapter = _MockAdapter((opts) async {
        if (opts.uri.path == '/web/v1/setting/firewall/macblackwhilefilter') {
          if (opts.method == 'GET') {
            return _jsonResponse({'code': 200, 'msg': 'ok', 'data': {'Items': fwItems}});
          }
          postOrder.add('fw_list');
          final body = opts.data as Map;
          fwItems = List<dynamic>.from(body['Items'] as List);
          return _jsonResponse({'code': 200, 'msg': 'ok', 'data': {}});
        }
        if (opts.uri.path == '/web/v1/setting/firewall/macblackwhileconfig') {
          if (opts.method == 'GET') {
            return _jsonResponse({'code': 200, 'msg': 'ok', 'data': {'FwMacFilterMode': fwMode}});
          }
          postOrder.add('fw_mode');
          final body = opts.data as Map;
          fwMode = body['FwMacFilterMode'].toString();
          return _jsonResponse({'code': 200, 'msg': 'ok', 'data': {}});
        }
        if (opts.uri.path == '/web/v1/setting/wifi/macfilterconfig') {
          if (opts.method == 'GET') {
            return _jsonResponse({'code': 200, 'msg': 'ok', 'data': {'Settings': wifiSettings}});
          }
          postOrder.add('wifi_filter');
          final body = opts.data as Map;
          wifiSettings = List<dynamic>.from(body['Settings'] as List);
          return _jsonResponse({'code': 200, 'msg': 'ok', 'data': {}});
        }
        return _jsonResponse({'code': 200, 'msg': 'ok', 'data': {}});
      });

      final dio = Dio(BaseOptions(validateStatus: (s) => s != null && s < 600))
        ..httpClientAdapter = adapter;
      final drv = GreenpacketD2Driver(
        profile: const RouterProfile(
          id: 'mf_t1',
          name: 'D2',
          host: '192.168.0.1',
          useHttps: true,
          username: 'Vodafone',
        ),
        dio: dio,
      );
      drv.adoptAuthenticatedSession(baseUrl: 'https://192.168.0.1', authToken: 'tok');

      final wlRes = await drv.applyMacFilter(
        mode: MacFilterMode.whitelist,
        macs: ['BC:3D:85:14:9A:01'],
        macLabels: {'BC:3D:85:14:9A:01': 'AdminPhone'},
      );
      expect(wlRes.success, isTrue);
      expect(postOrder, ['fw_list', 'fw_mode', 'wifi_filter']);

      final state = await drv.fetchMacFilterState();
      expect(state.mode, MacFilterMode.whitelist);
      expect(state.macs, ['BC:3D:85:14:9A:01']);
      expect(fwMode, 'WhiteList');

      postOrder.clear();
      final blRes = await drv.applyMacFilter(
        mode: MacFilterMode.blacklist,
        macs: ['AA:BB:CC:DD:EE:FF'],
      );
      expect(blRes.success, isTrue);
      expect(postOrder, ['fw_list', 'fw_mode', 'wifi_filter']);
      final state2 = await drv.fetchMacFilterState();
      expect(state2.mode, MacFilterMode.blacklist);
      expect(state2.macs, ['AA:BB:CC:DD:EE:FF']);
    });

    test('GreenpacketD2Driver fetchWifiConfig extracts real SSID, ignores masked passwords, never fakes default', () async {
      final adapter = _MockAdapter((opts) async {
        switch (opts.uri.path) {
          case '/web/v1/setting/wifi/wlanapsetting':
            return _jsonResponse({
              'code': 200,
              'msg': 'ok',
              'data': {
                'Settings': [
                  {'Band': '2.4G', 'WifiSsid': 'RealHomeNet', 'Password': '********'},
                ],
              },
            });
          case '/web/v1/setting/wifi/wlanapsecurity':
            return _jsonResponse({
              'code': 200,
              'msg': 'ok',
              'data': {
                'Items': [
                  {'Band': '2.4G', 'AuthMode': 'WPA2-PSK', 'KeyPassphrase': '******'},
                ],
              },
            });
          default:
            return _jsonResponse({'code': 200, 'msg': 'ok', 'data': {}});
        }
      });

      final dio = Dio(BaseOptions(validateStatus: (s) => s != null && s < 600))
        ..httpClientAdapter = adapter;
      final drv = GreenpacketD2Driver(
        profile: const RouterProfile(
          id: 'wifi_t1',
          name: 'D2',
          host: '192.168.0.1',
          useHttps: true,
          username: 'Vodafone',
        ),
        dio: dio,
      );
      drv.adoptAuthenticatedSession(baseUrl: 'https://192.168.0.1', authToken: 'tok');

      final cfg = await drv.fetchWifiConfig();
      expect(cfg.ssid24, 'RealHomeNet');
      expect(cfg.ssid24, isNot('Vodafone_Home_4G'));
      expect(cfg.password24, isEmpty);
    });

    test('AppController tracks real byte deltas, triggers daily cap banner, and guards admin self-block', () async {
      SharedPreferences.setMockInitialValues({});
      final controller = AppController(
        storage: _TestStorage(),
        discovery: _TestNetworkDiscovery(),
      );
      await controller.init();
      await controller.launchDemoMode();

      await controller.updateQuotaConfig(
        controller.quotaConfig.copyWith(
          dailyLimitEnabled: true,
          dailyLimitGb: 0.001,
          dailyLimitAction: 'alert_only',
          lastDailyActionTriggeredDate: '',
          lastTrackedWanBytes: 1,
          lastTrackedDate: QuotaConfig.dateKey(DateTime.now()),
        ),
      );
      await controller.refreshLiveMetrics();
      expect(controller.dailyLimitAlertBanner, isNotNull);

      final adminDev = controller.devices.firstWhere((d) => d.isAdminDevice);
      final refused = await controller.blockDevice(adminDev);
      expect(refused.success, isFalse);

      final allowed = await controller.blockDevice(adminDev, allowAdminSelfBlock: true);
      expect(allowed.success, isTrue);

      await controller.disconnect();
    });

    testWidgets('showWifiQrDialog works when wifiConfig is null and uses detected SSID', (tester) async {
      SharedPreferences.setMockInitialValues({});
      final controller = AppController(
        storage: _TestStorage(),
        discovery: _TestNetworkDiscovery(),
      );
      await controller.init();
      expect(controller.wifiConfig, isNull);

      await tester.pumpWidget(
        ChangeNotifierProvider<AppController>.value(
          value: controller,
          child: MaterialApp(
            locale: const Locale('ar'),
            supportedLocales: const [Locale('ar'), Locale('en')],
            localizationsDelegates: const [
              GlobalMaterialLocalizations.delegate,
              GlobalWidgetsLocalizations.delegate,
              GlobalCupertinoLocalizations.delegate,
            ],
            home: Builder(
              builder: (ctx) => Scaffold(
                body: Center(
                  child: ElevatedButton(
                    onPressed: () => showWifiQrDialog(ctx, controller),
                    child: const Text('Open QR'),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Open QR'));
      await tester.pumpAndSettle();

      expect(find.text('Vodafone_Home_4G'), findsOneWidget);
      await tester.tap(find.text('إغلاق'));
      await tester.pumpAndSettle();
    });

    testWidgets('QuotaManagerScreen renders daily cap card and multi-day calculator', (tester) async {
      SharedPreferences.setMockInitialValues({});
      final controller = AppController(
        storage: _TestStorage(),
        discovery: _TestNetworkDiscovery(),
      );
      await controller.init();
      await tester.runAsync(() => controller.launchDemoMode());

      await tester.pumpWidget(
        ChangeNotifierProvider<AppController>.value(
          value: controller,
          child: const MaterialApp(
            locale: Locale('ar'),
            supportedLocales: [Locale('ar'), Locale('en')],
            localizationsDelegates: [
              GlobalMaterialLocalizations.delegate,
              GlobalWidgetsLocalizations.delegate,
              GlobalCupertinoLocalizations.delegate,
            ],
            home: QuotaManagerScreen(),
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 250));

      expect(find.text('الحد اليومي والإجراء التلقائي'), findsOneWidget);
      await tester.scrollUntilVisible(
        find.text('سجل استهلاك كل يوم على حدة (يوم بيوم)'),
        300,
        scrollable: find.byType(Scrollable).first,
      );
      expect(find.text('سجل استهلاك كل يوم على حدة (يوم بيوم)'), findsOneWidget);
      expect(find.text('إضافة يوم'), findsOneWidget);
      expect(find.text('تصفير السجل اليومي'), findsOneWidget);
      expect(find.text('تحديد عدة أيام'), findsOneWidget);
      expect(find.text('من تاريخ بداية'), findsOneWidget);

      await tester.runAsync(() => controller.disconnect());
      await tester.pump();
    });
  });

  group('v2.1.0 back-nav, quota sanitization, MAC verification, and honest Telnet', () {
    testWidgets('back button goes Devices -> Home -> instant logout to LoginScreen', (tester) async {
      SharedPreferences.setMockInitialValues({});
      final controller = AppController(
        storage: _TestStorage(),
        discovery: _TestNetworkDiscovery(),
      );
      await controller.init();
      await tester.pumpWidget(RouterPulseApp(controller: controller));
      await tester.pump(const Duration(milliseconds: 200));

      await tester.runAsync(() => controller.launchDemoMode());
      await tester.pump(const Duration(milliseconds: 250));
      expect(find.byType(NavigationBar), findsOneWidget);

      // Navigate to Devices tab
      await tester.tap(find.byIcon(Icons.devices_outlined));
      await tester.pump(const Duration(milliseconds: 200));
      expect(find.text('Galaxy-S24-Ultra'), findsOneWidget);

      // First back press: returns to Home tab (index 0)
      await tester.binding.handlePopRoute();
      await tester.pump(const Duration(milliseconds: 250));
      expect(controller.isLoggedIn, isTrue);
      expect(find.byType(NavigationBar), findsOneWidget);
      expect(find.text('المتصلين'), findsWidgets);

      // Second back press on Home tab: logs out immediately to LoginScreen
      await tester.binding.handlePopRoute();
      await tester.pump(const Duration(milliseconds: 250));
      expect(controller.isLoggedIn, isFalse);
      expect(find.text('RouterPulse D2'), findsOneWidget);
    });

    test('parseTrafficBytes, QuotaConfig.sanitized(), and Demo Mode storage isolation', () async {
      expect(GreenpacketD2Driver.parseTrafficBytes('171799G'), 0);
      expect(
        GreenpacketD2Driver.parseTrafficBytes('1,234.5 MB'),
        (1234.5 * 1024 * 1024).round(),
      );
      expect(
        GreenpacketD2Driver.parseTrafficBytes(42.5, unitHint: 'GB'),
        (42.5 * 1024 * 1024 * 1024).round(),
      );

      SharedPreferences.setMockInitialValues({});
      final storage = _TestStorage();
      await storage.init();
      await storage.saveQuotaConfig(
        QuotaConfig(
          totalPackageGb: 300,
          cycleStartDate: DateTime(2026, 12, 1),
          dailyUsageGb: const {
            '2026-12-25': 171799.0,
            '2026-12-24': 4.5,
          },
          lastTrackedWanBytes: 99999999999999999,
          lastTrackedDate: '2026-12-25',
        ),
      );

      final controller = AppController(
        storage: storage,
        discovery: _TestNetworkDiscovery(),
      );
      await controller.init();

      expect(controller.quotaConfig.dailyUsageGb.containsKey('2026-12-25'), isFalse);
      expect(controller.quotaConfig.dailyUsageGb['2026-12-24'], 4.5);
      expect(controller.quotaConfig.lastTrackedWanBytes, 0);

      // Launch Demo Mode: 7-day sample must NOT pollute real storage
      await controller.launchDemoMode();
      expect(controller.quotaConfig.dailyUsageGb.length, 7);
      expect(storage.loadQuotaConfig().dailyUsageGb, {'2026-12-24': 4.5});

      await controller.disconnect();
      expect(controller.quotaConfig.dailyUsageGb, {'2026-12-24': 4.5});
    });

    test('day-by-day delta tracking guards first anchor, drops, splits 3-day gap, and supports manual edits', () async {
      final prevOverrides = HttpOverrides.current;
      HttpOverrides.global = null;
      addTearDown(() => HttpOverrides.global = prevOverrides);

      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(server.close);

      double mockMonthlyGb = 100.0;
      server.listen((req) async {
        req.response.headers.contentType = ContentType.json;
        if (req.uri.path == '/web/v1/setting/network/wan/gettraffic') {
          req.response.write(jsonEncode({
            'code': 200,
            'msg': 'ok',
            'data': {'MonthlyRecvDataUsage': '${mockMonthlyGb}GB'},
          }));
        } else {
          req.response.write(jsonEncode({'code': 200, 'msg': 'ok', 'data': {}}));
        }
        await req.response.close();
      });

      SharedPreferences.setMockInitialValues({});
      final storage = _TestStorage();
      final controller = AppController(
        storage: storage,
        discovery: _TestNetworkDiscovery(),
      );
      await controller.init();

      final now = DateTime.now();
      final todayKey = QuotaConfig.dateKey(now);
      final dayMinus1 = QuotaConfig.dateKey(now.subtract(const Duration(days: 1)));
      final dayMinus2 = QuotaConfig.dateKey(now.subtract(const Duration(days: 2)));
      final dayMinus3 = QuotaConfig.dateKey(now.subtract(const Duration(days: 3)));
      final gbBytes = 1024 * 1024 * 1024;

      // Clear baseline and connect via local mock server
      await controller.updateQuotaConfig(
        QuotaConfig(
          totalPackageGb: 300,
          cycleStartDate: now,
          dailyUsageGb: const {},
          lastTrackedWanBytes: 0,
          lastTrackedDate: '',
        ),
      );
      await controller.adoptWebViewSession(
        host: '127.0.0.1:${server.port}',
        useHttps: false,
        authToken: 'tok',
      );
      // Wait deterministically for initial unawaited refreshAll() to finish
      for (var i = 0; i < 60 && controller.quotaConfig.lastTrackedWanBytes == 0; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 50));
      }

      // 1) First anchor (100 GB) must NOT dump 100 GB into today
      expect(controller.quotaConfig.todayUsageGb(now), 0.0);
      expect(controller.quotaConfig.lastTrackedWanBytes, 100 * gbBytes);

      // 2) Counter increase by +2 GB adds 2.0 GB to today (retry while initial refreshAll finishes)
      mockMonthlyGb = 102.0;
      for (var i = 0; i < 40; i++) {
        await controller.refreshLiveMetrics(force: true);
        if (controller.quotaConfig.lastTrackedWanBytes == 102 * gbBytes) break;
        await Future<void>.delayed(const Duration(milliseconds: 50));
      }
      expect(controller.quotaConfig.todayUsageGb(now), closeTo(2.0, 0.01));

      // 3) Counter drop from 102 GB to 50 GB (not < 2 GB) must NOT dump 50 GB
      mockMonthlyGb = 50.0;
      await controller.refreshLiveMetrics(force: true);
      expect(controller.quotaConfig.todayUsageGb(now), closeTo(2.0, 0.01));
      expect(controller.quotaConfig.lastTrackedWanBytes, 50 * gbBytes);

      // 4) 3-day gap with +9 GB splits 3.0 GB evenly across day-2, day-1, today
      await controller.updateQuotaConfig(
        controller.quotaConfig.copyWith(
          dailyUsageGb: const {},
          lastTrackedWanBytes: 50 * gbBytes,
          lastTrackedDate: dayMinus3,
        ),
      );
      mockMonthlyGb = 59.0;
      await controller.refreshLiveMetrics(force: true);
      expect(controller.quotaConfig.dailyUsageGb[dayMinus2], closeTo(3.0, 0.01));
      expect(controller.quotaConfig.dailyUsageGb[dayMinus1], closeTo(3.0, 0.01));
      expect(controller.quotaConfig.dailyUsageGb[todayKey], closeTo(3.0, 0.01));

      // 5) Manual day edit, delete, and clear history
      await controller.setManualDayUsage('2026-12-20', 7.25);
      expect(controller.quotaConfig.dailyUsageGb['2026-12-20'], 7.25);
      await controller.deleteDayUsage('2026-12-20');
      expect(controller.quotaConfig.dailyUsageGb.containsKey('2026-12-20'), isFalse);

      await controller.clearDailyUsageHistory();
      expect(controller.quotaConfig.dailyUsageGb, {todayKey: 0.0});
      expect(controller.quotaConfig.lastTrackedWanBytes, 59 * gbBytes);

      await controller.disconnect();
    });

    test('MAC filter drops ghost MACs, falls back to per-item POST, and rolls back empty Whitelist', () async {
      // 1) Ghost MAC filtering + per-item fallback recovery
      List<Map<String, dynamic>> fwItems = [];
      String fwMode = 'Disable';
      final adapter1 = _MockAdapter((opts) async {
        if (opts.uri.path == '/web/v1/setting/host/hostsinfo') {
          return _jsonResponse({
            'code': 200,
            'msg': 'ok',
            'data': {
              'OnlineItems': [
                {'MacAddress': '00:00:00:00:00:00', 'IpAddress': '192.168.0.73', 'HostName': 'Device'},
                {'MacAddress': 'FF:FF:FF:FF:FF:FF', 'IpAddress': '192.168.0.255', 'HostName': 'Broadcast'},
                {'MacAddress': '26:73:83:8C:4C:F7', 'IpAddress': '192.168.0.73', 'HostName': 'Samsung-Badawy'},
              ],
              'OfflineItems': [],
            },
          });
        }
        if (opts.uri.path == '/web/v1/setting/firewall/macblackwhilefilter') {
          if (opts.method == 'GET') {
            return _jsonResponse({'code': 200, 'msg': 'ok', 'data': {'Items': fwItems}});
          }
          final body = opts.data as Map;
          // Ignore full-list writes silently (simulate buggy firmware), accept per-item POST with MacAddress
          if (opts.method == 'POST' && !body.containsKey('Items') && body.containsKey('MacAddress')) {
            fwItems = [
              {'MacAddress': body['MacAddress'].toString(), 'Status': 'Enable'},
            ];
          }
          return _jsonResponse({'code': 200, 'msg': 'ok', 'data': {}});
        }
        if (opts.uri.path == '/web/v1/setting/firewall/macblackwhileconfig') {
          if (opts.method == 'GET') {
            return _jsonResponse({'code': 200, 'msg': 'ok', 'data': {'FwMacFilterMode': fwMode}});
          }
          fwMode = (opts.data as Map)['FwMacFilterMode'].toString();
          return _jsonResponse({'code': 200, 'msg': 'ok', 'data': {}});
        }
        return _jsonResponse({'code': 200, 'msg': 'ok', 'data': {}});
      });

      final dio1 = Dio(BaseOptions(validateStatus: (s) => s != null && s < 600))
        ..httpClientAdapter = adapter1;
      final drv1 = GreenpacketD2Driver(
        profile: const RouterProfile(
          id: 'mf_v21',
          name: 'D2',
          host: '192.168.0.1',
          useHttps: true,
          username: 'Vodafone',
        ),
        dio: dio1,
      );
      drv1.adoptAuthenticatedSession(baseUrl: 'https://192.168.0.1', authToken: 'tok');

      final devs = await drv1.fetchConnectedDevices();
      expect(devs.map((d) => d.normalizedMac).toList(), ['26:73:83:8C:4C:F7']);

      final recovered = await drv1.applyMacFilter(
        mode: MacFilterMode.blacklist,
        macs: ['26:73:83:8C:4C:F7'],
      );
      expect(recovered.success, isTrue);
      expect(fwItems.length, 1);

      // 2) All list writes silently dropped -> Whitelist MUST roll mode back to Disable and fail
      String fwMode2 = 'Disable';
      final adapter2 = _MockAdapter((opts) async {
        if (opts.uri.path == '/web/v1/setting/firewall/macblackwhilefilter') {
          return _jsonResponse({'code': 200, 'msg': 'ok', 'data': {'Items': []}});
        }
        if (opts.uri.path == '/web/v1/setting/firewall/macblackwhileconfig') {
          if (opts.method == 'GET') {
            return _jsonResponse({'code': 200, 'msg': 'ok', 'data': {'FwMacFilterMode': fwMode2}});
          }
          fwMode2 = (opts.data as Map)['FwMacFilterMode'].toString();
          return _jsonResponse({'code': 200, 'msg': 'ok', 'data': {}});
        }
        return _jsonResponse({'code': 200, 'msg': 'ok', 'data': {}});
      });
      final dio2 = Dio(BaseOptions(validateStatus: (s) => s != null && s < 600))
        ..httpClientAdapter = adapter2;
      final drv2 = GreenpacketD2Driver(
        profile: const RouterProfile(
          id: 'mf_v21_rb',
          name: 'D2',
          host: '192.168.0.1',
          useHttps: true,
          username: 'Vodafone',
        ),
        dio: dio2,
      );
      drv2.adoptAuthenticatedSession(baseUrl: 'https://192.168.0.1', authToken: 'tok');

      final rolledBack = await drv2.applyMacFilter(
        mode: MacFilterMode.whitelist,
        macs: ['26:73:83:8C:4C:F7'],
      );
      expect(rolledBack.success, isFalse);
      expect(fwMode2, 'Disable');
    });

    test('Telnet honestly fails if firmware reverts Disable or keeps LAN ports closed', () async {
      // Case 1: GET reverts to Disable after POST
      final adapterRevert = _MockAdapter((opts) async {
        if (opts.uri.path == '/web/v1/setting/system/devicemanagement/config') {
          if (opts.method == 'GET') {
            return _jsonResponse({
              'code': 200,
              'msg': 'ok',
              'data': {'TelnetServiceEnable': 'Disable'},
            });
          }
          return _jsonResponse({'code': 200, 'msg': 'ok', 'data': {}});
        }
        return _jsonResponse({'code': 200, 'msg': 'ok', 'data': {}});
      });
      final dioRevert = Dio(BaseOptions(validateStatus: (s) => s != null && s < 600))
        ..httpClientAdapter = adapterRevert;
      final drvRevert = GreenpacketD2Driver(
        profile: const RouterProfile(
          id: 'tel_rev',
          name: 'D2',
          host: '127.0.0.1',
          useHttps: true,
          username: 'Vodafone',
          telnetPort: 19923,
        ),
        dio: dioRevert,
      );
      drvRevert.adoptAuthenticatedSession(baseUrl: 'https://127.0.0.1', authToken: 'tok');
      final revRes = await drvRevert.setRouterTelnetEnabled(true);
      expect(revRes.success, isFalse);

      // Case 2: GET persists Enable, but ports 23/2323/8023/19923 remain closed
      String persisted = 'Disable';
      final adapterClosed = _MockAdapter((opts) async {
        if (opts.uri.path == '/web/v1/setting/system/devicemanagement/config') {
          if (opts.method == 'GET') {
            return _jsonResponse({
              'code': 200,
              'msg': 'ok',
              'data': {'TelnetServiceEnable': persisted},
            });
          }
          persisted = (opts.data as Map)['TelnetServiceEnable'].toString();
          return _jsonResponse({'code': 200, 'msg': 'ok', 'data': {}});
        }
        return _jsonResponse({'code': 200, 'msg': 'ok', 'data': {}});
      });
      final dioClosed = Dio(BaseOptions(validateStatus: (s) => s != null && s < 600))
        ..httpClientAdapter = adapterClosed;
      final drvClosed = GreenpacketD2Driver(
        profile: const RouterProfile(
          id: 'tel_cls',
          name: 'D2',
          host: '127.0.0.1',
          useHttps: true,
          username: 'Vodafone',
          telnetPort: 19923,
        ),
        dio: dioClosed,
      );
      drvClosed.adoptAuthenticatedSession(baseUrl: 'https://127.0.0.1', authToken: 'tok');
      final clsRes = await drvClosed.setRouterTelnetEnabled(true);
      expect(clsRes.success, isFalse);
      expect(persisted, 'Enable');
    });
  });

  group('v2.2.0 online MAC UI, auto-learning, 4-shape Wi-Fi MAC, strict FW, and high-res daily usage', () {
    test('high-res sessionBytes daily tracking, zero double-counting, seedTodayFromSessionBytes, and formatGb', () async {
      final prevOverrides = HttpOverrides.current;
      HttpOverrides.global = null;
      addTearDown(() => HttpOverrides.global = prevOverrides);

      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(server.close);

      String mockMonthly = '100GB';
      String mockSession = '10MB';
      server.listen((req) async {
        req.response.headers.contentType = ContentType.json;
        if (req.uri.path == '/web/v1/setting/network/wan/gettraffic') {
          req.response.write(jsonEncode({
            'code': 200,
            'msg': 'ok',
            'data': {
              'MonthlyRecvDataUsage': mockMonthly,
              'CurrentRecvVolume': mockSession,
            },
          }));
        } else {
          req.response.write(jsonEncode({'code': 200, 'msg': 'ok', 'data': {}}));
        }
        await req.response.close();
      });

      SharedPreferences.setMockInitialValues({});
      final storage = _TestStorage();
      final controller = AppController(
        storage: storage,
        discovery: _TestNetworkDiscovery(),
      );
      await controller.init();

      final now = DateTime.now();
      final gbBytes = 1024 * 1024 * 1024;
      final expected10Mb = GreenpacketD2Driver.parseTrafficBytes('10MB');
      final expected103Mb = GreenpacketD2Driver.parseTrafficBytes('10.3MB');
      final expected11Mb = GreenpacketD2Driver.parseTrafficBytes('11MB');

      await controller.updateQuotaConfig(
        QuotaConfig(
          totalPackageGb: 300,
          cycleStartDate: now,
          dailyUsageGb: const {},
          lastTrackedWanBytes: 0,
          lastTrackedDate: '',
        ),
      );
      await controller.adoptWebViewSession(
        host: '127.0.0.1:${server.port}',
        useHttps: false,
        authToken: 'tok-v22',
      );

      for (var i = 0; i < 60; i++) {
        if (controller.quotaConfig.lastTrackedWanBytes == 100 * gbBytes &&
            controller.status?.sessionBytes == expected10Mb) {
          break;
        }
        await Future<void>.delayed(const Duration(milliseconds: 50));
      }
      expect(controller.quotaConfig.todayUsageGb(now), 0.0);
      expect(controller.quotaConfig.lastTrackedWanBytes, 100 * gbBytes);

      // +300 KB session delta while monthly stays flat at 100GB
      mockSession = '10.3MB';
      for (var i = 0; i < 40; i++) {
        await controller.refreshLiveMetrics(force: true);
        if (controller.status?.sessionBytes == expected103Mb) break;
        await Future<void>.delayed(const Duration(milliseconds: 50));
      }
      final afterSession = controller.quotaConfig.todayUsageGb(now);
      expect(afterSession, closeTo(0.000293, 0.00002));
      expect(Formatters.formatGb(afterSession), '0.3 MB');

      // Monthly steps up by +0.001 GB (~1048 KB): reconcile pending ~300 KB with zero double-counting
      mockMonthly = '100.001GB';
      mockSession = '11MB';
      final expectedMonthly = GreenpacketD2Driver.parseTrafficBytes('100.001GB');
      for (var i = 0; i < 40; i++) {
        await controller.refreshLiveMetrics(force: true);
        if (controller.quotaConfig.lastTrackedWanBytes == expectedMonthly) break;
        await Future<void>.delayed(const Duration(milliseconds: 50));
      }
      expect(controller.quotaConfig.todayUsageGb(now), closeTo(0.001, 0.00005));

      // Seed today from sessionBytes (11 MB)
      expect(controller.status?.sessionBytes, expected11Mb);
      await controller.seedTodayFromSessionBytes();
      expect(controller.quotaConfig.todayUsageGb(now), closeTo(expected11Mb / gbBytes, 0.00005));

      await controller.disconnect();
    });

    test('Wi-Fi MAC filter supports Map, empty List, and non-empty List shapes with rich failure diagnostics', () async {
      const targetMac = '26:73:83:8C:4C:F7';

      GreenpacketD2Driver makeDriver(
        Future<ResponseBody> Function(RequestOptions options) handler,
        String id,
      ) {
        final dio = Dio(BaseOptions(validateStatus: (s) => s != null && s < 600))
          ..httpClientAdapter = _MockAdapter(handler);
        return GreenpacketD2Driver(
          profile: RouterProfile(
            id: id,
            name: 'D2',
            host: '192.168.0.1',
            useHttps: true,
            username: 'Vodafone',
          ),
          dio: dio,
        )..adoptAuthenticatedSession(baseUrl: 'https://192.168.0.1', authToken: 'tok');
      }

      // Shape B: Settings is a Map
      Map<String, dynamic> mapSettings = {'FilterMode': 'Disable', 'MacList': <String>[]};
      final drvMap = makeDriver((opts) async {
        if (opts.uri.path == '/web/v1/setting/wifi/macfilterconfig') {
          if (opts.method == 'GET') {
            return _jsonResponse({'code': 200, 'msg': 'ok', 'data': {'Settings': mapSettings}});
          }
          final body = opts.data as Map;
          if (body['Settings'] is Map) {
            mapSettings = Map<String, dynamic>.from(body['Settings'] as Map);
          }
          return _jsonResponse({'code': 200, 'msg': 'ok', 'data': {}});
        }
        return _jsonResponse({'code': 200, 'msg': 'ok', 'data': {}});
      }, 'wifi_map');
      final resMap = await drvMap.applyMacFilter(mode: MacFilterMode.blacklist, macs: [targetMac]);
      expect(resMap.success, isTrue);
      final stMap = await drvMap.fetchMacFilterState();
      expect(stMap.macs, contains(targetMac));

      // Shape C: Settings is empty List []
      List<dynamic> emptySettings = [];
      final drvEmpty = makeDriver((opts) async {
        if (opts.uri.path == '/web/v1/setting/wifi/macfilterconfig') {
          if (opts.method == 'GET') {
            return _jsonResponse({'code': 200, 'msg': 'ok', 'data': {'Settings': emptySettings}});
          }
          final body = opts.data as Map;
          if (body['Settings'] is List) {
            emptySettings = List<dynamic>.from(body['Settings'] as List);
          }
          return _jsonResponse({'code': 200, 'msg': 'ok', 'data': {}});
        }
        return _jsonResponse({'code': 200, 'msg': 'ok', 'data': {}});
      }, 'wifi_empty');
      final resEmpty = await drvEmpty.applyMacFilter(mode: MacFilterMode.blacklist, macs: [targetMac]);
      expect(resEmpty.success, isTrue);
      final stEmpty = await drvEmpty.fetchMacFilterState();
      expect(stEmpty.macs, contains(targetMac));

      // Shape A: Settings is non-empty List
      List<dynamic> listSettings = [
        {'Band': '2.4G', 'FilterMode': 'Disable', 'MacList': <String>[]},
      ];
      final drvList = makeDriver((opts) async {
        if (opts.uri.path == '/web/v1/setting/wifi/macfilterconfig') {
          if (opts.method == 'GET') {
            return _jsonResponse({'code': 200, 'msg': 'ok', 'data': {'Settings': listSettings}});
          }
          final body = opts.data as Map;
          if (body['Settings'] is List) {
            listSettings = List<dynamic>.from(body['Settings'] as List);
          }
          return _jsonResponse({'code': 200, 'msg': 'ok', 'data': {}});
        }
        return _jsonResponse({'code': 200, 'msg': 'ok', 'data': {}});
      }, 'wifi_list');
      final resList = await drvList.applyMacFilter(mode: MacFilterMode.whitelist, macs: [targetMac]);
      expect(resList.success, isTrue);
      final stList = await drvList.fetchMacFilterState();
      expect(stList.macs, contains(targetMac));

      // Failing mock must emit rich diagnostics (never bare wifi=[])
      final drvFail = makeDriver((opts) async {
        if (opts.uri.path == '/web/v1/setting/wifi/macfilterconfig') {
          return _jsonResponse({'code': 200, 'msg': 'ok', 'data': {'Settings': []}});
        }
        if (opts.uri.path == '/web/v1/setting/firewall/macblackwhileconfig') {
          return _jsonResponse({'code': 200, 'msg': 'ok', 'data': {'FwMacFilterMode': 'Disable'}});
        }
        return _jsonResponse({'code': 200, 'msg': 'ok', 'data': {'Items': []}});
      }, 'wifi_fail');
      final resFail = await drvFail.applyMacFilter(mode: MacFilterMode.blacklist, macs: [targetMac]);
      expect(resFail.success, isFalse);
      expect(resFail.messageAr, contains('wifi='));
      expect(resFail.messageAr, isNot(contains('wifi=[]')));
    });

    test('strict firewall MAC filter rejects extra keys and accepts minimal MacAddress item', () async {
      const targetMac = '26:73:83:8C:4C:F7';
      String fwMode = 'Disable';
      List<Map<String, dynamic>> fwItems = [];
      const forbiddenKeys = {
        'DeviceName',
        'FilterMode',
        'Enable',
        'Status',
        'Description',
        'HostName',
      };

      final dio = Dio(BaseOptions(validateStatus: (s) => s != null && s < 600))
        ..httpClientAdapter = _MockAdapter((opts) async {
          if (opts.uri.path == '/web/v1/setting/firewall/macblackwhileconfig') {
            if (opts.method == 'GET') {
              return _jsonResponse({'code': 200, 'msg': 'ok', 'data': {'FwMacFilterMode': fwMode}});
            }
            fwMode = (opts.data as Map)['FwMacFilterMode'].toString();
            return _jsonResponse({'code': 200, 'msg': 'ok', 'data': {}});
          }
          if (opts.uri.path == '/web/v1/setting/firewall/macblackwhilefilter') {
            if (opts.method == 'GET') {
              return _jsonResponse({'code': 200, 'msg': 'ok', 'data': {'Items': fwItems}});
            }
            final body = opts.data as Map;
            if (body.containsKey('Items') && body['Items'] is List) {
              final items = body['Items'] as List;
              final clean = items.every(
                (e) =>
                    e is Map &&
                    e.keys.every((k) => !forbiddenKeys.contains(k.toString())) &&
                    e.containsKey('MacAddress'),
              );
              if (clean) {
                fwItems = items
                    .map((e) => (e as Map).map((k, v) => MapEntry(k.toString(), v)))
                    .toList();
                return _jsonResponse({'code': 200, 'msg': 'ok', 'data': {}});
              }
              return _jsonResponse({'code': 400, 'msg': 'Unexpected extra field', 'data': {}});
            }
            if (body.keys.every((k) => !forbiddenKeys.contains(k.toString())) &&
                body['MacAddress'] is String) {
              fwItems = [
                {'MacAddress': body['MacAddress'].toString()},
              ];
              return _jsonResponse({'code': 200, 'msg': 'ok', 'data': {}});
            }
            return _jsonResponse({'code': 400, 'msg': 'Rejected extra field', 'data': {}});
          }
          return _jsonResponse({'code': 200, 'msg': 'ok', 'data': {}});
        });

      final drv = GreenpacketD2Driver(
        profile: const RouterProfile(
          id: 'strict_fw',
          name: 'D2',
          host: '192.168.0.1',
          useHttps: true,
          username: 'Vodafone',
        ),
        dio: dio,
      )..adoptAuthenticatedSession(baseUrl: 'https://192.168.0.1', authToken: 'tok');

      final res = await drv.applyMacFilter(mode: MacFilterMode.blacklist, macs: [targetMac]);
      expect(res.success, isTrue);
      expect(fwItems.length, 1);
      expect(fwItems.first['MacAddress'], targetMac.toLowerCase());
    });

    test('auto-learned MAC schema deduplicates, persists, replays single-item and band-list templates', () async {
      SharedPreferences.setMockInitialValues({});
      final storage = _TestStorage();
      await storage.init();

      final customSchema = <String, dynamic>{
        'url': '/web/v1/setting/custom/macacl',
        'method': 'POST',
        'macCase': 'hyphen',
        'bodyTemplate': {'TargetMac': '{{MAC}}', 'Action': 'deny'},
      };
      await storage.saveLearnedMacSchema(customSchema);
      await storage.saveLearnedMacSchema({
        ...customSchema,
        'learnedAt': '2026-12-25T12:00:00Z',
      });
      final saved = storage.loadLearnedMacSchemas();
      expect(saved.length, 1);
      expect(saved.first['url'], '/web/v1/setting/custom/macacl');

      // 1) Replay single-item custom schema FIRST with hyphenated MAC
      final calls = <String>[];
      Map<String, dynamic>? capturedSingle;
      bool customWritten = false;
      final dio1 = Dio(BaseOptions(validateStatus: (s) => s != null && s < 600))
        ..httpClientAdapter = _MockAdapter((opts) async {
          calls.add('${opts.method} ${opts.uri.path}');
          if (opts.uri.path == '/web/v1/setting/custom/macacl') {
            capturedSingle = Map<String, dynamic>.from(opts.data as Map);
            customWritten = true;
            return _jsonResponse({'code': 200, 'msg': 'ok', 'data': {}});
          }
          if (opts.uri.path == '/web/v1/setting/firewall/macblackwhilefilter' && opts.method == 'GET') {
            return _jsonResponse({
              'code': 200,
              'msg': 'ok',
              'data': {
                'Items': customWritten
                    ? [
                        {'MacAddress': '26:73:83:8C:4C:F7'},
                      ]
                    : [],
              },
            });
          }
          return _jsonResponse({'code': 200, 'msg': 'ok', 'data': {}});
        });
      final drv1 = GreenpacketD2Driver(
        profile: const RouterProfile(
          id: 'learn_single',
          name: 'D2',
          host: '192.168.0.1',
          useHttps: true,
          username: 'Vodafone',
        ),
        dio: dio1,
        learnedMacSchemas: saved,
      )..adoptAuthenticatedSession(baseUrl: 'https://192.168.0.1', authToken: 'tok');

      final res1 = await drv1.applyMacFilter(
        mode: MacFilterMode.blacklist,
        macs: ['26:73:83:8C:4C:F7'],
      );
      expect(
        res1.success,
        isTrue,
        reason: 'msg=${res1.messageAr} calls=$calls captured=$capturedSingle saved=$saved',
      );
      expect(calls.first, 'POST /web/v1/setting/custom/macacl');
      expect(capturedSingle?['TargetMac'], '26-73-83-8c-4c-f7');

      // 2) Replay Settings band-list schema with 2 MACs and updated FilterMode
      Map<String, dynamic>? capturedBand;
      List<dynamic> storedSettings = [];
      final bandSchema = <String, dynamic>{
        'url': '/web/v1/setting/wifi/macfilterconfig',
        'method': 'POST',
        'macCase': 'lower',
        'bodyTemplate': {
          'Settings': [
            {
              'Band': '2.4G',
              'FilterMode': 'BlackList',
              'MacList': ['{{MAC}}'],
            },
          ],
        },
      };
      final dio2 = Dio(BaseOptions(validateStatus: (s) => s != null && s < 600))
        ..httpClientAdapter = _MockAdapter((opts) async {
          if (opts.uri.path == '/web/v1/setting/wifi/macfilterconfig') {
            if (opts.method == 'GET') {
              return _jsonResponse({'code': 200, 'msg': 'ok', 'data': {'Settings': storedSettings}});
            }
            capturedBand = Map<String, dynamic>.from(opts.data as Map);
            storedSettings = List<dynamic>.from(capturedBand!['Settings'] as List);
            return _jsonResponse({'code': 200, 'msg': 'ok', 'data': {}});
          }
          return _jsonResponse({'code': 200, 'msg': 'ok', 'data': {}});
        });
      final drv2 = GreenpacketD2Driver(
        profile: const RouterProfile(
          id: 'learn_band',
          name: 'D2',
          host: '192.168.0.1',
          useHttps: true,
          username: 'Vodafone',
        ),
        dio: dio2,
        learnedMacSchemas: [bandSchema],
      )..adoptAuthenticatedSession(baseUrl: 'https://192.168.0.1', authToken: 'tok');

      final res2 = await drv2.applyMacFilter(
        mode: MacFilterMode.whitelist,
        macs: ['26:73:83:8C:4C:F7', 'AA:BB:CC:DD:EE:11'],
      );
      expect(res2.success, isTrue);
      final postedFirst = (capturedBand?['Settings'] as List).first as Map;
      expect(postedFirst['FilterMode'], 'WhiteList');
      expect(postedFirst['MacList'], ['26:73:83:8c:4c:f7', 'aa:bb:cc:dd:ee:11']);
    });

    testWidgets('DevicesScreen MAC filter sheet separates online vs offline devices and filters online only', (tester) async {
      tester.view.physicalSize = const Size(1080, 2400);
      tester.view.devicePixelRatio = 2.0;
      addTearDown(tester.view.reset);

      SharedPreferences.setMockInitialValues({});
      final controller = AppController(
        storage: _TestStorage(),
        discovery: _TestNetworkDiscovery(),
      );
      await controller.init();
      await tester.runAsync(() async {
        await controller.launchDemoMode();
        await controller.applyMacFilter(
          mode: MacFilterMode.blacklist,
          macs: ['AA:11:22:33:44:55'],
        );
      });

      await tester.pumpWidget(
        ChangeNotifierProvider<AppController>.value(
          value: controller,
          child: const MaterialApp(
            locale: Locale('ar'),
            supportedLocales: [Locale('ar'), Locale('en')],
            localizationsDelegates: [
              GlobalMaterialLocalizations.delegate,
              GlobalWidgetsLocalizations.delegate,
              GlobalCupertinoLocalizations.delegate,
            ],
            home: Scaffold(body: DevicesScreen()),
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 250));

      await tester.tap(find.text('القائمة البيضاء / السوداء'));
      await tester.pumpAndSettle();

      expect(find.textContaining('🟢 الأجهزة المتصلة الآن'), findsOneWidget);
      expect(find.text('متصل الآن'), findsWidgets);

      final sheetScroll = find.descendant(
        of: find.byType(DraggableScrollableSheet),
        matching: find.byWidgetPredicate(
          (w) => w is Scrollable && w.axisDirection == AxisDirection.down,
        ),
      );
      await tester.scrollUntilVisible(
        find.textContaining('⚪ أجهزة غير متصلة / محفوظة'),
        250,
        scrollable: sheetScroll,
      );
      expect(find.textContaining('⚪ أجهزة غير متصلة / محفوظة'), findsOneWidget);

      await tester.scrollUntilVisible(
        find.textContaining('المتصلين الآن فقط'),
        -250,
        scrollable: sheetScroll,
      );
      await tester.tap(find.textContaining('المتصلين الآن فقط'));
      await tester.pumpAndSettle();

      expect(find.textContaining('🟢 الأجهزة المتصلة الآن'), findsOneWidget);
      expect(find.textContaining('⚪ أجهزة غير متصلة / محفوظة'), findsNothing);

      await tester.runAsync(() => controller.disconnect());
      await tester.pump();
    });

    testWidgets('RouterWebViewScreen renders title and helperMacs copy strip cleanly', (tester) async {
      SharedPreferences.setMockInitialValues({});
      final controller = AppController(
        storage: _TestStorage(),
        discovery: _TestNetworkDiscovery(),
      );
      await controller.init();

      await tester.pumpWidget(
        ChangeNotifierProvider<AppController>.value(
          value: controller,
          child: const MaterialApp(
            locale: Locale('ar'),
            supportedLocales: [Locale('ar'), Locale('en')],
            localizationsDelegates: [
              GlobalMaterialLocalizations.delegate,
              GlobalWidgetsLocalizations.delegate,
              GlobalCupertinoLocalizations.delegate,
            ],
            home: RouterWebViewScreen(
              initialUrl: 'https://192.168.0.1',
              helperMacs: ['26:73:83:8C:4C:F7'],
            ),
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 200));

      expect(find.text('صفحة الراوتر'), findsOneWidget);
      expect(find.text('26:73:83:8C:4C:F7'), findsOneWidget);
    });
  });
}
