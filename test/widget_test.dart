import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:router_pulse/app.dart';
import 'package:router_pulse/core/storage/local_storage_service.dart';
import 'package:router_pulse/core/utils/oui_vendor_lookup.dart';
import 'package:router_pulse/drivers/demo_router_driver.dart';
import 'package:router_pulse/drivers/greenpacket_d2_driver.dart';
import 'package:router_pulse/models/quota_config.dart';
import 'package:router_pulse/models/router_profile.dart';
import 'package:router_pulse/models/wifi_config.dart';
import 'package:router_pulse/providers/app_controller.dart';
import 'package:router_pulse/services/network_discovery_service.dart';
import 'package:router_pulse/services/security_audit_service.dart';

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
}
