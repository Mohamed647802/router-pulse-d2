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
    Dio? dio,
  })  : _profile = profile,
        _endpointOverrides = endpointOverrides ?? const {},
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

  /// Parses human-readable Greenpacket traffic strings like `'46.744GB'`, `'512.5 MB'`,
  /// `'800KB'`, `'1.5 TB'`, or raw byte integers/strings into exact integer bytes.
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
    try {
      final q = await _request('GET', endpoints['qos_limit'], retryOnAuthFailure: false);
      final body = q.data?.toString().toLowerCase() ?? '';
      nativeQos = _isApiSuccess(q) &&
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
      return _isApiSuccess(res);
    } catch (_) {
      return false;
    }
  }

  @override
  Future<RouterStatus> fetchStatus() async {
    // Exact captured D2-220G1 endpoints (sequential soft fetches)
    final dev = await _softGetMap(endpoints['device_info']);
    final wan = await _softGetMap(endpoints['wan_info']);
    final wanStatus = await _softGetMap(endpoints['wan_status']);
    final internet = await _softGetMap(endpoints['internet_info']);
    final wireless = await _softGetMap(endpoints['wireless_info']);
    final traffic = await _softGetMap(endpoints['wan_traffic']);
    final dns = await _softGetMap(endpoints['dns_config']);
    final upnp = await _softGetMap(endpoints['upnp']);
    final smsInfo = await _softGetMap(endpoints['sms_info']);

    // Traffic: handle Greenpacket's exact `MonthlyTreanDataUsage` / `TotalTreanDataUsage` / `CurrentTreanVolume`
    final rxBytes = parseTrafficBytes(
      traffic['MonthlyRecvDataUsage'] ??
          traffic['TotalRecvDataUsage'] ??
          traffic['CurrentRecvVolume'] ??
          traffic['rx_bytes'],
    );
    final txBytes = parseTrafficBytes(
      traffic['MonthlyTreanDataUsage'] ??
          traffic['TotalTreanDataUsage'] ??
          traffic['CurrentTreanVolume'] ??
          traffic['tx_bytes'],
    );

    // Live throughput delta computed from CurrentRecvVolume / CurrentTreanVolume
    final curRxBytes = parseTrafficBytes(
      traffic['CurrentRecvVolume'] ?? traffic['MonthlyRecvDataUsage'] ?? rxBytes,
    );
    final curTxBytes = parseTrafficBytes(
      traffic['CurrentTreanVolume'] ?? traffic['MonthlyTreanDataUsage'] ?? txBytes,
    );

    double rxMbps = 0.0;
    double txMbps = 0.0;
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
    }
    _prevCurRxBytes = curRxBytes;
    _prevCurTxBytes = curTxBytes;
    _prevSampleTime = now;

    // Uptime: strictly prefer wan.ConnectionUptimeSec (>0) -> wan.ConnectionUptime -> dev.RunningTime
    final uptimeSec = _intVal(wan, ['ConnectionUptimeSec']);
    final uptime = uptimeSec > 0
        ? Duration(seconds: uptimeSec)
        : parseUptimeDuration(
            wan['ConnectionUptime'] ?? dev['RunningTime'] ?? wan['TotalConnectionUptimeSec'],
          );

    // WAN IP strictly from waninfo (NEVER overwrite with deviceinfo LAN IpAddress!)
    final wanIp = _strVal(wan, ['IpAddress', 'Ipv4'], fallback: '—');

    // Online & mobile data status
    final connText = _strVal(
      {
        ...wanStatus,
        ...internet,
      },
      ['ConnectionStatus', 'WanStatus', 'Status'],
      fallback: 'Connected',
    ).toLowerCase();
    final isOnline =
        !connText.contains('disconnect') && connText != 'offline' && connText != '0';
    final mobileDataEnabled = wireless.containsKey('DataChannelStatus')
        ? _boolVal(wireless, ['DataChannelStatus'], fallback: isOnline)
        : isOnline;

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

    return RouterStatus(
      isOnline: isOnline,
      modelName: _strVal(
        dev,
        ['ProductModel', 'ProductName', 'ModelName'],
        fallback: 'Vodafone D2-220G1',
      ),
      firmwareVersion: _strVal(
        dev,
        ['SoftwareVersion', 'FirmwareVersion'],
        fallback: 'GP-D2-220G1',
      ),
      serialNumber: _strVal(dev, ['SerialNumber', 'SN'], fallback: 'N/A'),
      wanIp: wanIp,
      gatewayIp: _strVal(dev, ['IpAddress'], fallback: _extractCleanHost(profile.host)),
      uptime: uptime,
      rxSpeedMbps: double.parse(rxMbps.toStringAsFixed(2)),
      txSpeedMbps: double.parse(txMbps.toStringAsFixed(2)),
      totalRxBytes: rxBytes,
      totalTxBytes: txBytes,
      operatorName: _strVal(internet, ['Operator', 'OperatorName'], fallback: 'Vodafone EG'),
      networkType: _strVal(internet, ['WorkMode', 'NetworkType'], fallback: '4G LTE'),
      simStatus: _strVal(wireless, ['SimCardStatus', 'SimStatus'], fallback: 'Ready'),
      imei: _strVal(dev, ['IMEI', 'Imei'], fallback: '—'),
      mobileDataEnabled: mobileDataEnabled,
      connectedDevicesCount: 0,
      unreadSmsCount: _intVal(smsInfo, ['UnreadMsgNum', 'unread_sms']),
      primaryDns: dns1.isNotEmpty ? dns1 : '1.1.1.1',
      secondaryDns: dns2.isNotEmpty ? dns2 : '1.0.0.1',
      upnpEnabled: _boolVal(upnp, ['UPnPServiceEnable', 'UPnPEnable', 'upnp']),
    );
  }

  @override
  Future<LteSignalInfo> fetchLteSignal() async {
    // Primary D2-220G1 source: /web/v1/dashboard/internetinfo
    final internet = await _softGetMap(endpoints['internet_info']);
    final ca = await _softGetMap(endpoints['radio_ca']);
    final modeMap = await _softGetMap(endpoints['network_mode']);
    final apnMap = await _softGetMap(endpoints['apn_config']);
    final apnStatus = await _softGetMap(endpoints['apn_status']);

    var eng = <String, dynamic>{};
    if (internet.isEmpty || (!internet.containsKey('RSRP') && !internet.containsKey('rsrp'))) {
      final rawEng = await _softGetMap(endpoints['lte_engineer']);
      if (rawEng['Item4G'] is Map) {
        eng = (rawEng['Item4G'] as Map).map((k, v) => MapEntry(k.toString(), v));
      } else {
        eng = rawEng;
      }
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

    final rsrp = _intVal(m, ['RSRP', 'rsrp'], fallback: -90);
    final rawRssi = m['RSSI'] ?? m['rssi'];
    final rssi = rawRssi != null
        ? _intVal(m, ['RSSI', 'rssi'])
        : (rsrp + 22).clamp(-105, -45);

    final rawBand = _strVal(
      {...caItem, ...m},
      ['Band', 'BAND', 'band'],
      fallback: '3',
    );

    final prefModeRaw = _strVal(modeMap, ['PreferredMode', 'network_mode'], fallback: 'Auto');
    final normMode = prefModeRaw.toUpperCase().contains('LTE') ||
            prefModeRaw.toUpperCase().contains('4G')
        ? '4G_ONLY'
        : (prefModeRaw.toUpperCase().contains('3G') ||
                prefModeRaw.toUpperCase().contains('WCDMA')
            ? '3G_ONLY'
            : 'AUTO');

    return LteSignalInfo(
      rsrp: rsrp,
      rsrq: _intVal(m, ['RSRQ', 'rsrq'], fallback: -11),
      sinr: _doubleVal(m, ['SINR', 'sinr', 'snr'], fallback: 12.0),
      rssi: rssi,
      cellId: _strVal(m, ['ECellId', 'CellId', 'CELL_ID', 'cell_id'], fallback: '—'),
      pci: _strVal({...caItem, ...m}, ['PCI', 'pci', 'phy_cell_id'], fallback: '—'),
      currentBand: _formatBand(rawBand),
      earfcn: _strVal(
        {...caItem, ...m},
        ['DL_FREQ', 'EARFCN', 'Earfcn', 'earfcn'],
        fallback: '—',
      ),
      networkMode: normMode,
      apnName: _strVal(
        apnItem,
        ['ApnName', 'APN', 'apn', 'ProfileName'],
        fallback: 'internet.vodafone.net',
      ),
      apnUsername: _strVal(apnItem, ['Username', 'UserName', 'apn_user'], fallback: 'internet'),
      apnProtocol: _strVal(
        apnItem,
        ['IpType', 'PdpType', 'PdpAddrType', 'apn_proto'],
        fallback: 'IPv4v6',
      ),
      roamingEnabled: _boolVal(m, ['Roaming', 'roaming']),
    );
  }

  @override
  Future<List<ConnectedDevice>> fetchConnectedDevices() async {
    final hosts = await _softGetMap(endpoints['devices']);
    final wifiLan = await _softGetMap(endpoints['wifi_lan_status']);
    final blocked = (await fetchBlockedMacs()).map(Formatters.normalizeMac).toSet();

    // Index Wi-Fi details from wifiaplanstatus.DeviceList by normalized MAC
    final wifiByMac = <String, Map<String, dynamic>>{};
    if (wifiLan['DeviceList'] is List) {
      for (final item in (wifiLan['DeviceList'] as List)) {
        if (item is! Map) continue;
        final wm = item.map((k, v) => MapEntry(k.toString(), v));
        final mac = Formatters.normalizeMac(
          _strVal(wm, ['MacAddress', 'MACAddress', 'Mac', 'mac']),
        );
        if (mac.isNotEmpty) wifiByMac[mac] = wm;
      }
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
        if (mac.isEmpty || seenMacs.contains(mac)) continue;
        seenMacs.add(mac);

        final wifiMeta = wifiByMac[mac] ?? const {};
        final map = {...wifiMeta, ...rawMap};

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

    if (hosts.containsKey('OnlineItems') || hosts.containsKey('OfflineItems')) {
      parseList(hosts['OnlineItems'], true);
      parseList(hosts['OfflineItems'], false);
    } else {
      parseList(hosts['devices'] ?? hosts['clients'] ?? hosts['Items'] ?? hosts['items'], true);
    }

    // Synthesize entries for any blocked MAC not currently listed in hostsinfo
    for (final bMac in blocked) {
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

    if (hasPerClientTraffic) {
      _capabilities = _capabilities.copyWith(perDeviceTraffic: FeatureSupport.native);
    }
    return devices;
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

  @override
  Future<List<String>> fetchBlockedMacs() async {
    final set = <String>{};
    // 1) Firewall MAC filter: /web/v1/setting/firewall/macblackwhilefilter (`Items`)
    final fw = await _softGetMap(endpoints['mac_filter']);
    set.addAll(_extractMacsFromAny(fw['Items'] ?? fw['Blacklist'] ?? fw['items']));

    // 2) Wi-Fi MAC filter: /web/v1/setting/wifi/macfilterconfig (`Settings`)
    final wifiMf = await _softGetMap(endpoints['wifi_mac_filter']);
    set.addAll(_extractMacsFromAny(wifiMf['Settings'] ?? wifiMf['Items']));
    return set.toList();
  }

  @override
  Future<DriverActionResult> blockDevice(String mac, {String? deviceName}) async {
    final cleanMac = Formatters.normalizeMac(mac);
    try {
      if (_protocol == _GpProtocol.webV1) {
        // Check FwMacFilterMode first (never overwrite whitelist mode!)
        final cfg = await _softGetMap(endpoints['fw_mac_config']);
        final modeRaw = cfg['FwMacFilterMode'];
        final modeStr = (modeRaw?.toString() ?? '').toLowerCase();
        if (modeStr.contains('white')) {
          return DriverActionResult.fail(
            'فلتر MAC في وضع القائمة البيضاء (Whitelist). بدّله من صفحة الراوتر قبل الحظر.',
            'MAC filter is in Whitelist mode. Switch mode on router page before blacklisting.',
          );
        }
        if (cfg.isNotEmpty &&
            (modeStr.isEmpty ||
                modeStr == '0' ||
                modeStr == 'disable' ||
                modeStr == 'disabled' ||
                modeStr == 'off')) {
          await _request(
            'POST',
            endpoints['fw_mac_config'],
            data: {
              ...cfg,
              'FwMacFilterMode': modeRaw is int ? 1 : 'blacklist',
            },
            contentType: 'application/json',
          );
        }

        // Mutate /web/v1/setting/firewall/macblackwhilefilter
        final current = await _softGetMap(endpoints['mac_filter']);
        final existing = List<dynamic>.from((current['Items'] as List?) ?? []);
        final exists = existing.any(
          (e) => _extractMacsFromAny([e]).contains(cleanMac),
        );
        if (!exists) {
          existing.add({
            'MacAddress': cleanMac,
            'Description': deviceName ?? '',
            'Status': 'Enable',
            'Enable': 1,
          });
        }
        final res = await _request(
          'POST',
          endpoints['mac_filter'],
          data: {...current, 'Items': existing},
          contentType: 'application/json',
        );
        if (_isApiSuccess(res)) {
          return DriverActionResult.ok(
            'تم حظر الجهاز ($cleanMac) بنجاح',
            'Device ($cleanMac) blocked successfully',
          );
        }

        // Fallback: Wi-Fi macfilterconfig
        final wifiMf = await _softGetMap(endpoints['wifi_mac_filter']);
        final wifiRes = await _request(
          'POST',
          endpoints['wifi_mac_filter'],
          data: {
            ...wifiMf,
            'MacAddress': cleanMac,
            'OperateType': 'add',
          },
          contentType: 'application/json',
        );
        if (_isApiSuccess(wifiRes)) {
          return DriverActionResult.ok(
            'تم حظر الجهاز ($cleanMac) عبر فلتر الواي فاي',
            'Device ($cleanMac) blocked via Wi-Fi MAC filter',
          );
        }

        return DriverActionResult.fail(
          'رفض الراوتر طلب الحظر: ${_extractApiError(res)}',
          'Router rejected block request: ${_extractApiError(res)}',
        );
      }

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
      return _isApiSuccess(res)
          ? DriverActionResult.ok('تم حظر الجهاز ($cleanMac)', 'Device ($cleanMac) blocked')
          : DriverActionResult.fail(_extractApiError(res), _extractApiError(res));
    } catch (e) {
      return DriverActionResult.fail('خطأ أثناء الحظر: $e', 'Block failed: $e');
    }
  }

  @override
  Future<DriverActionResult> unblockDevice(String mac) async {
    final cleanMac = Formatters.normalizeMac(mac);
    try {
      if (_protocol == _GpProtocol.webV1) {
        final current = await _softGetMap(endpoints['mac_filter']);
        final existing = List<dynamic>.from((current['Items'] as List?) ?? []);
        existing.removeWhere((e) => _extractMacsFromAny([e]).contains(cleanMac));
        final res = await _request(
          'POST',
          endpoints['mac_filter'],
          data: {...current, 'Items': existing},
          contentType: 'application/json',
        );
        if (_isApiSuccess(res)) {
          return DriverActionResult.ok(
            'تم فك حظر الجهاز ($cleanMac)',
            'Device ($cleanMac) unblocked',
          );
        }
        return DriverActionResult.fail(
          'تعذر فك الحظر: ${_extractApiError(res)}',
          'Failed to unblock: ${_extractApiError(res)}',
        );
      }

      final res = await _request(
        'POST',
        endpoints['mac_filter'],
        data: FormData.fromMap({'action': 'del_blacklist', 'mac': cleanMac}),
      );
      return _isApiSuccess(res)
          ? DriverActionResult.ok('تم فك حظر الجهاز ($cleanMac)', 'Device ($cleanMac) unblocked')
          : DriverActionResult.fail(_extractApiError(res), _extractApiError(res));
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

  @override
  Future<WifiConfig> fetchWifiConfig() async {
    final apSetting = await _softGetMap(endpoints['wifi_config']);
    final apSecurity = await _softGetMap(endpoints['wifi_security']);
    final apPara = await _softGetMap(endpoints['wifi_para']);
    final wps = await _softGetMap(endpoints['wifi_wps']);
    final lanStatus = await _softGetMap(endpoints['wifi_lan_status']);

    final settingsList = _extractItemsList(apSetting['Settings']);
    final secList = _extractItemsList(apSecurity['Items']);
    final paraList = _extractItemsList(apPara['Items']);
    final statusList = _extractItemsList(lanStatus['WifiApInfo']);

    Map<String, dynamic> pickBand(List<Map<String, dynamic>> list, {required bool fiveG, bool guest = false}) {
      for (final im in list) {
        final band = (im['Band'] ?? im['Frequency'] ?? im['Radio'] ?? im['WifiType'] ?? '')
            .toString()
            .toUpperCase();
        final ssid = (im['SSID'] ?? im['Ssid'] ?? '').toString().toLowerCase();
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

    final s24 = {...pickBand(statusList, fiveG: false), ...pickBand(paraList, fiveG: false), ...pickBand(settingsList, fiveG: false)};
    final sec24 = pickBand(secList, fiveG: false);
    final s5 = {...pickBand(statusList, fiveG: true), ...pickBand(paraList, fiveG: true), ...pickBand(settingsList, fiveG: true)};
    final sec5 = pickBand(secList, fiveG: true);
    final sGuest = pickBand(settingsList, fiveG: false, guest: true);
    final secGuest = pickBand(secList, fiveG: false, guest: true);

    final has5 = s5.isNotEmpty || sec5.isNotEmpty || settingsList.length >= 2;

    return WifiConfig(
      ssid24: _strVal(
        {...sec24, ...s24},
        ['SSID', 'Ssid', 'SsidName', 'ssid'],
        fallback: 'Vodafone_Home_4G',
      ),
      password24: _strVal(
        {...s24, ...sec24},
        ['Password', 'PreSharedKey', 'WpaPsk', 'Key', 'password'],
      ),
      hidden24: _boolVal({...sec24, ...s24}, ['HideSSID', 'SsidBroadcastDisable', 'Hidden', 'hidden']),
      enabled24: _boolVal({...sec24, ...s24}, ['Enable', 'Enabled', 'WifiEnable', 'Status'], fallback: true),
      channel24: _strVal({...sec24, ...s24}, ['Channel', 'CurChannel'], fallback: 'Auto'),
      securityMode: _strVal({...s24, ...sec24}, ['AuthMode', 'SecurityMode', 'Encryption', 'Security'], fallback: 'WPA2-PSK'),
      maxClients: _intVal({...sec24, ...s24}, ['MaxAssocNum', 'MaxClients', 'MaxStaNum'], fallback: 32),
      wpsEnabled: _boolVal(wps, ['WpsEnable', 'wps_enable', 'wps']),
      dualBandSupported: has5,
      ssid5: _strVal({...sec5, ...s5}, ['SSID', 'Ssid', 'SsidName', 'ssid']),
      password5: _strVal({...s5, ...sec5}, ['Password', 'PreSharedKey', 'WpaPsk', 'Key', 'password']),
      hidden5: _boolVal({...sec5, ...s5}, ['HideSSID', 'SsidBroadcastDisable', 'Hidden', 'hidden']),
      enabled5: _boolVal({...sec5, ...s5}, ['Enable', 'Enabled', 'WifiEnable', 'Status'], fallback: true),
      channel5: _strVal({...sec5, ...s5}, ['Channel', 'CurChannel'], fallback: 'Auto'),
      guestEnabled: _boolVal({...secGuest, ...sGuest}, ['Enable', 'Enabled', 'Status']),
      guestSsid: _strVal({...secGuest, ...sGuest}, ['SSID', 'Ssid', 'SsidName'], fallback: 'Vodafone_Guest'),
      guestPassword: _strVal({...sGuest, ...secGuest}, ['Password', 'PreSharedKey', 'WpaPsk', 'Key']),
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
      final res = await _request(
        'POST',
        endpoints['band_lock'],
        data: _protocol == _GpProtocol.webV1
            ? {'Bands': bands, 'Enable': bands.isEmpty ? 0 : 1}
            : FormData.fromMap({'bands': bands.join(',')}),
        contentType: _protocol == _GpProtocol.webV1 ? 'application/json' : null,
      );
      return _isApiSuccess(res)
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

      await Future<void>.delayed(const Duration(milliseconds: 600));
      _profile = _profile.copyWith(enableTelnet: true);
      final host = _extractCleanHost(_profile.host);
      var open = await TelnetRouterHelper.isPortReachable(host, _profile.telnetPort);
      if (!open && _profile.telnetPort != 2323) {
        final open2323 = await TelnetRouterHelper.isPortReachable(host, 2323);
        if (open2323) {
          _profile = _profile.copyWith(telnetPort: 2323);
          open = true;
        }
      }
      await _detectRuntimeCapabilities();

      if (open) {
        return DriverActionResult.ok(
          'قبل الراوتر تفعيل TelnetServiceEnable والمنفذ ${_profile.telnetPort} متاح الآن على الشبكة المحلية (LAN). افتح "إعداد وفحص اتصال جسر Telnet" لتأكيد بيانات الدخول.',
          'Router accepted TelnetServiceEnable and port ${_profile.telnetPort} is reachable on LAN. Open "Configure & Test Telnet Bridge" to verify credentials.',
        );
      }
      return DriverActionResult.ok(
        'قبل الراوتر أمر TelnetServiceEnable، لكن المنفذ ${_profile.telnetPort} لم يستجب بعد على LAN. انتظر ثوانٍ أو جرّب فحص المنفذ من زر الإعداد أدناه.',
        'Router accepted TelnetServiceEnable, but port ${_profile.telnetPort} is not reachable on LAN yet. Wait a moment or test from the configure sheet below.',
      );
    } catch (e) {
      return DriverActionResult.fail('خطأ أثناء تعديل Telnet: $e', 'Error updating Telnet: $e');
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
