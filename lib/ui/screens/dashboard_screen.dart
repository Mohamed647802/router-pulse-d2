import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';

import '../../core/l10n/app_strings.dart';
import '../../core/theme/app_theme.dart';
import '../../core/utils/formatters.dart';
import '../../providers/app_controller.dart';
import '../widgets/common_widgets.dart';
import 'quota_manager_screen.dart';
import 'router_webview_screen.dart';
import 'sms_inbox_screen.dart';
import 'speed_test_screen.dart';

class DashboardScreen extends StatelessWidget {
  final void Function(int tabIndex) onNavigateTab;
  final VoidCallback onShowWifiQr;

  const DashboardScreen({
    super.key,
    required this.onNavigateTab,
    required this.onShowWifiQr,
  });

  @override
  Widget build(BuildContext context) {
    final ctrl = context.watch<AppController>();
    final s = AppStrings.of(context);
    final ar = ctrl.isArabic;
    final st = ctrl.status;
    final sig = ctrl.lteSignal;
    final quota = ctrl.quotaConfig;
    final now = DateTime.now();

    final usedGb = quota.computeUsedGb(st?.totalWanBytes ?? 0);
    final remGb = quota.computeRemainingGb(st?.totalWanBytes ?? 0);
    final pct = quota.computeUsedPercent(st?.totalWanBytes ?? 0);
    final daysLeft = quota.daysRemaining(now);
    final dailyBudget = quota.recommendedDailyGb(st?.totalWanBytes ?? 0, now);
    final alertLevel = quota.activeAlertLevel(st?.totalWanBytes ?? 0);
    final cycleEnd = quota.activeCycleEnd(now);

    Color quotaColor = AppTheme.successGreen;
    if (pct >= 90) {
      quotaColor = AppTheme.dangerRed;
    } else if (pct >= 75) {
      quotaColor = AppTheme.warningAmber;
    }

    return RefreshIndicator(
      onRefresh: ctrl.refreshAll,
      child: ListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 28),
        children: [
          if (st == null && !ctrl.isDemoMode)
            Container(
              margin: const EdgeInsets.only(bottom: 12),
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: AppTheme.infoBlue.withValues(alpha: 0.14),
                borderRadius: BorderRadius.circular(12),
                border: Border.all(
                  color: AppTheme.infoBlue.withValues(alpha: 0.4),
                ),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    ar
                        ? 'جاري تحميل بيانات راوتر Vodafone D2-220G1...'
                        : 'Loading Vodafone D2-220G1 data...',
                    style: const TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(height: 8),
                  const LinearProgressIndicator(minHeight: 3),
                ],
              ),
            ),
          if (ctrl.lastError != null && !ctrl.isDemoMode)
            Container(
              margin: const EdgeInsets.only(bottom: 12),
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: AppTheme.warningAmber.withValues(alpha: 0.14),
                borderRadius: BorderRadius.circular(12),
                border: Border.all(
                  color: AppTheme.warningAmber.withValues(alpha: 0.45),
                ),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Icon(
                        Icons.warning_amber_rounded,
                        color: AppTheme.warningAmber,
                        size: 20,
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          ctrl.lastError!,
                          style: const TextStyle(
                            fontSize: 12.5,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 8,
                    runSpacing: 6,
                    children: [
                      FilledButton.tonalIcon(
                        onPressed: ctrl.refreshAll,
                        icon: const Icon(Icons.refresh_rounded, size: 16),
                        label: Text(ar ? 'إعادة المحاولة' : 'Retry'),
                      ),
                      OutlinedButton.icon(
                        onPressed: () => Navigator.of(context).push(
                          MaterialPageRoute<void>(
                            builder: (_) => RouterWebViewScreen(
                              initialUrl: ctrl.activeProfile.baseUrl,
                            ),
                          ),
                        ),
                        icon: const Icon(Icons.open_in_browser_rounded, size: 16),
                        label: Text(ar ? 'صفحة الراوتر' : 'Router Page'),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          if (ctrl.isDemoMode)
            Container(
              margin: const EdgeInsets.only(bottom: 12),
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              decoration: BoxDecoration(
                color: AppTheme.warningAmber.withValues(alpha: 0.14),
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: AppTheme.warningAmber.withValues(alpha: 0.4)),
              ),
              child: Row(
                children: [
                  const Icon(Icons.science_rounded, color: AppTheme.warningAmber, size: 18),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      s.demoBanner,
                      style: const TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                        color: AppTheme.warningAmber,
                      ),
                    ),
                  ),
                ],
              ),
            ),

          if (ctrl.dailyLimitAlertBanner != null)
            Container(
              margin: const EdgeInsets.only(bottom: 12),
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: AppTheme.dangerRed.withValues(alpha: 0.16),
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: AppTheme.dangerRed.withValues(alpha: 0.6)),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      const Icon(Icons.data_usage_rounded, color: AppTheme.dangerRed),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          ctrl.dailyLimitAlertBanner!,
                          style: const TextStyle(
                            fontWeight: FontWeight.w800,
                            fontSize: 13,
                          ),
                        ),
                      ),
                      IconButton(
                        visualDensity: VisualDensity.compact,
                        onPressed: ctrl.dismissDailyLimitBanner,
                        icon: const Icon(Icons.close_rounded, size: 18),
                      ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  FilledButton.tonalIcon(
                    onPressed: () => Navigator.of(context).push(
                      MaterialPageRoute<void>(builder: (_) => const QuotaManagerScreen()),
                    ),
                    icon: const Icon(Icons.tune_rounded, size: 16),
                    label: Text(ar ? 'إدارة الحد اليومي والاستهلاك' : 'Manage Daily Limit'),
                  ),
                ],
              ),
            ),

          if (ctrl.newlyDetectedDevices.isNotEmpty)
            Container(
              margin: const EdgeInsets.only(bottom: 12),
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: AppTheme.dangerRed.withValues(alpha: 0.15),
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: AppTheme.dangerRed.withValues(alpha: 0.45)),
              ),
              child: Row(
                children: [
                  const Icon(Icons.notifications_active_rounded, color: AppTheme.dangerRed),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      ar
                          ? 'جهاز جديد اتصل بالشبكة: ${ctrl.newlyDetectedDevices.first.displayName}'
                          : 'New device joined: ${ctrl.newlyDetectedDevices.first.displayName}',
                      style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13),
                    ),
                  ),
                  TextButton(
                    onPressed: () {
                      ctrl.dismissNewDeviceBanner();
                      onNavigateTab(1);
                    },
                    child: Text(ar ? 'فحص' : 'Inspect'),
                  ),
                ],
              ),
            ),

          // Hero live status + speed card
          AppCard(
            gradient: const LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: [Color(0xFFE60000), Color(0xFF990011)],
            ),
            borderColor: Colors.transparent,
            padding: const EdgeInsets.all(20),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    StatusPill(
                      label: (st?.isOnline ?? false)
                          ? '${st?.operatorName ?? "Vodafone"} • ${st?.networkType ?? "4G+"}'
                          : s.disconnected,
                      color: Colors.white,
                      icon: (st?.isOnline ?? false)
                          ? Icons.cell_tower_rounded
                          : Icons.signal_cellular_off_rounded,
                    ),
                    const Spacer(),
                    if (sig != null)
                      InkWell(
                        onTap: () => onNavigateTab(3),
                        child: StatusPill(
                          label: '${sig.rsrp} dBm • ${sig.qualityLabel(arabic: ar)}',
                          color: Colors.white,
                          icon: Icons.network_cell_rounded,
                        ),
                      ),
                  ],
                ),
                const SizedBox(height: 18),
                Row(
                  children: [
                    Expanded(
                      child: _HeroMetric(
                        label: s.download,
                        value: Formatters.formatSpeedMbps(st?.rxSpeedMbps ?? 0),
                        icon: Icons.arrow_downward_rounded,
                      ),
                    ),
                    Container(
                      width: 1,
                      height: 44,
                      color: Colors.white.withValues(alpha: 0.25),
                    ),
                    Expanded(
                      child: _HeroMetric(
                        label: s.upload,
                        value: Formatters.formatSpeedMbps(st?.txSpeedMbps ?? 0),
                        icon: Icons.arrow_upward_rounded,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 16),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                  decoration: BoxDecoration(
                    color: Colors.black.withValues(alpha: 0.2),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Text(
                        '${s.uptime}: ${Formatters.formatUptime(st?.uptime ?? Duration.zero, arabic: ar)}',
                        style: const TextStyle(color: Colors.white, fontSize: 12),
                      ),
                      Text(
                        'WAN: ${st?.wanIp ?? "—"}',
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),

          const SizedBox(height: 14),

          // Quick action strip
          Row(
            children: [
              _QuickActionButton(
                icon: Icons.devices_rounded,
                label: '${st?.connectedDevicesCount ?? ctrl.devices.where((d) => d.isOnline).length} ${s.navDevices}',
                color: AppTheme.infoBlue,
                onTap: () => onNavigateTab(1),
              ),
              const SizedBox(width: 8),
              _QuickActionButton(
                icon: Icons.qr_code_2_rounded,
                label: s.shareWifiQr,
                color: AppTheme.successGreen,
                onTap: onShowWifiQr,
              ),
              const SizedBox(width: 8),
              _QuickActionButton(
                icon: Icons.speed_rounded,
                label: s.speedTest,
                color: AppTheme.cyanAccent,
                onTap: () => Navigator.of(context).push(
                  MaterialPageRoute<void>(builder: (_) => const SpeedTestScreen()),
                ),
              ),
              const SizedBox(width: 8),
              _QuickActionButton(
                icon: Icons.sms_rounded,
                label: '${s.smsInbox}${st != null && st.unreadSmsCount > 0 ? " (${st.unreadSmsCount})" : ""}',
                color: AppTheme.warningAmber,
                onTap: () => Navigator.of(context).push(
                  MaterialPageRoute<void>(builder: (_) => const SmsInboxScreen()),
                ),
              ),
            ],
          ),

          const SizedBox(height: 18),

          // Flexible Quota Card
          SectionHeader(
            title: s.quotaTitle,
            actionLabel: s.configureQuota,
            onAction: () => Navigator.of(context).push(
              MaterialPageRoute<void>(builder: (_) => const QuotaManagerScreen()),
            ),
          ),
          AppCard(
            onTap: () => Navigator.of(context).push(
              MaterialPageRoute<void>(builder: (_) => const QuotaManagerScreen()),
            ),
            child: Column(
              children: [
                Row(
                  children: [
                    SizedBox(
                      width: 82,
                      height: 82,
                      child: Stack(
                        alignment: Alignment.center,
                        children: [
                          SizedBox(
                            width: 82,
                            height: 82,
                            child: CircularProgressIndicator(
                              value: (pct / 100).clamp(0.0, 1.0),
                              strokeWidth: 8,
                              backgroundColor: quotaColor.withValues(alpha: 0.15),
                              valueColor: AlwaysStoppedAnimation(quotaColor),
                              strokeCap: StrokeCap.round,
                            ),
                          ),
                          Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text(
                                '${pct.toStringAsFixed(0)}%',
                                style: TextStyle(
                                  fontWeight: FontWeight.w900,
                                  fontSize: 18,
                                  color: quotaColor,
                                ),
                              ),
                              Text(
                                s.used,
                                style: const TextStyle(fontSize: 10, color: Colors.grey),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 16),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Text(
                                Formatters.formatGb(remGb),
                                style: const TextStyle(
                                  fontSize: 22,
                                  fontWeight: FontWeight.w900,
                                ),
                              ),
                              const SizedBox(width: 6),
                              Text(
                                s.remaining,
                                style: const TextStyle(color: Colors.grey, fontSize: 13),
                              ),
                            ],
                          ),
                          const SizedBox(height: 4),
                          Text(
                            ar
                                ? 'المستهلك ${Formatters.formatGb(usedGb)} من أصل ${quota.totalPackageGb.toStringAsFixed(0)} GB'
                                : 'Used ${Formatters.formatGb(usedGb)} of ${quota.totalPackageGb.toStringAsFixed(0)} GB',
                            style: const TextStyle(fontSize: 12.5, color: Colors.grey),
                          ),
                          const SizedBox(height: 6),
                          Wrap(
                            spacing: 6,
                            runSpacing: 6,
                            children: [
                              StatusPill(
                                label: '${ar ? "اليوم:" : "Today:"} ${Formatters.formatGb(quota.todayUsageGb(now))}',
                                color: quota.isDailyLimitReached(now)
                                    ? AppTheme.dangerRed
                                    : AppTheme.cyanAccent,
                                icon: Icons.today_rounded,
                              ),
                              StatusPill(
                                label: '$daysLeft ${s.daysLeft}',
                                color: AppTheme.infoBlue,
                                icon: Icons.calendar_today_rounded,
                              ),
                              StatusPill(
                                label: '${Formatters.formatGb(dailyBudget)}/${ar ? "يوم" : "day"}',
                                color: quotaColor,
                                icon: Icons.trending_down_rounded,
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                const Divider(height: 1),
                const SizedBox(height: 10),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text(
                      ar
                          ? 'تجدد تلقائياً: ${DateFormat('yyyy/MM/dd').format(cycleEnd)}'
                          : 'Auto-renews: ${DateFormat('yyyy/MM/dd').format(cycleEnd)}',
                      style: const TextStyle(fontSize: 12, color: Colors.grey),
                    ),
                    if (alertLevel != null)
                      StatusPill(
                        label: ar ? 'تنبيه استهلاك $alertLevel' : 'Alert $alertLevel',
                        color: AppTheme.dangerRed,
                        icon: Icons.warning_amber_rounded,
                      ),
                  ],
                ),
              ],
            ),
          ),

          const SizedBox(height: 18),

          // Live Traffic Graph
          SectionHeader(title: s.liveTrafficChart),
          AppCard(
            padding: const EdgeInsets.fromLTRB(12, 18, 16, 12),
            child: Column(
              children: [
                Row(
                  children: [
                    const SizedBox(width: 6),
                    _LegendDot(color: AppTheme.vodafoneCrimson, label: s.download),
                    const SizedBox(width: 14),
                    _LegendDot(color: AppTheme.cyanAccent, label: s.upload),
                    const Spacer(),
                    Text(
                      'Mbps',
                      style: TextStyle(fontSize: 11, color: Colors.grey.shade500),
                    ),
                  ],
                ),
                const SizedBox(height: 14),
                SizedBox(
                  height: 160,
                  child: ctrl.trafficHistory.length < 2
                      ? Center(
                          child: Text(
                            ar
                                ? 'جاري جمع قراءات السرعة الحية...'
                                : 'Collecting live traffic samples...',
                            style: const TextStyle(color: Colors.grey),
                          ),
                        )
                      : LineChart(
                          LineChartData(
                            gridData: FlGridData(
                              show: true,
                              drawVerticalLine: false,
                              horizontalInterval: 20,
                              getDrawingHorizontalLine: (_) => FlLine(
                                color: Colors.grey.withValues(alpha: 0.15),
                                strokeWidth: 1,
                              ),
                            ),
                            titlesData: FlTitlesData(
                              topTitles: const AxisTitles(sideTitles: SideTitles(showTitles: false)),
                              rightTitles: const AxisTitles(sideTitles: SideTitles(showTitles: false)),
                              bottomTitles: const AxisTitles(sideTitles: SideTitles(showTitles: false)),
                              leftTitles: AxisTitles(
                                sideTitles: SideTitles(
                                  showTitles: true,
                                  reservedSize: 34,
                                  getTitlesWidget: (v, _) => Text(
                                    v.toInt().toString(),
                                    style: const TextStyle(fontSize: 10, color: Colors.grey),
                                  ),
                                ),
                              ),
                            ),
                            borderData: FlBorderData(show: false),
                            lineBarsData: [
                              LineChartBarData(
                                spots: [
                                  for (var i = 0; i < ctrl.trafficHistory.length; i++)
                                    FlSpot(i.toDouble(), ctrl.trafficHistory[i].downloadMbps),
                                ],
                                isCurved: true,
                                color: AppTheme.vodafoneCrimson,
                                barWidth: 3,
                                dotData: const FlDotData(show: false),
                                belowBarData: BarAreaData(
                                  show: true,
                                  color: AppTheme.vodafoneCrimson.withValues(alpha: 0.14),
                                ),
                              ),
                              LineChartBarData(
                                spots: [
                                  for (var i = 0; i < ctrl.trafficHistory.length; i++)
                                    FlSpot(i.toDouble(), ctrl.trafficHistory[i].uploadMbps),
                                ],
                                isCurved: true,
                                color: AppTheme.cyanAccent,
                                barWidth: 2.2,
                                dotData: const FlDotData(show: false),
                              ),
                            ],
                          ),
                        ),
                ),
              ],
            ),
          ),

          const SizedBox(height: 18),

          // Quick Reboot & 4G Signal shortcut
          Row(
            children: [
              Expanded(
                child: AppCard(
                  onTap: () => onNavigateTab(3),
                  child: Row(
                    children: [
                      const Icon(Icons.radar_rounded, color: AppTheme.successGreen),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              ar ? 'إشارة 4G LTE' : '4G LTE Signal',
                              style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13),
                            ),
                            Text(
                              sig != null
                                  ? 'SINR ${sig.sinr} dB • ${sig.currentBand}'
                                  : '—',
                              style: const TextStyle(fontSize: 11.5, color: Colors.grey),
                              overflow: TextOverflow.ellipsis,
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: AppCard(
                  onTap: () => _confirmReboot(context, ctrl, ar),
                  child: Row(
                    children: [
                      const Icon(Icons.restart_alt_rounded, color: AppTheme.vodafoneCrimson),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              s.quickReboot,
                              style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13),
                            ),
                            Text(
                              ar ? 'تنشيط الراوتر الآن' : 'Restart D2-220G1',
                              style: const TextStyle(fontSize: 11.5, color: Colors.grey),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Future<void> _confirmReboot(
    BuildContext context,
    AppController ctrl,
    bool ar,
  ) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(ar ? 'إعادة تشغيل الراوتر؟' : 'Reboot Router?'),
        content: Text(
          ar
              ? 'سيتم فصل الإنترنت مؤقتاً لمدة دقيقة تقريباً حتى يعيد راوتر D2-220G1 التشغيل.'
              : 'Internet will disconnect briefly for ~1 minute while D2-220G1 restarts.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text(ar ? 'إلغاء' : 'Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(ar ? 'إعادة التشغيل' : 'Reboot Now'),
          ),
        ],
      ),
    );
    if (confirmed == true && context.mounted) {
      final res = await ctrl.rebootRouter();
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(ar ? res.messageAr : res.messageEn)),
        );
      }
    }
  }
}

class _HeroMetric extends StatelessWidget {
  final String label;
  final String value;
  final IconData icon;

  const _HeroMetric({
    required this.label,
    required this.value,
    required this.icon,
  });

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(icon, color: Colors.white70, size: 16),
            const SizedBox(width: 4),
            Text(label, style: const TextStyle(color: Colors.white70, fontSize: 12.5)),
          ],
        ),
        const SizedBox(height: 6),
        Text(
          value,
          style: const TextStyle(
            color: Colors.white,
            fontSize: 22,
            fontWeight: FontWeight.w900,
          ),
        ),
      ],
    );
  }
}

class _QuickActionButton extends StatelessWidget {
  final IconData icon;
  final String label;
  final Color color;
  final VoidCallback onTap;

  const _QuickActionButton({
    required this.icon,
    required this.label,
    required this.color,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Expanded(
      child: AppCard(
        padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 6),
        onTap: onTap,
        child: Column(
          children: [
            Container(
              padding: const EdgeInsets.all(8),
              decoration: BoxDecoration(
                color: color.withValues(alpha: 0.14),
                borderRadius: BorderRadius.circular(12),
              ),
              child: Icon(icon, color: color, size: 20),
            ),
            const SizedBox(height: 6),
            Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w700),
            ),
          ],
        ),
      ),
    );
  }
}

class _LegendDot extends StatelessWidget {
  final Color color;
  final String label;

  const _LegendDot({required this.color, required this.label});

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: 10,
          height: 10,
          decoration: BoxDecoration(color: color, shape: BoxShape.circle),
        ),
        const SizedBox(width: 6),
        Text(label, style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600)),
      ],
    );
  }
}
