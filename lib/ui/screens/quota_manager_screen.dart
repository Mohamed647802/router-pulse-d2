import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';

import '../../core/theme/app_theme.dart';
import '../../core/utils/formatters.dart';
import '../../models/quota_config.dart';
import '../../models/router_capabilities.dart';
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

  // Daily limit state
  late bool _dailyLimitEnabled;
  late TextEditingController _dailyLimitGbCtrl;
  late String _dailyLimitAction;
  late double _dailyThrottleMbps;
  late Set<String> _dailyTargetMacs;
  bool _savingDaily = false;
  bool _runningDailyAction = false;

  // Day-by-day calculator state
  int _calcMode = 0; // 0 = multi-select days, 1 = start date -> end date range
  final Set<String> _selectedDayKeys = {};
  late DateTime _rangeStart;
  late DateTime _rangeEnd;

  @override
  void initState() {
    super.initState();
    final ctrl = context.read<AppController>();
    final q = ctrl.quotaConfig;
    final now = DateTime.now();
    _gbCtrl = TextEditingController(text: q.totalPackageGb.toStringAsFixed(0));
    _cycleDaysCtrl = TextEditingController(text: q.cycleLengthDays.toString());
    final currentUsed = q.computeUsedGb(ctrl.status?.totalWanBytes ?? 0);
    _calibrateUsedCtrl = TextEditingController(text: currentUsed.toStringAsFixed(1));
    _startDate = q.cycleStartDate;
    _a50 = q.alert50;
    _a80 = q.alert80;
    _a95 = q.alert95;

    _dailyLimitEnabled = q.dailyLimitEnabled;
    _dailyLimitGbCtrl = TextEditingController(text: q.dailyLimitGb.toStringAsFixed(q.dailyLimitGb % 1 == 0 ? 0 : 1));
    _dailyLimitAction = q.dailyLimitAction;
    _dailyThrottleMbps = q.dailyThrottleMbps;
    _dailyTargetMacs = q.dailyActionTargetMacs.map(Formatters.normalizeMac).toSet();

    _rangeStart = now.subtract(const Duration(days: 6));
    _rangeEnd = now;
    _selectedDayKeys.add(QuotaConfig.dateKey(now));
  }

  @override
  void dispose() {
    _gbCtrl.dispose();
    _cycleDaysCtrl.dispose();
    _calibrateUsedCtrl.dispose();
    _dailyLimitGbCtrl.dispose();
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

  Future<void> _pickCalcDate({required bool isStart}) async {
    final initial = isStart ? _rangeStart : _rangeEnd;
    final picked = await showDatePicker(
      context: context,
      initialDate: initial,
      firstDate: DateTime(2024),
      lastDate: DateTime(2030),
    );
    if (picked != null) {
      setState(() {
        if (isStart) {
          _rangeStart = picked;
          if (_rangeStart.isAfter(_rangeEnd)) {
            _rangeEnd = picked;
          }
        } else {
          _rangeEnd = picked;
          if (_rangeEnd.isBefore(_rangeStart)) {
            _rangeStart = picked;
          }
        }
      });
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

  Future<void> _saveDailyLimit() async {
    final ctrl = context.read<AppController>();
    setState(() => _savingDaily = true);
    final limitGb = double.tryParse(_dailyLimitGbCtrl.text.trim()) ?? 5.0;
    final updated = ctrl.quotaConfig.copyWith(
      dailyLimitEnabled: _dailyLimitEnabled,
      dailyLimitGb: limitGb > 0 ? limitGb : 5.0,
      dailyLimitAction: _dailyLimitAction,
      dailyThrottleMbps: _dailyThrottleMbps,
      dailyActionTargetMacs: _dailyTargetMacs.toList(),
      lastDailyActionTriggeredDate: '',
    );
    await ctrl.updateQuotaConfig(updated);
    if (!mounted) return;
    setState(() => _savingDaily = false);
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          ctrl.isArabic
              ? 'تم حفظ قاعدة الحد اليومي (${updated.dailyLimitGb} GB)'
              : 'Daily limit rule saved (${updated.dailyLimitGb} GB)',
        ),
      ),
    );
  }

  Future<void> _runDailyActionNow() async {
    final ctrl = context.read<AppController>();
    setState(() => _runningDailyAction = true);
    await _saveDailyLimit();
    final res = await ctrl.executeDailyLimitAction();
    if (!mounted) return;
    setState(() => _runningDailyAction = false);
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        backgroundColor: res.success ? null : AppTheme.warningAmber,
        content: Text(ctrl.isArabic ? res.messageAr : res.messageEn),
      ),
    );
  }

  String _formatDayLabel(String key) {
    final parsed = DateTime.tryParse(key);
    if (parsed == null) return key;
    return DateFormat('yyyy/MM/dd (EEE)').format(parsed);
  }

  Future<void> _showEditDayDialog(String dateKey, double currentGb) async {
    final ctrl = context.read<AppController>();
    final ar = ctrl.isArabic;
    final gbCtrl = TextEditingController(
      text: currentGb == 0 ? '' : currentGb.toStringAsFixed(2),
    );
    final result = await showDialog<String>(
      context: context,
      builder: (dCtx) => AlertDialog(
        title: Text(
          ar ? 'تعديل استهلاك اليوم' : 'Edit Day Usage',
          style: const TextStyle(fontWeight: FontWeight.w800),
        ),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              _formatDayLabel(dateKey),
              style: const TextStyle(fontWeight: FontWeight.w700, color: AppTheme.cyanAccent),
            ),
            const SizedBox(height: 10),
            TextField(
              controller: gbCtrl,
              keyboardType: const TextInputType.numberWithOptions(decimal: true),
              autofocus: true,
              decoration: InputDecoration(
                labelText: ar ? 'الاستهلاك بالجيجابايت (GB)' : 'Usage (GB)',
                prefixIcon: const Icon(Icons.data_usage_rounded),
              ),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dCtx, 'delete'),
            child: Text(
              ar ? 'حذف اليوم' : 'Delete Day',
              style: const TextStyle(color: AppTheme.dangerRed),
            ),
          ),
          TextButton(
            onPressed: () => Navigator.pop(dCtx, 'cancel'),
            child: Text(ar ? 'إلغاء' : 'Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dCtx, 'save'),
            child: Text(ar ? 'حفظ' : 'Save'),
          ),
        ],
      ),
    );
    final gbText = gbCtrl.text.trim();
    gbCtrl.dispose();
    if (!mounted) return;
    if (result == 'save') {
      final parsed = double.tryParse(gbText) ?? 0.0;
      await ctrl.setManualDayUsage(dateKey, parsed);
    } else if (result == 'delete') {
      await ctrl.deleteDayUsage(dateKey);
      setState(() => _selectedDayKeys.remove(dateKey));
    }
  }

  Future<void> _showAddDayDialog() async {
    final ctrl = context.read<AppController>();
    final picked = await showDatePicker(
      context: context,
      initialDate: DateTime.now(),
      firstDate: DateTime(2024),
      lastDate: DateTime.now(),
    );
    if (picked == null || !mounted) return;
    final key = QuotaConfig.dateKey(picked);
    final existing = ctrl.quotaConfig.dailyUsageGb[key] ?? 0.0;
    await _showEditDayDialog(key, existing);
  }

  Future<void> _confirmClearDailyHistory() async {
    final ctrl = context.read<AppController>();
    final ar = ctrl.isArabic;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dCtx) => AlertDialog(
        title: Text(ar ? 'تصفير السجل اليومي' : 'Clear Daily Usage Log'),
        content: Text(
          ar
              ? 'سيتم مسح جميع قراءات الأيام المسجلة في التطبيق وبدء الحساب اليومي من الصفر انطلاقاً من قراءة عداد الراوتر الحالية. لن يتم تصفير عداد الراوتر نفسه.'
              : 'This clears all daily history rows stored in the app and re-anchors today to the current router counter. The router hardware counter is not changed.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dCtx, false),
            child: Text(ar ? 'إلغاء' : 'Cancel'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: AppTheme.dangerRed),
            onPressed: () => Navigator.pop(dCtx, true),
            child: Text(ar ? 'تصفير السجل' : 'Clear Log'),
          ),
        ],
      ),
    );
    if (confirmed == true && mounted) {
      await ctrl.clearDailyUsageHistory();
      setState(() {
        _selectedDayKeys
          ..clear()
          ..add(QuotaConfig.dateKey(DateTime.now()));
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final ctrl = context.watch<AppController>();
    final ar = ctrl.isArabic;
    final q = ctrl.quotaConfig;
    final wanBytes = ctrl.status?.totalWanBytes ?? 0;
    final now = DateTime.now();
    final todayKey = QuotaConfig.dateKey(now);

    final usedGb = q.computeUsedGb(wanBytes);
    final remGb = q.computeRemainingGb(wanBytes);
    final pct = q.computeUsedPercent(wanBytes);
    final avgDaily = q.averageDailyUsageGb(wanBytes, now);
    final recDaily = q.recommendedDailyGb(wanBytes, now);
    final todayGb = q.todayUsageGb(now);
    final activeStart = q.activeCycleStart(now);
    final activeEnd = q.activeCycleEnd(now);

    // Ensure today is always shown in the day-by-day list
    final mergedDays = Map<String, double>.from(q.dailyUsageGb);
    mergedDays.putIfAbsent(todayKey, () => 0.0);
    final dailyAsc = mergedDays.entries.toList()..sort((a, b) => a.key.compareTo(b.key));
    final dailyDesc = dailyAsc.reversed.toList();
    final recent14 = dailyAsc.length > 14 ? dailyAsc.sublist(dailyAsc.length - 14) : dailyAsc;

    final dailyCapVal = (double.tryParse(_dailyLimitGbCtrl.text.trim()) ?? q.dailyLimitGb).clamp(0.1, 10000.0);
    final dailyProgress = (todayGb / dailyCapVal).clamp(0.0, 1.0);

    // Calculator totals
    final selectedSumGb = q.sumSelectedDaysGb(_selectedDayKeys);
    final selectedCount = _selectedDayKeys.length;
    final selectedAvgGb = selectedCount > 0 ? selectedSumGb / selectedCount : 0.0;

    final rangeEntries = q.entriesInRange(_rangeStart, _rangeEnd);
    final rangeSumGb = q.sumRangeGb(_rangeStart, _rangeEnd);
    final rangeDaysSpan = (_rangeEnd.difference(_rangeStart).inDays.abs() + 1).clamp(1, 3650);
    final rangeAvgGb = rangeSumGb / rangeDaysSpan;

    // Per-user usage ranking
    final devicesWithUsage = ctrl.devices
        .where((d) => d.totalBytes != null && d.totalBytes! > 0)
        .toList()
      ..sort((a, b) => (b.totalBytes ?? 0).compareTo(a.totalBytes ?? 0));

    final isThrottleAction =
        _dailyLimitAction == 'throttle_all' || _dailyLimitAction == 'throttle_selected';
    final isSelectedAction =
        _dailyLimitAction == 'throttle_selected' || _dailyLimitAction == 'block_selected';

    return Scaffold(
      appBar: AppBar(
        title: Text(ar ? 'إدارة الباقة والاستهلاك اليومي' : 'Quota & Daily Usage Manager'),
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
        children: [
          // Current Cycle Summary Card
          AppCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Flexible(
                      child: Text(
                        ar
                            ? 'إجمالي استهلاك الدورة (عداد الراوتر التراكمي)'
                            : 'Active Cycle (Router Cumulative Counter)',
                        style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 14.5),
                      ),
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
                        title: ar ? 'اليوم (حقيقي)' : 'Today (Real)',
                        value: Formatters.formatGb(todayGb),
                        color: q.isDailyLimitReached(now) ? AppTheme.dangerRed : AppTheme.cyanAccent,
                      ),
                    ),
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
                        title: ar ? 'الأيام' : 'Days Left',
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
                if ((ctrl.status?.sessionBytes ?? 0) > 0) ...[
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                    decoration: BoxDecoration(
                      color: AppTheme.cyanAccent.withValues(alpha: 0.1),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Row(
                      children: [
                        const Icon(Icons.timelapse_rounded, size: 16, color: AppTheme.cyanAccent),
                        const SizedBox(width: 6),
                        Expanded(
                          child: Text(
                            ar
                                ? 'الجلسة الحالية (الراوتر): ${Formatters.formatBytes(ctrl.status!.sessionBytes)}'
                                : 'Current Session (Router): ${Formatters.formatBytes(ctrl.status!.sessionBytes)}',
                            style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700),
                          ),
                        ),
                        if (todayGb < 0.01 &&
                            ctrl.status!.sessionBytes > 1024 * 1024)
                          TextButton(
                            onPressed: () async {
                              await ctrl.seedTodayFromSessionBytes();
                              if (context.mounted) {
                                ScaffoldMessenger.of(context).showSnackBar(
                                  SnackBar(
                                    content: Text(
                                      ar
                                          ? 'تم اعتماد استهلاك الجلسة الحالية ليوم اليوم'
                                          : 'Applied current session bytes to Today',
                                    ),
                                  ),
                                );
                              }
                            },
                            child: Text(
                              ar ? 'اعتماد الجلسة لليوم' : 'Use for Today',
                              style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 12),
                            ),
                          ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 6),
                ],
                Text(
                  '${DateFormat('yyyy/MM/dd').format(activeStart)}  →  ${DateFormat('yyyy/MM/dd').format(activeEnd)}',
                  style: const TextStyle(fontSize: 12, color: Colors.grey),
                ),
              ],
            ),
          ),

          const SizedBox(height: 18),

          // Daily GB Limit & Auto-Action Card
          SectionHeader(
            title: ar ? 'الحد اليومي والإجراء التلقائي' : 'Daily GB Limit & Auto-Action',
          ),
          AppCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text(
                    ar ? 'تفعيل حد أقصى للاستخدام اليومي' : 'Enable Daily GB Cap',
                    style: const TextStyle(fontWeight: FontWeight.w800),
                  ),
                  subtitle: Text(
                    ar
                        ? 'ينبهك وينفّذ إجراءً تلقائياً فور وصول استهلاك اليوم للحد'
                        : 'Alerts and executes an action when today reaches the cap',
                    style: const TextStyle(fontSize: 11.5, color: Colors.grey),
                  ),
                  value: _dailyLimitEnabled,
                  onChanged: (v) => setState(() => _dailyLimitEnabled = v),
                ),
                const SizedBox(height: 6),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text(
                      ar ? 'استهلاك اليوم مقارنة بالحد:' : "Today's usage vs cap:",
                      style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700),
                    ),
                    Text(
                      '${Formatters.formatGb(todayGb)} / ${Formatters.formatGb(dailyCapVal)}',
                      style: TextStyle(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w900,
                        color: dailyProgress >= 1.0 ? AppTheme.dangerRed : AppTheme.cyanAccent,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 6),
                LinearProgressIndicator(
                  value: dailyProgress,
                  minHeight: 8,
                  borderRadius: BorderRadius.circular(8),
                  color: dailyProgress >= 1.0
                      ? AppTheme.dangerRed
                      : (dailyProgress >= 0.75 ? AppTheme.warningAmber : AppTheme.cyanAccent),
                ),
                const SizedBox(height: 12),
                Wrap(
                  spacing: 8,
                  runSpacing: 6,
                  children: [2, 5, 10, 15, 20].map((preset) {
                    return ActionChip(
                      label: Text('$preset GB'),
                      onPressed: () => setState(() => _dailyLimitGbCtrl.text = '$preset'),
                    );
                  }).toList(),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: _dailyLimitGbCtrl,
                  keyboardType: const TextInputType.numberWithOptions(decimal: true),
                  onChanged: (_) => setState(() {}),
                  decoration: InputDecoration(
                    labelText: ar ? 'الحد اليومي (جيجابايت)' : 'Daily Limit (GB)',
                    prefixIcon: const Icon(Icons.speed_rounded),
                  ),
                ),
                const SizedBox(height: 12),
                DropdownButtonFormField<String>(
                  initialValue: _dailyLimitAction,
                  decoration: InputDecoration(
                    labelText: ar ? 'الإجراء عند الوصول للحد' : 'Action When Cap Reached',
                    prefixIcon: const Icon(Icons.bolt_rounded),
                  ),
                  items: [
                    DropdownMenuItem(
                      value: 'alert_only',
                      child: Text(ar ? 'تنبيه فقط في التطبيق' : 'Alert Only'),
                    ),
                    DropdownMenuItem(
                      value: 'throttle_all',
                      child: Text(ar ? 'تقليل سرعة كل الأجهزة (ما عدا جهازك)' : 'Throttle All Devices'),
                    ),
                    DropdownMenuItem(
                      value: 'throttle_selected',
                      child: Text(ar ? 'تقليل سرعة أجهزة محددة' : 'Throttle Selected Devices'),
                    ),
                    DropdownMenuItem(
                      value: 'block_selected',
                      child: Text(ar ? 'حظر أجهزة محددة (MAC Filter)' : 'Block Selected Devices'),
                    ),
                    DropdownMenuItem(
                      value: 'switch_3g',
                      child: Text(ar ? 'تحويل الشبكة إلى 3G لتوفير الباقة' : 'Switch Network to 3G'),
                    ),
                    DropdownMenuItem(
                      value: 'pause_data',
                      child: Text(ar ? 'إيقاف بيانات الشريحة 4G مؤقتاً' : 'Pause Mobile Data'),
                    ),
                  ],
                  onChanged: (v) => setState(() => _dailyLimitAction = v ?? 'alert_only'),
                ),
                if (isThrottleAction) ...[
                  const SizedBox(height: 12),
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          '${ar ? "السرعة المحددة:" : "Speed Cap:"} ${_dailyThrottleMbps.toStringAsFixed(1)} Mbps',
                          style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 13),
                        ),
                      ),
                      CapabilityBadge(
                        support: ctrl.capabilities.perDeviceSpeedLimit,
                        isArabic: ar,
                      ),
                    ],
                  ),
                  Slider(
                    value: _dailyThrottleMbps.clamp(0.5, 20.0),
                    min: 0.5,
                    max: 20.0,
                    divisions: 39,
                    label: '${_dailyThrottleMbps.toStringAsFixed(1)} Mbps',
                    onChanged: (v) => setState(() => _dailyThrottleMbps = v),
                  ),
                  Wrap(
                    spacing: 6,
                    children: [1.0, 2.0, 3.0, 5.0, 10.0].map((m) {
                      return ChoiceChip(
                        label: Text('${m.toStringAsFixed(0)} Mbps'),
                        selected: (_dailyThrottleMbps - m).abs() < 0.05,
                        onSelected: (_) => setState(() => _dailyThrottleMbps = m),
                      );
                    }).toList(),
                  ),
                  if (ctrl.capabilities.perDeviceSpeedLimit == FeatureSupport.unsupported)
                    Container(
                      margin: const EdgeInsets.only(top: 8),
                      padding: const EdgeInsets.all(10),
                      decoration: BoxDecoration(
                        color: AppTheme.warningAmber.withValues(alpha: 0.14),
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: Text(
                        ar
                            ? 'ملاحظة: تقليل السرعة الحقيقي يتطلب تفعيل جسر Telnet (Linux tc) من قسم الأدوات. يمكنك أيضاً اختيار "حظر أجهزة محددة" أو "التحويل إلى 3G" أو "إيقاف البيانات" لأنها تعمل مباشرة عبر HTTP.'
                            : 'Note: Genuine speed throttling requires Telnet Bridge (Linux tc) in Tools. Native HTTP actions (Block selected, Switch 3G, Pause Data) work directly without Telnet.',
                        style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w600),
                      ),
                    ),
                ],
                if (isSelectedAction) ...[
                  const SizedBox(height: 12),
                  Text(
                    ar ? 'اختر الأجهزة المستهدفة:' : 'Select target devices:',
                    style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 12.5),
                  ),
                  const SizedBox(height: 6),
                  if (ctrl.devices.isEmpty)
                    Text(
                      ar ? 'لا توجد أجهزة محمّلة بعد.' : 'No devices loaded yet.',
                      style: const TextStyle(fontSize: 12, color: Colors.grey),
                    )
                  else
                    Wrap(
                      spacing: 6,
                      runSpacing: 6,
                      children: ctrl.devices.map((d) {
                        final selected = _dailyTargetMacs.contains(d.normalizedMac);
                        return FilterChip(
                          label: Text(d.isAdminDevice ? '${d.displayName} (أنت)' : d.displayName),
                          selected: selected,
                          onSelected: (v) {
                            setState(() {
                              if (v) {
                                _dailyTargetMacs.add(d.normalizedMac);
                              } else {
                                _dailyTargetMacs.remove(d.normalizedMac);
                              }
                            });
                          },
                        );
                      }).toList(),
                    ),
                ],
                const SizedBox(height: 14),
                Row(
                  children: [
                    Expanded(
                      child: FilledButton.icon(
                        onPressed: _savingDaily ? null : _saveDailyLimit,
                        icon: const Icon(Icons.save_rounded, size: 18),
                        label: Text(ar ? 'حفظ القاعدة' : 'Save Rule'),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: FilledButton.tonalIcon(
                        onPressed: _runningDailyAction ? null : _runDailyActionNow,
                        icon: _runningDailyAction
                            ? const SizedBox(
                                width: 16,
                                height: 16,
                                child: CircularProgressIndicator(strokeWidth: 2),
                              )
                            : const Icon(Icons.play_arrow_rounded, size: 18),
                        label: Text(ar ? 'تنفيذ الإجراء الآن' : 'Run Now'),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),

          const SizedBox(height: 18),

          // Day-by-Day Detailed Usage & Multi-Day / Start-Date Calculator
          SectionHeader(
            title: ar ? 'سجل استهلاك كل يوم على حدة (يوم بيوم)' : 'Day-by-Day Usage Log & Calculator',
          ),
          AppCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                SegmentedButton<int>(
                  segments: [
                    ButtonSegment(
                      value: 0,
                      icon: const Icon(Icons.checklist_rounded, size: 16),
                      label: Text(ar ? 'تحديد عدة أيام' : 'Multi-Day'),
                    ),
                    ButtonSegment(
                      value: 1,
                      icon: const Icon(Icons.date_range_rounded, size: 16),
                      label: Text(ar ? 'من تاريخ بداية' : 'Date Range'),
                    ),
                  ],
                  selected: {_calcMode},
                  onSelectionChanged: (sel) => setState(() => _calcMode = sel.first),
                ),
                const SizedBox(height: 10),
                Wrap(
                  spacing: 8,
                  runSpacing: 6,
                  children: [
                    OutlinedButton.icon(
                      onPressed: _showAddDayDialog,
                      icon: const Icon(Icons.add_circle_outline_rounded, size: 16),
                      label: Text(ar ? 'إضافة يوم' : 'Add Day'),
                    ),
                    OutlinedButton.icon(
                      onPressed: _confirmClearDailyHistory,
                      icon: const Icon(Icons.delete_sweep_outlined, size: 16, color: AppTheme.dangerRed),
                      label: Text(
                        ar ? 'تصفير السجل اليومي' : 'Clear Daily Log',
                        style: const TextStyle(color: AppTheme.dangerRed),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                if (_calcMode == 0) ...[
                  Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    children: [
                      ActionChip(
                        label: Text(ar ? 'الكل' : 'All'),
                        onPressed: () => setState(() {
                          _selectedDayKeys
                            ..clear()
                            ..addAll(mergedDays.keys);
                        }),
                      ),
                      ActionChip(
                        label: Text(ar ? 'آخر 7 أيام' : 'Last 7d'),
                        onPressed: () => setState(() {
                          _selectedDayKeys
                            ..clear()
                            ..addAll(dailyDesc.take(7).map((e) => e.key));
                        }),
                      ),
                      ActionChip(
                        label: Text(ar ? 'مسح' : 'Clear'),
                        onPressed: () => setState(_selectedDayKeys.clear),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  Container(
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: AppTheme.vodafoneCrimson.withValues(alpha: 0.12),
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: AppTheme.vodafoneCrimson.withValues(alpha: 0.35)),
                    ),
                    child: Row(
                      children: [
                        Expanded(
                          child: _StatTile(
                            title: ar ? 'إجمالي المحدد' : 'Selected Total',
                            value: Formatters.formatGb(selectedSumGb),
                            color: AppTheme.vodafoneCrimson,
                          ),
                        ),
                        Expanded(
                          child: _StatTile(
                            title: ar ? 'عدد الأيام' : 'Days',
                            value: '$selectedCount',
                          ),
                        ),
                        Expanded(
                          child: _StatTile(
                            title: ar ? 'المتوسط اليومي' : 'Daily Avg',
                            value: Formatters.formatGb(selectedAvgGb),
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 8),
                  for (final entry in dailyDesc)
                    CheckboxListTile(
                      dense: true,
                      contentPadding: EdgeInsets.zero,
                      value: _selectedDayKeys.contains(entry.key),
                      title: Text(
                        entry.key == todayKey
                            ? '${_formatDayLabel(entry.key)} • ${ar ? "اليوم" : "Today"}'
                            : _formatDayLabel(entry.key),
                        style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13),
                      ),
                      secondary: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            Formatters.formatGb(entry.value),
                            style: const TextStyle(
                              fontWeight: FontWeight.w900,
                              color: AppTheme.cyanAccent,
                            ),
                          ),
                          IconButton(
                            icon: const Icon(Icons.edit_outlined, size: 18),
                            tooltip: ar ? 'تعديل استهلاك اليوم' : 'Edit Day',
                            visualDensity: VisualDensity.compact,
                            onPressed: () => _showEditDayDialog(entry.key, entry.value),
                          ),
                        ],
                      ),
                      onChanged: (v) {
                        setState(() {
                          if (v == true) {
                            _selectedDayKeys.add(entry.key);
                          } else {
                            _selectedDayKeys.remove(entry.key);
                          }
                        });
                      },
                    ),
                ] else ...[
                  Row(
                    children: [
                      Expanded(
                        child: OutlinedButton.icon(
                          onPressed: () => _pickCalcDate(isStart: true),
                          icon: const Icon(Icons.event_rounded, size: 16),
                          label: Text(
                            '${ar ? "من:" : "From:"} ${DateFormat('yyyy/MM/dd').format(_rangeStart)}',
                            style: const TextStyle(fontSize: 12),
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: OutlinedButton.icon(
                          onPressed: () => _pickCalcDate(isStart: false),
                          icon: const Icon(Icons.event_available_rounded, size: 16),
                          label: Text(
                            '${ar ? "إلى:" : "To:"} ${DateFormat('yyyy/MM/dd').format(_rangeEnd)}',
                            style: const TextStyle(fontSize: 12),
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  Align(
                    alignment: AlignmentDirectional.centerStart,
                    child: TextButton.icon(
                      onPressed: () => setState(() => _rangeEnd = DateTime.now()),
                      icon: const Icon(Icons.today_rounded, size: 16),
                      label: Text(ar ? 'حتى اليوم' : 'Up to Today'),
                    ),
                  ),
                  Container(
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: AppTheme.infoBlue.withValues(alpha: 0.14),
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: AppTheme.infoBlue.withValues(alpha: 0.4)),
                    ),
                    child: Row(
                      children: [
                        Expanded(
                          child: _StatTile(
                            title: ar ? 'إجمالي الفترة' : 'Range Total',
                            value: Formatters.formatGb(rangeSumGb),
                            color: AppTheme.infoBlue,
                          ),
                        ),
                        Expanded(
                          child: _StatTile(
                            title: ar ? 'عدد الأيام' : 'Days Span',
                            value: '$rangeDaysSpan',
                          ),
                        ),
                        Expanded(
                          child: _StatTile(
                            title: ar ? 'متوسط اليوم' : 'Daily Avg',
                            value: Formatters.formatGb(rangeAvgGb),
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 8),
                  if (rangeEntries.isEmpty)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 10),
                      child: Text(
                        ar
                            ? 'لا توجد قراءات مسجّلة داخل هذه الفترة بعد. يتم تسجيل الاستهلاك الحقيقي تلقائياً من عداد الراوتر.'
                            : 'No recorded readings in this range yet. Real WAN usage is recorded automatically.',
                        style: const TextStyle(fontSize: 12, color: Colors.grey),
                      ),
                    )
                  else
                    for (final entry in rangeEntries.reversed)
                      ListTile(
                        dense: true,
                        contentPadding: EdgeInsets.zero,
                        title: Text(
                          _formatDayLabel(entry.key),
                          style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13),
                        ),
                        trailing: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              Formatters.formatGb(entry.value),
                              style: const TextStyle(
                                fontWeight: FontWeight.w900,
                                color: AppTheme.cyanAccent,
                              ),
                            ),
                            IconButton(
                              icon: const Icon(Icons.edit_outlined, size: 18),
                              tooltip: ar ? 'تعديل استهلاك اليوم' : 'Edit Day',
                              visualDensity: VisualDensity.compact,
                              onPressed: () => _showEditDayDialog(entry.key, entry.value),
                            ),
                          ],
                        ),
                      ),
                ],
                const SizedBox(height: 8),
                Container(
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: AppTheme.infoBlue.withValues(alpha: 0.1),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Text(
                    ar
                        ? 'ملاحظة: سوفتوير الراوتر يحفظ العداد التراكمي الإجمالي فقط ولا يعرض أرشيف الأيام السابقة؛ لذلك يسجّل التطبيق استهلاك كل يوم على حدة تلقائياً من الفارق الحقيقي للعداد بدءاً من اليوم دون تجميع إجمالي الشهر في يوم واحد. يمكنك تعديل أو إضافة أي يوم يدوياً.'
                        : 'Note: The router only exposes a cumulative total counter, not past daily history. RouterPulse tracks each day separately from real counter deltas starting today without dumping the monthly total into one day. You can also add or edit any day manually.',
                    style: const TextStyle(fontSize: 11.5),
                  ),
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

          // Daily usage bar chart (up to 14 days)
          if (recent14.isNotEmpty) ...[
            SectionHeader(
              title: ar
                  ? 'رسم بياني للاستهلاك (آخر ${recent14.length} أيام)'
                  : 'Daily Usage Chart (Last ${recent14.length} Days)',
            ),
            Builder(
              builder: (_) {
                final maxVal = recent14.fold<double>(
                  0.0,
                  (m, e) => e.value > m ? e.value : m,
                );
                final chartMaxY =
                    (maxVal <= 0 ? 1.0 : (maxVal * 1.2)).clamp(1.0, 2500.0);
                return AppCard(
                  padding: const EdgeInsets.fromLTRB(12, 18, 12, 10),
                  child: SizedBox(
                    height: 185,
                    child: BarChart(
                      BarChartData(
                        maxY: chartMaxY,
                        borderData: FlBorderData(show: false),
                        gridData: const FlGridData(show: false),
                        titlesData: FlTitlesData(
                          topTitles: const AxisTitles(sideTitles: SideTitles(showTitles: false)),
                          rightTitles: const AxisTitles(sideTitles: SideTitles(showTitles: false)),
                          leftTitles: AxisTitles(
                            sideTitles: SideTitles(
                              showTitles: true,
                              reservedSize: 42,
                              getTitlesWidget: (v, _) => Text(
                                v < 1
                                    ? '${(v * 1024).toInt()}M'
                                    : '${v.toStringAsFixed(v < 10 ? 1 : 0)}G',
                                style: const TextStyle(fontSize: 10, color: Colors.grey),
                              ),
                            ),
                          ),
                          bottomTitles: AxisTitles(
                            sideTitles: SideTitles(
                              showTitles: true,
                              getTitlesWidget: (v, _) {
                                final idx = v.toInt();
                                if (idx < 0 || idx >= recent14.length) return const SizedBox();
                                if (recent14.length > 8 &&
                                    idx % 2 != 0 &&
                                    idx != recent14.length - 1) {
                                  return const SizedBox();
                                }
                                final parts = recent14[idx].key.split('-');
                                return Padding(
                                  padding: const EdgeInsets.only(top: 6),
                                  child: Text(
                                    parts.length == 3
                                        ? '${parts[2]}/${parts[1]}'
                                        : recent14[idx].key,
                                    style: const TextStyle(fontSize: 9.5, color: Colors.grey),
                                  ),
                                );
                              },
                            ),
                          ),
                        ),
                        barGroups: [
                          for (var i = 0; i < recent14.length; i++)
                            BarChartGroupData(
                              x: i,
                              barRods: [
                                BarChartRodData(
                                  toY: recent14[i].value.clamp(0.0, QuotaConfig.maxSaneDailyGb),
                                  color: (_dailyLimitEnabled && recent14[i].value >= dailyCapVal)
                                      ? AppTheme.dangerRed
                                      : AppTheme.vodafoneCrimson,
                                  width: recent14.length > 8 ? 10 : 18,
                                  borderRadius: BorderRadius.circular(5),
                                ),
                              ],
                            ),
                        ],
                      ),
                    ),
                  ),
                );
              },
            ),
            const SizedBox(height: 18),
          ],

          // Per-user usage breakdown
          Row(
            children: [
              Expanded(
                child: Text(
                  ar ? 'استهلاك كل جهاز من الباقة' : 'Per-Device Data Usage',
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
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    ar
                        ? 'سوفتوير هذا الراوتر (D2-220G1) لا يُرسل استهلاك كل جهاز منفرداً عبر واجهة الويب HTTP — يعرض إجمالي الباقة فقط. لحساب الاستهلاك الحقيقي لكل جهاز بدون أي تأثير على السرعة، فعّل جسر Telnet (سلسلة iptables RP_ACCT غير الحاجبة) من: الأدوات ← جسر Telnet.'
                        : 'This firmware (D2-220G1) only exposes total WAN traffic over HTTP, not per-device byte counters. To measure genuine per-device usage non-destructively, enable the Telnet Bridge (iptables RP_ACCT accounting) under Tools → Telnet Bridge.',
                    style: const TextStyle(fontSize: 12.5, color: Colors.grey),
                  ),
                  if (ctrl.devices.any((d) => d.isOnline)) ...[
                    const Divider(height: 18),
                    Text(
                      ar ? 'الأجهزة المتصلة حالياً (بيانات الراوتر الحية):' : 'Currently Online Devices (Live Info):',
                      style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 12.5),
                    ),
                    const SizedBox(height: 6),
                    for (final d in ctrl.devices.where((d) => d.isOnline))
                      ListTile(
                        dense: true,
                        contentPadding: EdgeInsets.zero,
                        leading: CircleAvatar(
                          radius: 15,
                          backgroundColor: AppTheme.successGreen.withValues(alpha: 0.16),
                          child: Icon(
                            deviceIconFromKey(d.effectiveIcon),
                            size: 16,
                            color: AppTheme.successGreen,
                          ),
                        ),
                        title: Text(
                          d.displayName,
                          style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13),
                        ),
                        subtitle: Text(
                          '${d.connectionType} • ${d.signalDbm} dBm • ${d.ip}',
                          style: const TextStyle(fontSize: 11.5),
                        ),
                        trailing: StatusPill(
                          label: ar ? 'متصل' : 'Online',
                          color: AppTheme.successGreen,
                        ),
                      ),
                  ],
                ],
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
  final Color? color;

  const _StatTile({required this.title, required this.value, this.color});

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(title, style: const TextStyle(fontSize: 10.5, color: Colors.grey)),
        const SizedBox(height: 2),
        Text(
          value,
          style: TextStyle(fontWeight: FontWeight.w900, fontSize: 13.5, color: color),
        ),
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
