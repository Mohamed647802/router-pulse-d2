import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/theme/app_theme.dart';
import '../../providers/app_controller.dart';
import '../../services/speed_test_service.dart';
import '../widgets/common_widgets.dart';

class SpeedTestScreen extends StatefulWidget {
  const SpeedTestScreen({super.key});

  @override
  State<SpeedTestScreen> createState() => _SpeedTestScreenState();
}

class _SpeedTestScreenState extends State<SpeedTestScreen> {
  final SpeedTestService _service = SpeedTestService();
  bool _running = false;
  double _progress = 0;
  String _stage = '';
  SpeedTestResult? _result;

  Future<void> _startTest() async {
    final ctrl = context.read<AppController>();
    setState(() {
      _running = true;
      _progress = 0.05;
      _stage = ctrl.isArabic ? 'بدء الاختبار...' : 'Starting test...';
    });

    final res = await _service.runTest(
      demoMode: ctrl.isDemoMode,
      onProgress: (p, ar, en) {
        if (!mounted) return;
        setState(() {
          _progress = p;
          _stage = ctrl.isArabic ? ar : en;
        });
      },
    );

    if (mounted) {
      setState(() {
        _running = false;
        _result = res;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final ctrl = context.watch<AppController>();
    final ar = ctrl.isArabic;

    return Scaffold(
      appBar: AppBar(
        title: Text(ar ? 'اختبار السرعة والبينج للألعاب' : 'Speed Test & Gaming Ping'),
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          AppCard(
            padding: const EdgeInsets.all(24),
            child: Column(
              children: [
                SizedBox(
                  width: 150,
                  height: 150,
                  child: Stack(
                    alignment: Alignment.center,
                    children: [
                      SizedBox(
                        width: 150,
                        height: 150,
                        child: CircularProgressIndicator(
                          value: _running ? _progress : (_result != null ? 1.0 : 0.0),
                          strokeWidth: 10,
                          backgroundColor: AppTheme.vodafoneCrimson.withValues(alpha: 0.14),
                          valueColor: const AlwaysStoppedAnimation(AppTheme.vodafoneCrimson),
                          strokeCap: StrokeCap.round,
                        ),
                      ),
                      Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            _result != null
                                ? _result!.downloadMbps.toStringAsFixed(1)
                                : '—',
                            style: const TextStyle(
                              fontSize: 34,
                              fontWeight: FontWeight.w900,
                            ),
                          ),
                          const Text(
                            'Mbps',
                            style: TextStyle(color: Colors.grey, fontWeight: FontWeight.w700),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 14),
                if (_stage.isNotEmpty)
                  Text(
                    _stage,
                    style: const TextStyle(color: Colors.grey, fontSize: 13),
                  ),
                const SizedBox(height: 18),
                SizedBox(
                  width: double.infinity,
                  child: FilledButton.icon(
                    onPressed: _running ? null : _startTest,
                    icon: const Icon(Icons.speed_rounded),
                    label: Text(
                      _running
                          ? (ar ? 'جاري الفحص...' : 'Testing...')
                          : (ar ? 'ابدأ اختبار السرعة الآن' : 'Start Speed Test'),
                    ),
                  ),
                ),
              ],
            ),
          ),

          if (_result != null) ...[
            const SizedBox(height: 16),
            Row(
              children: [
                Expanded(
                  child: AppCard(
                    child: _MetricBox(
                      label: ar ? 'التحميل' : 'Download',
                      value: '${_result!.downloadMbps} Mbps',
                      color: AppTheme.vodafoneCrimson,
                      icon: Icons.download_rounded,
                    ),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: AppCard(
                    child: _MetricBox(
                      label: ar ? 'الرفع' : 'Upload',
                      value: '${_result!.uploadMbps} Mbps',
                      color: AppTheme.cyanAccent,
                      icon: Icons.upload_rounded,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 10),
            Row(
              children: [
                Expanded(
                  child: AppCard(
                    child: _MetricBox(
                      label: 'Ping',
                      value: '${_result!.pingMs} ms',
                      color: AppTheme.successGreen,
                      icon: Icons.network_ping_rounded,
                    ),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: AppCard(
                    child: _MetricBox(
                      label: 'Jitter',
                      value: '${_result!.jitterMs} ms',
                      color: AppTheme.infoBlue,
                      icon: Icons.graphic_eq_rounded,
                    ),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: AppCard(
                    child: _MetricBox(
                      label: 'Loss',
                      value: '${_result!.packetLossPercent.toStringAsFixed(0)}%',
                      color: _result!.packetLossPercent > 0
                          ? AppTheme.dangerRed
                          : AppTheme.successGreen,
                      icon: Icons.waves_rounded,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 18),
            SectionHeader(title: ar ? 'بينج سيرفرات الألعاب والإنترنت' : 'Server Ping Breakdown'),
            AppCard(
              child: Column(
                children: [
                  for (var i = 0; i < _result!.serverPings.length; i++) ...[
                    if (i > 0) const Divider(height: 14),
                    Row(
                      children: [
                        const Icon(Icons.dns_rounded, size: 18, color: Colors.grey),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                _result!.serverPings[i].name,
                                style: const TextStyle(fontWeight: FontWeight.w700),
                              ),
                              Text(
                                _result!.serverPings[i].host,
                                style: const TextStyle(fontSize: 11.5, color: Colors.grey),
                              ),
                            ],
                          ),
                        ),
                        StatusPill(
                          label: _result!.serverPings[i].latencyMs != null
                              ? '${_result!.serverPings[i].latencyMs} ms'
                              : (ar ? 'غير متاح' : 'Timeout'),
                          color: (_result!.serverPings[i].latencyMs ?? 999) < 60
                              ? AppTheme.successGreen
                              : AppTheme.warningAmber,
                        ),
                      ],
                    ),
                  ],
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _MetricBox extends StatelessWidget {
  final String label;
  final String value;
  final Color color;
  final IconData icon;

  const _MetricBox({
    required this.label,
    required this.value,
    required this.color,
    required this.icon,
  });

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        Icon(icon, color: color, size: 22),
        const SizedBox(height: 6),
        Text(value, style: const TextStyle(fontWeight: FontWeight.w900, fontSize: 15)),
        Text(label, style: const TextStyle(fontSize: 11, color: Colors.grey)),
      ],
    );
  }
}
