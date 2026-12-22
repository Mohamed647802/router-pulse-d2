import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:router_pulse/app.dart';
import 'package:router_pulse/core/storage/local_storage_service.dart';
import 'package:router_pulse/core/utils/oui_vendor_lookup.dart';
import 'package:router_pulse/drivers/demo_router_driver.dart';
import 'package:router_pulse/models/quota_config.dart';
import 'package:router_pulse/models/wifi_config.dart';
import 'package:router_pulse/providers/app_controller.dart';
import 'package:router_pulse/services/network_discovery_service.dart';
import 'package:router_pulse/services/security_audit_service.dart';

class _TestNetworkDiscovery extends NetworkDiscoveryService {
  @override
  Future<LocalNetworkInfo> detectLocalNetwork() async {
    return const LocalNetworkInfo(
      gatewayIp: '192.168.1.1',
      deviceIp: '192.168.1.101',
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

void main() {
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
