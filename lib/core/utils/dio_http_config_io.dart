import 'dart:io';
import 'package:dio/dio.dart';
import 'package:dio/io.dart';

void configureLocalRouterDio(Dio dio, {bool allowSelfSignedCert = true}) {
  if (!allowSelfSignedCert) return;
  dio.httpClientAdapter = IOHttpClientAdapter(
    createHttpClient: () {
      final client = HttpClient();
      client.connectionTimeout = const Duration(seconds: 8);
      client.badCertificateCallback =
          (X509Certificate cert, String host, int port) {
        // Allow self-signed HTTPS certificates ONLY on local LAN private hosts
        final h = host.toLowerCase().trim();
        if (h == 'localhost' ||
            h == '127.0.0.1' ||
            h == 'greenpacketdevice.com') {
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
      };
      return client;
    },
  );
}
