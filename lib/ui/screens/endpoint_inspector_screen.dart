import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../../core/theme/app_theme.dart';
import '../../drivers/greenpacket_d2_endpoints.dart';
import '../../providers/app_controller.dart';
import '../widgets/common_widgets.dart';

class EndpointInspectorScreen extends StatefulWidget {
  final String? targetHost;

  const EndpointInspectorScreen({super.key, this.targetHost});

  @override
  State<EndpointInspectorScreen> createState() => _EndpointInspectorScreenState();
}

class _EndpointInspectorScreenState extends State<EndpointInspectorScreen> {
  bool _probing = false;
  late Map<String, TextEditingController> _controllers;

  @override
  void initState() {
    super.initState();
    final overrides = context.read<AppController>().endpointOverrides;
    _controllers = {
      for (final entry in GreenpacketD2Endpoints.defaults.entries)
        entry.key: TextEditingController(
          text: overrides[entry.key] ?? entry.value,
        ),
    };
  }

  @override
  void dispose() {
    for (final c in _controllers.values) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _runProbe() async {
    setState(() => _probing = true);
    await context.read<AppController>().runEndpointProbe(
          targetHost: widget.targetHost,
        );
    if (mounted) setState(() => _probing = false);
  }

  Future<void> _saveOverrides() async {
    final ctrl = context.read<AppController>();
    final map = <String, String>{};
    for (final e in _controllers.entries) {
      final val = e.value.text.trim();
      if (val.isNotEmpty && val != GreenpacketD2Endpoints.defaults[e.key]) {
        map[e.key] = val;
      }
    }
    await ctrl.saveEndpointOverrides(map);
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            ctrl.isArabic
                ? 'تم حفظ روابط الـ API المخصصة (سيتم تطبيقها عند إعادة الاتصال)'
                : 'Custom API endpoint mappings saved',
          ),
        ),
      );
    }
  }

  void _copyDiagnosticsReport(AppController ctrl) {
    final logs = ctrl.inspectorLogs;
    final report = {
      'targetHost': widget.targetHost ?? ctrl.activeProfile.host,
      'router': ctrl.activeProfile.toJson(),
      'demoMode': ctrl.isDemoMode,
      'endpointOverrides': ctrl.endpointOverrides,
      'logs': logs.take(60).map((e) => e.toJson()).toList(),
    };
    final jsonStr = const JsonEncoder.withIndent('  ').convert(report);
    Clipboard.setData(ClipboardData(text: jsonStr));
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          ctrl.isArabic
              ? 'تم نسخ تقرير التشخيص (JSON) للحافظة!'
              : 'Diagnostics JSON report copied to clipboard!',
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final ctrl = context.watch<AppController>();
    final ar = ctrl.isArabic;
    final logs = ctrl.inspectorLogs;

    return DefaultTabController(
      length: 2,
      child: Scaffold(
        appBar: AppBar(
          title: Text(ar ? 'فاحص ومطابق API راوتر D2' : 'D2-220G1 Endpoint Inspector'),
          actions: [
            IconButton(
              tooltip: ar ? 'نسخ تقرير JSON' : 'Copy JSON Report',
              onPressed: () => _copyDiagnosticsReport(ctrl),
              icon: const Icon(Icons.copy_all_rounded),
            ),
          ],
          bottom: TabBar(
            tabs: [
              Tab(text: ar ? 'فحص مباشر وسجل الطلبات' : 'Live Probe & Logs'),
              Tab(text: ar ? 'تخصيص روابط الـ API' : 'Endpoint Mappings'),
            ],
          ),
        ),
        body: TabBarView(
          children: [
            // Tab 1: Live Probe & Logs
            ListView(
              padding: const EdgeInsets.all(16),
              children: [
                AppCard(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Text(
                        ar
                            ? 'تساعدك هذه الأداة على فحص المسارات الحقيقية التي يستجيب لها سوفتوير راوتر Vodafone D2-220G1 لديك، وتصدير تقرير JSON لمطابقة أي إصدار فيرموير.'
                            : 'Probe which HTTP endpoints your D2-220G1 firmware responds to and export a clean diagnostics report.',
                        style: const TextStyle(fontSize: 13, color: Colors.grey),
                      ),
                      const SizedBox(height: 12),
                      FilledButton.icon(
                        onPressed: _probing ? null : _runProbe,
                        icon: _probing
                            ? const SizedBox(
                                width: 16,
                                height: 16,
                                child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                              )
                            : const Icon(Icons.radar_rounded),
                        label: Text(
                          ar ? 'تشغيل فحص المسارات الآن' : 'Run Endpoint Probe Now',
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 14),
                SectionHeader(title: '${ar ? "سجل الطلبات" : "HTTP Logs"} (${logs.length})'),
                if (logs.isEmpty)
                  AppCard(
                    child: Text(
                      ar ? 'لا توجد سجلات بعد — اضغط "تشغيل فحص المسارات"' : 'No logs yet — tap Run Probe',
                      style: const TextStyle(color: Colors.grey),
                    ),
                  )
                else
                  ...logs.map((log) {
                    final color = log.success ? AppTheme.successGreen : AppTheme.dangerRed;
                    return Padding(
                      padding: const EdgeInsets.only(bottom: 8),
                      child: AppCard(
                        padding: const EdgeInsets.all(12),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                StatusPill(
                                  label: '${log.method} ${log.statusCode ?? "ERR"}',
                                  color: color,
                                ),
                                const SizedBox(width: 8),
                                Expanded(
                                  child: Text(
                                    log.path,
                                    style: const TextStyle(
                                      fontFamily: 'monospace',
                                      fontWeight: FontWeight.w700,
                                      fontSize: 12.5,
                                    ),
                                  ),
                                ),
                                Text(
                                  '${log.durationMs}ms',
                                  style: const TextStyle(fontSize: 11, color: Colors.grey),
                                ),
                              ],
                            ),
                            if (log.snippet.isNotEmpty) ...[
                              const SizedBox(height: 6),
                              Text(
                                log.snippet,
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  fontFamily: 'monospace',
                                  fontSize: 11,
                                  color: Colors.grey,
                                ),
                              ),
                            ],
                          ],
                        ),
                      ),
                    );
                  }),
              ],
            ),

            // Tab 2: Endpoint Mappings Override Editor
            ListView(
              padding: const EdgeInsets.all(16),
              children: [
                Text(
                  ar
                      ? 'إذا اختلف مسار أي صفحة في إصدار سوفتوير راوترك، عدّله هنا واحفظ بدون إعادة بناء التطبيق:'
                      : 'Override any endpoint path to match your exact D2-220G1 firmware without recompiling:',
                  style: const TextStyle(fontSize: 12.5, color: Colors.grey),
                ),
                const SizedBox(height: 12),
                ..._controllers.entries.map((entry) {
                  return Padding(
                    padding: const EdgeInsets.only(bottom: 10),
                    child: TextField(
                      controller: entry.value,
                      style: const TextStyle(fontFamily: 'monospace', fontSize: 13),
                      decoration: InputDecoration(
                        labelText: entry.key,
                        isDense: true,
                      ),
                    ),
                  );
                }),
                const SizedBox(height: 10),
                Row(
                  children: [
                    Expanded(
                      child: OutlinedButton(
                        onPressed: () {
                          for (final e in GreenpacketD2Endpoints.defaults.entries) {
                            _controllers[e.key]?.text = e.value;
                          }
                          setState(() {});
                        },
                        child: Text(ar ? 'الافتراضي' : 'Reset Defaults'),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: FilledButton.icon(
                        onPressed: _saveOverrides,
                        icon: const Icon(Icons.save_rounded),
                        label: Text(ar ? 'حفظ الروابط' : 'Save Mappings'),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
