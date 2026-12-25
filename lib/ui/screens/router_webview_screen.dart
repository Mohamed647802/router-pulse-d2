import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import 'package:webview_flutter/webview_flutter.dart';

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

  const RouterWebViewScreen({super.key, required this.initialUrl});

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
  if (window.__rpSnifferInstalled) return;
  window.__rpSnifferInstalled = true;

  function redact(str) {
    if (!str) return '';
    try {
      var s = String(str);
      s = s.replace(/"(password|passwd|psk|psk_24g|psk_5g|guest_key|key|pwd|Authorization|authorization|token)"\s*:\s*"[^"]*"/gi, '"$1":"***"');
      s = s.replace(/(password|passwd|psk|key|pwd)=([^&\s]+)/gi, '$1=***');
      return s.slice(0, 320);
    } catch (e) {
      return '';
    }
  }

  function summarizeResponse(text) {
    if (!text) return '';
    try {
      var parsed = JSON.parse(text);
      if (parsed && typeof parsed === 'object') {
        var topKeys = Object.keys(parsed).slice(0, 12);
        var dataKeys = (parsed.data && typeof parsed.data === 'object') ? Object.keys(parsed.data).slice(0, 16) : [];
        return 'JSON keys=' + JSON.stringify(topKeys) + (dataKeys.length ? ' dataKeys=' + JSON.stringify(dataKeys) : '');
      }
    } catch (e) {}
    return redact(text);
  }

  function emit(payload) {
    try {
      if (window.RouterApiSniffer && window.RouterApiSniffer.postMessage) {
        window.RouterApiSniffer.postMessage(JSON.stringify(payload));
      }
    } catch (e) {}
  }

  var origFetch = window.fetch;
  if (origFetch) {
    window.fetch = function(input, init) {
      var url = typeof input === 'string' ? input : (input && input.url ? input.url : '');
      var method = (init && init.method) ? init.method : ((input && input.method) ? input.method : 'GET');
      var reqBody = (init && init.body) ? redact(init.body) : '';
      return origFetch.apply(this, arguments).then(function(res) {
        try {
          var clone = res.clone();
          clone.text().then(function(txt) {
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
  var origSend = XMLHttpRequest.prototype.send;
  XMLHttpRequest.prototype.open = function(method, url) {
    this.__rpMethod = method ? String(method).toUpperCase() : 'GET';
    this.__rpUrl = url ? String(url) : '';
    return origOpen.apply(this, arguments);
  };
  XMLHttpRequest.prototype.send = function(body) {
    var xhr = this;
    var reqBody = body ? redact(body) : '';
    xhr.addEventListener('loadend', function() {
      try {
        emit({
          method: xhr.__rpMethod || 'GET',
          url: xhr.__rpUrl || '',
          status: xhr.status || 0,
          request: reqBody,
          response: summarizeResponse(xhr.responseText || '')
        });
      } catch (e) {}
    });
    return origSend.apply(this, arguments);
  };
})();
''';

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
      final c = WebViewController()
        ..setJavaScriptMode(JavaScriptMode.unrestricted)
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
                  _loadError = null;
                });
              }
            },
            onPageFinished: (url) {
              if (mounted) setState(() => _currentUrl = url);
              _controller?.runJavaScript(_snifferScript());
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
      _controller = c;
    }
  }

  void _handleSnifferMessage(JavaScriptMessage msg) {
    try {
      final decoded = jsonDecode(msg.message);
      if (decoded is! Map) return;
      final url = decoded['url']?.toString() ?? '';
      if (url.isEmpty ||
          url.endsWith('.js') ||
          url.endsWith('.css') ||
          url.endsWith('.png') ||
          url.endsWith('.svg') ||
          url.endsWith('.woff2')) {
        return;
      }
      final call = CapturedApiCall(
        timestamp: DateTime.now(),
        method: decoded['method']?.toString() ?? 'GET',
        url: url,
        status: decoded['status'] is int
            ? decoded['status'] as int
            : int.tryParse(decoded['status']?.toString() ?? ''),
        requestPreview: decoded['request']?.toString() ?? '',
        responsePreview: decoded['response']?.toString() ?? '',
      );
      if (mounted) {
        setState(() {
          _captured.insert(0, call);
          if (_captured.length > 100) _captured.removeLast();
        });
      }
    } catch (_) {}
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
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              ar ? 'صفحة الراوتر الأصلية' : 'Native Router Admin',
              style: const TextStyle(fontSize: 15.5, fontWeight: FontWeight.w800),
            ),
            Text(
              _currentUrl,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 11, color: Colors.grey),
            ),
          ],
        ),
        actions: [
          if (_controller != null) ...[
            TextButton(
              onPressed: () {
                _triedHttpFallback = true;
                _switchScheme(!_useHttps);
              },
              child: Text(
                _useHttps ? 'HTTPS' : 'HTTP',
                style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 12),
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
            IconButton(
              icon: const Icon(Icons.refresh_rounded),
              onPressed: () {
                setState(() => _loadError = null);
                _controller?.reload();
              },
            ),
          ],
        ],
      ),
      body: kIsWeb || _controller == null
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
              ],
            ),
    );
  }
}
