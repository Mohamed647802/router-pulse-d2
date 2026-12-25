import 'dart:convert';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../models/connected_device.dart';
import '../../models/network_tools_models.dart';
import '../../models/quota_config.dart';
import '../../models/router_profile.dart';

class LocalStorageService {
  static const _profilesKey = 'router_profiles_v1';
  static const _activeProfileIdKey = 'active_profile_id_v1';
  static const _quotaKey = 'quota_config_v1';
  static const _deviceMetaKey = 'device_metadata_v1';
  static const _personGroupsKey = 'person_groups_v1';
  static const _deviceHistoryKey = 'device_history_v1';
  static const _parentalSchedulesKey = 'parental_schedules_v1';
  static const _autoRebootKey = 'auto_reboot_v1';
  static const _endpointOverridesKey = 'd2_endpoint_overrides_v1';
  static const _darkModeKey = 'dark_mode_v1';
  static const _localeKey = 'locale_v1';
  static const _appLockEnabledKey = 'app_lock_enabled_v1';
  static const _knownMacsKey = 'known_macs_v1';
  static const _rememberCredsKey = 'remember_creds_v1';
  static const _learnedMacSchemasKey = 'learned_mac_schemas_v1';

  final FlutterSecureStorage _secure = const FlutterSecureStorage(
    aOptions: AndroidOptions(encryptedSharedPreferences: true),
  );
  SharedPreferences? _prefs;

  Future<void> init() async {
    _prefs ??= await SharedPreferences.getInstance();
  }

  SharedPreferences get _p {
    if (_prefs == null) {
      throw StateError('LocalStorageService not initialized');
    }
    return _prefs!;
  }

  // ---- Secure Credentials ----
  Future<void> saveRouterPassword(String profileId, String password) async {
    try {
      await _secure
          .write(key: 'rp_pass_$profileId', value: password)
          .timeout(const Duration(seconds: 2));
    } catch (_) {
      await _p.setString('rp_pass_fallback_$profileId', password);
    }
  }

  Future<String?> getRouterPassword(String profileId) async {
    try {
      return await _secure
          .read(key: 'rp_pass_$profileId')
          .timeout(const Duration(seconds: 2));
    } catch (_) {
      return _p.getString('rp_pass_fallback_$profileId');
    }
  }

  Future<void> saveTelnetPassword(String profileId, String password) async {
    try {
      await _secure
          .write(key: 'rp_telnet_$profileId', value: password)
          .timeout(const Duration(seconds: 2));
    } catch (_) {
      await _p.setString('rp_telnet_fallback_$profileId', password);
    }
  }

  Future<String?> getTelnetPassword(String profileId) async {
    try {
      return await _secure
          .read(key: 'rp_telnet_$profileId')
          .timeout(const Duration(seconds: 2));
    } catch (_) {
      return _p.getString('rp_telnet_fallback_$profileId');
    }
  }

  Future<void> deleteRouterPassword(String profileId) async {
    try {
      await _secure
          .delete(key: 'rp_pass_$profileId')
          .timeout(const Duration(seconds: 2));
      await _secure
          .delete(key: 'rp_telnet_$profileId')
          .timeout(const Duration(seconds: 2));
    } catch (_) {}
    await _p.remove('rp_pass_fallback_$profileId');
    await _p.remove('rp_telnet_fallback_$profileId');
  }

  Future<void> saveAppPin(String pin) async {
    try {
      await _secure
          .write(key: 'rp_app_pin', value: pin)
          .timeout(const Duration(seconds: 2));
    } catch (_) {
      await _p.setString('rp_app_pin_fallback', pin);
    }
  }

  Future<String?> getAppPin() async {
    try {
      return await _secure
          .read(key: 'rp_app_pin')
          .timeout(const Duration(seconds: 2));
    } catch (_) {
      return _p.getString('rp_app_pin_fallback');
    }
  }

  Future<void> saveWifiQrPassword(
    String profileId,
    String key,
    String password,
  ) async {
    final k = 'rp_wifi_qr_${profileId}_$key';
    try {
      await _secure
          .write(key: k, value: password)
          .timeout(const Duration(seconds: 2));
    } catch (_) {
      await _p.setString('${k}_fallback', password);
    }
  }

  Future<String?> getWifiQrPassword(String profileId, String key) async {
    final k = 'rp_wifi_qr_${profileId}_$key';
    try {
      return await _secure
          .read(key: k)
          .timeout(const Duration(seconds: 2));
    } catch (_) {
      return _p.getString('${k}_fallback');
    }
  }

  // ---- Router Profiles ----
  List<RouterProfile> loadProfiles() {
    final raw = _p.getString(_profilesKey);
    if (raw == null || raw.isEmpty) {
      return [
        const RouterProfile(
          id: 'vodafone_home',
          name: 'راوتر فودافون البيت (D2-220G1)',
          host: '192.168.0.1',
          useHttps: true,
          username: 'Vodafone',
          driverType: RouterDriverType.greenpacketD2,
        ),
      ];
    }
    try {
      final list = jsonDecode(raw) as List<dynamic>;
      return list
          .map((e) => RouterProfile.fromJson(e as Map<String, dynamic>))
          .toList();
    } catch (_) {
      return [
        const RouterProfile(
          id: 'vodafone_home',
          name: 'راوتر فودافون البيت (D2-220G1)',
          host: '192.168.0.1',
          useHttps: true,
          username: 'Vodafone',
          driverType: RouterDriverType.greenpacketD2,
        ),
      ];
    }
  }

  Future<void> saveProfiles(List<RouterProfile> profiles) async {
    final encoded = jsonEncode(profiles.map((e) => e.toJson()).toList());
    await _p.setString(_profilesKey, encoded);
  }

  String? getActiveProfileId() => _p.getString(_activeProfileIdKey);
  Future<void> setActiveProfileId(String id) =>
      _p.setString(_activeProfileIdKey, id);

  bool getRememberCredentials() => _p.getBool(_rememberCredsKey) ?? true;
  Future<void> setRememberCredentials(bool v) =>
      _p.setBool(_rememberCredsKey, v);

  // ---- Quota Config ----
  QuotaConfig loadQuotaConfig() {
    final raw = _p.getString(_quotaKey);
    if (raw == null) return QuotaConfig.defaults();
    try {
      return QuotaConfig.fromJson(jsonDecode(raw) as Map<String, dynamic>);
    } catch (_) {
      return QuotaConfig.defaults();
    }
  }

  Future<void> saveQuotaConfig(QuotaConfig config) async {
    await _p.setString(_quotaKey, jsonEncode(config.toJson()));
  }

  // ---- Device Metadata (Custom Names & Icons) ----
  Map<String, DeviceMetadata> loadDeviceMetadata() {
    final raw = _p.getString(_deviceMetaKey);
    if (raw == null) return {};
    try {
      final map = jsonDecode(raw) as Map<String, dynamic>;
      return map.map(
        (k, v) => MapEntry(k, DeviceMetadata.fromJson(v as Map<String, dynamic>)),
      );
    } catch (_) {
      return {};
    }
  }

  Future<void> saveDeviceMetadata(Map<String, DeviceMetadata> data) async {
    final encoded = jsonEncode(data.map((k, v) => MapEntry(k, v.toJson())));
    await _p.setString(_deviceMetaKey, encoded);
  }

  // ---- Person Groups (Randomized MAC grouping) ----
  List<PersonGroup> loadPersonGroups() {
    final raw = _p.getString(_personGroupsKey);
    if (raw == null) return [];
    try {
      final list = jsonDecode(raw) as List<dynamic>;
      return list
          .map((e) => PersonGroup.fromJson(e as Map<String, dynamic>))
          .toList();
    } catch (_) {
      return [];
    }
  }

  Future<void> savePersonGroups(List<PersonGroup> groups) async {
    await _p.setString(
      _personGroupsKey,
      jsonEncode(groups.map((e) => e.toJson()).toList()),
    );
  }

  // ---- Device History & Known MACs ----
  List<DeviceHistoryEntry> loadDeviceHistory() {
    final raw = _p.getString(_deviceHistoryKey);
    if (raw == null) return [];
    try {
      final list = jsonDecode(raw) as List<dynamic>;
      return list
          .map((e) => DeviceHistoryEntry.fromJson(e as Map<String, dynamic>))
          .toList();
    } catch (_) {
      return [];
    }
  }

  Future<void> saveDeviceHistory(List<DeviceHistoryEntry> entries) async {
    final trimmed = entries.take(150).toList();
    await _p.setString(
      _deviceHistoryKey,
      jsonEncode(trimmed.map((e) => e.toJson()).toList()),
    );
  }

  Set<String> loadKnownMacs() {
    return (_p.getStringList(_knownMacsKey) ?? []).toSet();
  }

  Future<void> saveKnownMacs(Set<String> macs) async {
    await _p.setStringList(_knownMacsKey, macs.toList());
  }

  // ---- Parental Schedules & Auto Reboot ----
  List<ParentalSchedule> loadParentalSchedules() {
    final raw = _p.getString(_parentalSchedulesKey);
    if (raw == null) return [];
    try {
      final list = jsonDecode(raw) as List<dynamic>;
      return list
          .map((e) => ParentalSchedule.fromJson(e as Map<String, dynamic>))
          .toList();
    } catch (_) {
      return [];
    }
  }

  Future<void> saveParentalSchedules(List<ParentalSchedule> schedules) async {
    await _p.setString(
      _parentalSchedulesKey,
      jsonEncode(schedules.map((e) => e.toJson()).toList()),
    );
  }

  AutoRebootConfig loadAutoReboot() {
    final raw = _p.getString(_autoRebootKey);
    if (raw == null) return const AutoRebootConfig();
    try {
      return AutoRebootConfig.fromJson(jsonDecode(raw) as Map<String, dynamic>);
    } catch (_) {
      return const AutoRebootConfig();
    }
  }

  Future<void> saveAutoReboot(AutoRebootConfig cfg) async {
    await _p.setString(_autoRebootKey, jsonEncode(cfg.toJson()));
  }

  // ---- Endpoint Overrides for D2-220G1 ----
  Map<String, String> loadEndpointOverrides() {
    final raw = _p.getString(_endpointOverridesKey);
    if (raw == null) return {};
    try {
      final map = jsonDecode(raw) as Map<String, dynamic>;
      return map.map((k, v) => MapEntry(k, v.toString()));
    } catch (_) {
      return {};
    }
  }

  Future<void> saveEndpointOverrides(Map<String, String> overrides) async {
    await _p.setString(_endpointOverridesKey, jsonEncode(overrides));
  }

  // ---- App Preferences ----
  bool getDarkMode() => _p.getBool(_darkModeKey) ?? true;
  Future<void> setDarkMode(bool v) => _p.setBool(_darkModeKey, v);

  String getLocaleCode() => _p.getString(_localeKey) ?? 'ar';
  Future<void> setLocaleCode(String code) => _p.setString(_localeKey, code);

  bool getAppLockEnabled() => _p.getBool(_appLockEnabledKey) ?? false;
  Future<void> setAppLockEnabled(bool v) => _p.setBool(_appLockEnabledKey, v);

  // ---- Backup & Restore (non-secret app settings) ----
  String exportBackupJson() {
    final payload = {
      'exportedAt': DateTime.now().toIso8601String(),
      'version': 1,
      'profiles': loadProfiles().map((e) => e.toJson()).toList(),
      'quota': loadQuotaConfig().toJson(),
      'deviceMetadata':
          loadDeviceMetadata().map((k, v) => MapEntry(k, v.toJson())),
      'personGroups': loadPersonGroups().map((e) => e.toJson()).toList(),
      'parentalSchedules':
          loadParentalSchedules().map((e) => e.toJson()).toList(),
      'autoReboot': loadAutoReboot().toJson(),
      'endpointOverrides': loadEndpointOverrides(),
    };
    return const JsonEncoder.withIndent('  ').convert(payload);
  }

  Future<void> importBackupJson(String rawJson) async {
    final data = jsonDecode(rawJson) as Map<String, dynamic>;
    if (data['profiles'] is List) {
      final list = (data['profiles'] as List)
          .map((e) => RouterProfile.fromJson(e as Map<String, dynamic>))
          .toList();
      if (list.isNotEmpty) await saveProfiles(list);
    }
    if (data['quota'] is Map<String, dynamic>) {
      await saveQuotaConfig(
        QuotaConfig.fromJson(data['quota'] as Map<String, dynamic>),
      );
    }
    if (data['deviceMetadata'] is Map<String, dynamic>) {
      final map = (data['deviceMetadata'] as Map<String, dynamic>).map(
        (k, v) => MapEntry(k, DeviceMetadata.fromJson(v as Map<String, dynamic>)),
      );
      await saveDeviceMetadata(map);
    }
    if (data['personGroups'] is List) {
      final list = (data['personGroups'] as List)
          .map((e) => PersonGroup.fromJson(e as Map<String, dynamic>))
          .toList();
      await savePersonGroups(list);
    }
    if (data['parentalSchedules'] is List) {
      final list = (data['parentalSchedules'] as List)
          .map((e) => ParentalSchedule.fromJson(e as Map<String, dynamic>))
          .toList();
      await saveParentalSchedules(list);
    }
    if (data['autoReboot'] is Map<String, dynamic>) {
      await saveAutoReboot(
        AutoRebootConfig.fromJson(data['autoReboot'] as Map<String, dynamic>),
      );
    }
    if (data['endpointOverrides'] is Map<String, dynamic>) {
      final map = (data['endpointOverrides'] as Map<String, dynamic>)
          .map((k, v) => MapEntry(k, v.toString()));
      await saveEndpointOverrides(map);
    }
  }

  // ---- Auto-Learned MAC Filter Schemas ----
  List<Map<String, dynamic>> loadLearnedMacSchemas() {
    final raw = _p.getString(_learnedMacSchemasKey);
    if (raw == null || raw.isEmpty) return [];
    try {
      final list = jsonDecode(raw) as List<dynamic>;
      return list
          .whereType<Map>()
          .map((e) => e.map((k, v) => MapEntry(k.toString(), v)))
          .toList();
    } catch (_) {
      return [];
    }
  }

  Future<void> saveLearnedMacSchema(Map<String, dynamic> schema) async {
    final url = (schema['url'] ?? '').toString().trim();
    final method = (schema['method'] ?? 'POST').toString().trim().toUpperCase();
    if (url.isEmpty) return;

    final existing = loadLearnedMacSchemas();
    existing.removeWhere(
      (item) =>
          (item['url'] ?? '').toString().trim() == url &&
          (item['method'] ?? '').toString().trim().toUpperCase() == method,
    );
    existing.insert(0, {
      ...schema,
      'url': url,
      'method': method,
    });
    final trimmed = existing.take(10).toList();
    await _p.setString(_learnedMacSchemasKey, jsonEncode(trimmed));
  }
}
