import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:webview_flutter/webview_flutter.dart';

import '../../providers/app_controller.dart';

class RouterWebViewScreen extends StatefulWidget {
  final String initialUrl;

  const RouterWebViewScreen({super.key, required this.initialUrl});

  @override
  State<RouterWebViewScreen> createState() => _RouterWebViewScreenState();
}

class _RouterWebViewScreenState extends State<RouterWebViewScreen> {
  WebViewController? _controller;
  int _progress = 0;

  @override
  void initState() {
    super.initState();
    if (!kIsWeb) {
      final c = WebViewController()
        ..setJavaScriptMode(JavaScriptMode.unrestricted)
        ..setNavigationDelegate(
          NavigationDelegate(
            onProgress: (p) {
              if (mounted) setState(() => _progress = p);
            },
          ),
        )
        ..loadRequest(Uri.parse(widget.initialUrl));
      _controller = c;
    }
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
              style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800),
            ),
            Text(
              widget.initialUrl,
              style: const TextStyle(fontSize: 11, color: Colors.grey),
            ),
          ],
        ),
        actions: [
          if (_controller != null) ...[
            IconButton(
              icon: const Icon(Icons.refresh_rounded),
              onPressed: () => _controller?.reload(),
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
                          ? 'المتصفح المدمج WebView يعمل مباشرة على أندرويد و iOS.\nعلى المتصفح يمكنك فتح ${widget.initialUrl} في تبويب جديد.'
                          : 'Embedded WebView runs natively on Android & iOS.\nOn Web, open ${widget.initialUrl} in a new browser tab.',
                      textAlign: TextAlign.center,
                    ),
                  ],
                ),
              ),
            )
          : Column(
              children: [
                if (_progress < 100)
                  LinearProgressIndicator(value: _progress / 100),
                Expanded(child: WebViewWidget(controller: _controller!)),
              ],
            ),
    );
  }
}
