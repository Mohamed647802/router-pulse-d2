import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import 'package:webview_flutter/webview_flutter.dart';
import 'package:webview_flutter_android/webview_flutter_android.dart';

import '../../core/theme/app_theme.dart';
import '../../providers/app_controller.dart';
import '../widgets/common_widgets.dart';

class CapturedApiCall {
  final DateTime timestamp;
  final String method;
  final String url;
  final int? status;
  final String requestPreview;
  final String responsePreview;

  const CapturedApiCall({
    required this.timestamp,
    required this.method,
    required this.url,
    this.status,
    this.requestPreview = '',
    this.responsePreview = '',
  });

  Map<String, dynamic> toJson() => {
        'timestamp': timestamp.toIso8601String(),
        'method': method,
        'url': url,
        'status': status,
        'request': requestPreview,
        'response': responsePreview,
      };
}

class RouterWebViewScreen extends StatefulWidget {
  final String initialUrl;
  final List<String> helperMacs;
  final String? helperTitle;

  const RouterWebViewScreen({
    super.key,
    required this.initialUrl,
    this.helperMacs = const [],
    this.helperTitle,
  });

  @override
  State<RouterWebViewScreen> createState() => _RouterWebViewScreenState();
}

class _RouterWebViewScreenState extends State<RouterWebViewScreen> {
  WebViewController? _controller;
  late String _host;
  late bool _useHttps;
  late String _currentUrl;
  bool _triedHttpFallback = false;
  int _progress = 0;
  String? _loadError;
  final List<CapturedApiCall> _captured = [];
  String? _capturedAuthToken;
  String? _capturedCookie;
  bool _sessionDetected = false;
  bool _adoptingSession = false;
  bool _organizedMobileMode = true;
  bool _hideSessionBanner = false;
  bool _learnedSchemaThisSession = false;

  static bool _isTrustedLocalHost(String host) {
    final h = host.toLowerCase().trim();
    if (h == 'localhost' || h == '127.0.0.1' || h == 'greenpacketdevice.com') {
      return true;
    }
    if (h.startsWith('192.168.') || h.startsWith('10.')) {
      return true;
    }
    final m172 = RegExp(r'^172\.(\d{1,3})\.').firstMatch(h);
    if (m172 != null) {
      final oct = int.tryParse(m172.group(1) ?? '');
      if (oct != null && oct >= 16 && oct <= 31) return true;
    }
    return false;
  }

  static String _snifferScript() => r'''
(function() {
  if (window.__rpSnifferInstalled) {
    if (window.__rpEmitStoredAuth) window.__rpEmitStoredAuth();
    return;
  }
  window.__rpSnifferInstalled = true;

  function redact(str) {
    if (!str) return '';
    try {
      var s = String(str);
      s = s.replace(/"(password|passwd|psk|psk_24g|psk_5g|guest_key|key|pwd|Authorization|authorization|token)"\s*:\s*"[^"]*"/gi, '"$1":"***"');
      s = s.replace(/(password|passwd|psk|key|pwd|token)=([^&\s]+)/gi, '$1=***');
      return s.slice(0, 320);
    } catch (e) {
      return '';
    }
  }

  function cleanToken(val) {
    if (val === null || val === undefined) return '';
    var s = String(val).trim();
    if (!s || s === 'null' || s === 'undefined') return '';
    var q = s.match(/^"(.+)"$/);
    if (q) s = q[1].trim();
    if (!s || s === 'null' || s === 'undefined') return '';
    return s;
  }

  function extractTokenFromObject(obj) {
    if (!obj || typeof obj !== 'object') return '';
    var direct = obj.Authorization || obj.authorization || obj.token || obj.access_token || obj.authToken;
    if (direct && typeof direct === 'string') return cleanToken(direct);
    if (obj.data && typeof obj.data === 'object') {
      var nested = extractTokenFromObject(obj.data);
      if (nested) return nested;
    }
    return '';
  }

  function emit(payload) {
    try {
      if (window.RouterApiSniffer && window.RouterApiSniffer.postMessage) {
        window.RouterApiSniffer.postMessage(JSON.stringify(payload));
      }
    } catch (e) {}
  }

  function emitAuth(token) {
    try {
      var cleaned = cleanToken(token);
      var ck = '';
      try { ck = document.cookie || ''; } catch (e) {}
      if (cleaned || (ck && ck.trim())) {
        emit({
          type: 'auth',
          token: cleaned,
          cookie: ck
        });
      }
    } catch (e) {}
  }

  function findStoredToken() {
    var stores = [];
    try { if (window.sessionStorage) stores.push(window.sessionStorage); } catch (e) {}
    try { if (window.localStorage) stores.push(window.localStorage); } catch (e) {}
    for (var s = 0; s < stores.length; s++) {
      var st = stores[s];
      try {
        for (var i = 0; i < st.length; i++) {
          var k = st.key(i) || '';
          var raw = st.getItem(k);
          if (!raw) continue;
          if (/auth|token|session/i.test(k)) {
            var v = cleanToken(raw);
            if (v.length >= 8 && v.length <= 512 && v[0] !== '{') {
              return v;
            }
          }
          if (/auth|token|session|user|vuex|store/i.test(k)) {
            try {
              var parsed = JSON.parse(raw);
              var found = extractTokenFromObject(parsed);
              if (found && found.length >= 8 && found.length <= 512) {
                return found;
              }
            } catch (e) {}
          }
        }
      } catch (e) {}
    }
    return '';
  }

  window.__rpFindStoredAuthJson = function() {
    var ck = '';
    try { ck = document.cookie || ''; } catch (e) {}
    return JSON.stringify({
      token: findStoredToken(),
      cookie: ck
    });
  };

  window.__rpEmitStoredAuth = function() {
    emitAuth(findStoredToken());
  };

  try {
    window.addEventListener('hashchange', function() {
      window.__rpEmitStoredAuth();
    });
  } catch (e) {}

  function readAuthHeader(headers) {
    if (!headers) return '';
    try {
      if (typeof headers.get === 'function') {
        return headers.get('Authorization') || headers.get('authorization') || '';
      }
      if (Array.isArray(headers)) {
        for (var i = 0; i < headers.length; i++) {
          var pair = headers[i];
          if (pair && pair.length >= 2 && /^authorization$/i.test(String(pair[0]))) {
            return String(pair[1] || '');
          }
        }
      } else if (typeof headers === 'object') {
        var keys = Object.keys(headers);
        for (var j = 0; j < keys.length; j++) {
          if (/^authorization$/i.test(keys[j])) {
            return String(headers[keys[j]] || '');
          }
        }
      }
    } catch (e) {}
    return '';
  }

  function tryEmitLoginResponseToken(url, text) {
    try {
      var u = String(url || '');
      if (u.indexOf('/user/login') === -1 && u.indexOf('/user/forcelogin') === -1) return;
      var parsed = JSON.parse(text);
      var tok = extractTokenFromObject(parsed);
      if (tok) emitAuth(tok);
    } catch (e) {}
  }

  function summarizeResponse(text) {
    if (!text) return '';
    try {
      var parsed = JSON.parse(text);
      if (parsed && typeof parsed === 'object') {
        var topKeys = Object.keys(parsed).slice(0, 12);
        var parts = ['JSON keys=' + JSON.stringify(topKeys)];
        var data = parsed.data;
        if (data && typeof data === 'object') {
          var dataKeys = Object.keys(data).slice(0, 16);
          if (dataKeys.length) parts.push('dataKeys=' + JSON.stringify(dataKeys));
          for (var i = 0; i < dataKeys.length; i++) {
            var dk = dataKeys[i];
            var dv = data[dk];
            if (Array.isArray(dv) && dv.length > 0 && dv[0] && typeof dv[0] === 'object') {
              parts.push(dk + '[0] keys=' + JSON.stringify(Object.keys(dv[0]).slice(0, 16)));
            } else if (dv && typeof dv === 'object' && !Array.isArray(dv)) {
              var nested = Object.keys(dv).slice(0, 16);
              if (nested.length) parts.push(dk + ' keys=' + JSON.stringify(nested));
            }
          }
        }
        return parts.join(' ').slice(0, 600);
      }
    } catch (e) {}
    return redact(text);
  }

  function tryEmitLearnedMacSchema(method, url, rawBody, status, resText) {
    try {
      var m = String(method || '').toUpperCase();
      if (m !== 'POST' && m !== 'PUT' && m !== 'DELETE') return;
      if (status < 200 || status >= 300) return;
      var u = String(url || '');
      if (!/macfilter|macblackwhile|accesslist|maclist/i.test(u)) return;
      if (!rawBody) return;
      if (resText) {
        try {
          var parsedRes = JSON.parse(resText);
          if (parsedRes && typeof parsedRes === 'object' && parsedRes.code !== undefined && parsedRes.code !== null) {
            var codeVal = String(parsedRes.code).toLowerCase();
            if (codeVal !== '0' && codeVal !== '200' && codeVal !== 'ok') return;
          }
        } catch (e) {}
      }
      emit({
        type: 'learned_mac_schema',
        method: m,
        url: u,
        requestRaw: String(rawBody).slice(0, 2000),
        responsePreview: summarizeResponse(resText)
      });
    } catch (e) {}
  }

  var origFetch = window.fetch;
  if (origFetch) {
    window.fetch = function(input, init) {
      var url = typeof input === 'string' ? input : (input && input.url ? input.url : '');
      var method = (init && init.method) ? init.method : ((input && input.method) ? input.method : 'GET');
      var rawBodyStr = '';
      try {
        if (init && init.body) rawBodyStr = typeof init.body === 'string' ? init.body : JSON.stringify(init.body);
      } catch (e) {}
      var reqBody = rawBodyStr ? redact(rawBodyStr) : '';
      var authVal = readAuthHeader(init && init.headers) || readAuthHeader(input && input.headers);
      if (authVal) emitAuth(authVal);
      return origFetch.apply(this, arguments).then(function(res) {
        try {
          if (res.status >= 200 && res.status < 300 && String(url).indexOf('/web/v1/') !== -1 && String(url).indexOf('/user/login') === -1) {
            emitAuth(authVal || findStoredToken());
          }
          var clone = res.clone();
          clone.text().then(function(txt) {
            if (res.status >= 200 && res.status < 300) {
              tryEmitLoginResponseToken(url, txt);
              tryEmitLearnedMacSchema(method, url, rawBodyStr, res.status, txt);
            }
            emit({
              method: String(method).toUpperCase(),
              url: String(url),
              status: res.status,
              request: reqBody,
              response: summarizeResponse(txt)
            });
          }).catch(function(){});
        } catch (e) {}
        return res;
      });
    };
  }

  var origOpen = XMLHttpRequest.prototype.open;
  var origSetHeader = XMLHttpRequest.prototype.setRequestHeader;
  var origSend = XMLHttpRequest.prototype.send;
  XMLHttpRequest.prototype.open = function(method, url) {
    this.__rpMethod = method ? String(method).toUpperCase() : 'GET';
    this.__rpUrl = url ? String(url) : '';
    this.__rpAuth = '';
    return origOpen.apply(this, arguments);
  };
  XMLHttpRequest.prototype.setRequestHeader = function(header, value) {
    try {
      if (/^authorization$/i.test(String(header || '')) && value) {
        this.__rpAuth = String(value);
        emitAuth(this.__rpAuth);
      }
    } catch (e) {}
    return origSetHeader.apply(this, arguments);
  };
  XMLHttpRequest.prototype.send = function(body) {
    var xhr = this;
    var rawBodyStr = '';
    try {
      if (body) rawBodyStr = typeof body === 'string' ? body : String(body);
    } catch (e) {}
    var reqBody = rawBodyStr ? redact(rawBodyStr) : '';
    xhr.addEventListener('loadend', function() {
      try {
        var rtxt = xhr.responseText || '';
        if (xhr.status >= 200 && xhr.status < 300) {
          tryEmitLoginResponseToken(xhr.__rpUrl || '', rtxt);
          tryEmitLearnedMacSchema(xhr.__rpMethod || 'GET', xhr.__rpUrl || '', rawBodyStr, xhr.status, rtxt);
          if (String(xhr.__rpUrl || '').indexOf('/web/v1/') !== -1 && String(xhr.__rpUrl || '').indexOf('/user/login') === -1) {
            emitAuth(xhr.__rpAuth || findStoredToken());
          }
        }
        emit({
          method: xhr.__rpMethod || 'GET',
          url: xhr.__rpUrl || '',
          status: xhr.status || 0,
          request: reqBody,
          response: summarizeResponse(rtxt)
        });
      } catch (e) {}
    });
    return origSend.apply(this, arguments);
  };

  window.__rpEmitStoredAuth();
})();
''';

  static String _layoutAdapterScript(bool mobileMode) {
    if (!mobileMode) {
      return r'''
(function() {
  var st = document.getElementById('rp-mobile-layout');
  if (st) st.remove();
  var btn = document.getElementById('rp-menu-toggle-btn');
  if (btn) btn.remove();
  var hidden = document.querySelectorAll('[data-rp-hidden="1"]');
  for (var i = 0; i < hidden.length; i++) {
    hidden[i].style.display = hidden[i].getAttribute('data-rp-prev-display') || '';
    hidden[i].removeAttribute('data-rp-hidden');
    hidden[i].removeAttribute('data-rp-prev-display');
  }
  var vp = document.querySelector('meta[name="viewport"]');
  if (!vp) {
    vp = document.createElement('meta');
    vp.name = 'viewport';
    document.head.appendChild(vp);
  }
  vp.content = 'width=1180, initial-scale=0.33, minimum-scale=0.25, maximum-scale=3.0, user-scalable=yes';
})();
''';
    }
    return r'''
(function() {
  var vp = document.querySelector('meta[name="viewport"]');
  if (!vp) {
    vp = document.createElement('meta');
    vp.name = 'viewport';
    document.head.appendChild(vp);
  }
  vp.content = 'width=device-width, initial-scale=1.0, maximum-scale=3.0, user-scalable=yes';

  var style = document.getElementById('rp-mobile-layout');
  if (!style) {
    style = document.createElement('style');
    style.id = 'rp-mobile-layout';
    document.head.appendChild(style);
  }
  style.textContent = [
    'html, body { max-width: 100vw !important; overflow-x: hidden !important; box-sizing: border-box !important; }',
    '*, *::before, *::after { box-sizing: border-box !important; }',
    '#app, .el-container, .main-wrapper, .content-wrapper, .layout-container { width: 100% !important; max-width: 100vw !important; min-width: 0 !important; flex-direction: column !important; display: block !important; overflow-x: hidden !important; }',
    'aside, .el-aside, [class*="sidebar"], [class*="left-menu"], [class*="leftMenu"], .menu-wrapper, .nav-left, .left-nav { width: 100% !important; max-width: 100% !important; min-width: 0 !important; height: auto !important; float: none !important; position: static !important; }',
    'main, .el-main, [class*="right-content"], [class*="content-right"], [class*="main-content"], .right-panel { width: 100% !important; max-width: 100% !important; min-width: 0 !important; margin-left: 0 !important; margin-right: 0 !important; padding: 10px !important; float: none !important; position: static !important; }',
    'header, .el-header, .top-nav, .nav-bar, .navbar, .header-nav { width: 100% !important; max-width: 100vw !important; overflow-x: auto !important; white-space: nowrap !important; height: auto !important; min-height: 44px !important; }',
    '.el-menu--horizontal, .nav-tabs, [class*="top-menu"], [class*="navMenu"] { display: flex !important; flex-wrap: nowrap !important; overflow-x: auto !important; width: 100% !important; }',
    '.el-menu--horizontal > *, .nav-tabs > * { flex: 0 0 auto !important; }',
    'table, .el-table, .el-table__body-wrapper { display: block !important; width: 100% !important; max-width: 100vw !important; overflow-x: auto !important; }',
    '.el-form-item { display: block !important; width: 100% !important; margin-bottom: 10px !important; }',
    '.el-form-item__label { float: none !important; width: auto !important; text-align: start !important; display: block !important; line-height: 1.5 !important; }',
    '.el-form-item__content { margin-left: 0 !important; margin-right: 0 !important; width: 100% !important; }',
    '.el-input, .el-select, input[type="text"], input[type="password"], select, textarea { max-width: 100% !important; width: 100% !important; }',
    'button, .el-button { position: static !important; margin: 4px 2px !important; max-width: 100% !important; white-space: normal !important; }',
    '.el-dialog, .el-message-box { width: 94vw !important; max-width: 94vw !important; }',
    '#rp-menu-toggle-btn { display: block; width: 100%; padding: 10px 14px; background: #1e2430; color: #fff; border: none; border-bottom: 2px solid #e60000; font-size: 14px; font-weight: 700; text-align: center; cursor: pointer; }'
  ].join('\n');

  function findSidebars() {
    var list = document.querySelectorAll('aside, .el-aside, [class*="sidebar"], [class*="left-menu"], [class*="leftMenu"], .menu-wrapper, .nav-left, .left-nav');
    var result = [];
    for (var i = 0; i < list.length; i++) {
      var el = list[i];
      if (el.offsetHeight > 40 || el.querySelectorAll('li, a').length >= 3) {
        result.push(el);
      }
    }
    return result;
  }

  function setSidebarsCollapsed(collapsed) {
    var bars = findSidebars();
    for (var i = 0; i < bars.length; i++) {
      var el = bars[i];
      if (collapsed) {
        if (!el.hasAttribute('data-rp-prev-display')) {
          el.setAttribute('data-rp-prev-display', el.style.display || '');
        }
        el.setAttribute('data-rp-hidden', '1');
        el.style.display = 'none';
      } else {
        el.style.display = el.getAttribute('data-rp-prev-display') || '';
        el.removeAttribute('data-rp-hidden');
      }
    }
    var btn = document.getElementById('rp-menu-toggle-btn');
    if (btn) {
      btn.textContent = collapsed ? '☰ القائمة / Router Menu' : '✕ إخفاء القائمة / Hide Menu';
    }
  }

  function ensureToggle() {
    var bars = findSidebars();
    if (!bars.length) return;
    var first = bars[0];
    var btn = document.getElementById('rp-menu-toggle-btn');
    if (!btn) {
      btn = document.createElement('button');
      btn.id = 'rp-menu-toggle-btn';
      btn.type = 'button';
      btn.setAttribute('data-collapsed', '0');
      btn.textContent = '✕ إخفاء القائمة / Hide Menu';
      btn.addEventListener('click', function() {
        var nowCollapsed = btn.getAttribute('data-collapsed') === '1';
        btn.setAttribute('data-collapsed', nowCollapsed ? '0' : '1');
        setSidebarsCollapsed(!nowCollapsed);
      });
      if (first.parentNode) {
        first.parentNode.insertBefore(btn, first);
      }
    }
    // Auto-collapse sidebar when user taps a leaf navigation item
    for (var i = 0; i < bars.length; i++) {
      var items = bars[i].querySelectorAll('li.el-menu-item, a, [role="menuitem"]');
      for (var j = 0; j < items.length; j++) {
        if (items[j].getAttribute('data-rp-bound') === '1') continue;
        items[j].setAttribute('data-rp-bound', '1');
        items[j].addEventListener('click', function() {
          if (this.classList && this.classList.contains('el-submenu__title')) return;
          setTimeout(function() {
            var b = document.getElementById('rp-menu-toggle-btn');
            if (b) {
              b.setAttribute('data-collapsed', '1');
              setSidebarsCollapsed(true);
            }
          }, 150);
        });
      }
    }
  }

  ensureToggle();
  if (!window.__rpLayoutObserverInstalled) {
    window.__rpLayoutObserverInstalled = true;
    window.addEventListener('hashchange', function() {
      setTimeout(ensureToggle, 250);
    });
    try {
      var obs = new MutationObserver(function() {
        if (document.getElementById('rp-mobile-layout')) ensureToggle();
      });
      obs.observe(document.body, { childList: true, subtree: true });
    } catch (e) {}
  }
})();
''';
  }

  void _syncSchemeFromUrl(String url) {
    final uri = Uri.tryParse(url);
    if (uri == null) return;
    if (uri.scheme == 'https') {
      _useHttps = true;
    } else if (uri.scheme == 'http') {
      _useHttps = false;
    }
  }

  @override
  void initState() {
    super.initState();
    final raw = widget.initialUrl.trim();
    final cleanHost = raw
        .replaceFirst(RegExp(r'^https?://', caseSensitive: false), '')
        .replaceAll(RegExp(r'/.*$'), '');
    _host = cleanHost.isEmpty ? '192.168.0.1' : cleanHost;
    // Always prefer HTTPS first for Greenpacket D2-220G1
    _useHttps = true;
    _currentUrl = 'https://$_host';

    if (!kIsWeb) {
      try {
        final c = WebViewController()
          ..setJavaScriptMode(JavaScriptMode.unrestricted)
          ..enableZoom(true)
          ..addJavaScriptChannel(
            'RouterApiSniffer',
            onMessageReceived: _handleSnifferMessage,
          )
          ..setNavigationDelegate(
            NavigationDelegate(
              onProgress: (p) {
                if (mounted) setState(() => _progress = p);
              },
              onPageStarted: (url) {
                if (mounted) {
                  setState(() {
                    _currentUrl = url;
                    _syncSchemeFromUrl(url);
                    _loadError = null;
                  });
                }
              },
              onPageFinished: (url) {
                if (mounted) {
                  setState(() {
                    _currentUrl = url;
                    _syncSchemeFromUrl(url);
                  });
                }
                _controller?.runJavaScript(_snifferScript());
                _controller?.runJavaScript(_layoutAdapterScript(_organizedMobileMode));
              },
              onSslAuthError: (SslAuthError error) {
                final uri = Uri.tryParse(_currentUrl);
                final checkHost = (uri != null && uri.host.isNotEmpty) ? uri.host : _host;
                if (_isTrustedLocalHost(checkHost)) {
                  error.proceed();
                } else {
                  error.cancel();
                }
              },
              onWebResourceError: (WebResourceError error) {
                if (error.isForMainFrame != true) return;
                // If HTTPS failed at TCP/connection level (e.g. port 443 closed), try HTTP once
                final isSslErr = error.errorType == WebResourceErrorType.failedSslHandshake;
                if (_useHttps && !_triedHttpFallback && !isSslErr) {
                  _triedHttpFallback = true;
                  _switchScheme(false);
                  return;
                }
                if (mounted) {
                  setState(() {
                    _loadError = error.description;
                  });
                }
              },
            ),
          )
          ..loadRequest(Uri.parse(_currentUrl));
        if (c.platform is AndroidWebViewController) {
          final android = c.platform as AndroidWebViewController;
          android.setUseWideViewPort(true);
          android.setTextZoom(100);
        }
        _controller = c;
      } catch (_) {
        _controller = null;
      }
    }
  }

  void _handleSnifferMessage(JavaScriptMessage msg) {
    try {
      final decoded = jsonDecode(msg.message);
      if (decoded is! Map) return;

      // Keep captured auth credentials strictly in memory; never log or copy them.
      if (decoded['type'] == 'auth') {
        final rawToken = decoded['token']?.toString().trim() ?? '';
        final rawCookie = decoded['cookie']?.toString().trim() ?? '';
        var changed = false;
        if (rawToken.isNotEmpty && rawToken != _capturedAuthToken) {
          _capturedAuthToken = rawToken;
          changed = true;
        }
        if (rawCookie.isNotEmpty && rawCookie != _capturedCookie) {
          _capturedCookie = rawCookie;
          changed = true;
        }
        if (changed && mounted) {
          setState(() {});
        }
        return;
      }

      if (decoded['type'] == 'learned_mac_schema') {
        final rawUrl = decoded['url']?.toString().trim() ?? '';
        final method = decoded['method']?.toString().trim().toUpperCase() ?? 'POST';
        final rawReq = decoded['requestRaw']?.toString().trim() ?? '';
        if (rawUrl.isNotEmpty && rawReq.isNotEmpty) {
          final uri = Uri.tryParse(rawUrl);
          final relPath = uri != null && uri.path.isNotEmpty
              ? (uri.hasQuery ? '${uri.path}?${uri.query}' : uri.path)
              : rawUrl;
          final macRe = RegExp(
            r'\b([0-9A-Fa-f]{2}(?:[:\-][0-9A-Fa-f]{2}){5})\b',
          );
          final mMatch = macRe.firstMatch(rawReq);
          if (mMatch == null) return;
          final sample = mMatch.group(1)!;
          final isHyphen = sample.contains('-');
          final isUpper = sample == sample.toUpperCase();
          final String macCase = isHyphen
              ? (isUpper ? 'hyphen_upper' : 'hyphen')
              : (isUpper ? 'upper' : 'lower');
          try {
            final decodedBody = jsonDecode(rawReq);
            dynamic templatize(dynamic node) {
              if (node is String) {
                return node.replaceAll(macRe, '{{MAC}}');
              }
              if (node is List) return node.map(templatize).toList();
              if (node is Map) {
                return node.map((k, v) => MapEntry(k.toString(), templatize(v)));
              }
              return node;
            }

            final schema = <String, dynamic>{
              'url': relPath,
              'method': method,
              'macCase': macCase,
              'bodyTemplate': templatize(decodedBody),
              'learnedAt': DateTime.now().toIso8601String(),
            };
            if (mounted) {
              final ctrl = context.read<AppController>();
              ctrl.saveLearnedMacSchema(schema);
              setState(() => _learnedSchemaThisSession = true);
              ScaffoldMessenger.of(context).showSnackBar(
                SnackBar(
                  backgroundColor: AppTheme.successGreen,
                  content: Text(
                    ctrl.isArabic
                        ? 'تم تعلّم صيغة القائمة البيضاء/السوداء لراوترك تلقائياً ($method $relPath)!'
                        : 'Learned router MAC filter schema ($method $relPath)!',
                  ),
                ),
              );
            }
          } catch (_) {}
        }
        return;
      }

      final url = decoded['url']?.toString() ?? '';
      if (url.isEmpty ||
          url.endsWith('.js') ||
          url.endsWith('.css') ||
          url.endsWith('.png') ||
          url.endsWith('.svg') ||
          url.endsWith('.woff2')) {
        return;
      }
      final status = decoded['status'] is int
          ? decoded['status'] as int
          : int.tryParse(decoded['status']?.toString() ?? '');
      final call = CapturedApiCall(
        timestamp: DateTime.now(),
        method: decoded['method']?.toString() ?? 'GET',
        url: url,
        status: status,
        requestPreview: decoded['request']?.toString() ?? '',
        responsePreview: decoded['response']?.toString() ?? '',
      );
      final isAuthedWebV1Call = url.contains('/web/v1/') &&
          !url.contains('/user/login') &&
          (status ?? 0) >= 200 &&
          (status ?? 0) < 300 &&
          (_capturedAuthToken != null ||
              (_capturedCookie != null && _capturedCookie!.isNotEmpty));
      if (mounted) {
        setState(() {
          _captured.insert(0, call);
          if (_captured.length > 250) _captured.removeLast();
          if (isAuthedWebV1Call) _sessionDetected = true;
        });
      }
    } catch (_) {}
  }

  Future<void> _adoptSession(BuildContext context) async {
    if (_adoptingSession) return;
    setState(() => _adoptingSession = true);
    final ar = context.read<AppController>().isArabic;
    try {
      // Last-chance synchronous storage check if token wasn't captured during navigation.
      if ((_capturedAuthToken == null || _capturedAuthToken!.isEmpty) &&
          _controller != null) {
        try {
          final rawResult = await _controller!
              .runJavaScriptReturningResult(
                'window.__rpFindStoredAuthJson ? window.__rpFindStoredAuthJson() : "{}"',
              )
              .timeout(const Duration(milliseconds: 1500));
          var str = rawResult.toString().trim();
          if (str.startsWith('"') && str.endsWith('"')) {
            final unwrapped = jsonDecode(str);
            if (unwrapped is String) str = unwrapped;
          }
          final parsed = jsonDecode(str);
          if (parsed is Map) {
            final tok = parsed['token']?.toString().trim() ?? '';
            final ck = parsed['cookie']?.toString().trim() ?? '';
            if (tok.isNotEmpty) _capturedAuthToken = tok;
            if (ck.isNotEmpty && (_capturedCookie == null || _capturedCookie!.isEmpty)) {
              _capturedCookie = ck;
            }
          }
        } catch (_) {}
      }

      final uri = Uri.tryParse(_currentUrl);
      final effectiveHttps = uri?.scheme == 'https'
          ? true
          : (uri?.scheme == 'http' ? false : _useHttps);

      if (!context.mounted) return;
      final res = await context.read<AppController>().adoptWebViewSession(
            host: _host,
            useHttps: effectiveHttps,
            authToken: _capturedAuthToken,
            cookie: _capturedCookie,
          );
      if (!context.mounted) return;
      if (res.success) {
        Navigator.of(context).popUntil((r) => r.isFirst);
      } else {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            backgroundColor: AppTheme.dangerRed,
            content: Text(ar ? res.messageAr : res.messageEn),
          ),
        );
      }
    } catch (e) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            backgroundColor: AppTheme.dangerRed,
            content: Text(
              ar
                  ? 'تعذر الدخول المباشر للتطبيق: $e'
                  : 'Failed to open native app: $e',
            ),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _adoptingSession = false);
    }
  }

  void _switchScheme(bool https) {
    setState(() {
      _useHttps = https;
      _loadError = null;
      _currentUrl = '${https ? 'https' : 'http'}://$_host';
    });
    _controller?.loadRequest(Uri.parse(_currentUrl));
  }

  void _showCapturedApisSheet(BuildContext context, bool ar) {
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (ctx) => DraggableScrollableSheet(
        expand: false,
        initialChildSize: 0.72,
        maxChildSize: 0.92,
        builder: (ctx, scrollCtrl) => Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 10),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      ar
                          ? 'الـ APIs الملتقطة (${_captured.length})'
                          : 'Captured API Calls (${_captured.length})',
                      style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 16),
                    ),
                  ),
                  FilledButton.tonalIcon(
                    onPressed: _captured.isEmpty
                        ? null
                        : () {
                            final payload = {
                              'host': _host,
                              'scheme': _useHttps ? 'https' : 'http',
                              'capturedCount': _captured.length,
                              'calls': _captured.map((e) => e.toJson()).toList(),
                            };
                            Clipboard.setData(
                              ClipboardData(
                                text: const JsonEncoder.withIndent('  ').convert(payload),
                              ),
                            );
                            Navigator.pop(ctx);
                            ScaffoldMessenger.of(context).showSnackBar(
                              SnackBar(
                                content: Text(
                                  ar
                                      ? 'تم نسخ تقرير الـ APIs (بدون كلمات مرور)! أرسله لنا هنا.'
                                      : 'Captured API report copied (passwords redacted)!',
                                ),
                              ),
                            );
                          },
                    icon: const Icon(Icons.copy_all_rounded, size: 18),
                    label: Text(ar ? 'نسخ تقرير الـ APIs' : 'Copy API Report'),
                  ),
                ],
              ),
            ),
            const Divider(height: 1),
            Expanded(
              child: _captured.isEmpty
                  ? Center(
                      child: Padding(
                        padding: const EdgeInsets.all(24),
                        child: Text(
                          ar
                              ? 'سجّل الدخول داخل صفحة الراوتر وتنقّل بين الصفحات ليتم التقاط طلبات الـ API تلقائياً هنا (يتم إخفاء كلمات المرور تلقائياً).'
                              : 'Log into the router page and browse tabs to capture API requests here (passwords are automatically redacted).',
                          textAlign: TextAlign.center,
                          style: const TextStyle(color: Colors.grey),
                        ),
                      ),
                    )
                  : ListView.separated(
                      controller: scrollCtrl,
                      padding: const EdgeInsets.all(14),
                      itemCount: _captured.length,
                      separatorBuilder: (_, _) => const SizedBox(height: 8),
                      itemBuilder: (context, idx) {
                        final item = _captured[idx];
                        final ok = (item.status ?? 0) >= 200 && (item.status ?? 0) < 400;
                        return AppCard(
                          padding: const EdgeInsets.all(10),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                children: [
                                  StatusPill(
                                    label: '${item.method} ${item.status ?? "—"}',
                                    color: ok ? AppTheme.successGreen : AppTheme.dangerRed,
                                  ),
                                  const SizedBox(width: 8),
                                  Expanded(
                                    child: Text(
                                      item.url,
                                      style: const TextStyle(
                                        fontFamily: 'monospace',
                                        fontWeight: FontWeight.w700,
                                        fontSize: 12,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                              if (item.requestPreview.isNotEmpty) ...[
                                const SizedBox(height: 4),
                                Text(
                                  'REQ: ${item.requestPreview}',
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    fontFamily: 'monospace',
                                    fontSize: 10.5,
                                    color: Colors.grey,
                                  ),
                                ),
                              ],
                              if (item.responsePreview.isNotEmpty) ...[
                                const SizedBox(height: 2),
                                Text(
                                  'RES: ${item.responsePreview}',
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    fontFamily: 'monospace',
                                    fontSize: 10.5,
                                    color: AppTheme.cyanAccent,
                                  ),
                                ),
                              ],
                            ],
                          ),
                        );
                      },
                    ),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final ar = context.watch<AppController>().isArabic;

    return Scaffold(
      appBar: AppBar(
        titleSpacing: 8,
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              ar ? 'صفحة الراوتر' : 'Router Page',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 15.5, fontWeight: FontWeight.w800),
            ),
            Text(
              _currentUrl,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 10.5, color: Colors.grey),
            ),
          ],
        ),
        actions: [
          if (_controller != null) ...[
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 10),
              child: ActionChip(
                visualDensity: VisualDensity.compact,
                avatar: Icon(
                  _organizedMobileMode
                      ? Icons.phone_android_rounded
                      : Icons.desktop_windows_rounded,
                  size: 15,
                  color: AppTheme.vodafoneCrimson,
                ),
                label: Text(
                  _organizedMobileMode
                      ? (ar ? 'منظّم' : 'Mobile')
                      : (ar ? 'مكتب' : 'Desktop'),
                  style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w800),
                ),
                onPressed: () {
                  setState(() => _organizedMobileMode = !_organizedMobileMode);
                  _controller?.runJavaScript(_layoutAdapterScript(_organizedMobileMode));
                },
              ),
            ),
            IconButton(
              tooltip: ar ? 'الـ APIs الملتقطة' : 'Captured APIs',
              onPressed: () => _showCapturedApisSheet(context, ar),
              icon: Badge(
                isLabelVisible: _captured.isNotEmpty,
                label: Text('${_captured.length}'),
                child: const Icon(Icons.radar_rounded),
              ),
            ),
            PopupMenuButton<String>(
              onSelected: (val) {
                if (val == 'refresh') {
                  setState(() => _loadError = null);
                  _controller?.reload();
                } else if (val == 'scheme') {
                  _triedHttpFallback = true;
                  _switchScheme(!_useHttps);
                } else if (val == 'banner') {
                  setState(() => _hideSessionBanner = false);
                }
              },
              itemBuilder: (_) => [
                PopupMenuItem(
                  value: 'refresh',
                  child: Row(
                    children: [
                      const Icon(Icons.refresh_rounded, size: 18),
                      const SizedBox(width: 8),
                      Text(ar ? 'تحديث الصفحة' : 'Reload Page'),
                    ],
                  ),
                ),
                PopupMenuItem(
                  value: 'scheme',
                  child: Row(
                    children: [
                      const Icon(Icons.lock_outline_rounded, size: 18),
                      const SizedBox(width: 8),
                      Text(
                        _useHttps
                            ? (ar ? 'التبديل إلى HTTP' : 'Switch to HTTP')
                            : (ar ? 'التبديل إلى HTTPS' : 'Switch to HTTPS'),
                      ),
                    ],
                  ),
                ),
                if (_hideSessionBanner && (_capturedAuthToken != null || _sessionDetected))
                  PopupMenuItem(
                    value: 'banner',
                    child: Row(
                      children: [
                        const Icon(Icons.login_rounded, size: 18, color: AppTheme.successGreen),
                        const SizedBox(width: 8),
                        Text(ar ? 'إظهار شريط الدخول للتطبيق' : 'Show Session Banner'),
                      ],
                    ),
                  ),
              ],
            ),
          ],
        ],
      ),
      body: Column(
        children: [
          if (widget.helperMacs.isNotEmpty)
            Container(
              width: double.infinity,
              padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
              decoration: BoxDecoration(
                color: (_learnedSchemaThisSession ? AppTheme.successGreen : AppTheme.infoBlue)
                    .withValues(alpha: 0.14),
                border: Border(
                  bottom: BorderSide(
                    color: (_learnedSchemaThisSession ? AppTheme.successGreen : AppTheme.infoBlue)
                        .withValues(alpha: 0.35),
                  ),
                ),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Icon(
                        _learnedSchemaThisSession
                            ? Icons.check_circle_rounded
                            : Icons.auto_fix_high_rounded,
                        size: 16,
                        color: _learnedSchemaThisSession
                            ? AppTheme.successGreen
                            : AppTheme.infoBlue,
                      ),
                      const SizedBox(width: 6),
                      Expanded(
                        child: Text(
                          _learnedSchemaThisSession
                              ? (ar
                                  ? 'تم تعلّم صيغة راوترك بنجاح! يمكنك الآن استخدام التطبيق مباشرة.'
                                  : 'Learned your router format! You can now use the native app.')
                              : (widget.helperTitle ??
                                  (ar
                                      ? 'اضغط على أي MAC لنسخه ثم احفظ من صفحة الراوتر'
                                      : 'Tap a MAC to copy, then submit inside the router form')),
                          style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    child: Row(
                      children: [
                        for (final mac in widget.helperMacs)
                          Padding(
                            padding: const EdgeInsetsDirectional.only(end: 6),
                            child: ActionChip(
                              visualDensity: VisualDensity.compact,
                              avatar: const Icon(Icons.copy_rounded, size: 13),
                              label: Text(
                                mac,
                                style: const TextStyle(
                                  fontFamily: 'monospace',
                                  fontSize: 11,
                                  fontWeight: FontWeight.w800,
                                ),
                              ),
                              onPressed: () {
                                Clipboard.setData(ClipboardData(text: mac));
                                ScaffoldMessenger.of(context).showSnackBar(
                                  SnackBar(
                                    duration: const Duration(seconds: 2),
                                    content: Text(ar ? 'تم نسخ $mac' : 'Copied $mac'),
                                  ),
                                );
                              },
                            ),
                          ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          Expanded(
            child: kIsWeb || _controller == null
                ? Center(
                    child: Padding(
                      padding: const EdgeInsets.all(24),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const Icon(Icons.open_in_browser_rounded, size: 54, color: Colors.grey),
                          const SizedBox(height: 12),
                          Text(
                            ar
                                ? 'المتصفح المدمج WebView يعمل مباشرة على أندرويد و iOS.\nعلى المتصفح يمكنك فتح $_currentUrl في تبويب جديد.'
                                : 'Embedded WebView runs natively on Android & iOS.\nOn Web, open $_currentUrl in a new browser tab.',
                            textAlign: TextAlign.center,
                          ),
                        ],
                      ),
                    ),
                  )
                : Column(
                    children: [
                      if (_progress < 100 && _loadError == null)
                        LinearProgressIndicator(value: _progress / 100),
                      if (_loadError != null)
                        Container(
                          width: double.infinity,
                          color: AppTheme.dangerRed.withValues(alpha: 0.14),
                          padding: const EdgeInsets.all(12),
                          child: Row(
                            children: [
                              const Icon(Icons.wifi_off_rounded, color: AppTheme.dangerRed),
                              const SizedBox(width: 10),
                              Expanded(
                                child: Text(
                                  ar
                                      ? 'تعذر تحميل الصفحة ($_loadError). تأكد من إيقاف بيانات الموبايل والاتصال بواي فاي الراوتر أو بدّل HTTPS/HTTP.'
                                      : 'Failed to load page ($_loadError). Turn off mobile data or toggle HTTPS/HTTP.',
                                  style: const TextStyle(fontSize: 12),
                                ),
                              ),
                              TextButton(
                                onPressed: () {
                                  setState(() => _loadError = null);
                                  _controller?.loadRequest(Uri.parse(_currentUrl));
                                },
                                child: Text(ar ? 'إعادة' : 'Retry'),
                              ),
                            ],
                          ),
                        ),
                      Expanded(child: WebViewWidget(controller: _controller!)),
                      if ((_capturedAuthToken != null || _sessionDetected) && !_hideSessionBanner)
                        SafeArea(
                          top: false,
                          child: Container(
                            width: double.infinity,
                            padding: const EdgeInsets.fromLTRB(10, 8, 6, 10),
                            decoration: BoxDecoration(
                              color: Theme.of(context).colorScheme.surface,
                              border: Border(
                                top: BorderSide(
                                  color: AppTheme.successGreen.withValues(alpha: 0.45),
                                ),
                              ),
                            ),
                            child: Row(
                              children: [
                                Expanded(
                                  child: FilledButton.icon(
                                    style: FilledButton.styleFrom(
                                      backgroundColor: AppTheme.successGreen,
                                      foregroundColor: Colors.white,
                                      minimumSize: const Size.fromHeight(44),
                                    ),
                                    onPressed: _adoptingSession
                                        ? null
                                        : () => _adoptSession(context),
                                    icon: _adoptingSession
                                        ? const SizedBox(
                                            width: 18,
                                            height: 18,
                                            child: CircularProgressIndicator(
                                              strokeWidth: 2,
                                              color: Colors.white,
                                            ),
                                          )
                                        : const Icon(Icons.login_rounded, size: 18),
                                    label: Text(
                                      ar
                                          ? 'دخول مباشر للتطبيق بالجلسة المكتشفة'
                                          : 'Open Native App with Active Session',
                                      textAlign: TextAlign.center,
                                      style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w800),
                                    ),
                                  ),
                                ),
                                IconButton(
                                  tooltip: ar ? 'إخفاء الشريط' : 'Hide banner',
                                  onPressed: () => setState(() => _hideSessionBanner = true),
                                  icon: const Icon(Icons.close_rounded, size: 20),
                                ),
                              ],
                            ),
                          ),
                        ),
                    ],
                  ),
          ),
        ],
      ),
    );
  }
}
