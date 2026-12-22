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
        // Allow self-signed HTTPS certificates ONLY on local LAN private IPs
        return host.startsWith('192.168.') ||
            host.startsWith('10.') ||
            host.startsWith('172.') ||
            host == 'localhost' ||
            host == '127.0.0.1';
      };
      return client;
    },
  );
}
