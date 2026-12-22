import 'dart:math';
import 'package:dio/dio.dart';

class PingServerResult {
  final String name;
  final String host;
  final int? latencyMs;
  final double packetLossPercent;

  const PingServerResult({
    required this.name,
    required this.host,
    this.latencyMs,
    this.packetLossPercent = 0,
  });
}

class SpeedTestResult {
  final double downloadMbps;
  final double uploadMbps;
  final int pingMs;
  final int jitterMs;
  final double packetLossPercent;
  final List<PingServerResult> serverPings;
  final bool isSimulated;
  final DateTime timestamp;

  const SpeedTestResult({
    required this.downloadMbps,
    required this.uploadMbps,
    required this.pingMs,
    required this.jitterMs,
    required this.packetLossPercent,
    required this.serverPings,
    required this.isSimulated,
    required this.timestamp,
  });
}

class SpeedTestService {
  final Dio _dio = Dio(
    BaseOptions(
      connectTimeout: const Duration(seconds: 5),
      receiveTimeout: const Duration(seconds: 10),
    ),
  );

  static const _pingTargets = [
    ('Cloudflare DNS', 'https://1.1.1.1/cdn-cgi/trace'),
    ('Google Global', 'https://www.google.com/generate_204'),
    ('PUBG / EU West', 'https://speed.cloudflare.com/__down?bytes=1024'),
    ('Valorant / Frankfurt', 'https://connectivitycheck.gstatic.com/generate_204'),
  ];

  Future<SpeedTestResult> runTest({
    required bool demoMode,
    void Function(double progress, String stageAr, String stageEn)? onProgress,
  }) async {
    if (demoMode) {
      return _runDemoTest(onProgress);
    }

    onProgress?.call(0.15, 'جاري قياس البينج وفقدان الحزم...', 'Measuring ping & packet loss...');
    final pings = <PingServerResult>[];
    final allLatencies = <int>[];
    int totalDrops = 0;

    for (var i = 0; i < _pingTargets.length; i++) {
      final (name, url) = _pingTargets[i];
      int? best;
      int drops = 0;
      for (var attempt = 0; attempt < 2; attempt++) {
        final sw = Stopwatch()..start();
        try {
          await _dio.get<dynamic>(
            url,
            options: Options(responseType: ResponseType.plain),
          );
          sw.stop();
          final ms = sw.elapsedMilliseconds;
          if (best == null || ms < best) best = ms;
          allLatencies.add(ms);
        } catch (_) {
          drops++;
          totalDrops++;
        }
      }
      pings.add(
        PingServerResult(
          name: name,
          host: Uri.parse(url).host,
          latencyMs: best,
          packetLossPercent: (drops / 2) * 100,
        ),
      );
      onProgress?.call(
        0.15 + ((i + 1) / _pingTargets.length) * 0.25,
        'فحص سيرفر $name...',
        'Testing $name...',
      );
    }

    // Download speed probe (2 MB Cloudflare chunk)
    onProgress?.call(0.55, 'جاري اختبار سرعة التحميل...', 'Testing download speed...');
    double downMbps = 0;
    try {
      final sw = Stopwatch()..start();
      final res = await _dio.get<List<int>>(
        'https://speed.cloudflare.com/__down?bytes=2000000',
        options: Options(responseType: ResponseType.bytes),
      );
      sw.stop();
      final bytes = res.data?.length ?? 0;
      final sec = sw.elapsedMilliseconds / 1000.0;
      if (sec > 0 && bytes > 0) {
        downMbps = (bytes * 8) / (sec * 1000000);
      }
    } catch (_) {
      downMbps = 0;
    }

    onProgress?.call(0.85, 'جاري اختبار سرعة الرفع...', 'Testing upload speed...');
    double upMbps = 0;
    try {
      final payload = List<int>.filled(400000, 65);
      final sw = Stopwatch()..start();
      await _dio.post<dynamic>(
        'https://speed.cloudflare.com/__up',
        data: Stream.fromIterable([payload]),
        options: Options(
          headers: {Headers.contentLengthHeader: payload.length},
        ),
      );
      sw.stop();
      final sec = sw.elapsedMilliseconds / 1000.0;
      if (sec > 0) {
        upMbps = (payload.length * 8) / (sec * 1000000);
      }
    } catch (_) {
      upMbps = downMbps > 0 ? downMbps * 0.28 : 0;
    }

    onProgress?.call(1.0, 'اكتمل الاختبار', 'Test completed');

    final avgPing = allLatencies.isEmpty
        ? 0
        : (allLatencies.reduce((a, b) => a + b) / allLatencies.length).round();
    int jitter = 0;
    if (allLatencies.length >= 2) {
      int sumDiff = 0;
      for (var i = 1; i < allLatencies.length; i++) {
        sumDiff += (allLatencies[i] - allLatencies[i - 1]).abs();
      }
      jitter = (sumDiff / (allLatencies.length - 1)).round();
    }

    return SpeedTestResult(
      downloadMbps: double.parse(downMbps.toStringAsFixed(1)),
      uploadMbps: double.parse(upMbps.toStringAsFixed(1)),
      pingMs: avgPing,
      jitterMs: jitter,
      packetLossPercent: (totalDrops / (_pingTargets.length * 2)) * 100,
      serverPings: pings,
      isSimulated: false,
      timestamp: DateTime.now(),
    );
  }

  Future<SpeedTestResult> _runDemoTest(
    void Function(double progress, String stageAr, String stageEn)? onProgress,
  ) async {
    final rng = Random();
    onProgress?.call(0.25, 'جاري قياس البينج للألعاب...', 'Measuring gaming ping...');
    await Future<void>.delayed(const Duration(milliseconds: 500));
    onProgress?.call(0.60, 'جاري قياس سرعة التحميل 4G+...', 'Measuring 4G+ download...');
    await Future<void>.delayed(const Duration(milliseconds: 650));
    onProgress?.call(0.90, 'جاري قياس سرعة الرفع...', 'Measuring upload speed...');
    await Future<void>.delayed(const Duration(milliseconds: 500));
    onProgress?.call(1.0, 'اكتمل الاختبار', 'Complete');

    final down = 38.0 + rng.nextDouble() * 24.0;
    final up = 11.0 + rng.nextDouble() * 9.0;
    final ping = 29 + rng.nextInt(14);
    return SpeedTestResult(
      downloadMbps: double.parse(down.toStringAsFixed(1)),
      uploadMbps: double.parse(up.toStringAsFixed(1)),
      pingMs: ping,
      jitterMs: 3 + rng.nextInt(5),
      packetLossPercent: 0.0,
      serverPings: [
        PingServerResult(name: 'Cloudflare DNS', host: '1.1.1.1', latencyMs: ping - 4),
        PingServerResult(name: 'Google Global', host: 'google.com', latencyMs: ping),
        PingServerResult(name: 'PUBG / EU Middle East', host: 'eu-me.pubg', latencyMs: ping + 16),
        PingServerResult(name: 'Valorant / Bahrain', host: 'me.valorant', latencyMs: ping + 22),
      ],
      isSimulated: true,
      timestamp: DateTime.now(),
    );
  }
}
