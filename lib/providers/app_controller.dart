import 'dart:async';
import 'package:flutter/material.dart';

import '../core/storage/local_storage_service.dart';
import '../core/utils/formatters.dart';
import '../drivers/demo_router_driver.dart';
import '../drivers/greenpacket_d2_driver.dart';
import '../drivers/router_driver.dart';
import '../drivers/router_driver_registry.dart';
import '../models/connected_device.dart';
import '../models/lte_signal_info.dart';
import '../models/network_tools_models.dart';
import '../models/quota_config.dart';
import '../models/router_capabilities.dart';
import '../models/router_profile.dart';
import '../models/router_status.dart';
import '../models/sms_message.dart';
import '../models/wifi_config.dart';
import '../services/auth_lock_service.dart';
import '../services/network_discovery_service.dart';
import '../services/security_audit_service.dart';

class AppController extends ChangeNotifier {
  final LocalStorageService storage;
  final NetworkDiscoveryService discovery;
  final AuthLockService authLock;

  AppController({
    required this.storage,
    NetworkDiscoveryService? discovery,
    AuthLockService? authLock,
  })  : discovery = discovery ?? NetworkDiscoveryService(),
        authLock = authLock ?? AuthLockService();

  bool _initialized = false;
  bool get initialized => _initialized;

  // Theme & Locale
  bool _darkMode = true;
  bool get darkMode => _darkMode;
  Locale _locale = const Locale('ar');
  Locale get locale => _locale;
  bool get isArabic => _locale.languageCode == 'ar';

  // App Lock
  bool _appLockEnabled = false;
  bool get appLockEnabled => _appLockEnabled;
  bool _isAppLocked = false;
  bool get isAppLocked => _isAppLocked;

  // Profiles & Auth
  List<RouterProfile> _profiles = [];
  List<RouterProfile> get profiles => List.unmodifiable(_profiles);
  late RouterProfile _activeProfile;
  RouterProfile get activeProfile => _activeProfile;
  bool _rememberCreds = true;
  bool get rememberCreds => _rememberCreds;

  RouterDriver? _driver;
  RouterDriver? get driver => _driver;
  bool get isLoggedIn => _driver != null && _driver!.isAuthenticated;
  bool get isDemoMode => _driver?.isDemo ?? false;
  RouterCapabilities get capabilities =>
      _driver?.capabilities ?? const RouterCapabilities();

  String? _currentAdminIp;
  String? get currentAdminIp => _currentAdminIp;
  String? _currentWifiSsid;
  String? get currentWifiSsid => _currentWifiSsid;
  String? _lastLoginPassword;

  // Live Router Data
  bool _loading = false;
  bool get loading => _loading;
  String? _lastError;
  String? get lastError => _lastError;
  bool _sessionConflict = false;
  bool get sessionConflict => _sessionConflict;
  List<EndpointLogEntry> _lastProbeLogs = [];
  List<EndpointLogEntry> get inspectorLogs =>
      _driver != null && _driver!.inspectorLogs.isNotEmpty
          ? _driver!.inspectorLogs
          : List.unmodifiable(_lastProbeLogs);

  RouterStatus? _status;
  RouterStatus? get status => _status;
  LteSignalInfo? _lteSignal;
  LteSignalInfo? get lteSignal => _lteSignal;
  WifiConfig? _wifiConfig;
  WifiConfig? get wifiConfig => _wifiConfig;
  List<ConnectedDevice> _devices = [];
  List<ConnectedDevice> get devices => List.unmodifiable(_devices);
  List<SmsMessage> _smsInbox = [];
  List<SmsMessage> get smsInbox => List.unmodifiable(_smsInbox);
  List<StaticDhcpLease> _staticLeases = [];
  List<StaticDhcpLease> get staticLeases => List.unmodifiable(_staticLeases);
  List<PortForwardRule> _portRules = [];
  List<PortForwardRule> get portRules => List.unmodifiable(_portRules);
  bool? _routerLedEnabled;
  bool? get routerLedEnabled => _routerLedEnabled;
  bool? _routerTelnetEnabled;
  bool? get routerTelnetEnabled => _routerTelnetEnabled;
  bool get isTelnetBridgeActive => _driver?.isTelnetBridgeActive ?? false;

  final List<TrafficPoint> _trafficHistory = [];
  List<TrafficPoint> get trafficHistory => List.unmodifiable(_trafficHistory);

  // Local Persistent Features
  late QuotaConfig _quotaConfig;
  QuotaConfig get quotaConfig => _quotaConfig;
  Map<String, DeviceMetadata> _deviceMetadata = {};
  Map<String, DeviceMetadata> get deviceMetadata =>
      Map.unmodifiable(_deviceMetadata);
  List<PersonGroup> _personGroups = [];
  List<PersonGroup> get personGroups => List.unmodifiable(_personGroups);
  List<DeviceHistoryEntry> _deviceHistory = [];
  List<DeviceHistoryEntry> get deviceHistory =>
      List.unmodifiable(_deviceHistory);
  Set<String> _knownMacs = {};
  List<ConnectedDevice> _newlyDetectedDevices = [];
  List<ConnectedDevice> get newlyDetectedDevices =>
      List.unmodifiable(_newlyDetectedDevices);

  List<ParentalSchedule> _parentalSchedules = [];
  List<ParentalSchedule> get parentalSchedules =>
      List.unmodifiable(_parentalSchedules);
  AutoRebootConfig _autoReboot = const AutoRebootConfig();
  AutoRebootConfig get autoReboot => _autoReboot;
  Map<String, String> _endpointOverrides = {};
  Map<String, String> get endpointOverrides =>
      Map.unmodifiable(_endpointOverrides);

  // Polling timers
  Timer? _pollTimer;
  Timer? _keepAliveTimer;

  Future<void> init() async {
    await storage.init();
    _darkMode = storage.getDarkMode();
    _locale = Locale(storage.getLocaleCode());
    _appLockEnabled = storage.getAppLockEnabled();
    _isAppLocked = _appLockEnabled;
    _rememberCreds = storage.getRememberCredentials();

    _profiles = List<RouterProfile>.from(storage.loadProfiles());
    final savedActiveId = storage.getActiveProfileId();
    _activeProfile = _profiles.firstWhere(
      (p) => p.id == savedActiveId,
      orElse: () => _profiles.first,
    );

    _quotaConfig = storage.loadQuotaConfig();
    _deviceMetadata = Map<String, DeviceMetadata>.from(storage.loadDeviceMetadata());
    _personGroups = List<PersonGroup>.from(storage.loadPersonGroups());
    _deviceHistory = List<DeviceHistoryEntry>.from(storage.loadDeviceHistory());
    _knownMacs = Set<String>.from(storage.loadKnownMacs());
    _parentalSchedules = List<ParentalSchedule>.from(storage.loadParentalSchedules());
    _autoReboot = storage.loadAutoReboot();
    _endpointOverrides = Map<String, String>.from(storage.loadEndpointOverrides());

    await detectNetworkInfo();
    _initialized = true;
    notifyListeners();
  }

  Future<LocalNetworkInfo> detectNetworkInfo() async {
    final info = await discovery.detectLocalNetwork();
    _currentAdminIp = info.deviceIp;
    _currentWifiSsid = info.wifiSsid;
    notifyListeners();
    return info;
  }

  // ---- Theme / Locale / Lock ----
  Future<void> setDarkMode(bool value) async {
    _darkMode = value;
    await storage.setDarkMode(value);
    notifyListeners();
  }

  Future<void> setLocaleCode(String code) async {
    _locale = Locale(code);
    await storage.setLocaleCode(code);
    notifyListeners();
  }

  Future<void> setAppLockEnabled(bool enabled, {String? pin}) async {
    if (pin != null && pin.isNotEmpty) {
      await storage.saveAppPin(pin);
    }
    _appLockEnabled = enabled;
    if (!enabled) _isAppLocked = false;
    await storage.setAppLockEnabled(enabled);
    notifyListeners();
  }

  Future<bool> unlockWithPin(String pin) async {
    final saved = await storage.getAppPin();
    if (saved == null || saved.isEmpty || saved == pin) {
      _isAppLocked = false;
      notifyListeners();
      return true;
    }
    return false;
  }

  Future<bool> unlockWithBiometrics() async {
    final ok = await authLock.authenticateWithBiometrics(arabic: isArabic);
    if (ok) {
      _isAppLocked = false;
      notifyListeners();
    }
    return ok;
  }

  // ---- Profiles ----
  Future<void> selectProfile(RouterProfile profile) async {
    _activeProfile = profile;
    await storage.setActiveProfileId(profile.id);
    notifyListeners();
  }

  Future<void> upsertProfile(RouterProfile profile) async {
    _profiles = List<RouterProfile>.from(_profiles);
    final idx = _profiles.indexWhere((p) => p.id == profile.id);
    if (idx >= 0) {
      _profiles[idx] = profile;
    } else {
      _profiles.add(profile);
    }
    _activeProfile = profile;
    await storage.saveProfiles(_profiles);
    await storage.setActiveProfileId(profile.id);
    notifyListeners();
  }

  Future<void> deleteProfile(String id) async {
    if (_profiles.length <= 1) return;
    _profiles = List<RouterProfile>.from(_profiles)
      ..removeWhere((p) => p.id == id);
    await storage.deleteRouterPassword(id);
    await storage.saveProfiles(_profiles);
    if (_activeProfile.id == id) {
      _activeProfile = _profiles.first;
      await storage.setActiveProfileId(_activeProfile.id);
    }
    notifyListeners();
  }

  // ---- Authentication & Connection ----
  Future<DriverActionResult> connect({
    required RouterProfile profile,
    required String username,
    required String password,
    String? telnetPassword,
    bool rememberCredentials = true,
    bool forceLogin = false,
  }) async {
    _loading = true;
    _lastError = null;
    _sessionConflict = false;
    notifyListeners();

    try {
      await upsertProfile(profile.copyWith(username: username));
      _rememberCreds = rememberCredentials;
      await storage.setRememberCredentials(rememberCredentials);

      final drv = RouterDriverRegistry.create(
        profile: profile.copyWith(username: username),
        endpointOverrides: _endpointOverrides,
      );

      final res = await drv.login(
        username: username,
        password: password,
        telnetPassword: telnetPassword,
        forceLogin: forceLogin,
      );

      _lastProbeLogs = List<EndpointLogEntry>.from(drv.inspectorLogs);

      if (res.success) {
        _driver = drv;
        _lastLoginPassword = password;
        _sessionConflict = false;
        _lastError = null;
        if (rememberCredentials && !drv.isDemo) {
          unawaited(storage.saveRouterPassword(profile.id, password));
          if (telnetPassword != null && telnetPassword.isNotEmpty) {
            unawaited(storage.saveTelnetPassword(profile.id, telnetPassword));
          }
        }
        // Transition to HomeShell immediately without waiting for 7 router requests
        _loading = false;
        notifyListeners();
        _startBackgroundPolling();
        unawaited(refreshAll());
      } else {
        _sessionConflict = res.sessionConflict;
        var msg = isArabic ? res.messageAr : res.messageEn;
        final isUnreachable = msg.contains('تعذر الوصول') ||
            msg.toLowerCase().contains('could not reach') ||
            msg.toLowerCase().contains('timeout');
        if (isUnreachable) {
          msg += isArabic
              ? '\n💡 نصيحة: أغلق بيانات الهاتف (4G) مؤقتاً حتى يوجّه أندرويد الاتصال إلى واي فاي الراوتر.'
              : '\n💡 Tip: Temporarily turn off mobile data so Android routes traffic to the router Wi-Fi.';
        }
        _lastError = msg;
      }
      return res;
    } catch (e) {
      final errAr = 'حدث خطأ أثناء تسجيل الدخول: $e';
      final errEn = 'Sign-in error: $e';
      _lastError = isArabic ? errAr : errEn;
      return DriverActionResult.fail(errAr, errEn);
    } finally {
      _loading = false;
      notifyListeners();
    }
  }

  Future<DriverActionResult> launchDemoMode() async {
    _loading = true;
    _lastError = null;
    _sessionConflict = false;
    notifyListeners();
    try {
      final demo = DemoRouterDriver();
      final res = await demo.login(username: 'admin', password: 'demo_user');
      _driver = demo;
      _lastLoginPassword = 'DemoStrong#Password1';
      _seedDemoDailyUsageIfEmpty();
      await refreshAll();
      _startBackgroundPolling();
      return res;
    } finally {
      _loading = false;
      notifyListeners();
    }
  }

  void _seedDemoDailyUsageIfEmpty() {
    if (_quotaConfig.dailyUsageGb.isNotEmpty) return;
    final now = DateTime.now();
    final map = <String, double>{};
    final sample = [8.4, 11.2, 9.6, 14.1, 10.5, 16.3, 12.8];
    for (var i = 6; i >= 0; i--) {
      final d = now.subtract(Duration(days: i));
      final key =
          '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';
      map[key] = sample[6 - i];
    }
    _quotaConfig = _quotaConfig.copyWith(dailyUsageGb: map);
  }

  Future<DriverActionResult> adoptWebViewSession({
    required String host,
    required bool useHttps,
    String? authToken,
    String? cookie,
  }) async {
    try {
      final cleanHost = host
          .trim()
          .replaceFirst(RegExp(r'^https?://', caseSensitive: false), '')
          .replaceAll(RegExp(r'/.*$'), '');
      final resolvedHost = cleanHost.isEmpty ? '192.168.0.1' : cleanHost;
      final updatedProfile = _activeProfile.copyWith(
        host: resolvedHost,
        useHttps: useHttps,
        driverType: RouterDriverType.greenpacketD2,
      );
      await upsertProfile(updatedProfile);

      final drv = RouterDriverRegistry.create(
        profile: updatedProfile,
        endpointOverrides: _endpointOverrides,
      );
      if (drv is GreenpacketD2Driver) {
        drv.adoptAuthenticatedSession(
          baseUrl: '${useHttps ? 'https' : 'http'}://$resolvedHost',
          authToken: authToken,
          cookie: cookie,
        );
      }

      _driver = drv;
      _sessionConflict = false;
      _lastError = null;
      _loading = false;
      notifyListeners();
      _startBackgroundPolling();
      unawaited(refreshAll());
      return DriverActionResult.ok(
        'تم الدخول المباشر باستخدام جلسة الراوتر',
        'Signed in directly using the active router session',
      );
    } catch (e) {
      final errAr = 'تعذر اعتماد جلسة الراوتر: $e';
      final errEn = 'Failed to adopt router session: $e';
      _lastError = isArabic ? errAr : errEn;
      notifyListeners();
      return DriverActionResult.fail(errAr, errEn);
    }
  }

  Future<void> disconnect() async {
    _stopBackgroundPolling();
    await _driver?.logout();
    _driver = null;
    _status = null;
    _lteSignal = null;
    _wifiConfig = null;
    _devices = [];
    _smsInbox = [];
    _routerLedEnabled = null;
    _routerTelnetEnabled = null;
    _trafficHistory.clear();
    _newlyDetectedDevices = [];
    _sessionConflict = false;
    _lastError = null;
    notifyListeners();
  }

  void _startBackgroundPolling() {
    _stopBackgroundPolling();
    _pollTimer = Timer.periodic(const Duration(seconds: 4), (_) {
      if (isLoggedIn) {
        refreshLiveMetrics();
      }
    });
    _keepAliveTimer = Timer.periodic(const Duration(minutes: 2), (_) {
      if (isLoggedIn) {
        _driver?.keepSessionAlive();
      }
    });
  }

  void _stopBackgroundPolling() {
    _pollTimer?.cancel();
    _pollTimer = null;
    _keepAliveTimer?.cancel();
    _keepAliveTimer = null;
  }

  Future<void> refreshAll() async {
    final drv = _driver;
    if (drv == null) return;
    try {
      // Gentle sequential / paired fetches to avoid overloading embedded router HTTP servers
      try {
        final pair1 = await Future.wait([
          drv.fetchStatus(),
          drv.fetchLteSignal(),
        ]);
        if (_driver != drv) return;
        final st = pair1[0] as RouterStatus;
        _status = st;
        _lteSignal = pair1[1] as LteSignalInfo;
        _recordTrafficPoint(st);
        _updateTodayDailyUsage(st);

        final hasRealData = drv.isDemo ||
            st.wanIp != '—' ||
            st.imei != '—' ||
            st.totalWanBytes > 0;
        if (hasRealData) {
          _lastError = null;
        } else {
          final authFailed = drv.inspectorLogs.take(15).any((entry) {
            final sc = entry.statusCode;
            if (sc == 401 || sc == 403) return true;
            final s = entry.snippet;
            return s.contains('"code":401') ||
                s.contains('"code": 401') ||
                s.contains('"code":403') ||
                s.contains('"code": 403') ||
                s.contains('"code":1001') ||
                s.contains('"code": 1001');
          });
          if (authFailed) {
            _lastError = isArabic
                ? 'انتهت صلاحية جلسة الراوتر أو لم يُلتقط رمز الدخول. أعد تسجيل الدخول أو افتح صفحة الراوتر المدمجة.'
                : 'Router session expired or auth token missing. Please reconnect or reopen the Router Page.';
          }
        }
        notifyListeners();
      } catch (e) {
        _lastError = e.toString();
        notifyListeners();
      }

      try {
        final devs = await drv.fetchConnectedDevices();
        if (_driver != drv) return;
        _processDevices(devs);
        notifyListeners();
      } catch (_) {}

      try {
        final wifi = await drv.fetchWifiConfig();
        if (_driver != drv) return;
        _wifiConfig = wifi;
        notifyListeners();
      } catch (_) {}

      try {
        final sms = await drv.fetchSmsInbox();
        if (_driver != drv) return;
        _smsInbox = sms;
        notifyListeners();
      } catch (_) {}

      try {
        final netPair = await Future.wait([
          drv.fetchStaticDhcpLeases(),
          drv.fetchPortForwardRules(),
        ]);
        if (_driver != drv) return;
        _staticLeases = netPair[0] as List<StaticDhcpLease>;
        _portRules = netPair[1] as List<PortForwardRule>;
        notifyListeners();
      } catch (_) {}

      try {
        final led = await drv.fetchRouterLedEnabled();
        if (_driver != drv) return;
        _routerLedEnabled = led;
        notifyListeners();
      } catch (_) {}

      try {
        final telnetOn = await drv.fetchRouterTelnetEnabled();
        if (_driver != drv) return;
        _routerTelnetEnabled = telnetOn;
        notifyListeners();
      } catch (_) {}
    } catch (e) {
      _lastError = e.toString();
      notifyListeners();
    }
  }

  Future<void> refreshLiveMetrics() async {
    if (_driver == null) return;
    try {
      final st = await _driver!.fetchStatus();
      final sig = await _driver!.fetchLteSignal();
      final devs = await _driver!.fetchConnectedDevices();
      _status = st;
      _lteSignal = sig;
      _processDevices(devs);
      _recordTrafficPoint(st);
      _updateTodayDailyUsage(st);
      notifyListeners();
    } catch (_) {}
  }

  void _recordTrafficPoint(RouterStatus st) {
    _trafficHistory.add(
      TrafficPoint(
        timestamp: DateTime.now(),
        downloadMbps: st.rxSpeedMbps,
        uploadMbps: st.txSpeedMbps,
      ),
    );
    if (_trafficHistory.length > 24) {
      _trafficHistory.removeAt(0);
    }
  }

  void _updateTodayDailyUsage(RouterStatus st) {
    final now = DateTime.now();
    final key =
        '${now.year}-${now.month.toString().padLeft(2, '0')}-${now.day.toString().padLeft(2, '0')}';
    final usedToday = _quotaConfig.dailyUsageGb[key] ?? 0.0;
    final incrementGb = (st.rxSpeedMbps + st.txSpeedMbps) * 0.00045;
    final updated = Map<String, double>.from(_quotaConfig.dailyUsageGb);
    updated[key] = double.parse((usedToday + incrementGb).toStringAsFixed(2));
    _quotaConfig = _quotaConfig.copyWith(dailyUsageGb: updated);
  }

  void _processDevices(List<ConnectedDevice> raw) {
    final enriched = <ConnectedDevice>[];
    final newlyFound = <ConnectedDevice>[];
    final hasKnownBaseline = _knownMacs.isNotEmpty;

    for (final d in raw) {
      final norm = d.normalizedMac;
      final meta = _deviceMetadata[norm];
      // Check person group match
      String? groupId = meta?.personGroupId;
      if (groupId == null) {
        for (final g in _personGroups) {
          if (g.macAddresses.map(Formatters.normalizeMac).contains(norm)) {
            groupId = g.id;
            break;
          }
        }
      }

      final isAdmin = d.isAdminDevice ||
          (_currentAdminIp != null &&
              _currentAdminIp!.isNotEmpty &&
              d.ip == _currentAdminIp);

      final item = d.copyWith(
        customName: meta?.customName,
        customIcon: meta?.iconKey,
        personGroupId: groupId,
        isAdminDevice: isAdmin,
      );
      enriched.add(item);

      if (hasKnownBaseline && !_knownMacs.contains(norm) && item.isOnline && !item.isBlocked) {
        newlyFound.add(item);
        _knownMacs.add(norm);
        _addHistory(norm, item.displayName, 'new_device');
      } else if (!hasKnownBaseline) {
        _knownMacs.add(norm);
      }
    }

    _devices = enriched;
    final onlineCount = enriched.where((d) => d.isOnline).length;
    if (_status != null && _status!.connectedDevicesCount == 0 && onlineCount > 0) {
      _status = _status!.copyWith(connectedDevicesCount: onlineCount);
    }
    if (newlyFound.isNotEmpty) {
      _newlyDetectedDevices = [...newlyFound, ..._newlyDetectedDevices].take(5).toList();
      storage.saveKnownMacs(_knownMacs);
    } else if (!hasKnownBaseline && _knownMacs.isNotEmpty) {
      storage.saveKnownMacs(_knownMacs);
    }
  }

  void dismissNewDeviceBanner() {
    _newlyDetectedDevices = [];
    notifyListeners();
  }

  void _addHistory(String mac, String displayName, String event) {
    _deviceHistory = [
      DeviceHistoryEntry(
        mac: mac,
        displayName: displayName,
        event: event,
        timestamp: DateTime.now(),
      ),
      ..._deviceHistory,
    ].take(150).toList();
    storage.saveDeviceHistory(_deviceHistory);
  }

  // ---- Device Actions ----
  Future<DriverActionResult> blockDevice(ConnectedDevice device) async {
    if (device.isAdminDevice) {
      return DriverActionResult.fail(
        'تم منع الحظر تلقائياً: هذا هو جهاز الأدمن الحالي!',
        'Blocked prevented: This is your current admin management phone!',
      );
    }
    final res = await _driver!.blockDevice(device.mac, deviceName: device.displayName);
    if (res.success) {
      _addHistory(device.normalizedMac, device.displayName, 'blocked');
      await refreshLiveMetrics();
    }
    return res;
  }

  Future<DriverActionResult> unblockDevice(ConnectedDevice device) async {
    final res = await _driver!.unblockDevice(device.mac);
    if (res.success) {
      _addHistory(device.normalizedMac, device.displayName, 'unblocked');
      await refreshLiveMetrics();
    }
    return res;
  }

  Future<DriverActionResult> setSpeedLimit(
    ConnectedDevice device, {
    double? downloadMbps,
    double? uploadMbps,
  }) async {
    final res = await _driver!.setDeviceSpeedLimit(
      mac: device.mac,
      ip: device.ip,
      downloadMbps: downloadMbps,
      uploadMbps: uploadMbps,
    );
    if (res.success) {
      await refreshLiveMetrics();
    }
    return res;
  }

  Future<void> saveDeviceMetadata({
    required String mac,
    required String customName,
    required String iconKey,
    String? personGroupId,
    double? quotaLimitGb,
  }) async {
    final norm = Formatters.normalizeMac(mac);
    _deviceMetadata[norm] = DeviceMetadata(
      mac: norm,
      customName: customName.trim(),
      iconKey: iconKey,
      personGroupId: personGroupId,
      quotaLimitGb: quotaLimitGb,
    );
    await storage.saveDeviceMetadata(_deviceMetadata);
    _processDevices(_devices);
    notifyListeners();
  }

  // ---- Person Groups (Randomized MACs) ----
  Future<void> savePersonGroup(PersonGroup group) async {
    final idx = _personGroups.indexWhere((g) => g.id == group.id);
    if (idx >= 0) {
      _personGroups[idx] = group;
    } else {
      _personGroups.add(group);
    }
    await storage.savePersonGroups(_personGroups);
    _processDevices(_devices);
    notifyListeners();
  }

  Future<void> deletePersonGroup(String id) async {
    _personGroups.removeWhere((g) => g.id == id);
    await storage.savePersonGroups(_personGroups);
    _processDevices(_devices);
    notifyListeners();
  }

  // ---- Flexible Quota Management ----
  Future<void> updateQuotaConfig(QuotaConfig config) async {
    _quotaConfig = config;
    await storage.saveQuotaConfig(config);
    notifyListeners();
    if (isLoggedIn && _driver != null) {
      unawaited(
        _driver!.syncRouterQuotaPlan(
          totalGb: config.totalPackageGb,
          clearDay: config.cycleStartDate.day,
        ),
      );
    }
  }

  Future<void> calibrateQuotaBaseline({required double alreadyUsedGb}) async {
    final currentBytes = _status?.totalWanBytes ?? 0;
    _quotaConfig = _quotaConfig.copyWith(
      baselineWanBytes: currentBytes,
      manualOffsetGb: alreadyUsedGb,
    );
    await storage.saveQuotaConfig(_quotaConfig);
    notifyListeners();
  }

  // ---- Wi-Fi Actions ----
  Future<DriverActionResult> updateWifi(WifiConfig config) async {
    final res = await _driver!.updateWifiConfig(config);
    if (res.success) {
      _wifiConfig = config;
      notifyListeners();
    }
    return res;
  }

  // ---- 4G LTE & SIM Actions ----
  Future<DriverActionResult> toggleMobileData(bool enabled) async {
    final res = await _driver!.setMobileDataEnabled(enabled);
    if (res.success) await refreshLiveMetrics();
    return res;
  }

  Future<DriverActionResult> changeNetworkMode(String mode) async {
    final res = await _driver!.setNetworkMode(mode);
    if (res.success) await refreshLiveMetrics();
    return res;
  }

  Future<DriverActionResult> applyBandLock(List<String> bands) async {
    final res = await _driver!.setLteBandLock(bands);
    if (res.success) await refreshLiveMetrics();
    return res;
  }

  Future<DriverActionResult> saveApn({
    required String apnName,
    required String username,
    required String protocol,
  }) async {
    final res = await _driver!.updateApn(
      apnName: apnName,
      username: username,
      protocol: protocol,
    );
    if (res.success) await refreshLiveMetrics();
    return res;
  }

  // ---- SMS ----
  Future<void> refreshSms() async {
    if (_driver == null) return;
    _smsInbox = await _driver!.fetchSmsInbox();
    notifyListeners();
  }

  Future<DriverActionResult> deleteSms(String id) async {
    final res = await _driver!.deleteSms(id);
    if (res.success) {
      _smsInbox = _smsInbox.where((s) => s.id != id).toList();
      notifyListeners();
    }
    return res;
  }

  Future<DriverActionResult> sendSms(String to, String body) async {
    final res = await _driver!.sendSms(to, body);
    if (res.success) await refreshSms();
    return res;
  }

  // ---- DNS, DHCP, Ports, Parental, Reboot ----
  Future<DriverActionResult> applyDns(String primary, String secondary) async {
    final res = await _driver!.updateDns(primary, secondary);
    if (res.success) await refreshLiveMetrics();
    return res;
  }

  Future<DriverActionResult> addStaticLease(StaticDhcpLease lease) async {
    final res = await _driver!.saveStaticDhcpLease(lease);
    if (res.success) {
      _staticLeases = await _driver!.fetchStaticDhcpLeases();
      notifyListeners();
    }
    return res;
  }

  Future<DriverActionResult> removeStaticLease(String mac) async {
    final res = await _driver!.deleteStaticDhcpLease(mac);
    if (res.success) {
      _staticLeases = await _driver!.fetchStaticDhcpLeases();
      notifyListeners();
    }
    return res;
  }

  Future<DriverActionResult> addPortForward(PortForwardRule rule) async {
    final res = await _driver!.savePortForwardRule(rule);
    if (res.success) {
      _portRules = await _driver!.fetchPortForwardRules();
      notifyListeners();
    }
    return res;
  }

  Future<DriverActionResult> removePortForward(String id) async {
    final res = await _driver!.deletePortForwardRule(id);
    if (res.success) {
      _portRules = await _driver!.fetchPortForwardRules();
      notifyListeners();
    }
    return res;
  }

  Future<DriverActionResult> toggleUpnp(bool enabled) async {
    final res = await _driver!.setUpnpEnabled(enabled);
    if (res.success) await refreshLiveMetrics();
    return res;
  }

  Future<DriverActionResult> toggleRouterLed(bool enabled) async {
    if (_driver == null) {
      return DriverActionResult.fail('غير متصل بالراوتر', 'Not connected to router');
    }
    final res = await _driver!.setRouterLedEnabled(enabled);
    if (res.success) {
      _routerLedEnabled = enabled;
      notifyListeners();
    }
    return res;
  }

  Future<DriverActionResult> clearRouterTrafficCounters() async {
    if (_driver == null) {
      return DriverActionResult.fail('غير متصل بالراوتر', 'Not connected to router');
    }
    final res = await _driver!.clearTrafficStats();
    if (res.success) {
      await refreshLiveMetrics();
      notifyListeners();
    }
    return res;
  }

  Future<DriverActionResult> toggleRouterTelnet(bool enabled) async {
    if (_driver == null) {
      return DriverActionResult.fail('غير متصل بالراوتر', 'Not connected to router');
    }
    final res = await _driver!.setRouterTelnetEnabled(enabled);
    if (res.success) {
      _routerTelnetEnabled = enabled;
      await upsertProfile(_driver!.profile);
    }
    notifyListeners();
    return res;
  }

  Future<DriverActionResult> configureAndTestTelnetBridge({
    required bool enabled,
    required int port,
    required String username,
    String? password,
  }) async {
    if (_driver == null) {
      return DriverActionResult.fail('غير متصل بالراوتر', 'Not connected to router');
    }
    if (password != null &&
        password.isNotEmpty &&
        _rememberCreds &&
        !_driver!.isDemo) {
      unawaited(storage.saveTelnetPassword(_activeProfile.id, password));
    }
    final res = await _driver!.activateTelnetBridge(
      enabled: enabled,
      port: port,
      username: username,
      password: password,
    );
    await upsertProfile(_driver!.profile);
    notifyListeners();
    return res;
  }

  Future<void> saveParentalSchedule(ParentalSchedule schedule) async {
    final idx = _parentalSchedules.indexWhere((s) => s.id == schedule.id);
    if (idx >= 0) {
      _parentalSchedules[idx] = schedule;
    } else {
      _parentalSchedules.add(schedule);
    }
    await storage.saveParentalSchedules(_parentalSchedules);
    notifyListeners();
  }

  Future<void> deleteParentalSchedule(String id) async {
    _parentalSchedules.removeWhere((s) => s.id == id);
    await storage.saveParentalSchedules(_parentalSchedules);
    notifyListeners();
  }

  Future<void> saveAutoReboot(AutoRebootConfig cfg) async {
    _autoReboot = cfg;
    await storage.saveAutoReboot(cfg);
    notifyListeners();
    if (isLoggedIn && _driver != null) {
      unawaited(_driver!.syncScheduledReboot(enabled: cfg.enabled));
    }
  }

  Future<DriverActionResult> rebootRouter() async {
    final res = await _driver!.rebootRouter();
    if (res.success) await refreshLiveMetrics();
    return res;
  }

  // ---- Endpoint Overrides & Inspector ----
  Future<void> saveEndpointOverrides(Map<String, String> overrides) async {
    _endpointOverrides = Map<String, String>.from(overrides);
    await storage.saveEndpointOverrides(_endpointOverrides);
    notifyListeners();
  }

  Future<List<EndpointLogEntry>> runEndpointProbe({String? targetHost}) async {
    if (_driver != null && (targetHost == null || targetHost.trim().isEmpty)) {
      final res = await _driver!.probeRouterEndpoints();
      _lastProbeLogs = List<EndpointLogEntry>.from(_driver!.inspectorLogs);
      notifyListeners();
      return res;
    }
    return probeTargetHost(
      (targetHost != null && targetHost.trim().isNotEmpty)
          ? targetHost.trim()
          : _activeProfile.host,
      useHttps: _activeProfile.useHttps,
    );
  }

  Future<List<EndpointLogEntry>> probeTargetHost(
    String host, {
    bool useHttps = true,
  }) async {
    final probeProfile = _activeProfile.copyWith(
      host: host,
      useHttps: useHttps,
      driverType: RouterDriverType.greenpacketD2,
    );
    final tempDriver = RouterDriverRegistry.create(
      profile: probeProfile,
      endpointOverrides: _endpointOverrides,
    );
    final res = await tempDriver.probeRouterEndpoints();
    _lastProbeLogs = List<EndpointLogEntry>.from(tempDriver.inspectorLogs);
    notifyListeners();
    return res;
  }

  SecurityAuditReport runSecurityAudit() {
    return SecurityAuditService.evaluate(
      wifi: _wifiConfig,
      status: _status,
      devices: _devices,
      adminPasswordUsed: _lastLoginPassword,
      appLockEnabled: _appLockEnabled,
    );
  }

  @override
  void dispose() {
    _stopBackgroundPolling();
    super.dispose();
  }
}
