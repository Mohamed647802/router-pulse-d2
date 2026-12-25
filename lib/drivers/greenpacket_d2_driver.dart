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

enum _GpProtocol { webV1, ubus, luci, legacyCgi }

/// Real multi-protocol HTTP/HTTPS + Optional Telnet Driver for Vodafone Greenpacket D2-220G1.
/// Wired to the exact live `/web/v1/...` schemas captured from `https://192.168.0.1`.
class GreenpacketD2Driver implements RouterDriver {
  RouterProfile _profile;

  @override
  RouterProfile get profile => _profile;

  final GreenpacketD2Endpoints endpoints;
  final Map<String, String> _endpointOverrides;
  late final Dio _dio;
  final bool _customDioProvided;

  late String _activeBaseUrl;
  String? _authToken;
  String? _ubusSession;
  String? _sessionCookie;
  String? _csrfToken;
  String? _lastUsername;
  String? _lastPassword;
  String? _telnetPassword;
  bool _authenticated = false;
  bool _telnetAvailable = false;
  _GpProtocol _protocol = _GpProtocol.webV1;

  // Live throughput calculation from CurrentRecvVolume / CurrentTreanVolume deltas
  int? _prevCurRxBytes;
  int? _prevCurTxBytes;
  DateTime? _prevSampleTime;

  // Zero-flicker sticky caches (prevents transient empty responses from wiping UI)
  RouterStatus? _lastValidStatus;
  LteSignalInfo? _lastValidSignal;
  List<ConnectedDevice> _lastValidDevices = const [];
  MacFilterState _lastValidMacFilter = const MacFilterState();
  Map<String, dynamic> _cachedDev = {};
  Map<String, dynamic> _cachedDns = {};
  Map<String, dynamic> _cachedUpnp = {};
  DateTime? _lastTelnetTrafficPoll;
  Map<String, ({int rx, int tx})> _cachedTelnetIpBytes = {};
  Map<String, dynamic> _cachedInternet = {};
  DateTime? _cachedInternetAt;
  Map<String, dynamic> _cachedCa = {};
  Map<String, dynamic> _cachedModeMap = {};
  Map<String, dynamic> _cachedApnMap = {};
  Map<String, dynamic> _cachedApnStatus = {};
  Map<String, dynamic> _cachedWifiLan = {};
  Map<String, dynamic> _cachedTrafficPlan = {};
  Map<String, dynamic> _cachedStatistics = {};
  String? _activeQosEndpoint;
  int _lightweightTick = 0;
  bool _jsSchemaDiscovered = false;
  Map<String, dynamic> _discoveredMacHints = {};
  int? _winningMacAddVariant;
  List<Map<String, dynamic>> _learnedMacSchemas;
  String _lastMacWriteError = '';

  @override
  void setLearnedMacSchemas(List<Map<String, dynamic>> schemas) {
    _learnedMacSchemas = List<Map<String, dynamic>>.from(schemas);
  }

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
    notes: 'Wired to Vodafone Greenpacket D2-220G1 /web/v1/ REST API.',
  );

  final List<EndpointLogEntry> _logs = [];

  GreenpacketD2Driver({
    required RouterProfile profile,
    Map<String, String>? endpointOverrides,
    List<Map<String, dynamic>>? learnedMacSchemas,
    Dio? dio,
  })  : _profile = profile,
        _endpointOverrides = endpointOverrides ?? const {},
        _learnedMacSchemas = List<Map<String, dynamic>>.from(learnedMacSchemas ?? const []),
        _customDioProvided = dio != null,
        endpoints = GreenpacketD2Endpoints(overrides: endpointOverrides) {
    final cleanHost = _extractCleanHost(profile.host);
    _activeBaseUrl = '${profile.useHttps ? 'https' : 'http'}://$cleanHost';

    if (dio != null) {
      _dio = dio;
    } else {
      _dio = Dio(
        BaseOptions(
          baseUrl: _activeBaseUrl,
          connectTimeout: const Duration(seconds: 4),
          receiveTimeout: const Duration(seconds: 7),
          sendTimeout: const Duration(seconds: 6),
          followRedirects: true,
          validateStatus: (status) => status != null && status < 500,
          headers: {'Accept': 'application/json, text/plain, */*'},
        ),
      );
      configureLocalRouterDio(_dio, allowSelfSignedCert: true);
    }
  }

  /// Hands off an active browser/WebView session straight into the native driver
  /// without triggering a duplicate-admin-session conflict.
  void adoptAuthenticatedSession({
    required String baseUrl,
    String? authToken,
    String? cookie,
  }) {
    final cleaned = baseUrl.trim().replaceAll(RegExp(r'/+$'), '');
    if (cleaned.isNotEmpty) {
      _setBaseUrl(cleaned);
    }
    if (authToken != null && authToken.trim().isNotEmpty) {
      _authToken = authToken.trim();
    }
    if (cookie != null && cookie.trim().isNotEmpty) {
      _sessionCookie = cookie.trim();
    }
    _protocol = _GpProtocol.webV1;
    _authenticated = true;
  }

  static String _extractCleanHost(String raw) {
    var h = raw.trim();
    h = h.replaceFirst(RegExp(r'^https?://', caseSensitive: false), '');
    h = h.replaceAll(RegExp(r'/.*$'), '');
    return h.isEmpty ? '192.168.0.1' : h;
  }

  String get activeBaseUrl => _activeBaseUrl;

  /// Sanity ceiling (20 TB) preventing corrupted/wrapped firmware counters like `171799G`.
  static const int maxSaneTrafficBytes = 20 * 1024 * 1024 * 1024 * 1024;

  static bool _isValidClientMac(String mac) {
    final norm = Formatters.normalizeMac(mac);
    if (norm.isEmpty) return false;
    if (norm == '00:00:00:00:00:00' || norm == 'FF:FF:FF:FF:FF:FF') return false;
    return RegExp(r'^[0-9A-F]{2}(:[0-9A-F]{2}){5}$').hasMatch(norm);
  }

  /// Parses human-readable Greenpacket traffic strings like `'46.744GB'`, `'1,234.5 MB'`,
  /// `'800KB'`, `'1.5 TB'`, or raw byte integers/strings into exact integer bytes.
  /// Rejects negative values and corrupted wraparound values above [maxSaneTrafficBytes].
  static int parseTrafficBytes(dynamic raw, {String? unitHint}) {
    if (raw == null) return 0;
    if (raw is num) {
      final numVal = raw.toDouble();
      if (numVal.isNaN || numVal.isInfinite || numVal <= 0) return 0;
      final hint = (unitHint ?? 'B').trim().toUpperCase();
      final double mult;
      switch (hint) {
        case 'TB':
        case 'T':
        case 'TIB':
          mult = 1024 * 1024 * 1024 * 1024;
          break;
        case 'GB':
        case 'G':
        case 'GIB':
          mult = 1024 * 1024 * 1024;
          break;
        case 'MB':
        case 'M':
        case 'MIB':
          mult = 1024 * 1024;
          break;
        case 'KB':
        case 'K':
        case 'KIB':
          mult = 1024;
          break;
        default:
          mult = 1;
          break;
      }
      final computed = numVal * mult;
      if (computed.isNaN || computed.isInfinite || computed < 0 || computed > maxSaneTrafficBytes) {
        return 0;
      }
      return computed.round();
    }
    final str = raw.toString().trim();
    if (str.isEmpty || str == '-' || str == 'N/A') return 0;

    final match = RegExp(
      r'(-?[0-9][0-9,]*(?:\.[0-9]+)?|-?[0-9]+,[0-9]{1,3})\s*(TB|T|GB|G|MB|M|KB|K|B)?',
      caseSensitive: false,
    ).firstMatch(str);
    if (match == null) return 0;

    var numStr = match.group(1)!.trim();
    if (numStr.contains(',')) {
      if (numStr.contains('.')) {
        // e.g. "1,234.5" -> strip thousands commas
        numStr = numStr.replaceAll(',', '');
      } else if (RegExp(r'^-?[0-9]{1,3}(?:,[0-9]{3})+$').hasMatch(numStr)) {
        // e.g. "1,234" or "12,345,678" -> strip thousands commas
        numStr = numStr.replaceAll(',', '');
      } else {
        // European single decimal comma e.g. "12,5"
        numStr = numStr.replaceAll(',', '.');
      }
    }

    final numVal = double.tryParse(numStr) ?? 0.0;
    if (numVal.isNaN || numVal.isInfinite || numVal <= 0) return 0;

    final unit = (match.group(2) ?? unitHint ?? 'B').trim().toUpperCase();
    final double mult;
    switch (unit) {
      case 'TB':
      case 'T':
      case 'TIB':
        mult = 1024 * 1024 * 1024 * 1024;
        break;
      case 'GB':
      case 'G':
      case 'GIB':
        mult = 1024 * 1024 * 1024;
        break;
      case 'MB':
      case 'M':
      case 'MIB':
        mult = 1024 * 1024;
        break;
      case 'KB':
      case 'K':
      case 'KIB':
        mult = 1024;
        break;
      default:
        mult = 1;
        break;
    }

    final computed = numVal * mult;
    if (computed.isNaN || computed.isInfinite || computed < 0 || computed > maxSaneTrafficBytes) {
      return 0;
    }
    return computed.round();
  }

  /// Parses Greenpacket uptime strings like `'4days 19hours 6mins'`, `'02:15:30'`,
  /// or integer seconds into a [Duration].
  static Duration parseUptimeDuration(dynamic raw) {
    if (raw == null) return Duration.zero;
    if (raw is int) return Duration(seconds: raw < 0 ? 0 : raw);
    if (raw is num) return Duration(seconds: raw < 0 ? 0 : raw.round());
    final str = raw.toString().trim();
    if (str.isEmpty || str == '-' || str == 'N/A') return Duration.zero;

    final pureSec = int.tryParse(str);
    if (pureSec != null) return Duration(seconds: pureSec < 0 ? 0 : pureSec);

    final dMatch = RegExp(r'(\d+)\s*(?:days?|d)\b', caseSensitive: false).firstMatch(str);
    final hMatch = RegExp(r'(\d+)\s*(?:hours?|hrs?|h)\b', caseSensitive: false).firstMatch(str);
    final mMatch = RegExp(r'(\d+)\s*(?:minutes?|mins?|m)\b', caseSensitive: false).firstMatch(str);
    final sMatch = RegExp(r'(\d+)\s*(?:seconds?|secs?|s)\b', caseSensitive: false).firstMatch(str);
    if (dMatch != null || hMatch != null || mMatch != null || sMatch != null) {
      return Duration(
        days: int.tryParse(dMatch?.group(1) ?? '0') ?? 0,
        hours: int.tryParse(hMatch?.group(1) ?? '0') ?? 0,
        minutes: int.tryParse(mMatch?.group(1) ?? '0') ?? 0,
        seconds: int.tryParse(sMatch?.group(1) ?? '0') ?? 0,
      );
    }

    if (str.contains(':')) {
      final parts = str.split(':').map((e) => int.tryParse(e.trim()) ?? 0).toList();
      if (parts.length == 3) {
        return Duration(hours: parts[0], minutes: parts[1], seconds: parts[2]);
      }
      if (parts.length == 4) {
        return Duration(
          days: parts[0],
          hours: parts[1],
          minutes: parts[2],
          seconds: parts[3],
        );
      }
    }

    return Duration.zero;
  }

  /// Formats band identifiers cleanly (e.g. `'3'` -> `'B3'`, `'B3'` -> `'B3'`).
  static String _formatBand(String raw) {
    final clean = raw.trim();
    if (clean.isEmpty) return 'B3';
    if (RegExp(r'^\d+$').hasMatch(clean)) return 'B$clean';
    return clean;
  }

  /// Preserves the exact boolean representation used by the router firmware.
  dynamic _encodeBoolLike(dynamic existing, bool target) {
    if (existing is bool) return target;
    if (existing is int) return target ? 1 : 0;
    if (existing is num) return target ? 1 : 0;
    if (existing is String) {
      final l = existing.trim().toLowerCase();
      if (l == 'enable' || l == 'disable') {
        return existing[0] == existing[0].toUpperCase()
            ? (target ? 'Enable' : 'Disable')
            : (target ? 'enable' : 'disable');
      }
      if (l == 'enabled' || l == 'disabled') {
        return existing[0] == existing[0].toUpperCase()
            ? (target ? 'Enabled' : 'Disabled')
            : (target ? 'enabled' : 'disabled');
      }
      if (l == 'on' || l == 'off') {
        return existing[0] == existing[0].toUpperCase()
            ? (target ? 'On' : 'Off')
            : (target ? 'on' : 'off');
      }
      if (l == 'true' || l == 'false') {
        return target ? 'true' : 'false';
      }
      if (l == '1' || l == '0') {
        return target ? '1' : '0';
      }
    }
    return target ? 1 : 0;
  }

  bool _isApiSuccess(Response<dynamic> res) {
    final status = res.statusCode ?? 0;
    if (status < 200 || status >= 300) return false;
    final decoded = _tryDecodeJson(res.data);
    if (decoded is Map && decoded.containsKey('code')) {
      final code = int.tryParse(decoded['code']?.toString() ?? '');
      return code == 200;
    }
    return true;
  }

  String _extractApiError(Response<dynamic> res) {
    final decoded = _tryDecodeJson(res.data);
    if (decoded is Map) {
      final msg = decoded['msg']?.toString() ?? decoded['message']?.toString() ?? '';
      final code = decoded['code']?.toString() ?? '';
      if (msg.isNotEmpty) return '$msg${code.isNotEmpty ? " (code $code)" : ""}';
      if (code.isNotEmpty) return 'code $code';
    }
    return 'HTTP ${res.statusCode ?? "?"}';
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
        snippet: snippet.length > 260 ? '${snippet.substring(0, 260)}...' : snippet,
      ),
    );
    if (_logs.length > 120) _logs.removeLast();
  }

  void _setBaseUrl(String baseUrl) {
    _activeBaseUrl = baseUrl;
    if (!_customDioProvided) {
      _dio.options.baseUrl = baseUrl;
    }
  }

  Map<String, dynamic> _authHeaders() => {
        'Accept': 'application/json, text/plain, */*',
        'Authorization': ?_authToken,
        'Cookie': ?_sessionCookie,
        'X-CSRF-Token': ?_csrfToken,
        'Referer': '$_activeBaseUrl/',
      };

  void _captureSessionHeaders(Response<dynamic> res) {
    final setCookies = res.headers['set-cookie'];
    if (setCookies != null && setCookies.isNotEmpty) {
      final merged = <String, String>{};
      if (_sessionCookie != null && _sessionCookie!.isNotEmpty) {
        for (final part in _sessionCookie!.split(';')) {
          final eq = part.indexOf('=');
          if (eq > 0) {
            merged[part.substring(0, eq).trim()] = part.substring(eq + 1).trim();
          }
        }
      }
      for (final c in setCookies) {
        final pair = c.split(';').first.trim();
        final eq = pair.indexOf('=');
        if (eq > 0) {
          merged[pair.substring(0, eq).trim()] = pair.substring(eq + 1).trim();
        }
      }
      _sessionCookie = merged.entries.map((e) => '${e.key}=${e.value}').join('; ');
    }
    final authHdr = res.headers.value('authorization');
    if (authHdr != null && authHdr.isNotEmpty) {
      _authToken = authHdr;
    }
    final csrfHdr = res.headers.value('x-csrf-token') ??
        res.headers.value('__requestverificationtoken');
    if (csrfHdr != null && csrfHdr.isNotEmpty) {
      _csrfToken = csrfHdr;
    }
  }

  Future<String> _discoverTransportBaseUrl() async {
    if (_customDioProvided) return _activeBaseUrl;
    final cleanHost = _extractCleanHost(profile.host);
    for (final base in ['https://$cleanHost', 'http://$cleanHost']) {
      final sw = Stopwatch()..start();
      try {
        final res = await _dio.get<dynamic>(
          '$base/',
          options: Options(
            followRedirects: false,
            sendTimeout: const Duration(seconds: 4),
            receiveTimeout: const Duration(seconds: 4),
            validateStatus: (s) => s != null && s < 600,
          ),
        );
        sw.stop();
        _captureSessionHeaders(res);
        final status = res.statusCode ?? 0;
        final location = res.headers.value('location') ?? '';
        _recordLog(
          method: 'GET',
          path: '$base/',
          statusCode: status,
          durationMs: sw.elapsedMilliseconds,
          success: status >= 200 && status < 400,
          snippet: location.isNotEmpty ? 'Redirect -> $location' : (res.data?.toString() ?? ''),
        );
        if (base.startsWith('http://') &&
            (status == 301 || status == 302 || status == 307 || status == 308) &&
            location.toLowerCase().startsWith('https://')) {
          final target = 'https://$cleanHost';
          _setBaseUrl(target);
          return target;
        }
        _setBaseUrl(base);
        return base;
      } catch (e) {
        sw.stop();
        _recordLog(
          method: 'GET',
          path: '$base/',
          statusCode: null,
          durationMs: sw.elapsedMilliseconds,
          success: false,
          snippet: e.toString(),
        );
      }
    }
    return _activeBaseUrl;
  }

  Future<Response<dynamic>> _request(
    String method,
    String path, {
    Object? data,
    Map<String, dynamic>? queryParameters,
    String? contentType,
    bool followRedirects = true,
    bool retryOnAuthFailure = true,
    Duration? receiveTimeout,
  }) async {
    final sw = Stopwatch()..start();
    final fullUrl = path.startsWith('http') ? path : '$_activeBaseUrl$path';
    try {
      final response = await _dio.request<dynamic>(
        fullUrl,
        data: data,
        queryParameters: queryParameters,
        options: Options(
          method: method,
          contentType: contentType,
          followRedirects: followRedirects,
          receiveTimeout: receiveTimeout,
          headers: _authHeaders(),
        ),
      );
      sw.stop();
      _captureSessionHeaders(response);
      final ok = _isApiSuccess(response);
      _recordLog(
        method: method,
        path: fullUrl,
        statusCode: response.statusCode,
        durationMs: sw.elapsedMilliseconds,
        success: ok,
        snippet: response.data?.toString() ?? '',
      );

      if (retryOnAuthFailure &&
          _isSessionExpired(response) &&
          _lastUsername != null &&
          _lastPassword != null) {
        final relogin = await login(
          username: _lastUsername!,
          password: _lastPassword!,
          telnetPassword: _telnetPassword,
          forceLogin: false,
        );
        if (relogin.success) {
          return await _request(
            method,
            path,
            data: data,
            queryParameters: queryParameters,
            contentType: contentType,
            followRedirects: followRedirects,
            retryOnAuthFailure: false,
            receiveTimeout: receiveTimeout,
          );
        }
      }
      return response;
    } catch (e) {
      sw.stop();
      _recordLog(
        method: method,
        path: fullUrl,
        statusCode: null,
        durationMs: sw.elapsedMilliseconds,
        success: false,
        snippet: e.toString(),
      );
      rethrow;
    }
  }

  bool _isSessionExpired(Response<dynamic> res) {
    if (res.statusCode == 401 || res.statusCode == 403) return true;
    final decoded = _tryDecodeJson(res.data);
    if (decoded is Map) {
      final code = int.tryParse(decoded['code']?.toString() ?? '');
      if (code == 401 || code == 403 || code == 1001) return true;
    }
    return false;
  }

  dynamic _tryDecodeJson(dynamic raw) {
    if (raw is Map || raw is List) return raw;
    if (raw is String) {
      final trimmed = raw.trim();
      if (trimmed.startsWith('{') || trimmed.startsWith('[')) {
        try {
          return jsonDecode(trimmed);
        } catch (_) {}
      }
    }
    return null;
  }

  /// Unwraps Greenpacket `{code: 200, msg: "...", data: ...}` envelopes automatically.
  Map<String, dynamic> _parseMap(dynamic raw) {
    final decoded = _tryDecodeJson(raw);
    if (decoded is Map) {
      final m = decoded.map((k, v) => MapEntry(k.toString(), v));
      if (m.containsKey('code') && m['data'] is Map) {
        return (m['data'] as Map).map((k, v) => MapEntry(k.toString(), v));
      }
      if (m.containsKey('code') && m['data'] is List) {
        return {'Items': m['data'], 'items': m['data']};
      }
      return m;
    }
    if (decoded is List) {
      return {'Items': decoded, 'items': decoded};
    }
    if (raw is String) {
      final trimmed = raw.trim();
      if (trimmed.toLowerCase().contains('<html') ||
          trimmed.toLowerCase().contains('<!doctype')) {
        return {};
      }
      final map = <String, dynamic>{};
      for (final line in trimmed.split('\n')) {
        final kv = RegExp(
          r'''^\s*(?:var\s+)?([A-Za-z0-9_.\-]+)\s*[:=]\s*["']?([^"';\r\n]+)["']?''',
        ).firstMatch(line);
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

  double _doubleVal(Map<String, dynamic> m, List<String> keys, {double fallback = 0.0}) {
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

  String _strVal(Map<String, dynamic> m, List<String> keys, {String fallback = ''}) {
    for (final k in keys) {
      final v = m[k];
      if (v != null && v.toString().trim().isNotEmpty && v.toString().trim() != '-') {
        return v.toString().trim();
      }
    }
    return fallback;
  }

  bool _boolVal(Map<String, dynamic> m, List<String> keys, {bool fallback = false}) {
    for (final k in keys) {
      final v = m[k];
      if (v is bool) return v;
      if (v is num) return v != 0;
      if (v is String) {
        final l = v.trim().toLowerCase();
        if (['1', 'true', 'enable', 'enabled', 'on', 'yes', 'connected', 'up', 'ready']
            .contains(l)) {
          return true;
        }
        if (['0', 'false', 'disable', 'disabled', 'off', 'no', 'disconnected', 'down']
            .contains(l)) {
          return false;
        }
      }
    }
    return fallback;
  }

  bool _isConflictResponse(int? code, String msg) {
    if (code == 409 || code == 1002 || code == 1003) return true;
    return RegExp(
      r'already|another|session|occupied|online|logged\s*in|max.*user|user.*exist|busy|kick',
      caseSensitive: false,
    ).hasMatch(msg);
  }

  @override
  Future<DriverActionResult> login({
    required String username,
    required String password,
    String? telnetPassword,
    bool forceLogin = false,
  }) async {
    _lastUsername = username;
    _lastPassword = password;
    _telnetPassword = telnetPassword;
    _authToken = null;
    _ubusSession = null;
    _sessionCookie = null;
    _csrfToken = null;
    _authenticated = false;

    try {
      await _discoverTransportBaseUrl();

      final hasCustomLogin = _endpointOverrides.containsKey('login') &&
          _endpointOverrides['login']!.trim().isNotEmpty;

      if (!hasCustomLogin || endpoints['login'].contains('/web/v1/')) {
        final webV1Result = await _tryWebV1Login(
          username: username,
          password: password,
          forceLogin: forceLogin,
        );
        if (webV1Result != null) {
          if (webV1Result.success) await _detectRuntimeCapabilities();
          return webV1Result;
        }
      }

      final ubusResult = await _tryUbusLogin(username: username, password: password);
      if (ubusResult != null) {
        if (ubusResult.success) await _detectRuntimeCapabilities();
        return ubusResult;
      }

      final luciResult = await _tryLuciLogin(username: username, password: password);
      if (luciResult != null) {
        if (luciResult.success) await _detectRuntimeCapabilities();
        return luciResult;
      }

      final legacyResult = await _tryLegacyCgiLogin(
        username: username,
        password: password,
      );
      if (legacyResult.success) await _detectRuntimeCapabilities();
      return legacyResult;
    } on DioException catch (e) {
      _authenticated = false;
      return DriverActionResult.fail(
        'تعذر الوصول للراوتر على $_activeBaseUrl — تأكد من اتصالك بواي فاي الراوتر وإيقاف بيانات الموبايل (4G). (${e.message ?? e.type.name})',
        'Could not reach router at $_activeBaseUrl. Ensure you are connected to the router Wi-Fi with mobile data turned off. (${e.message ?? e.type.name})',
      );
    } catch (e) {
      _authenticated = false;
      return DriverActionResult.fail(
        'حدث خطأ أثناء الاتصال: $e',
        'Connection error: $e',
      );
    }
  }

  Future<DriverActionResult?> _tryWebV1Login({
    required String username,
    required String password,
    required bool forceLogin,
  }) async {
    final loginPath = endpoints['login'];
    final payload = <String, dynamic>{
      'username': username,
      'password': password,
      if (forceLogin) 'force': true,
      if (forceLogin) 'isForce': 1,
    };

    Response<dynamic> res;
    try {
      res = await _request(
        'POST',
        loginPath,
        data: payload,
        contentType: 'application/json',
        followRedirects: false,
        retryOnAuthFailure: false,
      );
    } on DioException catch (e) {
      if (e.type == DioExceptionType.connectionError ||
          e.type == DioExceptionType.connectionTimeout) {
        rethrow;
      }
      return null;
    }

    if ((res.statusCode == 301 ||
            res.statusCode == 302 ||
            res.statusCode == 307 ||
            res.statusCode == 308) &&
        !_customDioProvided) {
      final loc = res.headers.value('location') ?? '';
      if (loc.toLowerCase().startsWith('https://')) {
        _setBaseUrl('https://${_extractCleanHost(profile.host)}');
        res = await _request(
          'POST',
          loginPath,
          data: payload,
          contentType: 'application/json',
          followRedirects: false,
          retryOnAuthFailure: false,
        );
      }
    }

    if (res.statusCode == 404 || res.statusCode == 405) return null;
    final decoded = _tryDecodeJson(res.data);
    if (decoded is! Map) return null;

    final envelope = decoded.map((k, v) => MapEntry(k.toString(), v));
    final code = int.tryParse(envelope['code']?.toString() ?? '');
    final msg = envelope['msg']?.toString() ?? envelope['message']?.toString() ?? '';
    final dataMap = envelope['data'] is Map
        ? (envelope['data'] as Map).map((k, v) => MapEntry(k.toString(), v))
        : <String, dynamic>{};

    final token = _strVal(dataMap, ['Authorization', 'authorization', 'token', 'access_token']);
    if ((res.statusCode == 200 && code == 200) || token.isNotEmpty) {
      _authToken = token.isNotEmpty ? token : _authToken;
      _protocol = _GpProtocol.webV1;
      _authenticated = true;
      return DriverActionResult.ok(
        'تم الاتصال بنجاح براوتر Vodafone D2-220G1 ($_activeBaseUrl)',
        'Connected successfully to Vodafone D2-220G1 ($_activeBaseUrl)',
      );
    }

    if (_isConflictResponse(code, msg)) {
      if (forceLogin) {
        try {
          final forceRes = await _request(
            'POST',
            '/web/v1/user/forcelogin',
            data: payload,
            contentType: 'application/json',
            followRedirects: false,
            retryOnAuthFailure: false,
          );
          final forceJson = _tryDecodeJson(forceRes.data);
          if (forceJson is Map) {
            final fCode = int.tryParse(forceJson['code']?.toString() ?? '');
            final fData = forceJson['data'] is Map
                ? (forceJson['data'] as Map).map((k, v) => MapEntry(k.toString(), v))
                : <String, dynamic>{};
            final fToken = _strVal(fData, ['Authorization', 'authorization', 'token']);
            if (fCode == 200 || fToken.isNotEmpty) {
              _authToken = fToken.isNotEmpty ? fToken : _authToken;
              _protocol = _GpProtocol.webV1;
              _authenticated = true;
              return DriverActionResult.ok(
                'تم إنهاء الجلسة السابقة والاتصال بنجاح بالراوتر',
                'Ended previous session and connected to router',
              );
            }
          }
        } catch (_) {}
      }
      return DriverActionResult.conflict(
        'توجد جلسة أدمن أخرى مفتوحة حالياً على الراوتر${msg.isNotEmpty ? " ($msg)" : ""}. اضغط "إنهاء الجلسة النشطة وتسجيل الدخول" للمتابعة.',
        'Another admin session is currently active on the router${msg.isNotEmpty ? " ($msg)" : ""}. Tap Force Login to continue.',
      );
    }

    final reason = msg.isNotEmpty ? msg : 'HTTP ${res.statusCode} / code ${code ?? "?"}';
    return DriverActionResult.fail(
      'رفض الراوتر تسجيل الدخول: $reason — تحقق من اسم المستخدم وكلمة المرور.',
      'Router rejected login: $reason — verify username and password.',
    );
  }

  Future<DriverActionResult?> _tryUbusLogin({
    required String username,
    required String password,
  }) async {
    try {
      final res = await _request(
        'POST',
        '/ubus',
        data: {
          'jsonrpc': '2.0',
          'id': 1,
          'method': 'call',
          'params': [
            '00000000000000000000000000000000',
            'session',
            'login',
            {'username': username, 'password': password},
          ],
        },
        contentType: 'application/json',
        followRedirects: false,
        retryOnAuthFailure: false,
      );
      if (res.statusCode == 404 || res.statusCode == 405) return null;
      final decoded = _tryDecodeJson(res.data);
      if (decoded is! Map || decoded['result'] is! List) return null;
      final result = decoded['result'] as List;
      if (result.length >= 2 && result[0] == 0 && result[1] is Map) {
        final session = (result[1] as Map)['ubus_rpc_session']?.toString();
        if (session != null && session.isNotEmpty) {
          _ubusSession = session;
          _protocol = _GpProtocol.ubus;
          _authenticated = true;
          return DriverActionResult.ok(
            'تم الاتصال بنجاح عبر OpenWrt ubus API',
            'Connected via OpenWrt ubus API',
          );
        }
      }
      return DriverActionResult.fail(
        'رفض الراوتر بيانات الدخول عبر ubus — تحقق من اسم المستخدم وكلمة المرور.',
        'Router rejected ubus credentials — verify username and password.',
      );
    } catch (_) {
      return null;
    }
  }

  Future<DriverActionResult?> _tryLuciLogin({
    required String username,
    required String password,
  }) async {
    try {
      final res = await _request(
        'POST',
        '/cgi-bin/luci',
        data: 'luci_username=${Uri.encodeQueryComponent(username)}'
            '&luci_password=${Uri.encodeQueryComponent(password)}',
        contentType: 'application/x-www-form-urlencoded',
        followRedirects: false,
        retryOnAuthFailure: false,
      );
      if (res.statusCode == 404 || res.statusCode == 405) return null;
      final cookieStr = (_sessionCookie ?? '').toLowerCase();
      if (cookieStr.contains('sysauth')) {
        _protocol = _GpProtocol.luci;
        _authenticated = true;
        return DriverActionResult.ok(
          'تم الاتصال بنجاح عبر واجهة LuCI',
          'Connected successfully via LuCI',
        );
      }
      return null;
    } catch (_) {
      return null;
    }
  }

  Future<DriverActionResult> _tryLegacyCgiLogin({
    required String username,
    required String password,
  }) async {
    final loginPath = _endpointOverrides.containsKey('login')
        ? endpoints['login']
        : '/cgi-bin/login.cgi';
    final hashedSha = sha256.convert(utf8.encode(password)).toString();
    final hashedBase64 = base64Encode(utf8.encode(password));
    final cookieBefore = _sessionCookie ?? '';

    try {
      final res = await _request(
        'POST',
        loginPath,
        data: FormData.fromMap({
          'username': username,
          'user': username,
          'password': password,
          'passwd': password,
          'password_sha256': hashedSha,
          'password_b64': hashedBase64,
          'action': 'login',
        }),
        followRedirects: false,
        retryOnAuthFailure: false,
      );

      final cookieAfter = _sessionCookie ?? '';
      final hasNewCookie = cookieAfter.isNotEmpty && cookieAfter != cookieBefore;
      final decoded = _tryDecodeJson(res.data);

      bool explicitJsonOk = false;
      if (decoded is Map) {
        final m = decoded.map((k, v) => MapEntry(k.toString(), v));
        final result = m['result']?.toString().toLowerCase() ?? '';
        final status = m['status']?.toString().toLowerCase() ?? '';
        final code = int.tryParse(m['code']?.toString() ?? '');
        explicitJsonOk = result == 'ok' ||
            result == 'success' ||
            status == 'ok' ||
            status == 'success' ||
            code == 200;
      }

      if (explicitJsonOk || (hasNewCookie && (res.statusCode == 200 || res.statusCode == 302))) {
        _protocol = _GpProtocol.legacyCgi;
        _authenticated = true;
        return DriverActionResult.ok(
          'تم الاتصال بنجاح براوتر Vodafone D2-220G1',
          'Connected successfully to Vodafone D2-220G1',
        );
      }

      return DriverActionResult.fail(
        'لم يتطابق بروتوكول تسجيل الدخول لنسخة سوفتوير راوترك على $_activeBaseUrl. افتح "فتح الصفحة والتقاط API" لتسجيل الدخول مباشرة داخل التطبيق.',
        'Could not match login API on $_activeBaseUrl. Use "Open & Capture API" to log in directly inside the app.',
      );
    } on DioException catch (e) {
      return DriverActionResult.fail(
        'تعذر الاتصال بمسار الدخول على $_activeBaseUrl (${e.message ?? e.type.name}).',
        'Failed to reach login endpoint on $_activeBaseUrl (${e.message ?? e.type.name}).',
      );
    }
  }

  Future<Map<String, dynamic>> _softGetMap(String path) async {
    try {
      final res = await _request(
        'GET',
        path,
        receiveTimeout: const Duration(seconds: 5),
      );
      if (res.statusCode == 200) return _parseMap(res.data);
    } catch (_) {}
    return {};
  }

  Future<void> _detectRuntimeCapabilities() async {
    bool nativeQos = false;
    _activeQosEndpoint = null;
    final qosCandidates = <String>{
      endpoints['qos_limit'],
      '/web/v1/setting/network/qos/config',
      '/web/v1/setting/firewall/qos',
      '/web/v1/setting/bandwidth/config',
    }.toList();
    for (final qPath in qosCandidates) {
      try {
        final q = await _request(
          'GET',
          qPath,
          retryOnAuthFailure: false,
          receiveTimeout: const Duration(seconds: 4),
        );
        final body = q.data?.toString().toLowerCase() ?? '';
        final ok = _isApiSuccess(q) &&
            !body.contains('not found') &&
            !body.contains('<html') &&
            body.isNotEmpty;
        if (ok) {
          nativeQos = true;
          _activeQosEndpoint = qPath;
          break;
        }
      } catch (_) {}
    }

    _telnetAvailable = false;
    if (profile.enableTelnet) {
      _telnetAvailable = await TelnetRouterHelper.isPortReachable(
        _extractCleanHost(profile.host),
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
      notes: 'Protocol: ${_protocol.name} • Base: $_activeBaseUrl'
          '${_activeQosEndpoint != null ? " • QoS: $_activeQosEndpoint" : ""}'
          '${_telnetAvailable ? " • Telnet active" : ""}',
    );
  }

  @override
  Future<void> logout() async {
    try {
      if (_protocol == _GpProtocol.ubus && _ubusSession != null) {
        await _request(
          'POST',
          '/ubus',
          data: {
            'jsonrpc': '2.0',
            'id': 2,
            'method': 'call',
            'params': [_ubusSession, 'session', 'destroy', <String, dynamic>{}],
          },
          contentType: 'application/json',
          retryOnAuthFailure: false,
        );
      } else {
        await _request('POST', endpoints['logout'], retryOnAuthFailure: false);
      }
    } catch (_) {}
    _authToken = null;
    _ubusSession = null;
    _sessionCookie = null;
    _csrfToken = null;
    _authenticated = false;
    _prevCurRxBytes = null;
    _prevCurTxBytes = null;
    _prevSampleTime = null;
    _lastValidStatus = null;
    _lastValidSignal = null;
    _lastValidDevices = const [];
    _lastValidMacFilter = const MacFilterState();
    _cachedDev = {};
    _cachedDns = {};
    _cachedUpnp = {};
    _lastTelnetTrafficPoll = null;
    _cachedTelnetIpBytes = {};
    _cachedInternet = {};
    _cachedInternetAt = null;
    _cachedCa = {};
    _cachedModeMap = {};
    _cachedApnMap = {};
    _cachedApnStatus = {};
    _cachedWifiLan = {};
    _cachedTrafficPlan = {};
    _cachedStatistics = {};
    _activeQosEndpoint = null;
    _lastMacWriteError = '';
    _lightweightTick = 0;
    _jsSchemaDiscovered = false;
    _discoveredMacHints = {};
    _winningMacAddVariant = null;
  }

  @override
  Future<bool> keepSessionAlive() async {
    if (!_authenticated) return false;
    try {
      if (_protocol == _GpProtocol.ubus && _ubusSession != null) {
        final res = await _request(
          'POST',
          '/ubus',
          data: {
            'jsonrpc': '2.0',
            'id': 3,
            'method': 'call',
            'params': [_ubusSession, 'session', 'access', <String, dynamic>{}],
          },
          contentType: 'application/json',
        );
        return res.statusCode == 200;
      }
      final res = await _request('GET', endpoints['keepalive']);
      return _isApiSuccess(res);
    } catch (_) {
      return false;
    }
  }

  @override
  Future<RouterStatus> fetchStatus({bool lightweight = false}) async {
    final prev = _lastValidStatus;
    if (lightweight) {
      _lightweightTick++;
    }
    final fetchSecondary = !lightweight ||
        prev == null ||
        prev.wanIp == '—' ||
        (_lightweightTick % 3 == 0);

    // Cache static endpoints when lightweight polling is active
    final Map<String, dynamic> dev;
    final Map<String, dynamic> dns;
    final Map<String, dynamic> upnp;
    if (lightweight && _cachedDev.isNotEmpty) {
      dev = _cachedDev;
      dns = _cachedDns;
      upnp = _cachedUpnp;
    } else {
      final fetchedDev = await _softGetMap(endpoints['device_info']);
      if (fetchedDev.isNotEmpty) _cachedDev = fetchedDev;
      dev = fetchedDev.isNotEmpty ? fetchedDev : _cachedDev;

      final fetchedDns = await _softGetMap(endpoints['dns_config']);
      if (fetchedDns.isNotEmpty) _cachedDns = fetchedDns;
      dns = fetchedDns.isNotEmpty ? fetchedDns : _cachedDns;

      final fetchedUpnp = await _softGetMap(endpoints['upnp']);
      if (fetchedUpnp.isNotEmpty) _cachedUpnp = fetchedUpnp;
      upnp = fetchedUpnp.isNotEmpty ? fetchedUpnp : _cachedUpnp;
    }

    final wan = fetchSecondary
        ? await _softGetMap(endpoints['wan_info'])
        : <String, dynamic>{};
    final wanStatus = (lightweight && prev != null)
        ? <String, dynamic>{}
        : await _softGetMap(endpoints['wan_status']);
    final internet = await _softGetMap(endpoints['internet_info']);
    if (internet.isNotEmpty) {
      _cachedInternet = internet;
      _cachedInternetAt = DateTime.now();
    }
    final wireless = fetchSecondary
        ? await _softGetMap(endpoints['wireless_info'])
        : <String, dynamic>{};
    final traffic = await _softGetMap(endpoints['wan_traffic']);
    final smsInfo = fetchSecondary
        ? await _softGetMap(endpoints['sms_info'])
        : <String, dynamic>{};

    // Parse traffic with strict sanity bounds and ordered fallbacks
    int parsePairRx = 0;
    int parsePairTx = 0;
    void tryPair(dynamic r, dynamic t) {
      if (parsePairRx > 0 || parsePairTx > 0) return;
      final rx = parseTrafficBytes(r);
      final tx = parseTrafficBytes(t);
      if (rx > 0 || tx > 0) {
        parsePairRx = rx;
        parsePairTx = tx;
      }
    }

    void trySingle(dynamic total, {String? unitHint}) {
      if (parsePairRx > 0 || parsePairTx > 0) return;
      final v = parseTrafficBytes(total, unitHint: unitHint);
      if (v > 0) {
        parsePairRx = v;
        parsePairTx = 0;
      }
    }

    if (traffic.isNotEmpty) {
      tryPair(
        traffic['MonthlyRecvDataUsage'] ?? traffic['rx_bytes'],
        traffic['MonthlyTreanDataUsage'] ?? traffic['tx_bytes'],
      );
      trySingle(traffic['MonthlyDataUsage']);
    }

    Map<String, dynamic> trafficPlan = _cachedTrafficPlan;
    if (!lightweight || (parsePairRx == 0 && parsePairTx == 0)) {
      final fetchedPlan = await _softGetMap(endpoints['traffic_plan']);
      if (fetchedPlan.isNotEmpty) {
        _cachedTrafficPlan = fetchedPlan;
        trafficPlan = fetchedPlan;
      }
    }
    if (trafficPlan.isNotEmpty) {
      trySingle(
        trafficPlan['DataUsed'],
        unitHint: trafficPlan['DataUsedUnit']?.toString(),
      );
    }

    if (traffic.isNotEmpty) {
      tryPair(traffic['TotalRecvDataUsage'], traffic['TotalTreanDataUsage']);
      trySingle(traffic['TotalDataUsage']);
      tryPair(traffic['CurrentRecvVolume'], traffic['CurrentTreanVolume']);
      trySingle(traffic['CurrentVolume']);
    }

    final anyNonEmpty = dev.isNotEmpty ||
        wan.isNotEmpty ||
        wanStatus.isNotEmpty ||
        internet.isNotEmpty ||
        wireless.isNotEmpty ||
        traffic.isNotEmpty ||
        dns.isNotEmpty ||
        upnp.isNotEmpty ||
        smsInfo.isNotEmpty;

    if (!anyNonEmpty && prev != null) {
      return prev;
    }

    int rxBytes;
    int txBytes;
    double rxMbps;
    double txMbps;
    if (traffic.isEmpty && parsePairRx == 0 && parsePairTx == 0 && prev != null) {
      rxBytes = prev.totalRxBytes;
      txBytes = prev.totalTxBytes;
      rxMbps = prev.rxSpeedMbps;
      txMbps = prev.txSpeedMbps;
    } else {
      if (parsePairRx == 0 && parsePairTx == 0 && prev != null && prev.totalWanBytes > 0) {
        rxBytes = prev.totalRxBytes;
        txBytes = prev.totalTxBytes;
      } else {
        rxBytes = parsePairRx;
        txBytes = parsePairTx;
      }

      // Live throughput delta computed from CurrentRecvVolume / CurrentTreanVolume
      final curRxBytes = parseTrafficBytes(
        traffic['CurrentRecvVolume'] ?? traffic['MonthlyRecvDataUsage'] ?? rxBytes,
      );
      final curTxBytes = parseTrafficBytes(
        traffic['CurrentTreanVolume'] ?? traffic['MonthlyTreanDataUsage'] ?? txBytes,
      );

      rxMbps = prev?.rxSpeedMbps ?? 0.0;
      txMbps = prev?.txSpeedMbps ?? 0.0;
      final now = DateTime.now();
      if (_prevSampleTime != null) {
        final dt = now.difference(_prevSampleTime!).inMilliseconds / 1000.0;
        if (dt >= 1.0) {
          if (_prevCurRxBytes != null && curRxBytes >= _prevCurRxBytes!) {
            rxMbps = ((curRxBytes - _prevCurRxBytes!) * 8) / (dt * 1000000);
          }
          if (_prevCurTxBytes != null && curTxBytes >= _prevCurTxBytes!) {
            txMbps = ((curTxBytes - _prevCurTxBytes!) * 8) / (dt * 1000000);
          }
        }
      } else {
        rxMbps = 0.0;
        txMbps = 0.0;
      }
      _prevCurRxBytes = curRxBytes;
      _prevCurTxBytes = curTxBytes;
      _prevSampleTime = now;
    }

    // Uptime: strictly prefer wan.ConnectionUptimeSec (>0) -> wan.ConnectionUptime -> dev.RunningTime
    final uptimeSec = _intVal(wan, ['ConnectionUptimeSec']);
    final parsedUptime = uptimeSec > 0
        ? Duration(seconds: uptimeSec)
        : parseUptimeDuration(
            wan['ConnectionUptime'] ?? dev['RunningTime'] ?? wan['TotalConnectionUptimeSec'],
          );
    final uptime = (wan.isEmpty && dev.isEmpty && prev != null)
        ? prev.uptime
        : (parsedUptime == Duration.zero && prev != null && prev.uptime > Duration.zero && wan.isEmpty)
            ? prev.uptime
            : parsedUptime;

    // WAN IP strictly from waninfo (NEVER overwrite with deviceinfo LAN IpAddress!)
    final wanIp = wan.isEmpty && prev != null
        ? prev.wanIp
        : _strVal(wan, ['IpAddress', 'Ipv4'], fallback: prev?.wanIp ?? '—');

    // Online & mobile data status
    final hasConnState = wanStatus.isNotEmpty || internet.isNotEmpty;
    final bool isOnline;
    if (!hasConnState && prev != null) {
      isOnline = prev.isOnline;
    } else {
      final connText = _strVal(
        {
          ...wanStatus,
          ...internet,
        },
        ['ConnectionStatus', 'WanStatus', 'Status'],
        fallback: prev != null ? (prev.isOnline ? 'Connected' : 'Disconnected') : 'Connected',
      ).toLowerCase();
      isOnline =
          !connText.contains('disconnect') && connText != 'offline' && connText != '0';
    }
    final mobileDataEnabled = wireless.containsKey('DataChannelStatus')
        ? _boolVal(wireless, ['DataChannelStatus'], fallback: isOnline)
        : (wireless.isEmpty && prev != null ? prev.mobileDataEnabled : isOnline);

    // DNS strictly from dns/configinfo, fallback wan.DnsServer
    String dns1 = _strVal(dns, ['PrimaryDns', 'Dns1']);
    String dns2 = _strVal(dns, ['SecondaryDns', 'Dns2']);
    if (dns1.isEmpty) {
      final wanDns = _strVal(wan, ['DnsServer']);
      if (wanDns.isNotEmpty) {
        final parts = wanDns
            .split(RegExp(r'[,;\s]+'))
            .where((e) => e.trim().isNotEmpty)
            .toList();
        if (parts.isNotEmpty) dns1 = parts.first;
        if (parts.length > 1) dns2 = parts[1];
      }
    }
    if (dns1.isEmpty && prev != null) dns1 = prev.primaryDns;
    if (dns2.isEmpty && prev != null) dns2 = prev.secondaryDns;

    int sessionBytes = prev?.sessionBytes ?? 0;
    if (traffic.isNotEmpty) {
      final sRx = parseTrafficBytes(traffic['CurrentRecvVolume']);
      final sTx = parseTrafficBytes(traffic['CurrentTreanVolume']);
      final sTotal = (sRx > 0 || sTx > 0)
          ? (sRx + sTx)
          : parseTrafficBytes(traffic['CurrentVolume']);
      if (sTotal > 0 && sTotal <= maxSaneTrafficBytes) {
        sessionBytes = sTotal;
      }
    }

    final status = RouterStatus(
      isOnline: isOnline,
      modelName: _strVal(
        dev,
        ['ProductModel', 'ProductName', 'ModelName'],
        fallback: prev?.modelName ?? 'Vodafone D2-220G1',
      ),
      firmwareVersion: _strVal(
        dev,
        ['SoftwareVersion', 'FirmwareVersion'],
        fallback: prev?.firmwareVersion ?? 'GP-D2-220G1',
      ),
      serialNumber: _strVal(dev, ['SerialNumber', 'SN'], fallback: prev?.serialNumber ?? 'N/A'),
      wanIp: wanIp,
      gatewayIp: _strVal(
        dev,
        ['IpAddress'],
        fallback: prev?.gatewayIp ?? _extractCleanHost(profile.host),
      ),
      uptime: uptime,
      rxSpeedMbps: double.parse(rxMbps.toStringAsFixed(2)),
      txSpeedMbps: double.parse(txMbps.toStringAsFixed(2)),
      totalRxBytes: rxBytes,
      totalTxBytes: txBytes,
      operatorName: internet.isEmpty && prev != null
          ? prev.operatorName
          : _strVal(internet, ['Operator', 'OperatorName'], fallback: prev?.operatorName ?? 'Vodafone EG'),
      networkType: internet.isEmpty && prev != null
          ? prev.networkType
          : _strVal(internet, ['WorkMode', 'NetworkType'], fallback: prev?.networkType ?? '4G LTE'),
      simStatus: wireless.isEmpty && prev != null
          ? prev.simStatus
          : _strVal(wireless, ['SimCardStatus', 'SimStatus'], fallback: prev?.simStatus ?? 'Ready'),
      imei: _strVal(dev, ['IMEI', 'Imei'], fallback: prev?.imei ?? '—'),
      mobileDataEnabled: mobileDataEnabled,
      connectedDevicesCount: _lastValidDevices.where((d) => d.isOnline && !d.isBlocked).length,
      unreadSmsCount: smsInfo.isEmpty && prev != null
          ? prev.unreadSmsCount
          : _intVal(smsInfo, ['UnreadMsgNum', 'unread_sms'], fallback: prev?.unreadSmsCount ?? 0),
      primaryDns: dns1.isNotEmpty ? dns1 : '1.1.1.1',
      secondaryDns: dns2.isNotEmpty ? dns2 : '1.0.0.1',
      upnpEnabled: upnp.isEmpty && prev != null
          ? prev.upnpEnabled
          : _boolVal(upnp, ['UPnPServiceEnable', 'UPnPEnable', 'upnp'], fallback: prev?.upnpEnabled ?? false),
      sessionBytes: sessionBytes,
    );

    if (anyNonEmpty) {
      _lastValidStatus = status;
    }
    return status;
  }

  @override
  Future<LteSignalInfo> fetchLteSignal({bool lightweight = false}) async {
    final prev = _lastValidSignal;
    final canReuseInternet = lightweight &&
        _cachedInternet.isNotEmpty &&
        _cachedInternetAt != null &&
        DateTime.now().difference(_cachedInternetAt!).inSeconds <= 5;

    final Map<String, dynamic> internet;
    if (canReuseInternet) {
      internet = _cachedInternet;
    } else {
      final fetched = await _softGetMap(endpoints['internet_info']);
      if (fetched.isNotEmpty) {
        _cachedInternet = fetched;
        _cachedInternetAt = DateTime.now();
      }
      internet = fetched;
    }

    final Map<String, dynamic> ca;
    final Map<String, dynamic> modeMap;
    final Map<String, dynamic> apnMap;
    final Map<String, dynamic> apnStatus;
    if (lightweight && prev != null) {
      ca = _cachedCa;
      modeMap = _cachedModeMap;
      apnMap = _cachedApnMap;
      apnStatus = _cachedApnStatus;
    } else {
      final fCa = await _softGetMap(endpoints['radio_ca']);
      if (fCa.isNotEmpty) _cachedCa = fCa;
      ca = fCa.isNotEmpty ? fCa : _cachedCa;

      final fMode = await _softGetMap(endpoints['network_mode']);
      if (fMode.isNotEmpty) _cachedModeMap = fMode;
      modeMap = fMode.isNotEmpty ? fMode : _cachedModeMap;

      final fApn = await _softGetMap(endpoints['apn_config']);
      if (fApn.isNotEmpty) _cachedApnMap = fApn;
      apnMap = fApn.isNotEmpty ? fApn : _cachedApnMap;

      final fApnSt = await _softGetMap(endpoints['apn_status']);
      if (fApnSt.isNotEmpty) _cachedApnStatus = fApnSt;
      apnStatus = fApnSt.isNotEmpty ? fApnSt : _cachedApnStatus;
    }

    var eng = <String, dynamic>{};
    if (internet.isEmpty || (!internet.containsKey('RSRP') && !internet.containsKey('rsrp'))) {
      final rawEng = await _softGetMap(endpoints['lte_engineer']);
      if (rawEng['Item4G'] is Map) {
        eng = (rawEng['Item4G'] as Map).map((k, v) => MapEntry(k.toString(), v));
      } else {
        eng = rawEng;
      }
    }

    if (internet.isEmpty && eng.isEmpty && prev != null) {
      return prev;
    }

    final m = {...eng, ...internet};

    Map<String, dynamic> caItem = {};
    if (ca['Items'] is List && (ca['Items'] as List).isNotEmpty) {
      final first = (ca['Items'] as List).first;
      if (first is Map) {
        caItem = first.map((k, v) => MapEntry(k.toString(), v));
      }
    }

    Map<String, dynamic> apnItem = {};
    for (final src in [apnMap, apnStatus]) {
      if (src['Items'] is List && (src['Items'] as List).isNotEmpty) {
        final first = (src['Items'] as List).first;
        if (first is Map) {
          apnItem = {...first.map((k, v) => MapEntry(k.toString(), v)), ...apnItem};
        }
      }
    }

    final rsrp = _intVal(m, ['RSRP', 'rsrp'], fallback: prev?.rsrp ?? -90);
    final rawRssi = m['RSSI'] ?? m['rssi'];
    final rssi = rawRssi != null
        ? _intVal(m, ['RSSI', 'rssi'])
        : (prev != null && m.isEmpty ? prev.rssi : (rsrp + 22).clamp(-105, -45));

    final rawBand = _strVal(
      {...caItem, ...m},
      ['Band', 'BAND', 'band'],
      fallback: prev?.currentBand ?? '3',
    );

    final String normMode;
    if (modeMap.isEmpty && prev != null) {
      normMode = prev.networkMode;
    } else {
      final prefModeRaw = _strVal(modeMap, ['PreferredMode', 'network_mode'], fallback: 'Auto');
      normMode = prefModeRaw.toUpperCase().contains('LTE') ||
              prefModeRaw.toUpperCase().contains('4G')
          ? '4G_ONLY'
          : (prefModeRaw.toUpperCase().contains('3G') ||
                  prefModeRaw.toUpperCase().contains('WCDMA')
              ? '3G_ONLY'
              : 'AUTO');
    }

    final sig = LteSignalInfo(
      rsrp: rsrp,
      rsrq: _intVal(m, ['RSRQ', 'rsrq'], fallback: prev?.rsrq ?? -11),
      sinr: _doubleVal(m, ['SINR', 'sinr', 'snr'], fallback: prev?.sinr ?? 12.0),
      rssi: rssi,
      cellId: _strVal(m, ['ECellId', 'CellId', 'CELL_ID', 'cell_id'], fallback: prev?.cellId ?? '—'),
      pci: _strVal({...caItem, ...m}, ['PCI', 'pci', 'phy_cell_id'], fallback: prev?.pci ?? '—'),
      currentBand: _formatBand(rawBand),
      earfcn: _strVal(
        {...caItem, ...m},
        ['DL_FREQ', 'EARFCN', 'Earfcn', 'earfcn'],
        fallback: prev?.earfcn ?? '—',
      ),
      networkMode: normMode,
      apnName: apnItem.isEmpty && prev != null
          ? prev.apnName
          : _strVal(
              apnItem,
              ['ApnName', 'APN', 'apn', 'ProfileName'],
              fallback: prev?.apnName ?? 'internet.vodafone.net',
            ),
      apnUsername: apnItem.isEmpty && prev != null
          ? prev.apnUsername
          : _strVal(apnItem, ['Username', 'UserName', 'apn_user'], fallback: prev?.apnUsername ?? 'internet'),
      apnProtocol: apnItem.isEmpty && prev != null
          ? prev.apnProtocol
          : _strVal(
              apnItem,
              ['IpType', 'PdpType', 'PdpAddrType', 'apn_proto'],
              fallback: prev?.apnProtocol ?? 'IPv4v6',
            ),
      roamingEnabled: m.isEmpty && prev != null
          ? prev.roamingEnabled
          : _boolVal(m, ['Roaming', 'roaming'], fallback: prev?.roamingEnabled ?? false),
    );
    _lastValidSignal = sig;
    return sig;
  }

  @override
  Future<List<ConnectedDevice>> fetchConnectedDevices({bool lightweight = false}) async {
    final hosts = await _softGetMap(endpoints['devices']);
    final refreshWifiLan = !lightweight ||
        _cachedWifiLan.isEmpty ||
        (_lightweightTick % 3 == 0);
    final Map<String, dynamic> wifiLan;
    if (refreshWifiLan) {
      final fetched = await _softGetMap(endpoints['wifi_lan_status']);
      if (fetched.isNotEmpty) _cachedWifiLan = fetched;
      wifiLan = fetched.isNotEmpty ? fetched : _cachedWifiLan;
    } else {
      wifiLan = _cachedWifiLan;
    }

    if (hosts.isEmpty && wifiLan.isEmpty && _lastValidDevices.isNotEmpty) {
      return _lastValidDevices;
    }

    final refreshMf = !lightweight ||
        _lastValidMacFilter.source == 'none' ||
        (_lightweightTick % 3 == 0);
    final mf = refreshMf ? await fetchMacFilterState() : _lastValidMacFilter;
    final mfSet = mf.macs
        .map(Formatters.normalizeMac)
        .where(_isValidClientMac)
        .toSet();

    // Index Wi-Fi details from wifiaplanstatus.DeviceList by normalized valid MAC
    final wifiByMac = <String, Map<String, dynamic>>{};
    if (wifiLan['DeviceList'] is List) {
      for (final item in (wifiLan['DeviceList'] as List)) {
        if (item is! Map) continue;
        final wm = item.map((k, v) => MapEntry(k.toString(), v));
        final mac = Formatters.normalizeMac(
          _strVal(wm, ['MacAddress', 'MACAddress', 'Mac', 'mac']),
        );
        if (_isValidClientMac(mac)) wifiByMac[mac] = wm;
      }
    }

    // Soft-fetch /web/v1/status/statistics on non-lightweight refreshes to grab per-client counters if firmware exposes them
    if (!lightweight) {
      try {
        final stats = await _softGetMap('/web/v1/status/statistics');
        if (stats.isNotEmpty) _cachedStatistics = stats;
      } catch (_) {}
    }
    final statsByMac = <String, Map<String, dynamic>>{};
    final statsByIp = <String, Map<String, dynamic>>{};
    void indexStats(dynamic node) {
      if (node is Map) {
        final m = node.map((k, v) => MapEntry(k.toString(), v));
        final mac = Formatters.normalizeMac(
          _strVal(m, ['MacAddress', 'MACAddress', 'Mac', 'mac', 'mac_addr']),
        );
        final ip = _strVal(m, ['IpAddress', 'IPAddress', 'Ipv4', 'Ip', 'ip']);
        final hasMetric = const [
          'RxBytes',
          'TxBytes',
          'RecvBytes',
          'SendBytes',
          'BytesSent',
          'BytesReceived',
          'RxRate',
          'TxRate',
          'LinkRate',
          'TotalBytes',
        ].any((k) => m.containsKey(k) && m[k] != null);
        if (hasMetric) {
          if (_isValidClientMac(mac)) statsByMac[mac] = m;
          if (ip.isNotEmpty && ip != '—') statsByIp[ip] = m;
        }
        for (final v in m.values) {
          if (v is Map || v is List) indexStats(v);
        }
      } else if (node is List) {
        for (final el in node) {
          if (el is Map || el is List) indexStats(el);
        }
      }
    }
    if (_cachedStatistics.isNotEmpty) {
      indexStats(_cachedStatistics);
    }

    const rxTrafficKeys = [
      'rx_bytes',
      'RxBytes',
      'RecvBytes',
      'BytesReceived',
      'DownloadBytes',
      'DownloadTraffic',
      'RxOctets',
      'RxData',
      'DownBytes',
    ];
    const txTrafficKeys = [
      'tx_bytes',
      'TxBytes',
      'SendBytes',
      'BytesSent',
      'TreanBytes',
      'UploadBytes',
      'UploadTraffic',
      'TxOctets',
      'TxData',
      'UpBytes',
    ];
    const totalTrafficKeys = [
      'TotalBytes',
      'Traffic',
      'DataUsage',
      'TotalTraffic',
    ];

    dynamic firstPresent(Map<String, dynamic> m, List<String> keys) {
      for (final k in keys) {
        if (m.containsKey(k) && m[k] != null) return m[k];
      }
      return null;
    }

    final devices = <ConnectedDevice>[];
    final seenMacs = <String>{};
    bool hasPerClientTraffic = false;

    void parseList(dynamic rawList, bool defaultOnline) {
      if (rawList is! List) return;
      for (final item in rawList) {
        if (item is! Map) continue;
        final rawMap = item.map((k, v) => MapEntry(k.toString(), v));
        final mac = Formatters.normalizeMac(
          _strVal(rawMap, ['MacAddress', 'MACAddress', 'Mac', 'mac', 'mac_addr']),
        );
        if (!_isValidClientMac(mac) || seenMacs.contains(mac)) continue;
        seenMacs.add(mac);

        final rawIp = _strVal(rawMap, ['IpAddress', 'IPAddress', 'Ipv4', 'Ip', 'ip', 'ip_addr']);
        final statMeta = statsByMac[mac] ?? (rawIp.isNotEmpty ? statsByIp[rawIp] : null) ?? const {};
        final wifiMeta = wifiByMac[mac] ?? const {};
        final map = {...statMeta, ...wifiMeta, ...rawMap};

        final rawRx = firstPresent(map, rxTrafficKeys);
        final rawTx = firstPresent(map, txTrafficKeys);
        int? rx = rawRx != null ? parseTrafficBytes(rawRx) : null;
        int? tx = rawTx != null ? parseTrafficBytes(rawTx) : null;
        if (rx == null && tx == null) {
          final rawTotal = firstPresent(map, totalTrafficKeys);
          if (rawTotal != null) {
            rx = parseTrafficBytes(rawTotal);
            tx = 0;
          }
        }
        if (rx != null || tx != null) hasPerClientTraffic = true;

        final isBlocked = switch (mf.mode) {
          MacFilterMode.blacklist => mfSet.contains(mac),
          MacFilterMode.whitelist => !mfSet.contains(mac),
          MacFilterMode.disabled => false,
        };

        devices.add(
          ConnectedDevice(
            mac: mac,
            ip: _strVal(
              map,
              ['IpAddress', 'IPAddress', 'Ipv4', 'Ip', 'ip', 'ip_addr'],
              fallback: '—',
            ),
            hostname: _strVal(
              map,
              ['HostName', 'Hostname', 'DeviceName', 'Name', 'hostname', 'name'],
              fallback: 'Device',
            ),
            connectionType: _strVal(
              map,
              ['InterfaceType', 'AccessType', 'Interface', 'Band', 'interface', 'band'],
              fallback: 'Wi-Fi',
            ),
            signalDbm: _intVal(map, ['RSSI', 'Rssi', 'Signal', 'rssi', 'signal'], fallback: -60),
            isOnline: defaultOnline,
            isBlocked: isBlocked,
            rxBytes: rx,
            txBytes: tx,
            currentSpeedMbps: map.containsKey('speed_mbps')
                ? _doubleVal(map, ['speed_mbps'])
                : null,
          ),
        );
      }
    }

    if (hosts.containsKey('OnlineItems') || hosts.containsKey('OfflineItems')) {
      parseList(hosts['OnlineItems'], true);
      parseList(hosts['OfflineItems'], false);
    } else {
      parseList(hosts['devices'] ?? hosts['clients'] ?? hosts['Items'] ?? hosts['items'], true);
    }

    if (devices.isEmpty && wifiLan['DeviceList'] is List && (wifiLan['DeviceList'] as List).isNotEmpty) {
      parseList(wifiLan['DeviceList'], true);
    }

    // Synthesize entries for any blacklisted MAC not currently listed in hostsinfo
    if (mf.mode == MacFilterMode.blacklist) {
      for (final bMac in mfSet) {
        if (!seenMacs.contains(bMac)) {
          devices.add(
            ConnectedDevice(
              mac: bMac,
              ip: '—',
              hostname: 'Blocked Device',
              connectionType: 'Blocked',
              isOnline: false,
              isBlocked: true,
            ),
          );
        }
      }
    }

    if (hasPerClientTraffic) {
      _capabilities = _capabilities.copyWith(perDeviceTraffic: FeatureSupport.native);
    } else if (isTelnetBridgeActive) {
      final ipv4Re = RegExp(r'^\d+\.\d+\.\d+\.\d+$');
      final onlineIps = devices
          .where((d) => d.isOnline && !d.isBlocked && ipv4Re.hasMatch(d.ip))
          .map((d) => d.ip)
          .toSet()
          .toList();
      if (onlineIps.isNotEmpty) {
        final now = DateTime.now();
        if (_lastTelnetTrafficPoll == null ||
            now.difference(_lastTelnetTrafficPoll!).inSeconds >= 30) {
          _lastTelnetTrafficPoll = now;
          try {
            final cmd = TelnetRouterHelper.buildPerIpAccountingCommand(onlineIps);
            final cmdRes = await TelnetRouterHelper.executeCommand(
              host: _extractCleanHost(profile.host),
              port: profile.telnetPort,
              username: profile.telnetUsername,
              password: _telnetPassword ?? _lastPassword ?? '',
              command: cmd,
            );
            if (cmdRes.success) {
              final parsed = TelnetRouterHelper.parseIptablesAccounting(
                cmdRes.output,
                onlineIps.toSet(),
              );
              if (parsed.isNotEmpty) {
                _cachedTelnetIpBytes = {..._cachedTelnetIpBytes, ...parsed};
              }
            }
          } catch (_) {}
        }
        if (_cachedTelnetIpBytes.isNotEmpty) {
          bool mergedAny = false;
          for (var i = 0; i < devices.length; i++) {
            final acct = _cachedTelnetIpBytes[devices[i].ip];
            if (acct != null) {
              devices[i] = devices[i].copyWith(rxBytes: acct.rx, txBytes: acct.tx);
              mergedAny = true;
            }
          }
          if (mergedAny) {
            _capabilities = _capabilities.copyWith(perDeviceTraffic: FeatureSupport.viaTelnet);
          }
        }
      }
    }

    if (devices.isNotEmpty) {
      _lastValidDevices = List.unmodifiable(devices);
      return _lastValidDevices;
    }
    return _lastValidDevices;
  }

  List<String> _extractMacsFromAny(dynamic raw) {
    final result = <String>[];
    if (raw is List) {
      for (final e in raw) {
        if (e is Map) {
          final m = e.map((k, v) => MapEntry(k.toString(), v));
          final mac = _strVal(m, ['MacAddress', 'MACAddress', 'Mac', 'mac', 'SrcMac']);
          if (mac.isNotEmpty) result.add(Formatters.normalizeMac(mac));
          // Check nested list inside Settings items
          if (m['MacList'] is List) result.addAll(_extractMacsFromAny(m['MacList']));
          if (m['Items'] is List) result.addAll(_extractMacsFromAny(m['Items']));
          if (m['MacAddressList'] is List) result.addAll(_extractMacsFromAny(m['MacAddressList']));
          if (m['FilterList'] is List) result.addAll(_extractMacsFromAny(m['FilterList']));
          if (m['AclList'] is List) result.addAll(_extractMacsFromAny(m['AclList']));
        } else if (e is List) {
          result.addAll(_extractMacsFromAny(e));
        } else if (e != null) {
          final s = Formatters.normalizeMac(e.toString());
          if (RegExp(r'^[0-9A-F]{2}(:[0-9A-F]{2}){5}$').hasMatch(s)) {
            result.add(s);
          }
        }
      }
    }
    return result;
  }

  MacFilterMode _parseMacFilterMode(dynamic raw) {
    if (raw == null) return MacFilterMode.disabled;
    if (raw is bool) return raw ? MacFilterMode.blacklist : MacFilterMode.disabled;
    if (raw is num) {
      final n = raw.toInt();
      if (n == 2) return MacFilterMode.whitelist;
      if (n == 1) return MacFilterMode.blacklist;
      return MacFilterMode.disabled;
    }
    final s = raw.toString().trim().toLowerCase();
    if (s.isEmpty ||
        s == '0' ||
        s == 'disable' ||
        s == 'disabled' ||
        s == 'off' ||
        s == 'none' ||
        s == 'false') {
      return MacFilterMode.disabled;
    }
    if (s == '2' ||
        s.contains('white') ||
        s.contains('allow') ||
        s.contains('accept') ||
        s.contains('permit')) {
      return MacFilterMode.whitelist;
    }
    if (s == '1' ||
        s.contains('black') ||
        s.contains('deny') ||
        s.contains('block') ||
        s.contains('reject') ||
        s.contains('drop')) {
      return MacFilterMode.blacklist;
    }
    return MacFilterMode.disabled;
  }

  List<dynamic> _macModeCandidates(MacFilterMode mode, dynamic rawExisting) {
    final preferInt = rawExisting is int || rawExisting is num;
    final list = switch (mode) {
      MacFilterMode.disabled => <dynamic>['Disable', 'Disabled', 'Off', 'disable', '0', 0],
      MacFilterMode.blacklist => <dynamic>['BlackList', 'Black', 'Blacklist', 'blacklist', 'Deny', '1', 1],
      MacFilterMode.whitelist => <dynamic>['WhiteList', 'White', 'Whitelist', 'whitelist', 'Allow', '2', 2],
    };
    if (preferInt) {
      final ints = list.whereType<int>().toList();
      final rest = list.where((e) => e is! int).toList();
      return [...ints, ...rest];
    }
    return list;
  }

  @override
  Future<MacFilterState> fetchMacFilterState() async {
    final fwCfg = await _softGetMap(endpoints['fw_mac_config']);
    final fwList = await _softGetMap(endpoints['mac_filter']);
    final wifiMf = await _softGetMap(endpoints['wifi_mac_filter']);

    if (fwCfg.isEmpty && fwList.isEmpty && wifiMf.isEmpty && _lastValidMacFilter.source != 'none') {
      return _lastValidMacFilter;
    }

    final rawFwMode = fwCfg['FwMacFilterMode'] ?? fwCfg['Mode'] ?? fwCfg['FilterMode'];
    final fwMode = _parseMacFilterMode(rawFwMode);
    final fwMacs = _extractMacsFromAny(
      fwList['Items'] ?? fwList['Blacklist'] ?? fwList['Whitelist'] ?? fwList['items'],
    ).toSet().toList();

    var wifiMode = MacFilterMode.disabled;
    var rawWifiMode = '';
    final wifiMacsSet = <String>{};
    final rawWifiSettings = wifiMf['Settings'];
    final wifiEntries = <Map<String, dynamic>>[];
    if (rawWifiSettings is List) {
      wifiEntries.addAll(_extractItemsList(rawWifiSettings));
    } else if (rawWifiSettings is Map) {
      wifiEntries.add(rawWifiSettings.map((k, v) => MapEntry(k.toString(), v)));
    } else if (wifiMf['Items'] is List) {
      wifiEntries.addAll(_extractItemsList(wifiMf['Items']));
    }
    if (wifiEntries.isEmpty && wifiMf.isNotEmpty) {
      wifiEntries.add(wifiMf);
    }
    for (final s in wifiEntries) {
      final wm = s['FilterMode'] ??
          s['MacFilterMode'] ??
          s['AccessPolicy'] ??
          s['AclMode'] ??
          s['Mode'] ??
          s['Policy'];
      final parsed = _parseMacFilterMode(wm);
      if (parsed != MacFilterMode.disabled && wifiMode == MacFilterMode.disabled) {
        wifiMode = parsed;
        rawWifiMode = wm?.toString() ?? '';
      }
      wifiMacsSet.addAll(_extractMacsFromAny([s]));
    }

    final MacFilterState state;
    if (fwMode != MacFilterMode.disabled || fwMacs.isNotEmpty || wifiMode == MacFilterMode.disabled) {
      state = MacFilterState(
        mode: fwMode,
        macs: fwMacs,
        rawModeValue: rawFwMode?.toString() ?? '',
        source: 'firewall',
      );
    } else {
      state = MacFilterState(
        mode: wifiMode,
        macs: wifiMacsSet.toList(),
        rawModeValue: rawWifiMode,
        source: 'wifi',
      );
    }
    _lastValidMacFilter = state;
    return state;
  }

  @override
  Future<List<String>> fetchBlockedMacs() async {
    final mf = await fetchMacFilterState();
    return mf.mode == MacFilterMode.blacklist ? mf.macs : const [];
  }

  bool _macListsMatch(List<String> actual, Set<String> expected) {
    final actualSet = actual
        .map(Formatters.normalizeMac)
        .where(_isValidClientMac)
        .toSet();
    if (actualSet.length != expected.length) return false;
    return actualSet.containsAll(expected);
  }

  Future<void> _discoverMacApiSchema() async {
    if (_jsSchemaDiscovered || _customDioProvided || _protocol != _GpProtocol.webV1) {
      return;
    }
    _jsSchemaDiscovered = true;
    try {
      final homeRes = await _dio.get<dynamic>(
        '$_activeBaseUrl/',
        options: Options(
          headers: _authHeaders(),
          receiveTimeout: const Duration(seconds: 6),
          sendTimeout: const Duration(seconds: 4),
          validateStatus: (s) => s != null && s < 500,
        ),
      );
      final html = homeRes.data?.toString() ?? '';
      final scriptMatches = RegExp(
        r'''<script[^>]+src=["']([^"']+\.js(?:\?[^"']*)?)["']''',
        caseSensitive: false,
      ).allMatches(html);
      final candidates = <String>[];
      for (final m in scriptMatches) {
        final src = m.group(1) ?? '';
        if (src.isEmpty || src.startsWith('http://') || src.startsWith('https://')) {
          continue;
        }
        final path = src.startsWith('/') ? src : '/$src';
        if (!candidates.contains(path)) candidates.add(path);
        if (candidates.length >= 8) break;
      }

      const interestingKeys = [
        'MacAddress',
        'MACAddress',
        'MacAddr',
        'DeviceMac',
        'Mac',
        'SrcMac',
        'HostName',
        'DeviceName',
        'Description',
        'Comment',
        'OperateType',
        'FilterMode',
        'MacFilterMode',
        'AccessPolicy',
        'AclMode',
        'Type',
        'IndexList',
        'BlackList',
        'WhiteList',
        'AccessList',
        'WlanAccessList',
      ];
      final foundKeys = <String>{};
      final foundVerbs = <String>{};
      final foundPaths = <String>{};
      final lazyChunks = <String>[];
      final pathRe = RegExp(r'/web/v1/setting/[a-zA-Z0-9_/\-]+');
      final chunkRe = RegExp(
        r'''["']((?:js/|static/js/)?[a-zA-Z0-9._\-]*?(?:mac|filter|wifi|wlan|firewall|qos|chunk)[a-zA-Z0-9._\-]*\.js(?:\?[^"']*)?)["']''',
        caseSensitive: false,
      );

      void scanJs(String js) {
        for (final needle in [
          'macblackwhilefilter',
          'macblackwhileconfig',
          'macfilterconfig',
          'wlanaccesslist',
          'macfilter',
          'qos',
        ]) {
          var idx = js.toLowerCase().indexOf(needle);
          while (idx >= 0) {
            final start = (idx - 260).clamp(0, js.length);
            final end = (idx + 420).clamp(0, js.length);
            final snippet = js.substring(start, end);
            final lower = snippet.toLowerCase();
            for (final verb in ['put', 'post', 'delete']) {
              if (lower.contains('.$verb(') ||
                  lower.contains('"$verb"') ||
                  lower.contains("'$verb'")) {
                foundVerbs.add(verb);
              }
            }
            for (final k in interestingKeys) {
              if (snippet.contains(k)) foundKeys.add(k);
            }
            for (final pm in pathRe.allMatches(snippet)) {
              foundPaths.add(pm.group(0)!);
            }
            idx = js.toLowerCase().indexOf(needle, idx + needle.length);
          }
        }
      }

      for (final path in candidates) {
        try {
          final jsRes = await _dio.get<dynamic>(
            '$_activeBaseUrl$path',
            options: Options(
              headers: _authHeaders(),
              receiveTimeout: const Duration(seconds: 8),
              sendTimeout: const Duration(seconds: 4),
              validateStatus: (s) => s != null && s < 500,
            ),
          );
          final js = jsRes.data?.toString() ?? '';
          if (js.isEmpty) continue;
          scanJs(js);
          if (lazyChunks.length < 4) {
            for (final cm in chunkRe.allMatches(js)) {
              final rawChunk = cm.group(1) ?? '';
              if (rawChunk.isEmpty) continue;
              final chunkPath = rawChunk.startsWith('/') ? rawChunk : '/$rawChunk';
              if (!candidates.contains(chunkPath) && !lazyChunks.contains(chunkPath)) {
                lazyChunks.add(chunkPath);
                if (lazyChunks.length >= 4) break;
              }
            }
          }
        } catch (_) {}
      }

      for (final chunkPath in lazyChunks) {
        try {
          final cRes = await _dio.get<dynamic>(
            '$_activeBaseUrl$chunkPath',
            options: Options(
              headers: _authHeaders(),
              receiveTimeout: const Duration(seconds: 5),
              sendTimeout: const Duration(seconds: 4),
              validateStatus: (s) => s != null && s < 500,
            ),
          );
          final js = cRes.data?.toString() ?? '';
          if (js.isNotEmpty) scanJs(js);
        } catch (_) {}
      }

      _discoveredMacHints = {
        'keys': foundKeys.toList(),
        'verbs': foundVerbs.toList(),
        'paths': foundPaths.toList(),
      };
      if (foundKeys.isNotEmpty || foundVerbs.isNotEmpty || foundPaths.isNotEmpty) {
        _recordLog(
          method: 'SCHEMA',
          path: 'mac-filter-js',
          statusCode: 200,
          durationMs: 0,
          success: true,
          snippet:
              'verbs=${foundVerbs.join(",")} keys=${foundKeys.join(",")} paths=${foundPaths.join(",")}',
        );
      }
    } catch (_) {}
  }

  Future<(Map<String, dynamic>, List<Map<String, dynamic>>, List<String>)>
      _readFirewallMacList() async {
    final raw = await _softGetMap(endpoints['mac_filter']);
    final itemsRaw = raw['Items'] ?? raw['Blacklist'] ?? raw['Whitelist'] ?? raw['items'];
    final items = _extractItemsList(itemsRaw);
    final macs = _extractMacsFromAny(itemsRaw)
        .map(Formatters.normalizeMac)
        .where(_isValidClientMac)
        .toSet()
        .toList();
    return (raw, items, macs);
  }

  Future<(bool, String)> _setFirewallMacMode(MacFilterMode mode) async {
    final cfg = await _softGetMap(endpoints['fw_mac_config']);
    final modeKey = cfg.containsKey('FwMacFilterMode')
        ? 'FwMacFilterMode'
        : (cfg.containsKey('Mode')
            ? 'Mode'
            : (cfg.containsKey('FilterMode') ? 'FilterMode' : 'FwMacFilterMode'));
    final rawMode = cfg[modeKey];
    if (cfg.isNotEmpty && _parseMacFilterMode(rawMode) == mode) {
      return (true, rawMode?.toString() ?? '');
    }

    for (final candidate in _macModeCandidates(mode, rawMode)) {
      for (final verb in ['POST', 'PUT']) {
        try {
          final modeRes = await _request(
            verb,
            endpoints['fw_mac_config'],
            data: {...cfg, modeKey: candidate},
            contentType: 'application/json',
            receiveTimeout: const Duration(seconds: 15),
          );
          if (_isApiSuccess(modeRes)) {
            final check = await _softGetMap(endpoints['fw_mac_config']);
            final checkRaw = check[modeKey] ?? check['FwMacFilterMode'] ?? check['Mode'];
            if (check.isEmpty || _parseMacFilterMode(checkRaw) == mode) {
              return (true, (checkRaw ?? candidate).toString());
            }
          }
        } catch (_) {}
        if (verb == 'POST' && _customDioProvided) {
          // Only fall back to PUT on real router if POST failed verification
        }
      }
    }
    return (false, '');
  }

  Map<String, dynamic> _buildFirewallMacItem(
    String macUpper, {
    required bool lowercase,
    required String label,
    String activeRawMode = '',
    Map<String, dynamic>? template,
  }) {
    final macVal = lowercase ? macUpper.toLowerCase() : macUpper;
    if (template != null && template.isNotEmpty) {
      final copy = Map<String, dynamic>.from(template);
      final macKey = copy.containsKey('MacAddress')
          ? 'MacAddress'
          : (copy.containsKey('MACAddress')
              ? 'MACAddress'
              : (copy.containsKey('SrcMac')
                  ? 'SrcMac'
                  : (copy.containsKey('Mac') ? 'Mac' : 'MacAddress')));
      copy[macKey] = macVal;
      if (copy.containsKey('Description')) copy['Description'] = label;
      if (copy.containsKey('Name')) copy['Name'] = label;
      if (copy.containsKey('DeviceName')) copy['DeviceName'] = label;
      if (copy.containsKey('HostName')) copy['HostName'] = label;
      if (copy.containsKey('Comment')) copy['Comment'] = label;
      if (copy.containsKey('Status')) copy['Status'] = _encodeBoolLike(copy['Status'], true);
      if (copy.containsKey('Enable')) copy['Enable'] = _encodeBoolLike(copy['Enable'], true);
      copy.remove('Index');
      copy.remove('index');
      copy.remove('Id');
      copy.remove('id');
      return copy;
    }
    return {
      'MacAddress': macVal,
      'Description': label,
      'DeviceName': label,
      'HostName': label,
      'Status': 'Enable',
      'Enable': 1,
      if (activeRawMode.isNotEmpty) 'FilterMode': activeRawMode,
    };
  }

  String _formatMacForHint(String macUpper, String? caseHint) {
    final lower = macUpper.toLowerCase();
    switch (caseHint) {
      case 'upper':
        return macUpper;
      case 'hyphen':
        return lower.replaceAll(':', '-');
      case 'hyphen_upper':
        return macUpper.replaceAll(':', '-');
      default:
        return lower;
    }
  }

  dynamic _substituteMacTemplate(dynamic node, String macValue, String label) {
    if (node is String) {
      if (node == '{{MAC}}') return macValue;
      if (node == '{{LABEL}}') return label;
      return node.replaceAll('{{MAC}}', macValue).replaceAll('{{LABEL}}', label);
    }
    if (node is List) {
      return node.map((e) => _substituteMacTemplate(e, macValue, label)).toList();
    }
    if (node is Map) {
      return node.map(
        (k, v) => MapEntry(k.toString(), _substituteMacTemplate(v, macValue, label)),
      );
    }
    return node;
  }

  bool _containsMacPlaceholder(dynamic node) {
    if (node is String) return node.contains('{{MAC}}');
    if (node is List) return node.any(_containsMacPlaceholder);
    if (node is Map) return node.values.any(_containsMacPlaceholder);
    return false;
  }

  bool _isLearnedModeKey(String key) =>
      key == 'FilterMode' ||
      key == 'FwMacFilterMode' ||
      key == 'MacFilterMode' ||
      key == 'AccessPolicy';

  dynamic _expandLearnedNode(
    dynamic node,
    List<String> formattedMacs,
    List<String> cleanMacs,
    Map<String, String> macLabels,
    String modeHint,
  ) {
    String labelFor(String mac) {
      final raw = (macLabels[mac] ?? '').trim();
      return raw.isEmpty ? 'Device' : raw;
    }

    if (node is List) {
      if (node.any((e) => e is String && e.contains('{{MAC}}'))) {
        return List<String>.from(formattedMacs);
      }
      if (node.isNotEmpty &&
          node.first is Map &&
          (node.first as Map).values.any((v) => v is String && v.contains('{{MAC}}'))) {
        return List.generate(cleanMacs.length, (i) {
          final filled = _substituteMacTemplate(
            node.first,
            formattedMacs[i],
            labelFor(cleanMacs[i]),
          );
          if (filled is Map) {
            final map = filled.map((k, v) => MapEntry(k.toString(), v));
            for (final k in map.keys.toList()) {
              if (_isLearnedModeKey(k)) map[k] = modeHint;
            }
            return map;
          }
          return filled;
        });
      }
      return node
          .map((e) => _expandLearnedNode(e, formattedMacs, cleanMacs, macLabels, modeHint))
          .toList();
    }
    if (node is Map) {
      final out = <String, dynamic>{};
      node.forEach((k, v) {
        final key = k.toString();
        if (_isLearnedModeKey(key)) {
          out[key] = modeHint;
        } else {
          out[key] = _expandLearnedNode(v, formattedMacs, cleanMacs, macLabels, modeHint);
        }
      });
      return out;
    }
    if (node is String) {
      return _substituteMacTemplate(node, formattedMacs.first, labelFor(cleanMacs.first));
    }
    return node;
  }

  Future<(bool, String)> _tryLearnedMacSchemas(
    MacFilterMode mode,
    List<String> cleanMacs,
    Map<String, String> macLabels,
  ) async {
    if (_learnedMacSchemas.isEmpty || cleanMacs.isEmpty) return (false, '');
    final targetSet = cleanMacs.toSet();
    final modeHint = switch (mode) {
      MacFilterMode.disabled => 'Disable',
      MacFilterMode.blacklist => 'BlackList',
      MacFilterMode.whitelist => 'WhiteList',
    };

    for (final schema in _learnedMacSchemas) {
      final url = (schema['url'] ?? '').toString().trim();
      final method = (schema['method'] ?? 'POST').toString().trim().toUpperCase();
      final caseHint = schema['macCase']?.toString();
      final bodyTemplate = schema['bodyTemplate'];
      if (url.isEmpty || bodyTemplate == null) continue;
      if (method == 'DELETE') continue;

      final formattedMacs = cleanMacs.map((m) => _formatMacForHint(m, caseHint)).toList();
      final hasNestedListPlaceholder = bodyTemplate is Map &&
          (bodyTemplate['Items'] is List ||
              bodyTemplate['Settings'] is List ||
              bodyTemplate.values.any((v) => v is List && _containsMacPlaceholder(v)));
      try {
        if (hasNestedListPlaceholder) {
          final filled = _expandLearnedNode(
            bodyTemplate,
            formattedMacs,
            cleanMacs,
            macLabels,
            modeHint,
          );
          final res = await _request(
            method,
            url,
            data: filled,
            contentType: 'application/json',
            receiveTimeout: const Duration(seconds: 15),
          );
          if (!_isApiSuccess(res)) {
            _lastMacWriteError = _extractApiError(res);
          }
        } else {
          for (final m in cleanMacs) {
            final rawLabel = (macLabels[m] ?? '').trim();
            final label = rawLabel.isEmpty ? 'Device' : rawLabel;
            final filled = _substituteMacTemplate(
              bodyTemplate,
              _formatMacForHint(m, caseHint),
              label,
            );
            if (filled is Map) {
              if (filled.containsKey('FilterMode')) filled['FilterMode'] = modeHint;
              if (filled.containsKey('FwMacFilterMode')) filled['FwMacFilterMode'] = modeHint;
            }
            final res = await _request(
              method,
              url,
              data: filled,
              contentType: 'application/json',
              receiveTimeout: const Duration(seconds: 15),
            );
            if (!_isApiSuccess(res)) {
              _lastMacWriteError = _extractApiError(res);
            }
          }
        }

        // Verify via GET against both firewall and Wi-Fi endpoints
        final (_, _, fwAfter) = await _readFirewallMacList();
        if (_macListsMatch(fwAfter, targetSet)) {
          await _setFirewallMacMode(mode);
          return (true, 'learned-fw');
        }
        final wifiCheck = await _softGetMap(endpoints['wifi_mac_filter']);
        final wifiMacs = _extractMacsFromAny(
          wifiCheck['Settings'] ?? wifiCheck['Items'] ?? [wifiCheck],
        );
        if (_macListsMatch(wifiMacs, targetSet)) {
          return (true, 'learned-wifi');
        }
      } catch (e) {
        _lastMacWriteError = e.toString();
      }
    }
    return (false, '');
  }

  Future<bool> _syncFirewallMacListVerified(
    List<String> cleanMacs,
    Map<String, String> macLabels,
    String activeRawMode,
  ) async {
    final targetSet = cleanMacs.toSet();
    final (currentList, existingItems, currentMacs) = await _readFirewallMacList();
    if (_macListsMatch(currentMacs, targetSet)) return true;

    final firstTemplate = existingItems.isNotEmpty ? existingItems.first : null;

    // Strategy 1 & 2: Full-list POST then PUT (keeps standard Items wrapper FIRST)
    final fullListConfigs = <({String verb, bool lower, bool minimal, bool withDesc, bool withHost})>[
      (verb: 'POST', lower: false, minimal: false, withDesc: false, withHost: false),
      (verb: 'POST', lower: true, minimal: true, withDesc: false, withHost: false),
      (verb: 'POST', lower: false, minimal: true, withDesc: false, withHost: false),
      (verb: 'POST', lower: true, minimal: true, withDesc: true, withHost: false),
      (verb: 'POST', lower: true, minimal: true, withDesc: false, withHost: true),
      (verb: 'POST', lower: true, minimal: false, withDesc: false, withHost: false),
      (verb: 'PUT', lower: true, minimal: true, withDesc: false, withHost: false),
      (verb: 'PUT', lower: false, minimal: false, withDesc: false, withHost: false),
    ];

    for (final cfg in fullListConfigs) {
      final newItems = cleanMacs.map((m) {
        final macVal = cfg.lower ? m.toLowerCase() : m;
        final safeLabel = (macLabels[m] ?? '').trim().isEmpty ? 'Device' : macLabels[m]!.trim();
        if (cfg.minimal) {
          return <String, dynamic>{
            'MacAddress': macVal,
            if (cfg.withDesc) 'Description': safeLabel,
            if (cfg.withHost) 'HostName': safeLabel,
          };
        }
        return _buildFirewallMacItem(
          m,
          lowercase: cfg.lower,
          label: macLabels[m] ?? '',
          activeRawMode: activeRawMode,
          template: firstTemplate,
        );
      }).toList();
      try {
        final res = await _request(
          cfg.verb,
          endpoints['mac_filter'],
          data: {...currentList, 'Items': newItems},
          contentType: 'application/json',
          receiveTimeout: const Duration(seconds: 15),
        );
        if (_isApiSuccess(res)) {
          final (_, _, afterMacs) = await _readFirewallMacList();
          if (_macListsMatch(afterMacs, targetSet)) return true;
        } else {
          final err = _extractApiError(res);
          if (err.isNotEmpty) _lastMacWriteError = err;
        }
      } catch (e) {
        _lastMacWriteError = e.toString();
      }
    }

    // Strategy 3: Per-item REST CRUD (DELETE removed + clean minimal POST/PUT added with live GET verification)
    var latest = await _readFirewallMacList();
    final toRemove = latest.$3.where((m) => !targetSet.contains(m)).toList();
    int? winningDelVariant;

    for (final remMac in toRemove) {
      final matchingItem = latest.$2.cast<Map<String, dynamic>?>().firstWhere(
            (it) => it != null && _extractMacsFromAny([it]).map(Formatters.normalizeMac).contains(remMac),
            orElse: () => null,
          );
      final idxVal = matchingItem?['Index'] ?? matchingItem?['Id'] ?? matchingItem?['index'];
      final remLower = remMac.toLowerCase();
      final delPayloads = <(String, String, Map<String, dynamic>)>[
        if (idxVal != null) ('DELETE', endpoints['mac_filter'], {'Index': idxVal}),
        if (idxVal != null) ('DELETE', endpoints['mac_filter'], {'IndexList': [idxVal]}),
        ('DELETE', endpoints['mac_filter'], {'MacAddress': remLower}),
        ('DELETE', endpoints['mac_filter'], {'MacAddress': remMac}),
        ('POST', endpoints['mac_filter'], {'OperateType': 'delete', 'MacAddress': remLower, 'Index': ?idxVal}),
        ('POST', endpoints['mac_filter'], {'OperateType': 'delete', 'MacAddress': remMac, 'Index': ?idxVal}),
        ('POST', '${endpoints['mac_filter']}?OperateType=delete', {'MacAddress': remLower}),
      ];

      final order = winningDelVariant != null && winningDelVariant < delPayloads.length
          ? [winningDelVariant, ...List.generate(delPayloads.length, (i) => i).where((i) => i != winningDelVariant)]
          : List.generate(delPayloads.length, (i) => i);

      for (final vi in order) {
        final triple = delPayloads[vi];
        try {
          final r = await _request(
            triple.$1,
            triple.$2,
            data: triple.$3,
            contentType: 'application/json',
            receiveTimeout: const Duration(seconds: 15),
          );
          if (_isApiSuccess(r)) {
            final check = await _readFirewallMacList();
            if (!check.$3.contains(remMac)) {
              winningDelVariant = vi;
              latest = check;
              break;
            }
          }
        } catch (_) {}
      }
    }

    latest = await _readFirewallMacList();
    final toAdd = cleanMacs.where((m) => !latest.$3.contains(m)).toList();

    final hintedKeys = (_discoveredMacHints['keys'] is List)
        ? (_discoveredMacHints['keys'] as List).map((e) => e.toString()).toList()
        : const <String>[];

    for (final addMac in toAdd) {
      final mLower = addMac.toLowerCase();
      final mHyphen = mLower.replaceAll(':', '-');
      final rawLabel = (macLabels[addMac] ?? '').trim();
      final safeLabel = rawLabel.isEmpty ? 'Device' : rawLabel;

      final variants = <(String, String, Map<String, dynamic>)>[
        // Prioritize any JS-discovered MAC key
        for (final hk in ['Mac', 'SrcMac', 'MacAddr', 'MACAddress', 'DeviceMac'])
          if (hintedKeys.contains(hk)) ('POST', endpoints['mac_filter'], {hk: mLower}),
        // Clean minimal payloads first (strict embedded json-c parsers reject unknown keys/empty strings)
        ('POST', endpoints['mac_filter'], {'MacAddress': mLower}),
        ('POST', endpoints['mac_filter'], {'MacAddress': addMac}),
        ('POST', endpoints['mac_filter'], {'MacAddress': mLower, 'Description': safeLabel}),
        ('POST', endpoints['mac_filter'], {'MacAddress': mLower, 'HostName': safeLabel}),
        ('POST', endpoints['mac_filter'], {'MacAddress': mHyphen}),
        ('POST', endpoints['mac_filter'], {'OperateType': 'add', 'MacAddress': mLower}),
        ('POST', endpoints['mac_filter'], {'OperateType': 1, 'MacAddress': mLower}),
        ('POST', endpoints['mac_filter'], {'Mac': mLower}),
        ('POST', endpoints['mac_filter'], {'SrcMac': mLower}),
        ('POST', endpoints['mac_filter'], {'MacAddr': mLower}),
        ('POST', '${endpoints['mac_filter']}?OperateType=add', {'MacAddress': mLower}),
        ('POST', '${endpoints['mac_filter']}?OperateType=1', {'MacAddress': mLower}),
        // Rich payloads (POST/PUT)
        (
          'POST',
          endpoints['mac_filter'],
          {
            'MacAddress': mLower,
            'Description': safeLabel,
            'DeviceName': safeLabel,
            'HostName': safeLabel,
            'Status': 'Enable',
            'Enable': 1,
            if (activeRawMode.isNotEmpty) 'FilterMode': activeRawMode,
          },
        ),
        (
          'POST',
          endpoints['mac_filter'],
          {
            'OperateType': 'add',
            'MacAddress': mLower,
            'Description': safeLabel,
            'HostName': safeLabel,
            'Status': 'Enable',
            'Enable': 1,
          },
        ),
        (
          'POST',
          endpoints['mac_filter'],
          {
            'OperateType': 'add',
            'Items': [
              {
                'MacAddress': mLower,
                'Description': safeLabel,
                'HostName': safeLabel,
                'Status': 'Enable',
                'Enable': 1,
              },
            ],
          },
        ),
        (
          'POST',
          endpoints['mac_filter'],
          {
            'MacAddress': addMac,
            'Mac': mLower,
            'Name': safeLabel,
            'Comment': safeLabel,
            'Description': safeLabel,
            'Status': 'Enable',
          },
        ),
        ('PUT', endpoints['mac_filter'], {'MacAddress': mLower}),
        (
          'PUT',
          endpoints['mac_filter'],
          {
            'MacAddress': mLower,
            'Description': safeLabel,
            'DeviceName': safeLabel,
            'HostName': safeLabel,
            'Status': 'Enable',
            'Enable': 1,
            if (activeRawMode.isNotEmpty) 'FilterMode': activeRawMode,
          },
        ),
      ];

      final order = _winningMacAddVariant != null && _winningMacAddVariant! < variants.length
          ? [
              _winningMacAddVariant!,
              ...List.generate(variants.length, (i) => i).where((i) => i != _winningMacAddVariant),
            ]
          : List.generate(variants.length, (i) => i);

      for (final vi in order) {
        final triple = variants[vi];
        try {
          final r = await _request(
            triple.$1,
            triple.$2,
            data: triple.$3,
            contentType: 'application/json',
            receiveTimeout: const Duration(seconds: 15),
          );
          if (_isApiSuccess(r)) {
            final check = await _readFirewallMacList();
            if (check.$3.contains(addMac)) {
              _winningMacAddVariant = vi;
              latest = check;
              break;
            }
          } else {
            final err = _extractApiError(r);
            if (err.isNotEmpty) _lastMacWriteError = err;
          }
        } catch (e) {
          _lastMacWriteError = e.toString();
        }
      }
    }

    final finalRead = await _readFirewallMacList();
    return _macListsMatch(finalRead.$3, targetSet);
  }

  Future<(bool, String, List<String>)> _syncWifiMacFilterVerified(
    MacFilterMode mode,
    List<String> cleanMacs,
    Map<String, String> macLabels,
  ) async {
    Map<String, dynamic> wifiMf = {};
    try {
      final res = await _request(
        'GET',
        endpoints['wifi_mac_filter'],
        receiveTimeout: const Duration(seconds: 10),
      );
      if (res.statusCode == 200) wifiMf = _parseMap(res.data);
    } catch (e) {
      _lastMacWriteError = e.toString();
    }

    final rawSettings = wifiMf['Settings'];
    final observedKeys = <String>[
      if (wifiMf.isEmpty)
        'empty-response'
      else
        'top:${wifiMf.keys.join(",")}',
      'Settings:${rawSettings == null ? "null" : (rawSettings is List ? "List(${rawSettings.length})" : (rawSettings is Map ? "Map(${rawSettings.keys.join(",")})" : rawSettings.runtimeType.toString()))}',
    ];

    final modeKeyRe = RegExp(
      r'(mac.?filter|filter.?mode|access.?policy|acl.?mode|^mode$|^policy$|^status$)',
      caseSensitive: false,
    );
    final listKeyRe = RegExp(
      r'(mac.*list|filter.*list|acl.*list|access.*list|^items$|^macs$)',
      caseSensitive: false,
    );

    String detectModeKey(Map<String, dynamic> im) {
      for (final k in im.keys) {
        if (modeKeyRe.hasMatch(k) && im[k] is! List && im[k] is! Map) {
          return k;
        }
      }
      return 'FilterMode';
    }

    String detectListKey(Map<String, dynamic> im) {
      if (mode == MacFilterMode.blacklist) {
        for (final k in im.keys) {
          if (k.toLowerCase().contains('black') && (im[k] is List || im[k] is String)) {
            return k;
          }
        }
      } else if (mode == MacFilterMode.whitelist) {
        for (final k in im.keys) {
          if (k.toLowerCase().contains('white') && (im[k] is List || im[k] is String)) {
            return k;
          }
        }
      }
      for (final k in im.keys) {
        if (listKeyRe.hasMatch(k) && (im[k] is List || im[k] is String)) {
          return k;
        }
      }
      return 'MacList';
    }

    final targetSet = cleanMacs.toSet();

    // Shape A: Settings is non-empty List of band/SSID objects
    if (rawSettings is List && rawSettings.isNotEmpty) {
      final firstMap = rawSettings.whereType<Map>().isNotEmpty
          ? rawSettings.whereType<Map>().first.map((k, v) => MapEntry(k.toString(), v))
          : <String, dynamic>{};
      final richKeys = [...observedKeys, ...firstMap.keys];
      final wifiModeKey = detectModeKey(firstMap);
      final rawWifiMode = firstMap[wifiModeKey];

      for (final verb in ['POST', 'PUT']) {
        for (final candidate in _macModeCandidates(mode, rawWifiMode)) {
          for (final lower in [true, false]) {
            final updatedSettings = rawSettings.map((entry) {
              if (entry is! Map) return entry;
              final im = entry.map((k, v) => MapEntry(k.toString(), v));
              final mKey = detectModeKey(im);
              final lKey = detectListKey(im);
              im[mKey] = candidate;

              final existingSub = im[lKey];
              final usesMapItems = existingSub is List &&
                  existingSub.isNotEmpty &&
                  existingSub.first is Map;
              if (usesMapItems) {
                final subTemplate = (existingSub.first as Map)
                    .map((k, v) => MapEntry(k.toString(), v));
                im[lKey] = cleanMacs
                    .map(
                      (m) => _buildFirewallMacItem(
                        m,
                        lowercase: lower,
                        label: macLabels[m] ?? '',
                        template: subTemplate,
                      ),
                    )
                    .toList();
              } else if (existingSub is String && existingSub.contains(RegExp(r'[,;]'))) {
                final sep = existingSub.contains(';') ? ';' : ',';
                im[lKey] = cleanMacs.map((m) => lower ? m.toLowerCase() : m).join(sep);
              } else {
                im[lKey] = cleanMacs.map((m) => lower ? m.toLowerCase() : m).toList();
              }
              return im;
            }).toList();

            try {
              final wRes = await _request(
                verb,
                endpoints['wifi_mac_filter'],
                data: {...wifiMf, 'Settings': updatedSettings},
                contentType: 'application/json',
                receiveTimeout: const Duration(seconds: 15),
              );
              if (_isApiSuccess(wRes)) {
                final verifyMap = await _softGetMap(endpoints['wifi_mac_filter']);
                final vSettings = _extractItemsList(verifyMap['Settings'] ?? verifyMap['Items']);
                if (vSettings.isEmpty) {
                  return (true, candidate.toString(), richKeys);
                }
                final vFirst = vSettings.first;
                final vMode = _parseMacFilterMode(vFirst[detectModeKey(vFirst)]);
                final rawVList = vFirst[detectListKey(vFirst)];
                final vMacs = rawVList is String
                    ? rawVList
                        .split(RegExp(r'[,;\s]+'))
                        .map(Formatters.normalizeMac)
                        .where(_isValidClientMac)
                        .toList()
                    : _extractMacsFromAny(rawVList);
                if (vMode == mode &&
                    (mode == MacFilterMode.disabled || _macListsMatch(vMacs, targetSet))) {
                  return (true, candidate.toString(), richKeys);
                }
              } else {
                final err = _extractApiError(wRes);
                if (err.isNotEmpty) _lastMacWriteError = err;
              }
            } catch (e) {
              _lastMacWriteError = e.toString();
            }
          }
        }
      }

      // Anti-lockout guard on Wi-Fi whitelist
      if (mode == MacFilterMode.whitelist && cleanMacs.isNotEmpty) {
        final after = await _softGetMap(endpoints['wifi_mac_filter']);
        final aSettings = _extractItemsList(after['Settings'] ?? after['Items']);
        if (aSettings.isNotEmpty) {
          final aFirst = aSettings.first;
          final aMode = _parseMacFilterMode(aFirst[detectModeKey(aFirst)]);
          final aMacs = _extractMacsFromAny(aFirst[detectListKey(aFirst)]);
          if (aMode == MacFilterMode.whitelist && aMacs.isEmpty) {
            final disableCand = _macModeCandidates(MacFilterMode.disabled, rawWifiMode).first;
            final reverted = rawSettings.map((entry) {
              if (entry is! Map) return entry;
              final im = entry.map((k, v) => MapEntry(k.toString(), v));
              im[detectModeKey(im)] = disableCand;
              return im;
            }).toList();
            try {
              await _request(
                'POST',
                endpoints['wifi_mac_filter'],
                data: {...after, 'Settings': reverted},
                contentType: 'application/json',
                receiveTimeout: const Duration(seconds: 15),
              );
            } catch (_) {}
          }
        }
      }
      return (false, '', richKeys);
    }

    // Shape B: Settings is a Map
    if (rawSettings is Map) {
      final sMap = rawSettings.map((k, v) => MapEntry(k.toString(), v));
      final mKey = detectModeKey(sMap);
      final lKey = detectListKey(sMap);
      final rawWifiMode = sMap[mKey];

      for (final verb in ['POST', 'PUT']) {
        for (final candidate in _macModeCandidates(mode, rawWifiMode)) {
          final copy = Map<String, dynamic>.from(sMap);
          copy[mKey] = candidate;
          copy[lKey] = cleanMacs.map((m) => m.toLowerCase()).toList();
          try {
            final wRes = await _request(
              verb,
              endpoints['wifi_mac_filter'],
              data: {...wifiMf, 'Settings': copy},
              contentType: 'application/json',
              receiveTimeout: const Duration(seconds: 15),
            );
            if (_isApiSuccess(wRes)) {
              final verifyMap = await _softGetMap(endpoints['wifi_mac_filter']);
              final vRaw = verifyMap['Settings'];
              final vMap = vRaw is Map
                  ? vRaw.map((k, v) => MapEntry(k.toString(), v))
                  : verifyMap;
              final vMode = _parseMacFilterMode(vMap[mKey]);
              final vMacs = _extractMacsFromAny(vMap[lKey] ?? [vMap]);
              if (vMode == mode &&
                  (mode == MacFilterMode.disabled || _macListsMatch(vMacs, targetSet))) {
                return (true, candidate.toString(), observedKeys);
              }
            }
          } catch (_) {}
        }
      }
      return (false, '', observedKeys);
    }

    // Shape C: Settings is empty List [] (common when WLAN Access List has 0 saved rules)
    if (rawSettings is List && rawSettings.isEmpty) {
      final bands = <String>['2.4G', '5G'];
      try {
        final wc = await _softGetMap(endpoints['wifi_config']);
        final ws = _extractItemsList(wc['Settings'] ?? wc['Items']);
        final foundBands = ws
            .map((e) => (e['Band'] ?? e['WifiBand'] ?? '').toString().trim())
            .where((b) => b.isNotEmpty)
            .toSet()
            .toList();
        if (foundBands.isNotEmpty) {
          bands
            ..clear()
            ..addAll(foundBands);
        }
      } catch (_) {}

      final synthPayloads = <Map<String, dynamic>>[];
      for (final candidate in _macModeCandidates(mode, 'Disable').take(3)) {
        synthPayloads.add({
          ...wifiMf,
          'Settings': bands
              .map(
                (b) => {
                  'Band': b,
                  'FilterMode': candidate,
                  'MacList': cleanMacs.map((m) => m.toLowerCase()).toList(),
                },
              )
              .toList(),
        });
        if (cleanMacs.isNotEmpty) {
          synthPayloads.add({
            ...wifiMf,
            'Settings': cleanMacs
                .map(
                  (m) => {
                    'MacAddress': m.toLowerCase(),
                    'Status': 'Enable',
                    'FilterMode': candidate,
                    'Description':
                        (macLabels[m] ?? '').trim().isEmpty ? 'Device' : macLabels[m]!.trim(),
                  },
                )
                .toList(),
          });
        }
      }

      for (final payload in synthPayloads) {
        try {
          final wRes = await _request(
            'POST',
            endpoints['wifi_mac_filter'],
            data: payload,
            contentType: 'application/json',
            receiveTimeout: const Duration(seconds: 15),
          );
          if (_isApiSuccess(wRes)) {
            final verifyMap = await _softGetMap(endpoints['wifi_mac_filter']);
            final vMacs = _extractMacsFromAny(verifyMap['Settings'] ?? verifyMap['Items']);
            if (mode == MacFilterMode.disabled || _macListsMatch(vMacs, targetSet)) {
              return (true, mode.name, observedKeys);
            }
          } else {
            final err = _extractApiError(wRes);
            if (err.isNotEmpty) _lastMacWriteError = err;
          }
        } catch (e) {
          _lastMacWriteError = e.toString();
        }
      }
      return (false, '', observedKeys);
    }

    // Shape D: Top-level mode/list keys directly inside wifiMf (when Settings absent)
    if (wifiMf.isNotEmpty) {
      final mKey = detectModeKey(wifiMf);
      final lKey = detectListKey(wifiMf);
      final rawWifiMode = wifiMf[mKey];
      for (final verb in ['POST', 'PUT']) {
        for (final candidate in _macModeCandidates(mode, rawWifiMode).take(3)) {
          final copy = Map<String, dynamic>.from(wifiMf);
          copy[mKey] = candidate;
          copy[lKey] = cleanMacs.map((m) => m.toLowerCase()).toList();
          try {
            final wRes = await _request(
              verb,
              endpoints['wifi_mac_filter'],
              data: copy,
              contentType: 'application/json',
              receiveTimeout: const Duration(seconds: 15),
            );
            if (_isApiSuccess(wRes)) {
              final verifyMap = await _softGetMap(endpoints['wifi_mac_filter']);
              final vMode = _parseMacFilterMode(verifyMap[mKey]);
              final vMacs = _extractMacsFromAny(verifyMap[lKey] ?? [verifyMap]);
              if (vMode == mode &&
                  (mode == MacFilterMode.disabled || _macListsMatch(vMacs, targetSet))) {
                return (true, candidate.toString(), observedKeys);
              }
            }
          } catch (_) {}
        }
      }
    }

    return (false, '', observedKeys);
  }

  @override
  Future<DriverActionResult> applyMacFilter({
    required MacFilterMode mode,
    required List<String> macs,
    Map<String, String> macLabels = const {},
  }) async {
    _lastMacWriteError = '';
    final cleanMacs = <String>[];
    final seen = <String>{};
    for (final raw in macs) {
      final norm = Formatters.normalizeMac(raw);
      if (_isValidClientMac(norm) && seen.add(norm)) {
        cleanMacs.add(norm);
      }
    }

    try {
      if (_protocol == _GpProtocol.webV1) {
        // 1) Replay any auto-learned schema captured from the router's own WebView form FIRST!
        if (_learnedMacSchemas.isNotEmpty && cleanMacs.isNotEmpty) {
          final (learnedOk, learnedSrc) = await _tryLearnedMacSchemas(
            mode,
            cleanMacs,
            macLabels,
          );
          if (learnedOk) {
            _lastValidMacFilter = MacFilterState(
              mode: mode,
              macs: cleanMacs,
              rawModeValue: mode.name,
              source: learnedSrc,
            );
            final modeAr = switch (mode) {
              MacFilterMode.disabled => 'تعطيل فلتر MAC',
              MacFilterMode.blacklist => 'القائمة السوداء (${cleanMacs.length} جهاز — تم التحقق)',
              MacFilterMode.whitelist => 'القائمة البيضاء (${cleanMacs.length} جهاز مسموح — تم التحقق)',
            };
            final modeEn = switch (mode) {
              MacFilterMode.disabled => 'MAC Filter Disabled',
              MacFilterMode.blacklist => 'Blacklist (${cleanMacs.length} device(s) — verified)',
              MacFilterMode.whitelist => 'Whitelist (${cleanMacs.length} allowed — verified)',
            };
            return DriverActionResult.ok(
              'تم تطبيق $modeAr بنجاح عبر ($learnedSrc)',
              'Applied $modeEn successfully via ($learnedSrc)',
            );
          }
        }

        await _discoverMacApiSchema();

        bool fwVerified = false;
        bool wifiVerified = false;
        String appliedRawMode = '';
        List<String> wifiKeys = const [];

        final fwCfgSnapshot = await _softGetMap(endpoints['fw_mac_config']);
        final fwKeys = fwCfgSnapshot.keys.toList();

        if (mode == MacFilterMode.disabled) {
          final (fwOffOk, rawOff) = await _setFirewallMacMode(MacFilterMode.disabled);
          fwVerified = fwOffOk;
          appliedRawMode = rawOff;
          final (wOffOk, wRaw, wk) = await _syncWifiMacFilterVerified(
            MacFilterMode.disabled,
            cleanMacs,
            macLabels,
          );
          wifiVerified = wOffOk;
          wifiKeys = wk;
          if (appliedRawMode.isEmpty) appliedRawMode = wRaw;
        } else if (mode == MacFilterMode.blacklist) {
          // Try list FIRST (safe & preserves order), then switch mode;
          // if router rejects list writes while disabled, switch mode FIRST then retry list!
          var fwListOk = await _syncFirewallMacListVerified(cleanMacs, macLabels, 'BlackList');
          final (fwModeOk, rawMode) = await _setFirewallMacMode(MacFilterMode.blacklist);
          appliedRawMode = rawMode;
          if (!fwListOk && fwModeOk) {
            fwListOk = await _syncFirewallMacListVerified(cleanMacs, macLabels, rawMode);
          }
          if (fwModeOk && !fwListOk && cleanMacs.isNotEmpty) {
            await _setFirewallMacMode(MacFilterMode.disabled);
          }
          fwVerified = fwModeOk && (fwListOk || cleanMacs.isEmpty);

          final (wOk, wRaw, wk) = await _syncWifiMacFilterVerified(
            MacFilterMode.blacklist,
            cleanMacs,
            macLabels,
          );
          wifiVerified = wOk;
          wifiKeys = wk;
          if (appliedRawMode.isEmpty) appliedRawMode = wRaw;
        } else {
          // Whitelist: ALWAYS populate list first to prevent self-lockout
          var fwListOk = await _syncFirewallMacListVerified(cleanMacs, macLabels, 'WhiteList');
          final (fwModeOk, rawMode) = await _setFirewallMacMode(MacFilterMode.whitelist);
          appliedRawMode = rawMode;
          if (!fwListOk && fwModeOk) {
            fwListOk = await _syncFirewallMacListVerified(cleanMacs, macLabels, rawMode);
          }
          if (fwModeOk && !fwListOk && cleanMacs.isNotEmpty) {
            // ANTI-LOCKOUT ROLLBACK: never leave router in empty Whitelist mode!
            await _setFirewallMacMode(MacFilterMode.disabled);
            fwVerified = false;
          } else {
            fwVerified = fwModeOk && (fwListOk || cleanMacs.isEmpty);
          }

          final (wOk, wRaw, wk) = await _syncWifiMacFilterVerified(
            MacFilterMode.whitelist,
            cleanMacs,
            macLabels,
          );
          wifiVerified = wOk;
          wifiKeys = wk;
          if (appliedRawMode.isEmpty) appliedRawMode = wRaw;
        }

        if (fwVerified || wifiVerified) {
          final src = (fwVerified && wifiVerified)
              ? 'firewall+wifi'
              : (fwVerified ? 'firewall' : 'wifi');
          _lastValidMacFilter = MacFilterState(
            mode: mode,
            macs: cleanMacs,
            rawModeValue: appliedRawMode,
            source: src,
          );
          final modeAr = switch (mode) {
            MacFilterMode.disabled => 'تعطيل فلتر MAC',
            MacFilterMode.blacklist => 'القائمة السوداء (${cleanMacs.length} جهاز — تم التحقق)',
            MacFilterMode.whitelist => 'القائمة البيضاء (${cleanMacs.length} جهاز مسموح — تم التحقق)',
          };
          final modeEn = switch (mode) {
            MacFilterMode.disabled => 'MAC Filter Disabled',
            MacFilterMode.blacklist => 'Blacklist (${cleanMacs.length} device(s) — verified)',
            MacFilterMode.whitelist => 'Whitelist (${cleanMacs.length} allowed — verified)',
          };
          return DriverActionResult.ok(
            'تم تطبيق $modeAr بنجاح عبر ($src)',
            'Applied $modeEn successfully via ($src)',
          );
        }

        final errPart = _lastMacWriteError.isNotEmpty ? ' • err=$_lastMacWriteError' : '';
        final hints = _discoveredMacHints.isNotEmpty ? ' • js=$_discoveredMacHints' : '';
        return DriverActionResult.fail(
          'لم يحفظ الراوتر القائمة فعلياً (تم إلغاء وضع الحظر لتفادي قفل الشبكة). fw=$fwKeys wifi=$wifiKeys$errPart — افتح «صفحة الراوتر» واضغط Submit مرة واحدة ليتعلم التطبيق صيغة راوترك تلقائياً.',
          'Router did not persist the MAC list (anti-lockout rollback applied). fw=$fwKeys wifi=$wifiKeys$errPart$hints',
        );
      }

      // Legacy CGI fallback
      final legacyMode = switch (mode) {
        MacFilterMode.disabled => 'disable',
        MacFilterMode.blacklist => 'blacklist',
        MacFilterMode.whitelist => 'whitelist',
      };
      final res = await _request(
        'POST',
        endpoints['mac_filter'],
        data: FormData.fromMap({
          'action': 'set_mac_filter',
          'mode': legacyMode,
          'enable': mode == MacFilterMode.disabled ? '0' : '1',
          'macs': cleanMacs.join(','),
        }),
      );
      if (_isApiSuccess(res)) {
        _lastValidMacFilter = MacFilterState(
          mode: mode,
          macs: cleanMacs,
          rawModeValue: legacyMode,
          source: 'firewall',
        );
        return DriverActionResult.ok(
          'تم تطبيق فلتر MAC بنجاح',
          'MAC filter applied successfully',
        );
      }
      return DriverActionResult.fail(_extractApiError(res), _extractApiError(res));
    } catch (e) {
      return DriverActionResult.fail('خطأ أثناء تطبيق فلتر MAC: $e', 'MAC filter failed: $e');
    }
  }

  @override
  Future<DriverActionResult> blockDevice(String mac, {String? deviceName}) async {
    final cleanMac = Formatters.normalizeMac(mac);
    final cur = await fetchMacFilterState();
    if (cur.mode == MacFilterMode.whitelist) {
      final next = cur.macs.where((m) => Formatters.normalizeMac(m) != cleanMac).toList();
      return applyMacFilter(
        mode: MacFilterMode.whitelist,
        macs: next,
      );
    }
    final next = {...cur.macs.map(Formatters.normalizeMac), cleanMac}.toList();
    return applyMacFilter(
      mode: MacFilterMode.blacklist,
      macs: next,
      macLabels: {if (deviceName != null && deviceName.isNotEmpty) cleanMac: deviceName},
    );
  }

  @override
  Future<DriverActionResult> unblockDevice(String mac) async {
    final cleanMac = Formatters.normalizeMac(mac);
    final cur = await fetchMacFilterState();
    if (cur.mode == MacFilterMode.whitelist) {
      final next = {...cur.macs.map(Formatters.normalizeMac), cleanMac}.toList();
      return applyMacFilter(mode: MacFilterMode.whitelist, macs: next);
    }
    final next = cur.macs.where((m) => Formatters.normalizeMac(m) != cleanMac).toList();
    final nextMode = cur.mode == MacFilterMode.disabled
        ? MacFilterMode.disabled
        : MacFilterMode.blacklist;
    return applyMacFilter(mode: nextMode, macs: next);
  }

  @override
  Future<DriverActionResult> setDeviceSpeedLimit({
    required String mac,
    required String ip,
    double? downloadMbps,
    double? uploadMbps,
  }) async {
    if (_capabilities.perDeviceSpeedLimit == FeatureSupport.native) {
      try {
        final payload = {
          'action': (downloadMbps == null && uploadMbps == null) ? 'delete' : 'set',
          'mac': Formatters.normalizeMac(mac),
          'ip': ip,
          'down_kbps': downloadMbps != null ? (downloadMbps * 1000).round() : 0,
          'up_kbps': uploadMbps != null ? (uploadMbps * 1000).round() : 0,
        };
        final res = await _request(
          'POST',
          _activeQosEndpoint ?? endpoints['qos_limit'],
          data: _protocol == _GpProtocol.webV1 ? payload : FormData.fromMap(payload),
          contentType: _protocol == _GpProtocol.webV1 ? 'application/json' : null,
          receiveTimeout: const Duration(seconds: 15),
        );
        if (_isApiSuccess(res)) {
          return DriverActionResult.ok(
            'تم تطبيق حد السرعة الحقيقي عبر QoS الراوتر',
            'Speed limit applied via native router QoS',
          );
        }
      } catch (_) {}
    }

    if (profile.enableTelnet && _telnetAvailable) {
      final cmd = TelnetRouterHelper.buildTcSpeedLimitCommand(
        ip: ip,
        downloadMbps: downloadMbps,
        uploadMbps: uploadMbps,
      );
      final res = await TelnetRouterHelper.executeCommand(
        host: _extractCleanHost(profile.host),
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

  List<Map<String, dynamic>> _extractItemsList(dynamic container) {
    if (container is List) {
      return container
          .whereType<Map>()
          .map((e) => e.map((k, v) => MapEntry(k.toString(), v)))
          .toList();
    }
    if (container is Map) {
      return [container.map((k, v) => MapEntry(k.toString(), v))];
    }
    return [];
  }

  static bool _isMaskedPassword(String v) {
    final trimmed = v.trim();
    if (trimmed.isEmpty) return true;
    return RegExp(r'^[\*\u2022]+$').hasMatch(trimmed);
  }

  String _findFirstMatchingValue(
    Map<String, dynamic> m,
    List<String> preferredKeys,
    RegExp fallbackPattern, {
    bool ignoreMasked = false,
  }) {
    for (final k in preferredKeys) {
      final raw = m[k];
      if (raw == null) continue;
      final v = raw.toString().trim();
      if (v.isEmpty || v == '-') continue;
      if (ignoreMasked && _isMaskedPassword(v)) continue;
      return v;
    }
    for (final entry in m.entries) {
      if (!fallbackPattern.hasMatch(entry.key)) continue;
      final raw = entry.value;
      if (raw == null || raw is Map || raw is List) continue;
      final v = raw.toString().trim();
      if (v.isEmpty || v == '-') continue;
      if (ignoreMasked && _isMaskedPassword(v)) continue;
      return v;
    }
    return '';
  }

  @override
  Future<WifiConfig> fetchWifiConfig() async {
    final apSetting = await _softGetMap(endpoints['wifi_config']);
    final apSecurity = await _softGetMap(endpoints['wifi_security']);
    final apPara = await _softGetMap(endpoints['wifi_para']);
    final wps = await _softGetMap(endpoints['wifi_wps']);
    final lanStatus = await _softGetMap(endpoints['wifi_lan_status']);

    final settingsList = _extractItemsList(apSetting['Settings'] ?? apSetting['Items']);
    final secList = _extractItemsList(apSecurity['Items'] ?? apSecurity['Settings']);
    final paraList = _extractItemsList(apPara['Items'] ?? apPara['Settings']);
    final statusList = _extractItemsList(lanStatus['WifiApInfo']);

    Map<String, dynamic> pickBand(List<Map<String, dynamic>> list, {required bool fiveG, bool guest = false}) {
      for (final im in list) {
        final band = (im['Band'] ?? im['Frequency'] ?? im['Radio'] ?? im['WifiType'] ?? '')
            .toString()
            .toUpperCase();
        final ssid = (im['SSID'] ?? im['Ssid'] ?? im['SsidName'] ?? im['WifiSsid'] ?? '').toString().toLowerCase();
        final isGuest = _boolVal(im, ['IsGuest', 'Guest']) || ssid.contains('guest');
        if (guest && isGuest) return im;
        if (!guest && !isGuest) {
          if (fiveG && band.contains('5')) return im;
          if (!fiveG && (band.contains('2') || band.isEmpty)) return im;
        }
      }
      if (!guest && list.length >= 2) return fiveG ? list[1] : list[0];
      if (!guest && !fiveG && list.isNotEmpty) return list[0];
      return {};
    }

    final topFallback = <String, dynamic>{
      if (statusList.isEmpty) ...lanStatus,
      if (paraList.isEmpty) ...apPara,
      if (settingsList.isEmpty) ...apSetting,
      if (secList.isEmpty) ...apSecurity,
    };

    final s24 = {
      ...topFallback,
      ...pickBand(statusList, fiveG: false),
      ...pickBand(paraList, fiveG: false),
      ...pickBand(settingsList, fiveG: false),
    };
    final sec24 = pickBand(secList, fiveG: false);
    final s5 = {
      ...pickBand(statusList, fiveG: true),
      ...pickBand(paraList, fiveG: true),
      ...pickBand(settingsList, fiveG: true),
    };
    final sec5 = pickBand(secList, fiveG: true);
    final sGuest = pickBand(settingsList, fiveG: false, guest: true);
    final secGuest = pickBand(secList, fiveG: false, guest: true);

    const ssidKeys = [
      'SSID',
      'Ssid',
      'SsidName',
      'WifiSsid',
      'WlanSsid',
      'Essid',
      'ssid',
      'Name',
    ];
    const passKeys = [
      'Password',
      'PreSharedKey',
      'WpaPsk',
      'WpaKey',
      'Psk',
      'WifiPassword',
      'Passphrase',
      'SecurityKey',
      'Key',
      'KeyPassphrase',
      'password',
    ];
    final ssidPattern = RegExp(r'ssid', caseSensitive: false);
    final passPattern = RegExp(r'(pass|psk|key)', caseSensitive: false);

    final has5 = s5.isNotEmpty || sec5.isNotEmpty || settingsList.length >= 2;

    final ssid24 = _findFirstMatchingValue({...sec24, ...s24}, ssidKeys, ssidPattern);
    final pass24 = _findFirstMatchingValue({...s24, ...sec24}, passKeys, passPattern, ignoreMasked: true);
    final ssid5 = _findFirstMatchingValue({...sec5, ...s5}, ssidKeys, ssidPattern);
    final pass5 = _findFirstMatchingValue({...s5, ...sec5}, passKeys, passPattern, ignoreMasked: true);
    final guestSsid = _findFirstMatchingValue({...secGuest, ...sGuest}, ssidKeys, ssidPattern);
    final guestPass = _findFirstMatchingValue({...sGuest, ...secGuest}, passKeys, passPattern, ignoreMasked: true);

    return WifiConfig(
      ssid24: ssid24,
      password24: pass24,
      hidden24: _boolVal({...sec24, ...s24}, ['HideSSID', 'SsidBroadcastDisable', 'Hidden', 'hidden']),
      enabled24: _boolVal({...sec24, ...s24}, ['Enable', 'Enabled', 'WifiEnable', 'Status'], fallback: true),
      channel24: _strVal({...sec24, ...s24}, ['Channel', 'CurChannel'], fallback: 'Auto'),
      securityMode: _strVal({...s24, ...sec24}, ['AuthMode', 'SecurityMode', 'Encryption', 'Security'], fallback: 'WPA2-PSK'),
      maxClients: _intVal({...sec24, ...s24}, ['MaxAssocNum', 'MaxClients', 'MaxStaNum'], fallback: 32),
      wpsEnabled: _boolVal(wps, ['WpsEnable', 'wps_enable', 'wps']),
      dualBandSupported: has5,
      ssid5: ssid5,
      password5: pass5,
      hidden5: _boolVal({...sec5, ...s5}, ['HideSSID', 'SsidBroadcastDisable', 'Hidden', 'hidden']),
      enabled5: _boolVal({...sec5, ...s5}, ['Enable', 'Enabled', 'WifiEnable', 'Status'], fallback: true),
      channel5: _strVal({...sec5, ...s5}, ['Channel', 'CurChannel'], fallback: 'Auto'),
      guestEnabled: _boolVal({...secGuest, ...sGuest}, ['Enable', 'Enabled', 'Status']),
      guestSsid: guestSsid.isNotEmpty ? guestSsid : 'Vodafone_Guest',
      guestPassword: guestPass,
    );
  }

  @override
  Future<DriverActionResult> updateWifiConfig(WifiConfig config) async {
    try {
      if (_protocol == _GpProtocol.webV1) {
        // 1) Update /web/v1/setting/wifi/wps
        final wpsCur = await _softGetMap(endpoints['wifi_wps']);
        if (wpsCur.isNotEmpty) {
          await _request(
            'POST',
            endpoints['wifi_wps'],
            data: {
              ...wpsCur,
              'WpsEnable': _encodeBoolLike(wpsCur['WpsEnable'], config.wpsEnabled),
            },
            contentType: 'application/json',
          );
        }

        // 2) Helper to mutate band maps inside Settings / Items preserving types
        void mutateEntry(Map<String, dynamic> im, int idx, {required bool is5, required bool isGuest}) {
          if (im.containsKey('SSID')) {
            im['SSID'] = isGuest ? config.guestSsid : (is5 ? config.ssid5 : config.ssid24);
          } else if (im.containsKey('Ssid')) {
            im['Ssid'] = isGuest ? config.guestSsid : (is5 ? config.ssid5 : config.ssid24);
          }
          for (final pk in ['Password', 'PreSharedKey', 'WpaPsk', 'Key']) {
            if (im.containsKey(pk)) {
              im[pk] = isGuest ? config.guestPassword : (is5 ? config.password5 : config.password24);
            }
          }
          for (final hk in ['HideSSID', 'Hidden']) {
            if (im.containsKey(hk) && !isGuest) {
              im[hk] = _encodeBoolLike(im[hk], is5 ? config.hidden5 : config.hidden24);
            }
          }
          for (final ek in ['Enable', 'Enabled', 'WifiEnable']) {
            if (im.containsKey(ek)) {
              im[ek] = _encodeBoolLike(im[ek], isGuest ? config.guestEnabled : (is5 ? config.enabled5 : config.enabled24));
            }
          }
          if (im.containsKey('Channel') && !isGuest) {
            im['Channel'] = is5 ? config.channel5 : config.channel24;
          }
          if (im.containsKey('MaxAssocNum') && !isGuest) {
            im['MaxAssocNum'] = config.maxClients;
          }
          if (im.containsKey('AuthMode') && !isGuest) {
            im['AuthMode'] = config.securityMode;
          }
          if (im.containsKey('editIndex')) im['editIndex'] = idx;
          if (im.containsKey('OperateType')) im['OperateType'] = 'update';
        }

        bool anyOk = false;
        String lastErr = '';

        for (final entry in [
          (endpoints['wifi_config'], 'Settings'),
          (endpoints['wifi_security'], 'Items'),
          (endpoints['wifi_para'], 'Items'),
        ]) {
          final cur = await _softGetMap(entry.$1);
          if (cur.isEmpty) continue;
          final payload = Map<String, dynamic>.from(cur);
          final rawTarget = payload[entry.$2];
          if (rawTarget is List) {
            final mutated = <dynamic>[];
            for (var i = 0; i < rawTarget.length; i++) {
              final e = rawTarget[i];
              if (e is Map) {
                final im = e.map((k, v) => MapEntry(k.toString(), v));
                final band = (im['Band'] ?? im['Frequency'] ?? im['Radio'] ?? '').toString().toUpperCase();
                final isGuest = _boolVal(im, ['IsGuest', 'Guest']);
                final is5 = !isGuest && (band.contains('5') || (i == 1 && !band.contains('2')));
                mutateEntry(im, i, is5: is5, isGuest: isGuest);
                mutated.add(im);
              } else {
                mutated.add(e);
              }
            }
            payload[entry.$2] = mutated;
          } else if (rawTarget is Map) {
            final im = rawTarget.map((k, v) => MapEntry(k.toString(), v));
            mutateEntry(im, 0, is5: false, isGuest: false);
            payload[entry.$2] = im;
          } else {
            mutateEntry(payload, 0, is5: false, isGuest: false);
          }

          final res = await _request(
            'POST',
            entry.$1,
            data: payload,
            contentType: 'application/json',
          );
          if (_isApiSuccess(res)) {
            anyOk = true;
          } else {
            lastErr = _extractApiError(res);
          }
        }

        return anyOk
            ? DriverActionResult.ok(
                'تم حفظ إعدادات الواي فاي وتطبيقها على الراوتر',
                'Wi-Fi settings saved and applied to router',
              )
            : DriverActionResult.fail(
                'لم يقبل الراوتر تحديث الواي فاي: $lastErr',
                'Router rejected Wi-Fi update: $lastErr',
              );
      }

      final res = await _request(
        'POST',
        endpoints['wifi_config'],
        data: FormData.fromMap({
          'ssid_24g': config.ssid24,
          'psk_24g': config.password24,
          'hide_ssid_24g': config.hidden24 ? '1' : '0',
          'wps_enable': config.wpsEnabled ? '1' : '0',
        }),
      );
      return _isApiSuccess(res)
          ? DriverActionResult.ok('تم حفظ إعدادات الواي فاي', 'Wi-Fi settings saved')
          : DriverActionResult.fail(_extractApiError(res), _extractApiError(res));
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
        data: _protocol == _GpProtocol.webV1
            ? {'MobileData': enabled ? 1 : 0, 'DataEnable': enabled ? 'Enable' : 'Disable'}
            : FormData.fromMap({'mobile_data': enabled ? '1' : '0'}),
        contentType: _protocol == _GpProtocol.webV1 ? 'application/json' : null,
      );
      return _isApiSuccess(res)
          ? DriverActionResult.ok(
              enabled ? 'تم تشغيل بيانات الشريحة' : 'تم إيقاف بيانات الشريحة',
              enabled ? 'Mobile data enabled' : 'Mobile data disabled',
            )
          : DriverActionResult.fail(
              'فشل التعديل: ${_extractApiError(res)}',
              'Update failed: ${_extractApiError(res)}',
            );
    } catch (e) {
      return DriverActionResult.fail('خطأ: $e', 'Error: $e');
    }
  }

  @override
  Future<DriverActionResult> setNetworkMode(String mode) async {
    try {
      String targetMode = mode == '4G_ONLY'
          ? 'LTE Only'
          : (mode == '3G_ONLY' ? 'WCDMA Only' : 'Auto');

      if (_protocol == _GpProtocol.webV1) {
        final prefs = await _softGetMap(endpoints['preferred_modes']);
        final items = prefs['Items'];
        if (items is List) {
          for (final item in items) {
            final s = item is Map
                ? (item['Name'] ?? item['Value'] ?? item['Mode'] ?? '').toString()
                : item.toString();
            final u = s.toUpperCase();
            if (mode == '4G_ONLY' && (u.contains('LTE ONLY') || u.contains('4G ONLY'))) {
              targetMode = s;
              break;
            }
            if (mode == '3G_ONLY' && (u.contains('WCDMA ONLY') || u.contains('3G ONLY'))) {
              targetMode = s;
              break;
            }
            if (mode == 'AUTO' && u.contains('AUTO')) {
              targetMode = s;
              break;
            }
          }
        }
      }

      final res = await _request(
        'POST',
        endpoints['network_mode'],
        data: _protocol == _GpProtocol.webV1
            ? {'PreferredMode': targetMode, 'NetworkSearchMode': 'Auto'}
            : FormData.fromMap({'network_mode': mode}),
        contentType: _protocol == _GpProtocol.webV1 ? 'application/json' : null,
      );
      return _isApiSuccess(res)
          ? DriverActionResult.ok('تم تحديث وضع الشبكة إلى $targetMode', 'Network mode set to $targetMode')
          : DriverActionResult.fail(
              'فشل تغيير وضع الشبكة: ${_extractApiError(res)}',
              'Failed to change network mode: ${_extractApiError(res)}',
            );
    } catch (e) {
      return DriverActionResult.fail('خطأ: $e', 'Error: $e');
    }
  }

  @override
  Future<DriverActionResult> setLteBandLock(List<String> bands) async {
    if (profile.enableTelnet && _telnetAvailable) {
      final cmd = TelnetRouterHelper.buildBandLockCommand(bands);
      final res = await TelnetRouterHelper.executeCommand(
        host: _extractCleanHost(profile.host),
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
      Object data;
      if (_protocol == _GpProtocol.webV1) {
        final cur = await _softGetMap(endpoints['band_lock']);
        if (cur.isEmpty) {
          data = {'Bands': bands, 'Enable': bands.isEmpty ? 0 : 1};
        } else {
          final payload = Map<String, dynamic>.from(cur);
          final enabled = bands.isNotEmpty;
          var touchedBandKey = false;
          for (final key in ['BandList', 'Bands', 'LteBand', 'DiscreteBandList']) {
            if (payload.containsKey(key)) {
              touchedBandKey = true;
              final orig = payload[key];
              if (orig is List) {
                payload[key] = bands;
              } else if (orig is String) {
                payload[key] = bands.join(',');
              } else {
                payload[key] = bands;
              }
            }
          }
          if (!touchedBandKey) {
            payload['Bands'] = bands;
          }
          if (payload.containsKey('Enable')) {
            payload['Enable'] = _encodeBoolLike(payload['Enable'], enabled);
          } else if (payload.containsKey('Status')) {
            payload['Status'] = _encodeBoolLike(payload['Status'], enabled);
          } else {
            payload['Enable'] = enabled ? 1 : 0;
          }
          data = payload;
        }
      } else {
        data = FormData.fromMap({'bands': bands.join(',')});
      }
      final res = await _request(
        'POST',
        endpoints['band_lock'],
        data: data,
        contentType: _protocol == _GpProtocol.webV1 ? 'application/json' : null,
        receiveTimeout: const Duration(seconds: 15),
      );
      if (_isApiSuccess(res)) {
        if (_protocol == _GpProtocol.webV1) {
          final after = await _softGetMap(endpoints['band_lock']);
          if (after.isNotEmpty) {
            final expectedEnabled = bands.isNotEmpty;
            if (after.containsKey('Enable') &&
                _boolVal(after, ['Enable']) != expectedEnabled) {
              return DriverActionResult.fail(
                'قبل الراوتر الطلب لكنه أعاد حالة تثبيت الترددات السابقة — هذا السوفتوير قد لا يدعم تثبيت الترددات عبر HTTP.',
                'Router accepted the request but reverted the LTE band lock state — this firmware may not allow band locking via HTTP.',
              );
            }
            if (after.containsKey('Status') &&
                _boolVal(after, ['Status']) != expectedEnabled) {
              return DriverActionResult.fail(
                'قبل الراوتر الطلب لكنه أعاد حالة تثبيت الترددات السابقة — هذا السوفتوير قد لا يدعم تثبيت الترددات عبر HTTP.',
                'Router accepted the request but reverted the LTE band lock state — this firmware may not allow band locking via HTTP.',
              );
            }
          }
        }
        return DriverActionResult.ok(
          bands.isEmpty
              ? 'تم إعادة الترددات للوضع التلقائي'
              : 'تم تطبيق تثبيت الترددات (${bands.join(', ')})',
          bands.isEmpty
              ? 'LTE bands reset to Auto'
              : 'LTE band lock updated (${bands.join(', ')})',
        );
      }
      return DriverActionResult.fail(
        'السوفتوير لم يقبل تثبيت الترددات عبر HTTP (${_extractApiError(res)}). يتطلب هذا الإصدار تفعيل Telnet إن كان متاحاً.',
        'This firmware rejected HTTP LTE band lock (${_extractApiError(res)}). Telnet may be required if supported.',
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
      final cur = await _softGetMap(endpoints['apn_config']);
      Object data;
      if (_protocol == _GpProtocol.webV1) {
        if (cur['Items'] is List && (cur['Items'] as List).isNotEmpty) {
          final items = List<dynamic>.from(cur['Items'] as List);
          if (items[0] is Map) {
            final first = (items[0] as Map).map((k, v) => MapEntry(k.toString(), v));
            first['ApnName'] = apnName;
            first['Username'] = username;
            first['IpType'] = protocol;
            first['editIndex'] = 0;
            first['OperateType'] = 'update';
            items[0] = first;
          }
          data = {...cur, 'Items': items};
        } else {
          data = {'ApnName': apnName, 'Username': username, 'IpType': protocol};
        }
      } else {
        data = FormData.fromMap({
          'apn': apnName,
          'apn_user': username,
          'apn_proto': protocol,
        });
      }

      final res = await _request(
        'POST',
        endpoints['apn_config'],
        data: data,
        contentType: _protocol == _GpProtocol.webV1 ? 'application/json' : null,
      );
      return _isApiSuccess(res)
          ? DriverActionResult.ok('تم تحديث إعدادات APN بنجاح', 'APN updated successfully')
          : DriverActionResult.fail(_extractApiError(res), _extractApiError(res));
    } catch (e) {
      return DriverActionResult.fail('خطأ: $e', 'Error: $e');
    }
  }

  @override
  Future<List<SmsMessage>> fetchSmsInbox() async {
    final messages = <SmsMessage>[];
    try {
      final info = await _softGetMap(endpoints['sms_info']);
      final total = _intVal(info, ['TotalMsgNum'], fallback: 10).clamp(0, 30);
      final pages = total == 0 ? 1 : ((total + 9) ~/ 10).clamp(1, 3);

      for (var p = 0; p < pages; p++) {
        final startPos = p * 10;
        final m = await _softGetMap('/web/v1/sms/inbox?StartPos=$startPos&ReadNum=10');
        final raw = (m['ItemList'] ?? m['Items'] ?? m['messages'] ?? []) as List<dynamic>;
        if (raw.isEmpty) break;
        for (final item in raw.whereType<Map>()) {
          final map = item.map((k, v) => MapEntry(k.toString(), v));
          messages.add(
            SmsMessage(
              id: _strVal(map, ['Index', 'Id', 'id', 'index'],
                  fallback: '${DateTime.now().millisecondsSinceEpoch}_$startPos'),
              sender: _strVal(map, ['PhoneNumber', 'Sender', 'sender', 'number', 'from'],
                  fallback: 'Vodafone'),
              body: _strVal(map, ['Content', 'Message', 'content', 'body', 'text']),
              timestamp: DateTime.tryParse(
                    _strVal(map, ['Time', 'ReceiveTime', 'Date', 'date', 'timestamp']),
                  ) ??
                  DateTime.now(),
              isUnread: _strVal(map, ['ReadState', 'Status', 'unread', 'status']) == '0' ||
                  _strVal(map, ['unread', 'status']).toLowerCase() == 'unread',
            ),
          );
        }
        if (raw.length < 10) break;
      }
    } catch (_) {}
    return messages;
  }

  @override
  Future<DriverActionResult> deleteSms(String id) async {
    try {
      final res = await _request(
        'POST',
        _protocol == _GpProtocol.webV1 ? '/web/v1/sms/delete' : endpoints['sms_action'],
        data: _protocol == _GpProtocol.webV1
            ? {'IndexList': [id]}
            : FormData.fromMap({'action': 'delete', 'id': id}),
        contentType: _protocol == _GpProtocol.webV1 ? 'application/json' : null,
      );
      return _isApiSuccess(res)
          ? DriverActionResult.ok('تم حذف الرسالة', 'SMS deleted')
          : DriverActionResult.fail(_extractApiError(res), _extractApiError(res));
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
        data: _protocol == _GpProtocol.webV1
            ? {'PhoneNumber': to, 'Content': body}
            : FormData.fromMap({'action': 'send', 'number': to, 'content': body}),
        contentType: _protocol == _GpProtocol.webV1 ? 'application/json' : null,
      );
      return _isApiSuccess(res)
          ? DriverActionResult.ok('تم إرسال الرسالة من الشريحة', 'SMS sent via router SIM')
          : DriverActionResult.fail(_extractApiError(res), _extractApiError(res));
    } catch (e) {
      return DriverActionResult.fail('خطأ: $e', 'Error: $e');
    }
  }

  @override
  Future<DriverActionResult> updateDns(String primary, String secondary) async {
    try {
      final current = _protocol == _GpProtocol.webV1
          ? await _softGetMap(endpoints['dns_config'])
          : <String, dynamic>{};
      final data = _protocol == _GpProtocol.webV1
          ? {
              ...current,
              'DnsMode': 'Manual',
              'PrimaryDns': primary,
              'SecondaryDns': secondary,
            }
          : FormData.fromMap({
              'dns_mode': 'manual',
              'dns1': primary,
              'dns2': secondary,
            });
      final res = await _request(
        'POST',
        endpoints['dns_config'],
        data: data,
        contentType: _protocol == _GpProtocol.webV1 ? 'application/json' : null,
      );
      return _isApiSuccess(res)
          ? DriverActionResult.ok(
              'تم تحديث DNS إلى $primary / $secondary',
              'DNS updated to $primary / $secondary',
            )
          : DriverActionResult.fail(
              'تعذر تحديث DNS: ${_extractApiError(res)}',
              'Failed to update DNS: ${_extractApiError(res)}',
            );
    } catch (e) {
      return DriverActionResult.fail('خطأ: $e', 'Error: $e');
    }
  }

  @override
  Future<List<StaticDhcpLease>> fetchStaticDhcpLeases() async {
    try {
      final m = await _softGetMap(endpoints['dhcp_static']);
      final raw = (m['StaticLeases'] ?? m['leases'] ?? m['items'] ?? []) as List<dynamic>;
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
        data: _protocol == _GpProtocol.webV1
            ? {'action': 'add', ...lease.toJson()}
            : FormData.fromMap({'action': 'add', ...lease.toJson()}),
        contentType: _protocol == _GpProtocol.webV1 ? 'application/json' : null,
      );
      return _isApiSuccess(res)
          ? DriverActionResult.ok('تم تثبيت الـ IP للجهاز', 'Static DHCP lease saved')
          : DriverActionResult.fail(_extractApiError(res), _extractApiError(res));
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
        data: _protocol == _GpProtocol.webV1
            ? {'action': 'delete', 'mac': mac}
            : FormData.fromMap({'action': 'delete', 'mac': mac}),
        contentType: _protocol == _GpProtocol.webV1 ? 'application/json' : null,
      );
      return _isApiSuccess(res)
          ? DriverActionResult.ok('تم حذف حجز الـ IP', 'Static lease deleted')
          : DriverActionResult.fail(_extractApiError(res), _extractApiError(res));
    } catch (e) {
      return DriverActionResult.fail('خطأ: $e', 'Error: $e');
    }
  }

  @override
  Future<List<PortForwardRule>> fetchPortForwardRules() async {
    try {
      final m = await _softGetMap(endpoints['port_forward']);
      final raw = (m['PortForwardings'] ?? m['Items'] ?? m['rules'] ?? []) as List<dynamic>;
      return raw.whereType<Map>().map((e) {
        final r = e.map((k, v) => MapEntry(k.toString(), v));
        return PortForwardRule(
          id: _strVal(r, ['id', 'Id', 'Name'], fallback: DateTime.now().millisecondsSinceEpoch.toString()),
          name: _strVal(r, ['name', 'Name', 'Description'], fallback: 'Rule'),
          internalIp: _strVal(r, ['internalIp', 'InternalIp', 'LocalIp'], fallback: '192.168.0.100'),
          externalPort: _intVal(r, ['externalPort', 'ExternalPort', 'ExtPort'], fallback: 80),
          internalPort: _intVal(r, ['internalPort', 'InternalPort', 'LocalPort'], fallback: 80),
          protocol: _strVal(r, ['protocol', 'Protocol'], fallback: 'TCP/UDP'),
          enabled: _boolVal(r, ['enabled', 'Enable', 'Status'], fallback: true),
        );
      }).toList();
    } catch (_) {
      return [];
    }
  }

  @override
  Future<DriverActionResult> savePortForwardRule(PortForwardRule rule) async {
    try {
      final current = _protocol == _GpProtocol.webV1
          ? await _softGetMap(endpoints['port_forward'])
          : <String, dynamic>{};
      final existing = List<dynamic>.from((current['PortForwardings'] as List?) ?? []);
      existing.add(rule.toJson());
      final res = await _request(
        'POST',
        endpoints['port_forward'],
        data: _protocol == _GpProtocol.webV1
            ? {...current, 'PortForwardings': existing}
            : FormData.fromMap({'action': 'add', ...rule.toJson()}),
        contentType: _protocol == _GpProtocol.webV1 ? 'application/json' : null,
      );
      return _isApiSuccess(res)
          ? DriverActionResult.ok('تمت إضافة قاعدة فتح المنفذ', 'Port forwarding rule added')
          : DriverActionResult.fail(_extractApiError(res), _extractApiError(res));
    } catch (e) {
      return DriverActionResult.fail('خطأ: $e', 'Error: $e');
    }
  }

  @override
  Future<DriverActionResult> deletePortForwardRule(String id) async {
    try {
      final current = _protocol == _GpProtocol.webV1
          ? await _softGetMap(endpoints['port_forward'])
          : <String, dynamic>{};
      final existing = List<dynamic>.from((current['PortForwardings'] as List?) ?? []);
      existing.removeWhere(
        (e) => e is Map && (e['id']?.toString() == id || e['Name']?.toString() == id),
      );
      final res = await _request(
        'POST',
        endpoints['port_forward'],
        data: _protocol == _GpProtocol.webV1
            ? {...current, 'PortForwardings': existing}
            : FormData.fromMap({'action': 'delete', 'id': id}),
        contentType: _protocol == _GpProtocol.webV1 ? 'application/json' : null,
      );
      return _isApiSuccess(res)
          ? DriverActionResult.ok('تم حذف القاعدة', 'Rule deleted')
          : DriverActionResult.fail(_extractApiError(res), _extractApiError(res));
    } catch (e) {
      return DriverActionResult.fail('خطأ: $e', 'Error: $e');
    }
  }

  @override
  Future<DriverActionResult> setUpnpEnabled(bool enabled) async {
    try {
      final current = _protocol == _GpProtocol.webV1
          ? await _softGetMap(endpoints['upnp'])
          : <String, dynamic>{};
      final res = await _request(
        'POST',
        endpoints['upnp'],
        data: _protocol == _GpProtocol.webV1
            ? {
                ...current,
                'UPnPServiceEnable': _encodeBoolLike(current['UPnPServiceEnable'], enabled),
              }
            : FormData.fromMap({'enable': enabled ? '1' : '0'}),
        contentType: _protocol == _GpProtocol.webV1 ? 'application/json' : null,
      );
      return _isApiSuccess(res)
          ? DriverActionResult.ok(
              enabled ? 'تم تفعيل UPnP' : 'تم تعطيل UPnP',
              enabled ? 'UPnP enabled' : 'UPnP disabled',
            )
          : DriverActionResult.fail(_extractApiError(res), _extractApiError(res));
    } catch (e) {
      return DriverActionResult.fail('خطأ: $e', 'Error: $e');
    }
  }

  @override
  Future<bool?> fetchRouterLedEnabled() async {
    final m = await _softGetMap(endpoints['led_status']);
    if (!m.containsKey('LedEnable')) return null;
    return _boolVal(m, ['LedEnable']);
  }

  @override
  Future<DriverActionResult> setRouterLedEnabled(bool enabled) async {
    try {
      final current = await _softGetMap(endpoints['led_status']);
      final res = await _request(
        'POST',
        endpoints['led_status'],
        data: {
          ...current,
          'LedEnable': _encodeBoolLike(current['LedEnable'], enabled),
        },
        contentType: 'application/json',
      );
      return _isApiSuccess(res)
          ? DriverActionResult.ok(
              enabled ? 'تم تشغيل لمبات الراوتر' : 'تم إطفاء لمبات الراوتر',
              enabled ? 'Router LEDs turned on' : 'Router LEDs turned off',
            )
          : DriverActionResult.fail(_extractApiError(res), _extractApiError(res));
    } catch (e) {
      return DriverActionResult.fail('خطأ: $e', 'Error: $e');
    }
  }

  @override
  Future<DriverActionResult> clearTrafficStats() async {
    try {
      var res = await _request('DELETE', endpoints['clear_traffic']);
      if (!_isApiSuccess(res)) {
        res = await _request(
          'POST',
          endpoints['clear_traffic'],
          data: const <String, dynamic>{},
          contentType: 'application/json',
        );
      }
      if (_isApiSuccess(res)) {
        _prevCurRxBytes = 0;
        _prevCurTxBytes = 0;
        return DriverActionResult.ok(
          'تم تصفير عداد استهلاك الراوتر بنجاح',
          'Router traffic counters cleared',
        );
      }
      return DriverActionResult.fail(_extractApiError(res), _extractApiError(res));
    } catch (e) {
      return DriverActionResult.fail('خطأ: $e', 'Error: $e');
    }
  }

  @override
  Future<DriverActionResult> syncRouterQuotaPlan({
    required double totalGb,
    required int clearDay,
  }) async {
    try {
      final current = await _softGetMap(endpoints['traffic_plan']);
      if (current.isEmpty) {
        return DriverActionResult.ok('تم الحفظ محلياً', 'Saved locally');
      }
      final res = await _request(
        'POST',
        endpoints['traffic_plan'],
        data: {
          ...current,
          'DataManagement': _encodeBoolLike(current['DataManagement'], true),
          'ClearDate': clearDay.clamp(1, 31),
          'DataPlan': totalGb.round(),
          'DataPlanUnit': current['DataPlanUnit'] ?? 'GB',
        },
        contentType: 'application/json',
      );
      return _isApiSuccess(res)
          ? DriverActionResult.ok('تمت مزامنة الباقة مع الراوتر', 'Quota synced with router')
          : DriverActionResult.fail(_extractApiError(res), _extractApiError(res));
    } catch (e) {
      return DriverActionResult.fail('خطأ: $e', 'Error: $e');
    }
  }

  @override
  Future<DriverActionResult> syncScheduledReboot({required bool enabled}) async {
    try {
      final current = await _softGetMap(endpoints['scheduled_reboot']);
      if (current.isEmpty) {
        return DriverActionResult.ok('تم الحفظ محلياً', 'Saved locally');
      }
      final res = await _request(
        'POST',
        endpoints['scheduled_reboot'],
        data: {
          ...current,
          'Status': _encodeBoolLike(current['Status'], enabled),
        },
        contentType: 'application/json',
      );
      return _isApiSuccess(res)
          ? DriverActionResult.ok('تم تحديث جدولة إعادة التشغيل بالراوتر', 'Scheduled reboot synced')
          : DriverActionResult.fail(_extractApiError(res), _extractApiError(res));
    } catch (e) {
      return DriverActionResult.fail('خطأ: $e', 'Error: $e');
    }
  }

  @override
  bool get isTelnetBridgeActive => _profile.enableTelnet && _telnetAvailable;

  @override
  Future<bool?> fetchRouterTelnetEnabled() async {
    final m = await _softGetMap(endpoints['device_mgmt']);
    if (!m.containsKey('TelnetServiceEnable')) return null;
    return _boolVal(m, ['TelnetServiceEnable']);
  }

  @override
  Future<DriverActionResult> setRouterTelnetEnabled(bool enabled) async {
    try {
      final current = await _softGetMap(endpoints['device_mgmt']);
      final payload = current.isEmpty
          ? <String, dynamic>{'TelnetServiceEnable': enabled ? 'Enable' : 'Disable'}
          : <String, dynamic>{
              ...current,
              // Strictly LAN-only: never alter any *FromWANEnable key to enabled
              'TelnetServiceEnable': _encodeBoolLike(
                current['TelnetServiceEnable'] ?? 'Disable',
                enabled,
              ),
            };
      final res = await _request(
        'POST',
        endpoints['device_mgmt'],
        data: payload,
        contentType: 'application/json',
        receiveTimeout: const Duration(seconds: 18),
      );
      if (!_isApiSuccess(res)) {
        final err = _extractApiError(res);
        return DriverActionResult.fail(
          'رفض سوفتوير فودافون تعديل TelnetServiceEnable بحساب المستخدم الحالي ($err).',
          'Vodafone firmware rejected modifying TelnetServiceEnable under the current account role ($err).',
        );
      }

      if (!enabled) {
        _telnetAvailable = false;
        _profile = _profile.copyWith(enableTelnet: false);
        await _detectRuntimeCapabilities();
        return DriverActionResult.ok(
          'تم إيقاف خدمة Telnet في الراوتر',
          'Router Telnet service disabled',
        );
      }

      await Future<void>.delayed(const Duration(milliseconds: 1500));
      final verify = await _softGetMap(endpoints['device_mgmt']);
      if (verify.containsKey('TelnetServiceEnable') &&
          !_boolVal(verify, ['TelnetServiceEnable'])) {
        _telnetAvailable = false;
        _profile = _profile.copyWith(enableTelnet: false);
        await _detectRuntimeCapabilities();
        return DriverActionResult.fail(
          'أعاد سوفتوير فودافون مصر قيمة TelnetServiceEnable إلى Disable بعد الحفظ مباشرةً — هذا الإصدار يمنع تفعيل Telnet برمجياً.',
          'Vodafone Egypt firmware reverted TelnetServiceEnable back to Disable immediately after saving — this firmware blocks enabling Telnet.',
        );
      }

      final host = _extractCleanHost(_profile.host);
      final candidatePorts = <int>{
        _profile.telnetPort,
        23,
        2323,
        8023,
      }.toList();
      int? openedPort;
      for (final p in candidatePorts) {
        final ok = await TelnetRouterHelper.isPortReachable(host, p);
        if (ok) {
          openedPort = p;
          break;
        }
      }

      if (openedPort != null) {
        _profile = _profile.copyWith(enableTelnet: true, telnetPort: openedPort);
        _telnetAvailable = true;
        await _detectRuntimeCapabilities();
        return DriverActionResult.ok(
          'تم تفعيل TelnetServiceEnable فعلياً والمنفذ $openedPort مفتوح الآن على الشبكة المحلية (LAN). افتح "إعداد وفحص اتصال جسر Telnet" لتأكيد بيانات الدخول.',
          'TelnetServiceEnable persisted and port $openedPort is open on LAN. Open "Configure & Test Telnet Bridge" to verify credentials.',
        );
      }

      _telnetAvailable = false;
      await _detectRuntimeCapabilities();
      return DriverActionResult.fail(
        'حفظ الراوتر إعداد TelnetServiceEnable=Enable، لكن المنافذ (23 / 2323 / 8023) ما زالت مغلقة على LAN. سوفتوير فودافون مصر غالباً لا يشغّل خدمة telnetd (أو يحتاج إعادة تشغيل كاملة).',
        'Router saved TelnetServiceEnable=Enable, but LAN ports (23 / 2323 / 8023) remain closed. Vodafone Egypt firmware likely disables or strips telnetd (or requires a full reboot).',
      );
    } catch (e) {
      return DriverActionResult.fail('خطأ أثناء تعديل Telnet: $e', 'Error updating Telnet: $e');
    }
  }

  @override
  Future<bool?> fetchRouterSshEnabled() async {
    final m = await _softGetMap(endpoints['device_mgmt']);
    if (!m.containsKey('SSHServiceEnable')) return null;
    return _boolVal(m, ['SSHServiceEnable']);
  }

  @override
  Future<DriverActionResult> setRouterSshEnabled(bool enabled) async {
    try {
      final current = await _softGetMap(endpoints['device_mgmt']);
      final payload = current.isEmpty
          ? <String, dynamic>{
              'SSHServiceEnable': enabled ? 'Enable' : 'Disable',
              'SSHFromWANEnable': 'Disable',
            }
          : <String, dynamic>{
              ...current,
              // Strictly LAN-only: force SSHFromWANEnable disabled
              'SSHServiceEnable': _encodeBoolLike(
                current['SSHServiceEnable'] ?? 'Disable',
                enabled,
              ),
              if (current.containsKey('SSHFromWANEnable'))
                'SSHFromWANEnable': _encodeBoolLike(
                  current['SSHFromWANEnable'],
                  false,
                ),
            };
      final res = await _request(
        'POST',
        endpoints['device_mgmt'],
        data: payload,
        contentType: 'application/json',
        receiveTimeout: const Duration(seconds: 18),
      );
      if (!_isApiSuccess(res)) {
        final err = _extractApiError(res);
        return DriverActionResult.fail(
          'رفض سوفتوير فودافون تعديل SSHServiceEnable ($err).',
          'Vodafone firmware rejected modifying SSHServiceEnable ($err).',
        );
      }

      if (!enabled) {
        return DriverActionResult.ok(
          'تم إيقاف خدمة SSH في الراوتر',
          'Router SSH service disabled',
        );
      }

      await Future<void>.delayed(const Duration(milliseconds: 1500));
      final verify = await _softGetMap(endpoints['device_mgmt']);
      if (verify.containsKey('SSHServiceEnable') &&
          !_boolVal(verify, ['SSHServiceEnable'])) {
        return DriverActionResult.fail(
          'أعاد سوفتوير فودافون مصر قيمة SSHServiceEnable إلى Disable بعد الحفظ.',
          'Vodafone Egypt firmware reverted SSHServiceEnable back to Disable after saving.',
        );
      }

      final host = _extractCleanHost(_profile.host);
      final open22 = await TelnetRouterHelper.isPortReachable(host, 22);
      if (open22) {
        return DriverActionResult.ok(
          'تم تفعيل SSH محلياً فعلياً والمنفذ 22 مفتوح الآن على LAN!',
          'LAN SSH persisted and port 22 is open on LAN!',
        );
      }
      return DriverActionResult.fail(
        'حفظ الراوتر SSHServiceEnable=Enable، لكن المنفذ 22 (SSH) ما زال مغلقاً على LAN. سوفتوير فودافون مصر غالباً لا يشغّل خدمة sshd/dropbear.',
        'Router saved SSHServiceEnable=Enable, but LAN port 22 remains closed. Vodafone Egypt firmware likely disables sshd/dropbear.',
      );
    } catch (e) {
      return DriverActionResult.fail('خطأ أثناء تعديل SSH: $e', 'Error updating SSH: $e');
    }
  }

  @override
  Future<DriverActionResult> activateTelnetBridge({
    required bool enabled,
    int port = 23,
    String username = 'root',
    String? password,
  }) async {
    final cleanUser = username.trim().isEmpty ? 'root' : username.trim();
    _profile = _profile.copyWith(
      enableTelnet: enabled,
      telnetPort: port,
      telnetUsername: cleanUser,
    );
    if (password != null && password.isNotEmpty) {
      _telnetPassword = password;
    }

    if (!enabled) {
      _telnetAvailable = false;
      await _detectRuntimeCapabilities();
      return DriverActionResult.ok(
        'تم إيقاف جسر Telnet في التطبيق',
        'Telnet bridge disabled in app',
      );
    }

    final host = _extractCleanHost(_profile.host);
    final reachable = await TelnetRouterHelper.isPortReachable(host, port);
    if (!reachable) {
      _telnetAvailable = false;
      await _detectRuntimeCapabilities();
      return DriverActionResult.fail(
        'منفذ Telnet ($port) مغلق حالياً على الراوتر. شغّل مفتاح "خدمة Telnet المخفية في الراوتر" أعلاه أولاً.',
        'Telnet port ($port) is currently closed on the router. Turn on "Hidden Router Telnet Service" above first.',
      );
    }

    final cmdRes = await TelnetRouterHelper.executeCommand(
      host: host,
      port: port,
      username: _profile.telnetUsername,
      password: _telnetPassword ?? _lastPassword ?? '',
      command: 'echo RP_OK',
    );
    await _detectRuntimeCapabilities();

    if (cmdRes.success) {
      return DriverActionResult.ok(
        'تم اتصال جسر Telnet بنجاح ($host:$port)! تثبيت الترددات وتحديد السرعة مفعّلان الآن.',
        'Telnet bridge connected ($host:$port)! Band Lock & QoS speed limit are now active.',
      );
    }
    return DriverActionResult.fail(
      'المنفذ $port مفتوح على الراوتر، لكن اسم المستخدم (${_profile.telnetUsername}) أو كلمة مرور Telnet غير صحيحة. جرّب root أو Vodafone أو admin.',
      'Port $port is open on router, but Telnet username (${_profile.telnetUsername}) or password was rejected. Try root, Vodafone, or admin.',
    );
  }

  @override
  Future<DriverActionResult> rebootRouter() async {
    try {
      final res = await _request(
        'POST',
        endpoints['reboot'],
        data: _protocol == _GpProtocol.webV1
            ? const <String, dynamic>{}
            : FormData.fromMap({'action': 'reboot'}),
        contentType: _protocol == _GpProtocol.webV1 ? 'application/json' : null,
      );
      return _isApiSuccess(res)
          ? DriverActionResult.ok(
              'جاري إعادة تشغيل الراوتر (يستغرق 45-90 ثانية)...',
              'Router is rebooting (takes 45-90 seconds)...',
            )
          : DriverActionResult.fail(
              'تعذر إرسال أمر إعادة التشغيل: ${_extractApiError(res)}',
              'Reboot request failed: ${_extractApiError(res)}',
            );
    } catch (e) {
      return DriverActionResult.fail('خطأ: $e', 'Error: $e');
    }
  }

  @override
  Future<List<EndpointLogEntry>> probeRouterEndpoints() async {
    await _discoverTransportBaseUrl();
    final results = <EndpointLogEntry>[];
    for (final path in GreenpacketD2Endpoints.commonProbePaths) {
      final sw = Stopwatch()..start();
      final fullUrl = '$_activeBaseUrl$path';
      try {
        final res = await _dio.get<dynamic>(
          fullUrl,
          options: Options(
            headers: _authHeaders(),
            followRedirects: false,
            receiveTimeout: const Duration(seconds: 3),
            sendTimeout: const Duration(seconds: 3),
            validateStatus: (s) => s != null && s < 600,
          ),
        );
        sw.stop();
        final body = res.data?.toString() ?? '';
        final entry = EndpointLogEntry(
          timestamp: DateTime.now(),
          method: 'PROBE',
          path: fullUrl,
          statusCode: res.statusCode ?? 0,
          durationMs: sw.elapsedMilliseconds,
          success: _isApiSuccess(res),
          snippet: body.length > 180 ? '${body.substring(0, 180)}...' : body,
        );
        results.add(entry);
        _logs.insert(0, entry);
      } catch (e) {
        sw.stop();
        final entry = EndpointLogEntry(
          timestamp: DateTime.now(),
          method: 'PROBE',
          path: fullUrl,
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
