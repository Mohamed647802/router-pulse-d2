import '../models/connected_device.dart';
import '../models/lte_signal_info.dart';
import '../models/network_tools_models.dart';
import '../models/router_capabilities.dart';
import '../models/router_profile.dart';
import '../models/router_status.dart';
import '../models/sms_message.dart';
import '../models/wifi_config.dart';

class DriverActionResult {
  final bool success;
  final String messageAr;
  final String messageEn;
  final bool sessionConflict;

  const DriverActionResult({
    required this.success,
    required this.messageAr,
    required this.messageEn,
    this.sessionConflict = false,
  });

  factory DriverActionResult.ok(String ar, String en) =>
      DriverActionResult(success: true, messageAr: ar, messageEn: en);

  factory DriverActionResult.fail(String ar, String en) =>
      DriverActionResult(success: false, messageAr: ar, messageEn: en);

  factory DriverActionResult.conflict(String ar, String en) =>
      DriverActionResult(
        success: false,
        messageAr: ar,
        messageEn: en,
        sessionConflict: true,
      );
}

/// Extensible RouterDriver interface.
/// Implement this class to add support for additional routers (WE Huawei/ZTE, MikroTik, OpenWrt, etc.).
abstract class RouterDriver {
  RouterProfile get profile;
  bool get isDemo;
  bool get isAuthenticated;
  RouterCapabilities get capabilities;
  List<EndpointLogEntry> get inspectorLogs;

  Future<DriverActionResult> login({
    required String username,
    required String password,
    String? telnetPassword,
    bool forceLogin = false,
  });

  Future<void> logout();
  Future<bool> keepSessionAlive();

  Future<RouterStatus> fetchStatus({bool lightweight = false});
  Future<LteSignalInfo> fetchLteSignal({bool lightweight = false});
  Future<List<ConnectedDevice>> fetchConnectedDevices({bool lightweight = false});
  Future<List<String>> fetchBlockedMacs();
  Future<MacFilterState> fetchMacFilterState() async => const MacFilterState();
  Future<DriverActionResult> applyMacFilter({
    required MacFilterMode mode,
    required List<String> macs,
    Map<String, String> macLabels = const {},
  }) async =>
      DriverActionResult.fail('غير مدعوم على هذا الموديل', 'Not supported on this model');

  Future<DriverActionResult> blockDevice(String mac, {String? deviceName});
  Future<DriverActionResult> unblockDevice(String mac);

  Future<DriverActionResult> setDeviceSpeedLimit({
    required String mac,
    required String ip,
    double? downloadMbps,
    double? uploadMbps,
  });

  Future<WifiConfig> fetchWifiConfig();
  Future<DriverActionResult> updateWifiConfig(WifiConfig config);

  Future<DriverActionResult> setMobileDataEnabled(bool enabled);
  Future<DriverActionResult> setNetworkMode(String mode);
  Future<DriverActionResult> setLteBandLock(List<String> bands);
  Future<DriverActionResult> updateApn({
    required String apnName,
    required String username,
    required String protocol,
  });

  Future<List<SmsMessage>> fetchSmsInbox();
  Future<DriverActionResult> deleteSms(String id);
  Future<DriverActionResult> sendSms(String to, String body);

  Future<DriverActionResult> updateDns(String primary, String secondary);
  Future<List<StaticDhcpLease>> fetchStaticDhcpLeases();
  Future<DriverActionResult> saveStaticDhcpLease(StaticDhcpLease lease);
  Future<DriverActionResult> deleteStaticDhcpLease(String mac);

  Future<List<PortForwardRule>> fetchPortForwardRules();
  Future<DriverActionResult> savePortForwardRule(PortForwardRule rule);
  Future<DriverActionResult> deletePortForwardRule(String id);
  Future<DriverActionResult> setUpnpEnabled(bool enabled);

  Future<DriverActionResult> rebootRouter();

  Future<bool?> fetchRouterLedEnabled() async => null;
  Future<DriverActionResult> setRouterLedEnabled(bool enabled) async =>
      DriverActionResult.fail('غير مدعوم على هذا الموديل', 'Not supported on this model');
  Future<DriverActionResult> clearTrafficStats() async =>
      DriverActionResult.fail('غير مدعوم على هذا الموديل', 'Not supported on this model');
  Future<DriverActionResult> syncRouterQuotaPlan({
    required double totalGb,
    required int clearDay,
  }) async =>
      DriverActionResult.ok('تم الحفظ محلياً', 'Saved locally');
  Future<DriverActionResult> syncScheduledReboot({required bool enabled}) async =>
      DriverActionResult.ok('تم الحفظ محلياً', 'Saved locally');

  void setLearnedMacSchemas(List<Map<String, dynamic>> schemas) {}

  Future<bool?> fetchRouterSshEnabled() async => null;
  Future<DriverActionResult> setRouterSshEnabled(bool enabled) async =>
      DriverActionResult.fail('غير مدعوم على هذا الموديل', 'Not supported on this model');

  bool get isTelnetBridgeActive => false;
  Future<bool?> fetchRouterTelnetEnabled() async => null;
  Future<DriverActionResult> setRouterTelnetEnabled(bool enabled) async =>
      DriverActionResult.fail('غير مدعوم على هذا الموديل', 'Not supported on this model');
  Future<DriverActionResult> activateTelnetBridge({
    required bool enabled,
    int port = 23,
    String username = 'root',
    String? password,
  }) async =>
      DriverActionResult.fail('غير مدعوم على هذا الموديل', 'Not supported on this model');

  /// Diagnostic endpoint probe for real firmware compatibility inspection.
  Future<List<EndpointLogEntry>> probeRouterEndpoints();
}
