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
/// Supports:
/// - Transport auto-discovery (tries HTTPS with self-signed LAN cert first, falls back to HTTP)
/// - Greenpacket `/web/v1/...` JSON REST API with Bearer/Authorization token & force-login conflict handling
/// - OpenWrt `/ubus` JSON-RPC & `/cgi-bin/luci` fallback
/// - Custom/Legacy CGI endpoints via Endpoint Inspector overrides
class GreenpacketD2Driver implements RouterDriver {
  @override
  final RouterProfile profile;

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

  // Live throughput calculation from cumulative WAN counters
  int? _prevRxBytes;
  int? _prevTxBytes;
  DateTime? _prevSampleTime;

  // Cached active endpoints discovered during runtime
  String? _activeMacFilterPath;
  String? _activeWifiConfigPath;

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
    Dio? dio,
  })  : _endpointOverrides = endpointOverrides ?? const {},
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
          headers: {
            'Accept': 'application/json, text/plain, */*',
          },
        ),
      );
      configureLocalRouterDio(_dio, allowSelfSignedCert: true);
    }
  }

  static String _extractCleanHost(String raw) {
    var h = raw.trim();
    h = h.replaceFirst(RegExp(r'^https?://', caseSensitive: false), '');
    h = h.replaceAll(RegExp(r'/.*$'), '');
    return h.isEmpty ? '192.168.0.1' : h;
  }

  String get activeBaseUrl => _activeBaseUrl;

  /// Parses human-readable Greenpacket traffic strings like `'46.744GB'`, `'512.5 MB'`,
  /// `'800KB'`, `'1.2 TB'`, or raw byte integers/strings into exact integer bytes.
  static int parseTrafficBytes(dynamic raw) {
    if (raw == null) return 0;
    if (raw is int) return raw < 0 ? 0 : raw;
    if (raw is double) return raw < 0 ? 0 : raw.round();
    final str = raw.toString().trim();
    if (str.isEmpty || str == '-' || str == 'N/A') return 0;

    final match = RegExp(
      r'([0-9]+(?:[.,][0-9]+)?)\s*(TB|T|GB|G|MB|M|KB|K|B)?',
      caseSensitive: false,
    ).firstMatch(str);
    if (match == null) return 0;

    final numVal = double.tryParse(match.group(1)!.replaceAll(',', '')) ?? 0.0;
    if (numVal <= 0) return 0;
    final unit = (match.group(2) ?? 'B').toUpperCase();

    switch (unit) {
      case 'TB':
      case 'T':
        return (numVal * 1024 * 1024 * 1024 * 1024).round();
      case 'GB':
      case 'G':
        return (numVal * 1024 * 1024 * 1024).round();
      case 'MB':
      case 'M':
        return (numVal * 1024 * 1024).round();
      case 'KB':
      case 'K':
        return (numVal * 1024).round();
      default:
        return numVal.round();
    }
  }

  /// Parses Greenpacket uptime strings like `'4days 19hours 6mins'`, `'02:15:30'`,
  /// or integer seconds into a [Duration].
  static Duration parseUptimeDuration(dynamic raw) {
    if (raw == null) return Duration.zero;
    if (raw is int) return Duration(seconds: raw < 0 ? 0 : raw);
    if (raw is num) return Duration(seconds: raw < 0 ? 0 : raw.round());
    final str = raw.toString().trim();
    if (str.isEmpty || str == '-' || str == 'N/A') return Duration.zero;

    // Pure integer seconds
    final pureSec = int.tryParse(str);
    if (pureSec != null) return Duration(seconds: pureSec < 0 ? 0 : pureSec);

    // Format: 4days 19hours 6mins 12secs (or short d/h/m/s)
    int days = 0, hours = 0, mins = 0, secs = 0;
    final dMatch = RegExp(r'(\d+)\s*(?:days?|d)\b', caseSensitive: false).firstMatch(str);
    final hMatch = RegExp(r'(\d+)\s*(?:hours?|hrs?|h)\b', caseSensitive: false).firstMatch(str);
    final mMatch = RegExp(r'(\d+)\s*(?:minutes?|mins?|m)\b', caseSensitive: false).firstMatch(str);
    final sMatch = RegExp(r'(\d+)\s*(?:seconds?|secs?|s)\b', caseSensitive: false).firstMatch(str);
    if (dMatch != null || hMatch != null || mMatch != null || sMatch != null) {
      days = int.tryParse(dMatch?.group(1) ?? '0') ?? 0;
      hours = int.tryParse(hMatch?.group(1) ?? '0') ?? 0;
      mins = int.tryParse(mMatch?.group(1) ?? '0') ?? 0;
      secs = int.tryParse(sMatch?.group(1) ?? '0') ?? 0;
      return Duration(days: days, hours: hours, minutes: mins, seconds: secs);
    }

    // Format: HH:MM:SS or DD:HH:MM:SS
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
    if (_logs.length > 120) {
      _logs.removeLast();
    }
  }

  void _setBaseUrl(String baseUrl) {
    _activeBaseUrl = baseUrl;
    if (!_customDioProvided) {
      _dio.options.baseUrl = baseUrl;
    }
  }

  Map<String, dynamic> _authHeaders({String? contentType}) => {
        'Accept': 'application/json, text/plain, */*',
        'Content-Type': ?contentType,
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
    final tokenHeader = res.headers.value('authorization') ??
        res.headers.value('x-csrf-token') ??
        res.headers.value('__requestverificationtoken');
    if (tokenHeader != null && tokenHeader.isNotEmpty) {
      if (res.headers.value('authorization') != null) {
        _authToken = tokenHeader;
      } else {
        _csrfToken = tokenHeader;
      }
    }
  }

  Future<String> _discoverTransportBaseUrl() async {
    if (_customDioProvided) return _activeBaseUrl;
    final cleanHost = _extractCleanHost(profile.host);
    final candidates = ['https://$cleanHost', 'http://$cleanHost'];

    for (final base in candidates) {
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

        // If HTTP redirects to HTTPS, immediately adopt HTTPS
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
          followRedirects: followRedirects,
          receiveTimeout: receiveTimeout,
          headers: _authHeaders(contentType: contentType),
        ),
      );
      sw.stop();
      _captureSessionHeaders(response);
      final bodyStr = response.data?.toString() ?? '';
      final ok = (response.statusCode ?? 0) >= 200 && (response.statusCode ?? 0) < 400;
      _recordLog(
        method: method,
        path: fullUrl,
        statusCode: response.statusCode,
        durationMs: sw.elapsedMilliseconds,
        success: ok,
        snippet: bodyStr,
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
      // Ignore raw HTML pages so they are never mistaken for data maps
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
        if (['1', 'true', 'enable', 'enabled', 'on', 'yes', 'connected'].contains(l)) {
          return true;
        }
        if (['0', 'false', 'disable', 'disabled', 'off', 'no', 'disconnected'].contains(l)) {
          return false;
        }
      }
    }
    return fallback;
  }

  bool _isConflictResponse(int? code, String msg) {
    if (code == 409 || code == 1002 || code == 1003) return true;
    return RegExp(
      r'already|another|session|occupied|online',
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
      // 1) Auto-discover HTTPS vs HTTP (always prefers HTTPS first for Greenpacket)
      await _discoverTransportBaseUrl();

      // 2) If user did NOT set a custom login override, try Greenpacket `/web/v1/` JSON API first
      final hasCustomLogin = _endpointOverrides.containsKey('login') &&
          _endpointOverrides['login']!.trim().isNotEmpty;

      if (!hasCustomLogin || endpoints['login'].contains('/web/v1/')) {
        final webV1Result = await _tryWebV1Login(
          username: username,
          password: password,
          forceLogin: forceLogin,
        );
        if (webV1Result != null) {
          if (webV1Result.success) {
            await _detectRuntimeCapabilities();
          }
          return webV1Result;
        }
      }

      // 3) Fallback: OpenWrt `/ubus` JSON-RPC (only when /web/v1/ returned 404/405/non-JSON)
      final ubusResult = await _tryUbusLogin(username: username, password: password);
      if (ubusResult != null) {
        if (ubusResult.success) {
          await _detectRuntimeCapabilities();
        }
        return ubusResult;
      }

      // 4) Fallback: OpenWrt LuCI `/cgi-bin/luci`
      final luciResult = await _tryLuciLogin(username: username, password: password);
      if (luciResult != null) {
        if (luciResult.success) {
          await _detectRuntimeCapabilities();
        }
        return luciResult;
      }

      // 5) Fallback: Custom / Legacy CGI endpoint (strict validation — never accept HTML 200!)
      final legacyResult = await _tryLegacyCgiLogin(
        username: username,
        password: password,
      );
      if (legacyResult.success) {
        await _detectRuntimeCapabilities();
      }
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

  /// Returns a [DriverActionResult] if the router responded with a valid Greenpacket `/web/v1/`
  /// JSON envelope (so wrong-password errors return immediately without trying other endpoints).
  /// Returns `null` only if the endpoint returned 404/405 or non-JSON (not a `/web/v1/` router).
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
      // If connection totally failed over HTTPS, caller handles fallback/error
      if (e.type == DioExceptionType.connectionError ||
          e.type == DioExceptionType.connectionTimeout) {
        rethrow;
      }
      return null;
    }

    // Handle redirect to HTTPS on POST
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
    if (decoded is! Map) {
      // Not a JSON `/web/v1/` endpoint (e.g., returned HTML page)
      return null;
    }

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

    // Active admin session conflict
    if (_isConflictResponse(code, msg)) {
      if (forceLogin) {
        // Retry dedicated force-login endpoint if firmware exposes it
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

    // Lockout Guard: valid Greenpacket JSON envelope returned a real auth error — stop immediately!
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

      // Strict check: NEVER treat plain 200 HTML login page or unauthenticated redirect as success
      if (explicitJsonOk || (hasNewCookie && (res.statusCode == 200 || res.statusCode == 302))) {
        _protocol = _GpProtocol.legacyCgi;
        _authenticated = true;
        return DriverActionResult.ok(
          'تم الاتصال بنجاح براوتر Vodafone D2-220G1',
          'Connected successfully to Vodafone D2-220G1',
        );
      }

      return DriverActionResult.fail(
        'لم يتطابق بروتوكول تسجيل الدخول لنسخة سوفتوير راوترك على $_activeBaseUrl. افتح "فحص مسارات الراوتر" أو "فتح صفحة الراوتر والتقاط الـ API" لمعرفة الرابط الدقيق وإرساله لنا.',
        'Could not match the login API on $_activeBaseUrl. Use "API Probe" or "Open Router Page & Capture API" to inspect your exact firmware endpoints.',
      );
    } on DioException catch (e) {
      return DriverActionResult.fail(
        'تعذر الاتصال بمسار الدخول على $_activeBaseUrl (${e.message ?? e.type.name}). استخدم فحص المسارات أو المتصفح المدمج.',
        'Failed to reach login endpoint on $_activeBaseUrl (${e.message ?? e.type.name}). Try API Probe or Embedded WebView.',
      );
    }
  }

  Future<Map<String, dynamic>> _softGetMap(String path) async {
    try {
      final res = await _request('GET', path, receiveTimeout: const Duration(seconds: 5));
      if (res.statusCode == 200) {
        return _parseMap(res.data);
      }
    } catch (_) {}
    return {};
  }

  Future<void> _detectRuntimeCapabilities() async {
    bool nativeQos = false;
    try {
      final q = await _request('GET', endpoints['qos_limit'], retryOnAuthFailure: false);
      final body = q.data?.toString().toLowerCase() ?? '';
      nativeQos = q.statusCode == 200 &&
          !body.contains('not found') &&
          !body.contains('<html') &&
          body.isNotEmpty;
    } catch (_) {}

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
      return res.statusCode == 200;
    } catch (_) {
      return false;
    }
  }

  @override
  Future<RouterStatus> fetchStatus() async {
    // Soft sequential fetches so embedded D2-220G1 web servers aren't choked
    final dev = await _softGetMap(endpoints['device_info']);
    final wan = await _softGetMap(endpoints['wan_info']);
    final internet = await _softGetMap(endpoints['internet_info']);
    final traffic = await _softGetMap(endpoints['wan_traffic']);
    final smsInfo = await _softGetMap(endpoints['sms_info']);

    final merged = <String, dynamic>{
      ...dev,
      ...wan,
      ...internet,
      ...traffic,
      ...smsInfo,
    };

    // Parse traffic strings like '46.744GB' accurately (never strip units!)
    int rxBytes = 0;
    int txBytes = 0;
    final totalTrafficRaw = traffic['TotalDataUsage'] ??
        traffic['MonthlyDataUsage'] ??
        traffic['CurrentVolume'] ??
        merged['total_bytes'];
    final hasSeparateRxTx = merged.containsKey('wan_rx_bytes') ||
        merged.containsKey('rx_bytes') ||
        merged.containsKey('DownBytes') ||
        merged.containsKey('RxBytes') ||
        merged.containsKey('TotalRx');
    if (hasSeparateRxTx) {
      rxBytes = parseTrafficBytes(
        merged['wan_rx_bytes'] ??
            merged['rx_bytes'] ??
            merged['DownBytes'] ??
            merged['RxBytes'] ??
            merged['TotalRx'],
      );
      txBytes = parseTrafficBytes(
        merged['wan_tx_bytes'] ??
            merged['tx_bytes'] ??
            merged['UpBytes'] ??
            merged['TxBytes'] ??
            merged['TotalTx'],
      );
    } else if (totalTrafficRaw != null) {
      final totalBytes = parseTrafficBytes(totalTrafficRaw);
      rxBytes = totalBytes;
      txBytes = 0;
    }

    // Compute live throughput deltas if instantaneous speed is absent
    double rxMbps = _doubleVal(merged, ['rx_rate_mbps', 'down_speed', 'rx_speed', 'DlRate']);
    double txMbps = _doubleVal(merged, ['tx_rate_mbps', 'up_speed', 'tx_speed', 'UlRate']);
    final now = DateTime.now();
    if (rxMbps == 0 && txMbps == 0 && _prevSampleTime != null) {
      final dt = now.difference(_prevSampleTime!).inMilliseconds / 1000.0;
      if (dt >= 1.0 && _prevRxBytes != null && rxBytes >= _prevRxBytes!) {
        rxMbps = ((rxBytes - _prevRxBytes!) * 8) / (dt * 1000000);
      }
      if (dt >= 1.0 && _prevTxBytes != null && txBytes >= _prevTxBytes!) {
        txMbps = ((txBytes - _prevTxBytes!) * 8) / (dt * 1000000);
      }
    }
    _prevRxBytes = rxBytes;
    _prevTxBytes = txBytes;
    _prevSampleTime = now;

    final uptimeRaw = dev['RunningTime'] ??
        wan['ConnectionUptime'] ??
        merged['uptime'] ??
        merged['sys_uptime'] ??
        merged['wan_uptime'];

    final statusStr = _strVal(
      merged,
      ['Status', 'wan_status', 'internet_status', 'ConnectStatus', 'status'],
      fallback: 'Connected',
    ).toLowerCase();

    return RouterStatus(
      isOnline: !statusStr.contains('disconnect') && statusStr != 'offline' && statusStr != '0',
      modelName: _strVal(
        merged,
        ['ProductName', 'ModelName', 'model', 'device_name', 'product_name'],
        fallback: 'Vodafone D2-220G1',
      ),
      firmwareVersion: _strVal(
        merged,
        ['SoftwareVersion', 'FirmwareVersion', 'fw_version', 'firmware', 'sw_version'],
        fallback: 'GP-D2-220G1',
      ),
      serialNumber: _strVal(
        merged,
        ['SerialNumber', 'SN', 'sn', 'serial_number'],
        fallback: 'N/A',
      ),
      wanIp: _strVal(
        merged,
        ['IpAddress', 'Ipv4', 'wan_ip', 'ip_address', 'lte_ip'],
        fallback: '—',
      ),
      gatewayIp: _extractCleanHost(profile.host),
      uptime: parseUptimeDuration(uptimeRaw),
      rxSpeedMbps: double.parse(rxMbps.toStringAsFixed(2)),
      txSpeedMbps: double.parse(txMbps.toStringAsFixed(2)),
      totalRxBytes: rxBytes,
      totalTxBytes: txBytes,
      operatorName: _strVal(
        merged,
        ['Operator', 'OperatorName', 'operator', 'plmn_name', 'isp'],
        fallback: 'Vodafone EG',
      ),
      networkType: _strVal(
        merged,
        ['WorkMode', 'NetworkType', 'network_type', 'rat', 'sysmode'],
        fallback: '4G LTE',
      ),
      simStatus: _strVal(
        merged,
        ['SimStatus', 'sim_status', 'sim_state'],
        fallback: 'Ready',
      ),
      imei: _strVal(merged, ['IMEI', 'Imei', 'imei'], fallback: '—'),
      mobileDataEnabled: _boolVal(
        merged,
        ['MobileData', 'DataEnable', 'mobile_data', 'lte_enable'],
        fallback: true,
      ),
      connectedDevicesCount: _intVal(
        merged,
        ['OnlineNum', 'client_count', 'connected_clients'],
      ),
      unreadSmsCount: _intVal(
        smsInfo,
        ['UnreadMsgNum', 'sms_unread', 'unread_sms'],
      ),
      primaryDns: _strVal(
        merged,
        ['PrimaryDns', 'Dns1', 'dns1', 'primary_dns'],
        fallback: '1.1.1.1',
      ),
      secondaryDns: _strVal(
        merged,
        ['SecondaryDns', 'Dns2', 'dns2', 'secondary_dns'],
        fallback: '1.0.0.1',
      ),
      upnpEnabled: _boolVal(merged, ['UPnPEnable', 'upnp', 'upnp_enable']),
    );
  }

  @override
  Future<LteSignalInfo> fetchLteSignal() async {
    var m = await _softGetMap(endpoints['lte_signal']);
    // Unwrap Item4G if Greenpacket engineer mode wraps LTE inside Item4G / Item5G
    if (m['Item4G'] is Map) {
      final item4g = (m['Item4G'] as Map).map((k, v) => MapEntry(k.toString(), v));
      m = {...m, ...item4g};
    }

    if (m.isEmpty) {
      final cells = await _softGetMap(endpoints['radio_cells']);
      if (cells['Items'] is List && (cells['Items'] as List).isNotEmpty) {
        final items = cells['Items'] as List;
        // Prefer LTE/4G item if available
        Map<String, dynamic>? picked;
        for (final it in items) {
          if (it is Map) {
            final im = it.map((k, v) => MapEntry(k.toString(), v));
            picked ??= im;
            if (im['Rat']?.toString().toUpperCase().contains('LTE') == true ||
                im['NetworkType']?.toString().contains('4G') == true) {
              picked = im;
              break;
            }
          }
        }
        if (picked != null) m = picked;
      } else {
        m = cells;
      }
    }

    final modeMap = await _softGetMap(endpoints['network_mode']);
    final apnMap = await _softGetMap(endpoints['apn_config']);
    Map<String, dynamic> apnItem = apnMap;
    if (apnMap['Items'] is List && (apnMap['Items'] as List).isNotEmpty) {
      final first = (apnMap['Items'] as List).first;
      if (first is Map) {
        apnItem = first.map((k, v) => MapEntry(k.toString(), v));
      }
    }

    return LteSignalInfo(
      rsrp: _intVal(m, ['RSRP', 'rsrp', 'lte_rsrp'], fallback: -90),
      rsrq: _intVal(m, ['RSRQ', 'rsrq', 'lte_rsrq'], fallback: -11),
      sinr: _doubleVal(m, ['SINR', 'sinr', 'snr', 'lte_sinr'], fallback: 12.0),
      rssi: _intVal(m, ['RSSI', 'rssi', 'lte_rssi'], fallback: -68),
      cellId: _strVal(m, ['ECellId', 'CellId', 'CELL_ID', 'cell_id', 'cellid', 'eci'], fallback: '—'),
      pci: _strVal(m, ['PCI', 'pci', 'phy_cell_id'], fallback: '—'),
      currentBand: _strVal(m, ['BAND', 'Band', 'band', 'lte_band'], fallback: 'B3'),
      earfcn: _strVal(m, ['DL_FREQ', 'EARFCN', 'earfcn', 'dl_earfcn'], fallback: '—'),
      networkMode: _strVal(
        modeMap,
        ['PreferredMode', 'network_mode', 'prefer_mode'],
        fallback: _strVal(m, ['network_mode', 'prefer_mode'], fallback: 'AUTO'),
      ),
      apnName: _strVal(
        apnItem,
        ['ApnName', 'APN', 'apn', 'apn_name'],
        fallback: 'internet.vodafone.net',
      ),
      apnUsername: _strVal(apnItem, ['Username', 'UserName', 'apn_user'], fallback: 'internet'),
      apnProtocol: _strVal(
        apnItem,
        ['IpType', 'PdpType', 'apn_proto', 'pdp_type'],
        fallback: 'IPv4v6',
      ),
      roamingEnabled: _boolVal(m, ['Roaming', 'roaming']),
    );
  }

  @override
  Future<List<ConnectedDevice>> fetchConnectedDevices() async {
    final m = await _softGetMap(endpoints['devices']);
    final blocked = (await fetchBlockedMacs())
        .map(Formatters.normalizeMac)
        .toSet();

    final devices = <ConnectedDevice>[];
    bool hasPerClientTraffic = false;

    void parseList(dynamic rawList, bool defaultOnline) {
      if (rawList is! List) return;
      for (final item in rawList) {
        if (item is! Map) continue;
        final map = item.map((k, v) => MapEntry(k.toString(), v));
        final mac = Formatters.normalizeMac(
          _strVal(map, ['MacAddress', 'MACAddress', 'mac', 'mac_addr']),
        );
        if (mac.isEmpty) continue;

        final hasRx = map.containsKey('rx_bytes') || map.containsKey('RxBytes');
        final hasTx = map.containsKey('tx_bytes') || map.containsKey('TxBytes');
        final rx = hasRx ? parseTrafficBytes(map['rx_bytes'] ?? map['RxBytes']) : null;
        final tx = hasTx ? parseTrafficBytes(map['tx_bytes'] ?? map['TxBytes']) : null;
        if (rx != null || tx != null) hasPerClientTraffic = true;

        devices.add(
          ConnectedDevice(
            mac: mac,
            ip: _strVal(
              map,
              ['IpAddress', 'IPAddress', 'Ipv4', 'ip', 'ip_addr'],
              fallback: '—',
            ),
            hostname: _strVal(
              map,
              ['HostName', 'Hostname', 'DeviceName', 'hostname', 'name'],
              fallback: 'Device',
            ),
            connectionType: _strVal(
              map,
              ['InterfaceType', 'AccessType', 'interface', 'band', 'conn_type'],
              fallback: 'Wi-Fi',
            ),
            signalDbm: _intVal(map, ['RSSI', 'Rssi', 'rssi', 'signal'], fallback: -60),
            isOnline: map.containsKey('active') ||
                    map.containsKey('online') ||
                    map.containsKey('status')
                ? _boolVal(map, ['active', 'online', 'status'], fallback: defaultOnline)
                : defaultOnline,
            isBlocked: blocked.contains(mac),
            rxBytes: rx,
            txBytes: tx,
            currentSpeedMbps: map.containsKey('speed_mbps')
                ? _doubleVal(map, ['speed_mbps'])
                : null,
          ),
        );
      }
    }

    if (m.containsKey('OnlineItems') || m.containsKey('OfflineItems')) {
      parseList(m['OnlineItems'], true);
      parseList(m['OfflineItems'], false);
    } else {
      parseList(m['devices'] ?? m['clients'] ?? m['items'] ?? m['Items'] ?? m['dhcp_list'], true);
    }

    if (hasPerClientTraffic) {
      _capabilities = _capabilities.copyWith(
        perDeviceTraffic: FeatureSupport.native,
      );
    }

    return devices;
  }

  Future<String?> _resolveMacFilterPath() async {
    if (_activeMacFilterPath != null) return _activeMacFilterPath;
    final candidates = [
      endpoints['mac_filter'],
      '/web/v1/setting/wifi/macfilter',
      '/web/v1/setting/firewall/macfilterconfig',
      '/cgi-bin/mac_filter.cgi',
    ];
    for (final path in candidates) {
      try {
        final res = await _request('GET', path, retryOnAuthFailure: false);
        if (res.statusCode == 200 && _tryDecodeJson(res.data) != null) {
          _activeMacFilterPath = path;
          return path;
        }
      } catch (_) {}
    }
    return endpoints['mac_filter'];
  }

  @override
  Future<List<String>> fetchBlockedMacs() async {
    try {
      final path = await _resolveMacFilterPath();
      if (path == null) return [];
      final m = await _softGetMap(path);
      final list = (m['Blacklist'] ??
              m['MacList'] ??
              m['blacklist'] ??
              m['blocked_macs'] ??
              m['Items'] ??
              m['items'] ??
              []) as List<dynamic>;
      return list
          .map((e) => e is Map
              ? _strVal(e.map((k, v) => MapEntry(k.toString(), v)), ['MacAddress', 'mac', 'MAC'])
              : e.toString())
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
      final path = await _resolveMacFilterPath() ?? endpoints['mac_filter'];
      if (_protocol == _GpProtocol.webV1) {
        final current = await _softGetMap(path);
        final listKey = current.containsKey('Blacklist')
            ? 'Blacklist'
            : (current.containsKey('MacList') ? 'MacList' : 'Items');
        final existing = List<dynamic>.from((current[listKey] as List?) ?? []);
        final alreadyThere = existing.any((e) =>
            (e is Map
                ? (e['MacAddress'] ?? e['mac'] ?? '').toString()
                : e.toString())
                .toUpperCase() ==
            cleanMac);
        if (!alreadyThere) {
          existing.add({
            'MacAddress': cleanMac,
            'mac': cleanMac,
            'Description': deviceName ?? '',
            'Enable': 1,
          });
        }
        final body = <String, dynamic>{
          ...current,
          'Enable': 1,
          'FilterMode': current['FilterMode'] ?? 'blacklist',
          listKey: existing,
        };
        final res = await _request(
          'POST',
          path,
          data: body,
          contentType: 'application/json',
        );
        if ((res.statusCode ?? 0) >= 200 && (res.statusCode ?? 0) < 400) {
          return DriverActionResult.ok(
            'تم حظر الجهاز ($cleanMac) بنجاح',
            'Device ($cleanMac) blocked successfully',
          );
        }
        return DriverActionResult.fail(
          'رفض الراوتر طلب الحظر (كود ${res.statusCode}). تحقق من مسار mac_filter.',
          'Router rejected block request (HTTP ${res.statusCode}). Check mac_filter endpoint.',
        );
      }

      final res = await _request(
        'POST',
        path,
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
      final path = await _resolveMacFilterPath() ?? endpoints['mac_filter'];
      if (_protocol == _GpProtocol.webV1) {
        final current = await _softGetMap(path);
        final listKey = current.containsKey('Blacklist')
            ? 'Blacklist'
            : (current.containsKey('MacList') ? 'MacList' : 'Items');
        final existing = List<dynamic>.from((current[listKey] as List?) ?? []);
        existing.removeWhere((e) =>
            Formatters.normalizeMac(
              e is Map
                  ? (e['MacAddress'] ?? e['mac'] ?? '').toString()
                  : e.toString(),
            ) ==
            cleanMac);
        final res = await _request(
          'POST',
          path,
          data: <String, dynamic>{...current, listKey: existing},
          contentType: 'application/json',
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
      }

      final res = await _request(
        'POST',
        path,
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
          endpoints['qos_limit'],
          data: _protocol == _GpProtocol.webV1 ? payload : FormData.fromMap(payload),
          contentType: _protocol == _GpProtocol.webV1 ? 'application/json' : null,
        );
        if (res.statusCode == 200) {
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

  Future<String> _resolveWifiConfigPath() async {
    if (_activeWifiConfigPath != null) return _activeWifiConfigPath!;
    final candidates = [
      endpoints['wifi_config'],
      '/web/v1/setting/wifi/basic',
      '/web/v1/dashboard/wirelessinfo',
    ];
    for (final path in candidates) {
      try {
        final res = await _request('GET', path, retryOnAuthFailure: false);
        if (res.statusCode == 200 && _tryDecodeJson(res.data) != null) {
          _activeWifiConfigPath = path;
          return path;
        }
      } catch (_) {}
    }
    return endpoints['wifi_config'];
  }

  @override
  Future<WifiConfig> fetchWifiConfig() async {
    final dashWifi = await _softGetMap(endpoints['wifi_info']);
    final path = await _resolveWifiConfigPath();
    final cfg = path == endpoints['wifi_info'] ? dashWifi : await _softGetMap(path);
    final m = {...dashWifi, ...cfg};

    // Handle Greenpacket `Items` array (2.4G / 5G / Guest entries)
    Map<String, dynamic> b24 = m;
    Map<String, dynamic>? b5;
    Map<String, dynamic>? guest;
    if (m['Items'] is List) {
      for (final item in (m['Items'] as List)) {
        if (item is! Map) continue;
        final im = item.map((k, v) => MapEntry(k.toString(), v));
        final band = (im['Band'] ?? im['Frequency'] ?? im['Radio'] ?? '').toString().toUpperCase();
        final isGuest = _boolVal(im, ['IsGuest', 'Guest']) ||
            (im['SSID'] ?? im['Ssid'] ?? '').toString().toLowerCase().contains('guest');
        if (isGuest) {
          guest ??= im;
        } else if (band.contains('5')) {
          b5 ??= im;
        } else if (b24 == m) {
          b24 = im;
        } else {
          b5 ??= im;
        }
      }
    }

    return WifiConfig(
      ssid24: _strVal(b24, ['SSID', 'Ssid', 'ssid', 'ssid_24g', 'wlan_ssid'], fallback: 'Vodafone_4G_Home'),
      password24: _strVal(b24, ['Password', 'PreSharedKey', 'Key', 'password', 'psk_24g', 'wlan_key']),
      hidden24: _boolVal(b24, ['HideSSID', 'Hidden', 'hidden', 'hide_ssid_24g']),
      enabled24: _boolVal(b24, ['Enable', 'Enabled', 'enable_24g', 'wlan_enable'], fallback: true),
      channel24: _strVal(b24, ['Channel', 'channel_24g', 'channel'], fallback: 'Auto'),
      securityMode: _strVal(b24, ['AuthMode', 'Security', 'security', 'auth_mode'], fallback: 'WPA2-PSK'),
      maxClients: _intVal(b24, ['MaxAssocNum', 'MaxClients', 'max_clients', 'max_sta'], fallback: 32),
      wpsEnabled: _boolVal(b24, ['WpsEnable', 'wps_enable', 'wps']),
      dualBandSupported: b5 != null || m.containsKey('ssid_5g') || m.containsKey('enable_5g'),
      ssid5: b5 != null
          ? _strVal(b5, ['SSID', 'Ssid', 'ssid', 'ssid_5g'])
          : _strVal(m, ['ssid_5g']),
      password5: b5 != null
          ? _strVal(b5, ['Password', 'PreSharedKey', 'Key', 'password', 'psk_5g'])
          : _strVal(m, ['psk_5g']),
      hidden5: b5 != null
          ? _boolVal(b5, ['HideSSID', 'Hidden', 'hidden'])
          : _boolVal(m, ['hide_ssid_5g']),
      enabled5: b5 != null
          ? _boolVal(b5, ['Enable', 'Enabled'], fallback: true)
          : _boolVal(m, ['enable_5g'], fallback: true),
      channel5: b5 != null
          ? _strVal(b5, ['Channel', 'channel'], fallback: 'Auto')
          : _strVal(m, ['channel_5g'], fallback: 'Auto'),
      guestEnabled: guest != null
          ? _boolVal(guest, ['Enable', 'Enabled'])
          : _boolVal(m, ['guest_enable']),
      guestSsid: guest != null
          ? _strVal(guest, ['SSID', 'Ssid'], fallback: 'Vodafone_Guest')
          : _strVal(m, ['guest_ssid'], fallback: 'Vodafone_Guest'),
      guestPassword: guest != null
          ? _strVal(guest, ['Password', 'PreSharedKey', 'Key'])
          : _strVal(m, ['guest_key']),
    );
  }

  @override
  Future<DriverActionResult> updateWifiConfig(WifiConfig config) async {
    try {
      final path = await _resolveWifiConfigPath();
      if (_protocol == _GpProtocol.webV1) {
        final current = await _softGetMap(path);
        final body = Map<String, dynamic>.from(current);
        if (body['Items'] is List) {
          final items = (body['Items'] as List).map((e) {
            if (e is! Map) return e;
            final im = e.map((k, v) => MapEntry(k.toString(), v));
            final band = (im['Band'] ?? im['Frequency'] ?? '').toString().toUpperCase();
            final isGuest = _boolVal(im, ['IsGuest', 'Guest']);
            if (isGuest) {
              return {
                ...im,
                'Enable': config.guestEnabled ? 1 : 0,
                'SSID': config.guestSsid,
                'Password': config.guestPassword,
              };
            } else if (band.contains('5') && config.dualBandSupported) {
              return {
                ...im,
                'Enable': config.enabled5 ? 1 : 0,
                'SSID': config.ssid5,
                'Password': config.password5,
                'HideSSID': config.hidden5 ? 1 : 0,
                'Channel': config.channel5,
              };
            } else {
              return {
                ...im,
                'Enable': config.enabled24 ? 1 : 0,
                'SSID': config.ssid24,
                'Password': config.password24,
                'HideSSID': config.hidden24 ? 1 : 0,
                'Channel': config.channel24,
                'MaxAssocNum': config.maxClients,
                'WpsEnable': config.wpsEnabled ? 1 : 0,
              };
            }
          }).toList();
          body['Items'] = items;
        } else {
          body.addAll({
            'SSID': config.ssid24,
            'Password': config.password24,
            'HideSSID': config.hidden24 ? 1 : 0,
            'Enable': config.enabled24 ? 1 : 0,
            'Channel': config.channel24,
            'AuthMode': config.securityMode,
            'MaxAssocNum': config.maxClients,
            'WpsEnable': config.wpsEnabled ? 1 : 0,
          });
        }
        final res = await _request(
          'POST',
          path,
          data: body,
          contentType: 'application/json',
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
      }

      final res = await _request(
        'POST',
        path,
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
        data: _protocol == _GpProtocol.webV1
            ? {'MobileData': enabled ? 1 : 0, 'DataEnable': enabled ? 'Enable' : 'Disable'}
            : FormData.fromMap({'mobile_data': enabled ? '1' : '0'}),
        contentType: _protocol == _GpProtocol.webV1 ? 'application/json' : null,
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
      final gpMode = mode == '4G_ONLY'
          ? 'LTE Only'
          : (mode == '3G_ONLY' ? 'WCDMA Only' : 'Auto');
      final res = await _request(
        'POST',
        endpoints['network_mode'],
        data: _protocol == _GpProtocol.webV1
            ? {'PreferredMode': gpMode, 'NetworkSearchMode': 'Auto'}
            : FormData.fromMap({'network_mode': mode}),
        contentType: _protocol == _GpProtocol.webV1 ? 'application/json' : null,
      );
      return res.statusCode == 200
          ? DriverActionResult.ok('تم تحديث وضع الشبكة إلى $gpMode', 'Network mode set to $gpMode')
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
      final res = await _request(
        'POST',
        endpoints['band_lock'],
        data: _protocol == _GpProtocol.webV1
            ? {'Bands': bands, 'Enable': bands.isEmpty ? 0 : 1}
            : FormData.fromMap({'bands': bands.join(',')}),
        contentType: _protocol == _GpProtocol.webV1 ? 'application/json' : null,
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
        data: _protocol == _GpProtocol.webV1
            ? {
                'ApnName': apnName,
                'Username': username,
                'IpType': protocol,
              }
            : FormData.fromMap({
                'apn': apnName,
                'apn_user': username,
                'apn_proto': protocol,
              }),
        contentType: _protocol == _GpProtocol.webV1 ? 'application/json' : null,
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
      final m = await _softGetMap(endpoints['sms_list']);
      final raw = (m['Items'] ?? m['messages'] ?? m['sms_list'] ?? m['items'] ?? []) as List<dynamic>;
      return raw.whereType<Map>().map((item) {
        final map = item.map((k, v) => MapEntry(k.toString(), v));
        return SmsMessage(
          id: _strVal(map, ['Index', 'Id', 'id', 'index'],
              fallback: DateTime.now().millisecondsSinceEpoch.toString()),
          sender: _strVal(map, ['PhoneNumber', 'Sender', 'sender', 'number', 'from'],
              fallback: 'Vodafone'),
          body: _strVal(map, ['Content', 'Message', 'content', 'body', 'text']),
          timestamp: DateTime.tryParse(_strVal(map, ['Time', 'Date', 'date', 'timestamp'])) ??
              DateTime.now(),
          isUnread: _strVal(map, ['ReadState', 'Status', 'unread', 'status']) == '0' ||
              _strVal(map, ['unread', 'status']).toLowerCase() == 'unread',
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
        _protocol == _GpProtocol.webV1 ? '/web/v1/sms/delete' : endpoints['sms_action'],
        data: _protocol == _GpProtocol.webV1
            ? {'IndexList': [id]}
            : FormData.fromMap({'action': 'delete', 'id': id}),
        contentType: _protocol == _GpProtocol.webV1 ? 'application/json' : null,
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
        data: _protocol == _GpProtocol.webV1
            ? {'PhoneNumber': to, 'Content': body}
            : FormData.fromMap({'action': 'send', 'number': to, 'content': body}),
        contentType: _protocol == _GpProtocol.webV1 ? 'application/json' : null,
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
        data: _protocol == _GpProtocol.webV1
            ? {
                'DnsMode': 'Manual',
                'PrimaryDns': primary,
                'SecondaryDns': secondary,
              }
            : FormData.fromMap({
                'dns_mode': 'manual',
                'dns1': primary,
                'dns2': secondary,
              }),
        contentType: _protocol == _GpProtocol.webV1 ? 'application/json' : null,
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
        data: _protocol == _GpProtocol.webV1
            ? {'action': 'delete', 'mac': mac}
            : FormData.fromMap({'action': 'delete', 'mac': mac}),
        contentType: _protocol == _GpProtocol.webV1 ? 'application/json' : null,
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
      final m = await _softGetMap(endpoints['port_forward']);
      final raw = (m['Items'] ?? m['rules'] ?? m['items'] ?? []) as List<dynamic>;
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
        data: _protocol == _GpProtocol.webV1
            ? {'action': 'add', ...rule.toJson()}
            : FormData.fromMap({'action': 'add', ...rule.toJson()}),
        contentType: _protocol == _GpProtocol.webV1 ? 'application/json' : null,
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
        data: _protocol == _GpProtocol.webV1
            ? {'action': 'delete', 'id': id}
            : FormData.fromMap({'action': 'delete', 'id': id}),
        contentType: _protocol == _GpProtocol.webV1 ? 'application/json' : null,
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
        data: _protocol == _GpProtocol.webV1
            ? {'UPnPEnable': enabled ? 'Enable' : 'Disable', 'Enable': enabled ? 1 : 0}
            : FormData.fromMap({'enable': enabled ? '1' : '0'}),
        contentType: _protocol == _GpProtocol.webV1 ? 'application/json' : null,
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
        data: _protocol == _GpProtocol.webV1
            ? const <String, dynamic>{}
            : FormData.fromMap({'action': 'reboot'}),
        contentType: _protocol == _GpProtocol.webV1 ? 'application/json' : null,
      );
      if (res.statusCode == 200) {
        return DriverActionResult.ok(
          'جاري إعادة تشغيل الراوتر (يستغرق 45-90 ثانية)...',
          'Router is rebooting (takes 45-90 seconds)...',
        );
      }
      return DriverActionResult.fail('تعذر إرسال أمر إعادة التشغيل', 'Reboot request failed');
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
        final code = res.statusCode ?? 0;
        final entry = EndpointLogEntry(
          timestamp: DateTime.now(),
          method: 'PROBE',
          path: '$_activeBaseUrl$path',
          statusCode: code,
          durationMs: sw.elapsedMilliseconds,
          success: code >= 200 && code < 400,
          snippet: body.length > 180 ? '${body.substring(0, 180)}...' : body,
        );
        results.add(entry);
        _logs.insert(0, entry);
      } catch (e) {
        sw.stop();
        final entry = EndpointLogEntry(
          timestamp: DateTime.now(),
          method: 'PROBE',
          path: '$_activeBaseUrl$path',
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
