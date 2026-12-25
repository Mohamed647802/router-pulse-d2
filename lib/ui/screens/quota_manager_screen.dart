import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';

import '../../core/theme/app_theme.dart';
import '../../core/utils/formatters.dart';
import '../../providers/app_controller.dart';
import '../widgets/common_widgets.dart';

class QuotaManagerScreen extends StatefulWidget {
  const QuotaManagerScreen({super.key});

  @override
  State<QuotaManagerScreen> createState() => _QuotaManagerScreenState();
}

class _QuotaManagerScreenState extends State<QuotaManagerScreen> {
  late TextEditingController _gbCtrl;
  late TextEditingController _cycleDaysCtrl;
  late TextEditingController _calibrateUsedCtrl;
  late DateTime _startDate;
  late bool _a50;
  late bool _a80;
  late bool _a95;

  @override
  void initState() {
    super.initState();
    final ctrl = context.read<AppController>();
    final q = ctrl.quotaConfig;
    _gbCtrl = TextEditingController(text: q.totalPackageGb.toStringAsFixed(0));
    _cycleDaysCtrl = TextEditingController(text: q.cycleLengthDays.toString());
    final currentUsed = q.computeUsedGb(ctrl.status?.totalWanBytes ?? 0);
    _calibrateUsedCtrl = TextEditingController(text: currentUsed.toStringAsFixed(1));
    _startDate = q.cycleStartDate;
    _a50 = q.alert50;
    _a80 = q.alert80;
    _a95 = q.alert95;
  }

  @override
  void dispose() {
    _gbCtrl.dispose();
    _cycleDaysCtrl.dispose();
    _calibrateUsedCtrl.dispose();
    super.dispose();
  }

  Future<void> _pickStartDate() async {
    final picked = await showDatePicker(
      context: context,
      initialDate: _startDate,
      firstDate: DateTime(2024),
      lastDate: DateTime(2030),
    );
    if (picked != null) {
      setState(() => _startDate = picked);
    }
  }

  Future<void> _saveSettings() async {
    final ctrl = context.read<AppController>();
    final gb = double.tryParse(_gbCtrl.text.trim()) ?? 300.0;
    final days = (int.tryParse(_cycleDaysCtrl.text.trim()) ?? 30).clamp(1, 365);

    final updated = ctrl.quotaConfig.copyWith(
      totalPackageGb: gb > 0 ? gb : 300.0,
      cycleStartDate: _startDate,
      cycleLengthDays: days,
      alert50: _a50,
      alert80: _a80,
      alert95: _a95,
    );
    await ctrl.updateQuotaConfig(updated);

    final desiredUsed = double.tryParse(_calibrateUsedCtrl.text.trim());
    if (desiredUsed != null && desiredUsed >= 0) {
      await ctrl.calibrateQuotaBaseline(alreadyUsedGb: desiredUsed);
    }

    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            ctrl.isArabic
                ? 'تم حفظ إعدادات الباقة المرنة وتحديث الحساب التلقائي'
                : 'Flexible quota settings saved and recalculated',
          ),
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final ctrl = context.watch<AppController>();
    final ar = ctrl.isArabic;
    final q = ctrl.quotaConfig;
    final wanBytes = ctrl.status?.totalWanBytes ?? 0;
    final now = DateTime.now();

    final usedGb = q.computeUsedGb(wanBytes);
    final remGb = q.computeRemainingGb(wanBytes);
    final pct = q.computeUsedPercent(wanBytes);
    final avgDaily = q.averageDailyUsageGb(wanBytes, now);
    final recDaily = q.recommendedDailyGb(wanBytes, now);
    final activeStart = q.activeCycleStart(now);
    final activeEnd = q.activeCycleEnd(now);

    final dailyEntries = q.dailyUsageGb.entries.toList()
      ..sort((a, b) => a.key.compareTo(b.key));
    final recent7 = dailyEntries.length > 7
        ? dailyEntries.sublist(dailyEntries.length - 7)
        : dailyEntries;

    // Per-user usage ranking
    final devicesWithUsage = ctrl.devices
        .where((d) => d.totalBytes != null && d.totalBytes! > 0)
        .toList()
      ..sort((a, b) => (b.totalBytes ?? 0).compareTo(a.totalBytes ?? 0));

    return Scaffold(
      appBar: AppBar(
        title: Text(ar ? 'إدارة الباقة المرنة والاستهلاك' : 'Flexible Quota Manager'),
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 30),
        children: [
          // Current Cycle Summary Card
          AppCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text(
                      ar ? 'الدورة الحالية (حساب تلقائي)' : 'Active Billing Cycle',
                      style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 15),
                    ),
                    StatusPill(
                      label: '${pct.toStringAsFixed(1)}%',
                      color: pct >= 85 ? AppTheme.dangerRed : AppTheme.successGreen,
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                LinearProgressIndicator(
                  value: (pct / 100).clamp(0.0, 1.0),
                  minHeight: 10,
                  borderRadius: BorderRadius.circular(10),
                  color: pct >= 85
                      ? AppTheme.dangerRed
                      : (pct >= 65 ? AppTheme.warningAmber : AppTheme.successGreen),
                ),
                const SizedBox(height: 12),
                Row(
                  children: [
                    Expanded(
                      child: _StatTile(
                        title: ar ? 'المستهلك' : 'Used',
                        value: Formatters.formatGb(usedGb),
                      ),
                    ),
                    Expanded(
                      child: _StatTile(
                        title: ar ? 'المتبقي' : 'Remaining',
                        value: Formatters.formatGb(remGb),
                      ),
                    ),
                    Expanded(
                      child: _StatTile(
                        title: ar ? 'الأيام المتبقية' : 'Days Left',
                        value: '${q.daysRemaining(now)}',
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                Row(
                  children: [
                    Expanded(
                      child: _StatTile(
                        title: ar ? 'متوسط استهلاكك اليومي' : 'Your Daily Avg',
                        value: Formatters.formatGb(avgDaily),
                      ),
                    ),
                    Expanded(
                      child: _StatTile(
                        title: ar ? 'المسموح يومياً لنهاية الباقة' : 'Recommended / Day',
                        value: Formatters.formatGb(recDaily),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                Text(
                  '${DateFormat('yyyy/MM/dd').format(activeStart)}  →  ${DateFormat('yyyy/MM/dd').format(activeEnd)}',
                  style: const TextStyle(fontSize: 12, color: Colors.grey),
                ),
              ],
            ),
          ),

          const SizedBox(height: 18),

          // Flexible Configuration Form
          SectionHeader(title: ar ? 'تخصيص سعة الباقة وتاريخ البداية' : 'Quota & Cycle Settings'),
          AppCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [140, 200, 300, 400, 600, 1000].map((preset) {
                    return ActionChip(
                      label: Text('$preset GB'),
                      onPressed: () => setState(() => _gbCtrl.text = '$preset'),
                    );
                  }).toList(),
                ),
                const SizedBox(height: 12),
                Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: _gbCtrl,
                        keyboardType: const TextInputType.numberWithOptions(decimal: true),
                        decoration: InputDecoration(
                          labelText: ar ? 'سعة الباقة (GB)' : 'Total Package (GB)',
                          prefixIcon: const Icon(Icons.data_usage_rounded),
                        ),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: TextField(
                        controller: _cycleDaysCtrl,
                        keyboardType: TextInputType.number,
                        decoration: InputDecoration(
                          labelText: ar ? 'مدة الدورة (أيام)' : 'Cycle Days',
                          prefixIcon: const Icon(Icons.timelapse_rounded),
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: const Icon(Icons.calendar_month_rounded, color: AppTheme.vodafoneCrimson),
                  title: Text(ar ? 'تاريخ بداية الباقة' : 'Billing Cycle Start Date'),
                  subtitle: Text(DateFormat('yyyy / MM / dd').format(_startDate)),
                  trailing: FilledButton.tonal(
                    onPressed: _pickStartDate,
                    child: Text(ar ? 'تغيير' : 'Pick'),
                  ),
                ),
                const SizedBox(height: 8),
                TextField(
                  controller: _calibrateUsedCtrl,
                  keyboardType: const TextInputType.numberWithOptions(decimal: true),
                  decoration: InputDecoration(
                    labelText: ar
                        ? 'معايرة الاستهلاك الحالي (GB) مع رسالة فودافون'
                        : 'Calibrate Current Used (GB) from Vodafone SMS',
                    helperText: ar
                        ? 'أدخل الرقم من تطبيق أنا فودافون وسيكمل التطبيق العد تلقائياً من عداد الراوتر'
                        : 'Match your current Vodafone balance; app tracks router WAN bytes from here',
                    prefixIcon: const Icon(Icons.tune_rounded),
                  ),
                ),
                const SizedBox(height: 12),
                Text(
                  ar ? 'تنبيهات الاستهلاك:' : 'Usage Alerts:',
                  style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13),
                ),
                Wrap(
                  spacing: 10,
                  children: [
                    FilterChip(
                      label: const Text('50%'),
                      selected: _a50,
                      onSelected: (v) => setState(() => _a50 = v),
                    ),
                    FilterChip(
                      label: const Text('80%'),
                      selected: _a80,
                      onSelected: (v) => setState(() => _a80 = v),
                    ),
                    FilterChip(
                      label: const Text('95%'),
                      selected: _a95,
                      onSelected: (v) => setState(() => _a95 = v),
                    ),
                  ],
                ),
                const SizedBox(height: 14),
                FilledButton.icon(
                  onPressed: _saveSettings,
                  icon: const Icon(Icons.save_rounded),
                  label: Text(ar ? 'حفظ إعدادات الباقة' : 'Save Quota Settings'),
                ),
                const SizedBox(height: 10),
                OutlinedButton.icon(
                  onPressed: () async {
                    final confirmed = await showDialog<bool>(
                      context: context,
                      builder: (dialogCtx) => AlertDialog(
                        title: Text(
                          ar ? 'تصفير عداد الراوتر' : 'Reset Router Traffic Counter',
                        ),
                        content: Text(
                          ar
                              ? 'هل أنت متأكد من تصفير عدادات استهلاك البيانات داخل الراوتر لبداية دورة جديدة؟'
                              : 'Are you sure you want to clear the router traffic counters for a new billing cycle?',
                        ),
                        actions: [
                          TextButton(
                            onPressed: () => Navigator.pop(dialogCtx, false),
                            child: Text(ar ? 'إلغاء' : 'Cancel'),
                          ),
                          FilledButton(
                            onPressed: () => Navigator.pop(dialogCtx, true),
                            style: FilledButton.styleFrom(
                              backgroundColor: AppTheme.dangerRed,
                            ),
                            child: Text(ar ? 'تصفير العداد' : 'Reset Counter'),
                          ),
                        ],
                      ),
                    );
                    if (confirmed == true && context.mounted) {
                      final res = await ctrl.clearRouterTrafficCounters();
                      if (context.mounted) {
                        ScaffoldMessenger.of(context).showSnackBar(
                          SnackBar(
                            content: Text(ar ? res.messageAr : res.messageEn),
                          ),
                        );
                      }
                    }
                  },
                  icon: const Icon(Icons.restart_alt_rounded),
                  label: Text(
                    ar
                        ? 'تصفير عداد الراوتر لبداية دورة جديدة'
                        : 'Reset Router Traffic Counter',
                  ),
                ),
              ],
            ),
          ),

          const SizedBox(height: 18),

          // Daily usage bar chart
          if (recent7.isNotEmpty) ...[
            SectionHeader(title: ar ? 'الاستهلاك اليومي (آخر 7 أيام)' : 'Daily Usage (Last 7 Days)'),
            AppCard(
              padding: const EdgeInsets.fromLTRB(12, 18, 12, 10),
              child: SizedBox(
                height: 170,
                child: BarChart(
                  BarChartData(
                    borderData: FlBorderData(show: false),
                    gridData: const FlGridData(show: false),
                    titlesData: FlTitlesData(
                      topTitles: const AxisTitles(sideTitles: SideTitles(showTitles: false)),
                      rightTitles: const AxisTitles(sideTitles: SideTitles(showTitles: false)),
                      leftTitles: AxisTitles(
                        sideTitles: SideTitles(
                          showTitles: true,
                          reservedSize: 32,
                          getTitlesWidget: (v, _) => Text(
                            '${v.toInt()}G',
                            style: const TextStyle(fontSize: 10, color: Colors.grey),
                          ),
                        ),
                      ),
                      bottomTitles: AxisTitles(
                        sideTitles: SideTitles(
                          showTitles: true,
                          getTitlesWidget: (v, _) {
                            final idx = v.toInt();
                            if (idx < 0 || idx >= recent7.length) return const SizedBox();
                            final parts = recent7[idx].key.split('-');
                            return Padding(
                              padding: const EdgeInsets.only(top: 6),
                              child: Text(
                                parts.length == 3 ? '${parts[2]}/${parts[1]}' : recent7[idx].key,
                                style: const TextStyle(fontSize: 10, color: Colors.grey),
                              ),
                            );
                          },
                        ),
                      ),
                    ),
                    barGroups: [
                      for (var i = 0; i < recent7.length; i++)
                        BarChartGroupData(
                          x: i,
                          barRods: [
                            BarChartRodData(
                              toY: recent7[i].value,
                              color: AppTheme.vodafoneCrimson,
                              width: 18,
                              borderRadius: BorderRadius.circular(6),
                            ),
                          ],
                        ),
                    ],
                  ),
                ),
              ),
            ),
            const SizedBox(height: 18),
          ],

          // Per-user usage breakdown
          Row(
            children: [
              Expanded(
                child: Text(
                  ar ? 'استهلاك كل مستخدم من الباقة' : 'Per-Device Data Usage',
                  style: Theme.of(context).textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.w800,
                      ),
                ),
              ),
              CapabilityBadge(
                support: ctrl.capabilities.perDeviceTraffic,
                isArabic: ar,
              ),
            ],
          ),
          const SizedBox(height: 10),
          if (devicesWithUsage.isEmpty)
            AppCard(
              child: Text(
                ar
                    ? 'سوفتوير هذا الراوتر يوفّر العداد الإجمالي للباقة فقط حالياً. لتفعيل عداد كل مستخدم بدقة، فعّل Telnet (iptables accounting) في إعدادات الراوتر.'
                    : 'This firmware currently exposes total WAN usage only. Enable Telnet accounting in profile settings for per-client counters.',
                style: const TextStyle(fontSize: 13, color: Colors.grey),
              ),
            )
          else
            AppCard(
              child: Column(
                children: [
                  for (var i = 0; i < devicesWithUsage.length; i++) ...[
                    if (i > 0) const Divider(height: 16),
                    _DeviceUsageRow(
                      name: devicesWithUsage[i].displayName,
                      mac: devicesWithUsage[i].normalizedMac,
                      usedGb: devicesWithUsage[i].totalGb ?? 0,
                      totalPackageGb: q.totalPackageGb,
                      iconKey: devicesWithUsage[i].effectiveIcon,
                    ),
                  ],
                ],
              ),
            ),
        ],
      ),
    );
  }
}

class _StatTile extends StatelessWidget {
  final String title;
  final String value;

  const _StatTile({required this.title, required this.value});

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(title, style: const TextStyle(fontSize: 11, color: Colors.grey)),
        const SizedBox(height: 2),
        Text(value, style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 14)),
      ],
    );
  }
}

class _DeviceUsageRow extends StatelessWidget {
  final String name;
  final String mac;
  final double usedGb;
  final double totalPackageGb;
  final String iconKey;

  const _DeviceUsageRow({
    required this.name,
    required this.mac,
    required this.usedGb,
    required this.totalPackageGb,
    required this.iconKey,
  });

  @override
  Widget build(BuildContext context) {
    final share = totalPackageGb > 0 ? (usedGb / totalPackageGb).clamp(0.0, 1.0) : 0.0;
    return Row(
      children: [
        CircleAvatar(
          radius: 18,
          backgroundColor: AppTheme.vodafoneCrimson.withValues(alpha: 0.14),
          child: Icon(deviceIconFromKey(iconKey), size: 18, color: AppTheme.vodafoneCrimson),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Flexible(
                    child: Text(
                      name,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13.5),
                    ),
                  ),
                  Text(
                    Formatters.formatGb(usedGb),
                    style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 13),
                  ),
                ],
              ),
              const SizedBox(height: 6),
              LinearProgressIndicator(
                value: share,
                minHeight: 6,
                borderRadius: BorderRadius.circular(6),
                color: AppTheme.vodafoneCrimson,
              ),
            ],
          ),
        ),
      ],
    );
  }
}
