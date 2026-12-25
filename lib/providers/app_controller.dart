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
  bool? _routerSshEnabled;
  bool? get routerSshEnabled => _routerSshEnabled;
  bool get isTelnetBridgeActive => _driver?.isTelnetBridgeActive ?? false;

  bool _isRefreshing = false;
  int _userActionDepth = 0;
  DateTime? _pausePollingUntil;
  int _lastTrackedSessionBytes = 0;
  int _pendingSessionDeltaBytes = 0;
  List<Map<String, dynamic>> _learnedMacSchemas = [];
  List<Map<String, dynamic>> get learnedMacSchemas =>
      List.unmodifiable(_learnedMacSchemas);
  MacFilterState _macFilterState = const MacFilterState();
  MacFilterState get macFilterState => _macFilterState;
  String? _dailyLimitAlertBanner;
  String? get dailyLimitAlertBanner => _dailyLimitAlertBanner;
  DateTime? _lastQuotaPersistTime;

  void dismissDailyLimitBanner() {
    _dailyLimitAlertBanner = null;
    notifyListeners();
  }

  Future<T> _runUserAction<T>(Future<T> Function() action) async {
    _userActionDepth++;
    try {
      return await action();
    } finally {
      _pausePollingUntil = DateTime.now().add(const Duration(seconds: 2));
      _userActionDepth = (_userActionDepth - 1).clamp(0, 99);
    }
  }

  final List<TrafficPoint> _trafficHistory = [];
  List<TrafficPoint> get trafficHistory => List.unmodifiable(_trafficHistory);

  // Local Persistent Features
  late QuotaConfig _quotaConfig;
  QuotaConfig? _demoQuotaConfig;
  QuotaConfig get quotaConfig =>
      isDemoMode ? (_demoQuotaConfig ?? _quotaConfig) : _quotaConfig;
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

  bool _quotaChanged(QuotaConfig a, QuotaConfig b) {
    if (a.totalPackageGb != b.totalPackageGb ||
        a.dailyLimitGb != b.dailyLimitGb ||
        a.dailyThrottleMbps != b.dailyThrottleMbps ||
        a.baselineWanBytes != b.baselineWanBytes ||
        a.manualOffsetGb != b.manualOffsetGb ||
        a.lastTrackedWanBytes != b.lastTrackedWanBytes ||
        a.dailyUsageGb.length != b.dailyUsageGb.length) {
      return true;
    }
    for (final entry in a.dailyUsageGb.entries) {
      if (b.dailyUsageGb[entry.key] != entry.value) return true;
    }
    return false;
  }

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

    final loadedQuota = storage.loadQuotaConfig();
    final sanitizedQuota = loadedQuota.sanitized();
    _quotaConfig = sanitizedQuota;
    if (_quotaChanged(loadedQuota, sanitizedQuota)) {
      unawaited(storage.saveQuotaConfig(_quotaConfig));
    }
    _deviceMetadata = Map<String, DeviceMetadata>.from(storage.loadDeviceMetadata());
    _personGroups = List<PersonGroup>.from(storage.loadPersonGroups());
    _deviceHistory = List<DeviceHistoryEntry>.from(storage.loadDeviceHistory());
    _knownMacs = Set<String>.from(storage.loadKnownMacs());
    _parentalSchedules = List<ParentalSchedule>.from(storage.loadParentalSchedules());
    _autoReboot = storage.loadAutoReboot();
    _endpointOverrides = Map<String, String>.from(storage.loadEndpointOverrides());
    _learnedMacSchemas = List<Map<String, dynamic>>.from(storage.loadLearnedMacSchemas());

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
        learnedMacSchemas: _learnedMacSchemas,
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
      _seedDemoDailyUsage();
      await refreshAll();
      _startBackgroundPolling();
      return res;
    } finally {
      _loading = false;
      notifyListeners();
    }
  }

  void _seedDemoDailyUsage() {
    final now = DateTime.now();
    final map = <String, double>{};
    final sample = [8.4, 11.2, 9.6, 14.1, 10.5, 16.3, 12.8];
    for (var i = 6; i >= 0; i--) {
      final d = now.subtract(Duration(days: i));
      map[QuotaConfig.dateKey(d)] = sample[6 - i];
    }
    _demoQuotaConfig = QuotaConfig(
      totalPackageGb: 300.0,
      cycleStartDate: now.subtract(const Duration(days: 6)),
      cycleLengthDays: 30,
      dailyUsageGb: map,
      lastTrackedWanBytes: 0,
      lastTrackedDate: QuotaConfig.dateKey(now),
    );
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
        learnedMacSchemas: _learnedMacSchemas,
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
    final oldDriver = _driver;
    _stopBackgroundPolling();
    _driver = null;
    _status = null;
    _lteSignal = null;
    _wifiConfig = null;
    _devices = [];
    _smsInbox = [];
    _staticLeases = [];
    _portRules = [];
    _routerLedEnabled = null;
    _routerTelnetEnabled = null;
    _routerSshEnabled = null;
    _isRefreshing = false;
    _userActionDepth = 0;
    _pausePollingUntil = null;
    _lastTrackedSessionBytes = 0;
    _pendingSessionDeltaBytes = 0;
    _demoQuotaConfig = null;
    _macFilterState = const MacFilterState();
    _dailyLimitAlertBanner = null;
    _lastQuotaPersistTime = null;
    _trafficHistory.clear();
    _newlyDetectedDevices = [];
    _sessionConflict = false;
    _lastError = null;
    notifyListeners();
    if (oldDriver != null) {
      unawaited(
        oldDriver.logout().timeout(const Duration(seconds: 2)).catchError((_) {}),
      );
    }
  }

  void _startBackgroundPolling() {
    _stopBackgroundPolling();
    _pollTimer = Timer.periodic(const Duration(seconds: 10), (_) {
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
    if (drv == null || _isRefreshing) return;
    _isRefreshing = true;
    try {
      // Gentle sequential / paired fetches to avoid overloading embedded router HTTP servers
      try {
        final st = await drv.fetchStatus();
        if (_driver != drv) return;
        final sig = await drv.fetchLteSignal();
        if (_driver != drv) return;
        _status = st;
        _lteSignal = sig;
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
        final mf = await drv.fetchMacFilterState();
        if (_driver != drv) return;
        _macFilterState = mf;
        notifyListeners();
      } catch (_) {}

      try {
        final devs = await drv.fetchConnectedDevices();
        if (_driver != drv) return;
        _processDevices(devs);
        notifyListeners();
      } catch (_) {}

      try {
        final wifi = await drv.fetchWifiConfig();
        if (_driver != drv) return;
        _wifiConfig = (wifi.ssid24.isEmpty && (_currentWifiSsid ?? '').isNotEmpty)
            ? wifi.copyWith(ssid24: _currentWifiSsid!)
            : wifi;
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

      try {
        final sshOn = await drv.fetchRouterSshEnabled();
        if (_driver != drv) return;
        _routerSshEnabled = sshOn;
        notifyListeners();
      } catch (_) {}
    } catch (e) {
      _lastError = e.toString();
      notifyListeners();
    } finally {
      _isRefreshing = false;
    }
  }

  Future<void> refreshLiveMetrics({bool force = false}) async {
    final drv = _driver;
    if (drv == null || _isRefreshing) return;
    if (!force &&
        (_userActionDepth > 0 ||
            (_pausePollingUntil != null &&
                DateTime.now().isBefore(_pausePollingUntil!)))) {
      return;
    }
    _isRefreshing = true;
    try {
      final st = await drv.fetchStatus(lightweight: true);
      if (_driver != drv) return;
      final sig = await drv.fetchLteSignal(lightweight: true);
      if (_driver != drv) return;
      final devs = await drv.fetchConnectedDevices(lightweight: true);
      if (_driver != drv) return;
      _status = st;
      _lteSignal = sig;
      _processDevices(devs);
      _recordTrafficPoint(st);
      _updateTodayDailyUsage(st);
      notifyListeners();
    } catch (_) {
    } finally {
      _isRefreshing = false;
    }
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
    final totalBytes = st.totalWanBytes;
    if (totalBytes <= 0 || totalBytes > QuotaConfig.maxSaneWanBytes) return;

    const maxSinglePollJumpBytes = 500 * 1024 * 1024 * 1024;
    const realResetCeilingBytes = 2 * 1024 * 1024 * 1024;

    final now = DateTime.now();
    final todayKey = QuotaConfig.dateKey(now);
    final current = quotaConfig;
    final prevDate = current.lastTrackedDate;
    final prevBytes = current.lastTrackedWanBytes;
    final dayChanged = prevDate != todayKey;

    int monthlyDeltaBytes = 0;
    if (prevBytes <= 0 || prevDate.isEmpty) {
      // First anchor only: never dump cumulative monthly total into today
      monthlyDeltaBytes = 0;
    } else if (totalBytes >= prevBytes) {
      final rawDelta = totalBytes - prevBytes;
      // Ignore corrupt spike jumps > 500 GB between consecutive polls
      monthlyDeltaBytes = rawDelta > maxSinglePollJumpBytes ? 0 : rawDelta;
    } else {
      // Counter dropped: treat as real reset only when the new reading is small (< 2 GB)
      monthlyDeltaBytes = totalBytes < realResetCeilingBytes ? totalBytes : 0;
    }

    int effectiveDeltaBytes = monthlyDeltaBytes;
    final sessionBytes = st.sessionBytes;
    if (dayChanged) {
      _pendingSessionDeltaBytes = 0;
    } else if (monthlyDeltaBytes > 0) {
      effectiveDeltaBytes = monthlyDeltaBytes > _pendingSessionDeltaBytes
          ? (monthlyDeltaBytes - _pendingSessionDeltaBytes)
          : 0;
      _pendingSessionDeltaBytes =
          (_pendingSessionDeltaBytes - monthlyDeltaBytes).clamp(0, maxSinglePollJumpBytes);
    } else if (sessionBytes > 0 && sessionBytes <= QuotaConfig.maxSaneWanBytes) {
      int rawSessionDelta = 0;
      if (_lastTrackedSessionBytes > 0 && sessionBytes >= _lastTrackedSessionBytes) {
        final d = sessionBytes - _lastTrackedSessionBytes;
        if (d <= maxSinglePollJumpBytes) rawSessionDelta = d;
      }
      if (rawSessionDelta > 0) {
        effectiveDeltaBytes = rawSessionDelta;
        _pendingSessionDeltaBytes =
            (_pendingSessionDeltaBytes + rawSessionDelta).clamp(0, maxSinglePollJumpBytes);
      }
    }
    if (sessionBytes > 0 && sessionBytes <= QuotaConfig.maxSaneWanBytes) {
      _lastTrackedSessionBytes = sessionBytes;
    }

    final updated = Map<String, double>.from(current.dailyUsageGb);
    final deltaGb = effectiveDeltaBytes / (1024 * 1024 * 1024);

    if (dayChanged && prevDate.isNotEmpty && deltaGb > 0) {
      final prevDay = DateTime.tryParse(prevDate);
      final todayMidnight = DateTime(now.year, now.month, now.day);
      final prevMidnight =
          prevDay == null ? null : DateTime(prevDay.year, prevDay.month, prevDay.day);
      final gapDays =
          prevMidnight == null ? 0 : todayMidnight.difference(prevMidnight).inDays;
      if (gapDays >= 2 && gapDays <= 31) {
        final perDay = deltaGb / gapDays;
        for (var i = 1; i <= gapDays; i++) {
          final dKey = QuotaConfig.dateKey(prevMidnight!.add(Duration(days: i)));
          final existing = updated[dKey] ?? 0.0;
          final next = (existing + perDay).clamp(0.0, QuotaConfig.maxSaneDailyGb);
          updated[dKey] = double.parse(next.toStringAsFixed(6));
        }
      } else {
        final prevTodayGb = updated[todayKey] ?? 0.0;
        final next = (prevTodayGb + deltaGb).clamp(0.0, QuotaConfig.maxSaneDailyGb);
        updated[todayKey] = double.parse(next.toStringAsFixed(6));
      }
    } else {
      final prevTodayGb = updated[todayKey] ?? 0.0;
      final next = (prevTodayGb + deltaGb).clamp(0.0, QuotaConfig.maxSaneDailyGb);
      updated[todayKey] = double.parse(next.toStringAsFixed(6));
    }

    var nextConfig = current.copyWith(
      dailyUsageGb: updated,
      lastTrackedWanBytes: totalBytes,
      lastTrackedDate: todayKey,
    );

    if (isDemoMode) {
      _demoQuotaConfig = nextConfig;
    } else {
      _quotaConfig = nextConfig;
      final shouldPersist = effectiveDeltaBytes > 0 ||
          dayChanged ||
          _lastQuotaPersistTime == null ||
          now.difference(_lastQuotaPersistTime!).inSeconds >= 30;
      if (shouldPersist) {
        _lastQuotaPersistTime = now;
        unawaited(storage.saveQuotaConfig(_quotaConfig));
      }
    }

    if (nextConfig.isDailyLimitReached(now) &&
        nextConfig.lastDailyActionTriggeredDate != todayKey) {
      nextConfig = nextConfig.copyWith(lastDailyActionTriggeredDate: todayKey);
      if (isDemoMode) {
        _demoQuotaConfig = nextConfig;
      } else {
        _quotaConfig = nextConfig;
        _lastQuotaPersistTime = now;
        unawaited(storage.saveQuotaConfig(_quotaConfig));
      }
      final usedStr = Formatters.formatGb(nextConfig.todayUsageGb(now));
      final capStr = Formatters.formatGb(nextConfig.dailyLimitGb);
      _dailyLimitAlertBanner = isArabic
          ? 'تم الوصول للحد اليومي! استهلاك اليوم $usedStr من أصل $capStr.'
          : 'Daily cap reached! Today: $usedStr / $capStr.';
      unawaited(executeDailyLimitAction());
    }
  }

  Future<DriverActionResult> executeDailyLimitAction() async {
    final drv = _driver;
    if (drv == null) {
      return DriverActionResult.fail('غير متصل بالراوتر', 'Not connected to router');
    }
    final q = quotaConfig;
    final action = q.dailyLimitAction;
    final targetSet = q.dailyActionTargetMacs
        .map(Formatters.normalizeMac)
        .toSet();
    final capMbps = q.dailyThrottleMbps > 0 ? q.dailyThrottleMbps : 2.0;

    switch (action) {
      case 'alert_only':
        final usedStr = Formatters.formatGb(q.todayUsageGb(DateTime.now()));
        final capStr = Formatters.formatGb(q.dailyLimitGb);
        _dailyLimitAlertBanner = isArabic
            ? 'تنبيه الحد اليومي: استهلاك اليوم $usedStr من أصل $capStr.'
            : 'Daily limit alert: Today $usedStr / $capStr.';
        notifyListeners();
        return DriverActionResult.ok(
          'تم تفعيل تنبيه الحد اليومي بنجاح',
          'Daily limit alert triggered',
        );
      case 'throttle_all':
        final targets = _devices
            .where((d) => d.isOnline && !d.isBlocked && !d.isAdminDevice)
            .toList();
        if (targets.isEmpty) {
          return DriverActionResult.fail(
            'لا توجد أجهزة متصلة لتقليل سرعتها',
            'No online non-admin devices found to throttle',
          );
        }
        return applySpeedLimitToDevices(targets: targets, downloadMbps: capMbps);
      case 'throttle_selected':
        final targets = _devices
            .where((d) => targetSet.contains(d.normalizedMac))
            .toList();
        if (targets.isEmpty) {
          return DriverActionResult.fail(
            'اختر جهازاً واحداً على الأقل لإجراء تقليل السرعة',
            'Select at least one target device to throttle',
          );
        }
        return applySpeedLimitToDevices(targets: targets, downloadMbps: capMbps);
      case 'block_selected':
        final adminMacs = _devices
            .where((d) => d.isAdminDevice)
            .map((d) => d.normalizedMac)
            .toSet();
        final macsToBlock = targetSet.difference(adminMacs);
        if (macsToBlock.isEmpty) {
          return DriverActionResult.fail(
            'لا توجد أجهزة محددة (غير جهازك) للحظر',
            'No selected non-admin devices to block',
          );
        }
        if (_macFilterState.mode == MacFilterMode.whitelist) {
          final next = _macFilterState.macs
              .map(Formatters.normalizeMac)
              .where((m) => !macsToBlock.contains(m))
              .toList();
          return applyMacFilter(mode: MacFilterMode.whitelist, macs: next);
        } else {
          final next = {
            ..._macFilterState.macs.map(Formatters.normalizeMac),
            ...macsToBlock,
          }.toList();
          return applyMacFilter(mode: MacFilterMode.blacklist, macs: next);
        }
      case 'switch_3g':
        return changeNetworkMode('3G_ONLY');
      case 'pause_data':
        return toggleMobileData(false);
      default:
        return DriverActionResult.ok(
          'تم تنفيذ تنبيه الحد اليومي',
          'Daily limit alert active',
        );
    }
  }

  Future<DriverActionResult> applySpeedLimitToDevices({
    required List<ConnectedDevice> targets,
    double? downloadMbps,
  }) async {
    final drv = _driver;
    if (drv == null) {
      return DriverActionResult.fail('غير متصل بالراوتر', 'Not connected to router');
    }
    if (targets.isEmpty) {
      return DriverActionResult.fail('لم يتم تحديد أجهزة', 'No devices selected');
    }
    return _runUserAction(() async {
      int okCount = 0;
      int failCount = 0;
      DriverActionResult? lastFail;
      final upload = downloadMbps == null ? null : (downloadMbps * 0.4);
      for (final d in targets) {
        final res = await drv.setDeviceSpeedLimit(
          mac: d.mac,
          ip: d.ip,
          downloadMbps: downloadMbps,
          uploadMbps: upload,
        );
        if (res.success) {
          okCount++;
        } else {
          failCount++;
          lastFail = res;
        }
      }
      if (okCount > 0) {
        final devs = await drv.fetchConnectedDevices();
        if (_driver == drv) _processDevices(devs);
        notifyListeners();
        final speedLabel = downloadMbps == null
            ? (isArabic ? 'سرعة مفتوحة' : 'Unlimited')
            : '${downloadMbps.toStringAsFixed(1)} Mbps';
        return DriverActionResult.ok(
          failCount == 0
              ? 'تم تطبيق $speedLabel على $okCount جهاز بنجاح'
              : 'تم التطبيق على $okCount جهاز وفشل $failCount جهاز',
          failCount == 0
              ? 'Applied $speedLabel to $okCount device(s)'
              : 'Applied to $okCount device(s), $failCount failed',
        );
      }
      return lastFail ??
          DriverActionResult.fail(
            'تعذر تطبيق حد السرعة على الأجهزة المحددة',
            'Failed to apply speed limit to selected devices',
          );
    });
  }

  Future<DriverActionResult> applyMacFilter({
    required MacFilterMode mode,
    required List<String> macs,
  }) async {
    final drv = _driver;
    if (drv == null) {
      return DriverActionResult.fail('غير متصل بالراوتر', 'Not connected to router');
    }
    return _runUserAction(() async {
      final labels = <String, String>{};
      for (final d in _devices) {
        labels[d.normalizedMac] = d.displayName;
      }
      final res = await drv.applyMacFilter(
        mode: mode,
        macs: macs,
        macLabels: labels,
      );
      if (res.success) {
        try {
          _macFilterState = await drv.fetchMacFilterState();
          final devs = await drv.fetchConnectedDevices();
          if (_driver == drv) _processDevices(devs);
        } catch (_) {}
        _addHistory(
          'MAC_FILTER',
          '${mode.name.toUpperCase()} (${macs.length})',
          'mac_filter_${mode.name}',
        );
        notifyListeners();
      }
      return res;
    });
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

    enriched.sort((a, b) {
      if (a.isAdminDevice != b.isAdminDevice) return a.isAdminDevice ? -1 : 1;
      if (a.isOnline != b.isOnline) return a.isOnline ? -1 : 1;
      if (a.isBlocked != b.isBlocked) return a.isBlocked ? 1 : -1;
      final nameCmp = a.displayName.toLowerCase().compareTo(b.displayName.toLowerCase());
      if (nameCmp != 0) return nameCmp;
      return a.normalizedMac.compareTo(b.normalizedMac);
    });

    _devices = enriched;
    if (raw.isNotEmpty && _status != null) {
      final onlineCount = enriched.where((d) => d.isOnline && !d.isBlocked).length;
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
  Future<DriverActionResult> blockDevice(
    ConnectedDevice device, {
    bool allowAdminSelfBlock = false,
  }) async {
    if (device.isAdminDevice && !allowAdminSelfBlock) {
      return DriverActionResult.fail(
        'تم منع الحظر تلقائياً: هذا هو جهاز الأدمن الحالي!',
        'Block prevented: This is your current admin management phone!',
      );
    }
    return _runUserAction(() async {
      final res = await _driver!.blockDevice(device.mac, deviceName: device.displayName);
      if (res.success) {
        _addHistory(device.normalizedMac, device.displayName, 'blocked');
        try {
          _macFilterState = await _driver!.fetchMacFilterState();
          final devs = await _driver!.fetchConnectedDevices();
          _processDevices(devs);
        } catch (_) {}
        notifyListeners();
      }
      return res;
    });
  }

  Future<DriverActionResult> unblockDevice(ConnectedDevice device) async {
    return _runUserAction(() async {
      final res = await _driver!.unblockDevice(device.mac);
      if (res.success) {
        _addHistory(device.normalizedMac, device.displayName, 'unblocked');
        try {
          _macFilterState = await _driver!.fetchMacFilterState();
          final devs = await _driver!.fetchConnectedDevices();
          _processDevices(devs);
        } catch (_) {}
        notifyListeners();
      }
      return res;
    });
  }

  Future<DriverActionResult> setSpeedLimit(
    ConnectedDevice device, {
    double? downloadMbps,
    double? uploadMbps,
  }) async {
    return _runUserAction(() async {
      final res = await _driver!.setDeviceSpeedLimit(
        mac: device.mac,
        ip: device.ip,
        downloadMbps: downloadMbps,
        uploadMbps: uploadMbps,
      );
      if (res.success) {
        try {
          final devs = await _driver!.fetchConnectedDevices();
          _processDevices(devs);
        } catch (_) {}
        notifyListeners();
      }
      return res;
    });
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
    final clean = config.sanitized();
    if (isDemoMode) {
      _demoQuotaConfig = clean;
      notifyListeners();
      return;
    }
    _quotaConfig = clean;
    await storage.saveQuotaConfig(_quotaConfig);
    notifyListeners();
    if (isLoggedIn && _driver != null) {
      unawaited(
        _driver!.syncRouterQuotaPlan(
          totalGb: clean.totalPackageGb,
          clearDay: clean.cycleStartDate.day,
        ),
      );
    }
  }

  Future<void> calibrateQuotaBaseline({required double alreadyUsedGb}) async {
    final currentBytes = _status?.totalWanBytes ?? 0;
    final next = quotaConfig.copyWith(
      baselineWanBytes: currentBytes,
      manualOffsetGb: alreadyUsedGb.clamp(0.0, QuotaConfig.maxSaneDailyGb * 10),
    );
    if (isDemoMode) {
      _demoQuotaConfig = next;
      notifyListeners();
      return;
    }
    _quotaConfig = next;
    await storage.saveQuotaConfig(_quotaConfig);
    notifyListeners();
  }

  Future<void> setManualDayUsage(String dateKey, double gb) async {
    final clamped = double.parse(
      gb.clamp(0.0, QuotaConfig.maxSaneDailyGb).toStringAsFixed(3),
    );
    final updated = Map<String, double>.from(quotaConfig.dailyUsageGb);
    updated[dateKey] = clamped;
    final next = quotaConfig.copyWith(dailyUsageGb: updated);
    if (isDemoMode) {
      _demoQuotaConfig = next;
      notifyListeners();
      return;
    }
    _quotaConfig = next;
    await storage.saveQuotaConfig(_quotaConfig);
    notifyListeners();
  }

  Future<void> deleteDayUsage(String dateKey) async {
    final updated = Map<String, double>.from(quotaConfig.dailyUsageGb)
      ..remove(dateKey);
    final next = quotaConfig.copyWith(dailyUsageGb: updated);
    if (isDemoMode) {
      _demoQuotaConfig = next;
      notifyListeners();
      return;
    }
    _quotaConfig = next;
    await storage.saveQuotaConfig(_quotaConfig);
    notifyListeners();
  }

  Future<void> clearDailyUsageHistory() async {
    final todayKey = QuotaConfig.dateKey(DateTime.now());
    final rawBytes = _status?.totalWanBytes ?? 0;
    final safeBytes =
        (rawBytes >= 0 && rawBytes <= QuotaConfig.maxSaneWanBytes) ? rawBytes : 0;
    final next = quotaConfig.copyWith(
      dailyUsageGb: {todayKey: 0.0},
      lastTrackedWanBytes: safeBytes,
      lastTrackedDate: todayKey,
      lastDailyActionTriggeredDate: '',
    );
    _lastTrackedSessionBytes = _status?.sessionBytes ?? 0;
    _pendingSessionDeltaBytes = 0;
    _dailyLimitAlertBanner = null;
    if (isDemoMode) {
      _demoQuotaConfig = next;
      notifyListeners();
      return;
    }
    _quotaConfig = next;
    await storage.saveQuotaConfig(_quotaConfig);
    notifyListeners();
  }

  Future<void> seedTodayFromSessionBytes() async {
    final sessionBytes = _status?.sessionBytes ?? 0;
    if (sessionBytes <= 0 || sessionBytes > QuotaConfig.maxSaneWanBytes) return;
    final todayKey = QuotaConfig.dateKey(DateTime.now());
    final sessionGb = double.parse(
      (sessionBytes / (1024 * 1024 * 1024))
          .clamp(0.0, QuotaConfig.maxSaneDailyGb)
          .toStringAsFixed(6),
    );
    final updated = Map<String, double>.from(quotaConfig.dailyUsageGb);
    updated[todayKey] = sessionGb;
    final next = quotaConfig.copyWith(dailyUsageGb: updated);
    _lastTrackedSessionBytes = sessionBytes;
    _pendingSessionDeltaBytes = sessionBytes;
    if (isDemoMode) {
      _demoQuotaConfig = next;
      notifyListeners();
      return;
    }
    _quotaConfig = next;
    await storage.saveQuotaConfig(_quotaConfig);
    notifyListeners();
  }

  Future<void> saveLearnedMacSchema(Map<String, dynamic> schema) async {
    await storage.saveLearnedMacSchema(schema);
    _learnedMacSchemas = List<Map<String, dynamic>>.from(storage.loadLearnedMacSchemas());
    _driver?.setLearnedMacSchemas(_learnedMacSchemas);
    notifyListeners();
  }

  // ---- Wi-Fi Actions ----
  Future<DriverActionResult> updateWifi(WifiConfig config) async {
    return _runUserAction(() async {
      final res = await _driver!.updateWifiConfig(config);
      if (res.success) {
        _wifiConfig = config;
        notifyListeners();
      }
      return res;
    });
  }

  // ---- 4G LTE & SIM Actions ----
  Future<DriverActionResult> toggleMobileData(bool enabled) async {
    final res = await _runUserAction(() => _driver!.setMobileDataEnabled(enabled));
    if (res.success) await refreshLiveMetrics(force: true);
    return res;
  }

  Future<DriverActionResult> changeNetworkMode(String mode) async {
    final res = await _runUserAction(() => _driver!.setNetworkMode(mode));
    if (res.success) await refreshLiveMetrics(force: true);
    return res;
  }

  Future<DriverActionResult> applyBandLock(List<String> bands) async {
    final res = await _runUserAction(() => _driver!.setLteBandLock(bands));
    if (res.success) await refreshLiveMetrics(force: true);
    return res;
  }

  Future<DriverActionResult> saveApn({
    required String apnName,
    required String username,
    required String protocol,
  }) async {
    final res = await _runUserAction(
      () => _driver!.updateApn(
        apnName: apnName,
        username: username,
        protocol: protocol,
      ),
    );
    if (res.success) await refreshLiveMetrics(force: true);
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
    final res = await _runUserAction(() => _driver!.updateDns(primary, secondary));
    if (res.success) await refreshLiveMetrics(force: true);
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
    final res = await _runUserAction(() => _driver!.setUpnpEnabled(enabled));
    if (res.success) await refreshLiveMetrics(force: true);
    return res;
  }

  Future<DriverActionResult> toggleRouterLed(bool enabled) async {
    if (_driver == null) {
      return DriverActionResult.fail('غير متصل بالراوتر', 'Not connected to router');
    }
    return _runUserAction(() async {
      final res = await _driver!.setRouterLedEnabled(enabled);
      if (res.success) {
        _routerLedEnabled = enabled;
        notifyListeners();
      }
      return res;
    });
  }

  Future<DriverActionResult> clearRouterTrafficCounters() async {
    if (_driver == null) {
      return DriverActionResult.fail('غير متصل بالراوتر', 'Not connected to router');
    }
    final res = await _runUserAction(() => _driver!.clearTrafficStats());
    if (res.success) {
      await refreshLiveMetrics(force: true);
      notifyListeners();
    }
    return res;
  }

  Future<DriverActionResult> toggleRouterTelnet(bool enabled) async {
    if (_driver == null) {
      return DriverActionResult.fail('غير متصل بالراوتر', 'Not connected to router');
    }
    return _runUserAction(() async {
      final res = await _driver!.setRouterTelnetEnabled(enabled);
      if (res.success) {
        _routerTelnetEnabled = enabled;
        await upsertProfile(_driver!.profile);
      } else {
        try {
          _routerTelnetEnabled = await _driver!.fetchRouterTelnetEnabled();
        } catch (_) {}
      }
      notifyListeners();
      return res;
    });
  }

  Future<DriverActionResult> toggleRouterSsh(bool enabled) async {
    if (_driver == null) {
      return DriverActionResult.fail('غير متصل بالراوتر', 'Not connected to router');
    }
    return _runUserAction(() async {
      final res = await _driver!.setRouterSshEnabled(enabled);
      if (res.success) {
        _routerSshEnabled = enabled;
      } else {
        try {
          _routerSshEnabled = await _driver!.fetchRouterSshEnabled();
        } catch (_) {}
      }
      notifyListeners();
      return res;
    });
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
    return _runUserAction(() async {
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
    });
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
    final res = await _runUserAction(() => _driver!.rebootRouter());
    if (res.success) await refreshLiveMetrics(force: true);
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
