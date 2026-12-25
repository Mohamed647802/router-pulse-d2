import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/l10n/app_strings.dart';
import '../../core/theme/app_theme.dart';
import '../../providers/app_controller.dart';
import '../widgets/common_widgets.dart';
import 'sms_inbox_screen.dart';

class LteSignalScreen extends StatefulWidget {
  const LteSignalScreen({super.key});

  @override
  State<LteSignalScreen> createState() => _LteSignalScreenState();
}

class _LteSignalScreenState extends State<LteSignalScreen> {
  final Set<String> _selectedBands = {};
  bool _bandsInitialized = false;
  bool _placementLive = false;

  void _syncInitialBands(List<String> locked) {
    if (!_bandsInitialized) {
      _selectedBands.addAll(locked);
      _bandsInitialized = true;
    }
  }

  void _showApnDialog(BuildContext context, AppController ctrl) {
    final ar = ctrl.isArabic;
    final sig = ctrl.lteSignal;
    final apnC = TextEditingController(text: sig?.apnName ?? 'internet.vodafone.net');
    final userC = TextEditingController(text: sig?.apnUsername ?? 'internet');
    final rawProto = (sig?.apnProtocol ?? 'IPv4v6').trim();
    String proto = switch (rawProto.toLowerCase()) {
      'ipv4' => 'IPv4',
      'ipv6' => 'IPv6',
      'ipv4v6' || 'ipv4/ipv6' => 'IPv4v6',
      _ => rawProto.isEmpty ? 'IPv4v6' : rawProto,
    };
    final protoItems = <String>{'IPv4', 'IPv6', 'IPv4v6', proto}.toList();

    showDialog<void>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setS) => AlertDialog(
          title: Text(ar ? 'تعديل نقطة الوصول (APN)' : 'Edit APN Settings'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                controller: apnC,
                decoration: InputDecoration(labelText: ar ? 'اسم APN' : 'APN Name'),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: userC,
                decoration: InputDecoration(labelText: ar ? 'اسم المستخدم' : 'Username'),
              ),
              const SizedBox(height: 12),
              DropdownButtonFormField<String>(
                initialValue: proto,
                decoration: InputDecoration(labelText: ar ? 'البروتوكول' : 'Protocol'),
                items: protoItems
                    .map(
                      (v) => DropdownMenuItem(
                        value: v,
                        child: Text(v == 'IPv4v6' ? 'IPv4 / IPv6' : v),
                      ),
                    )
                    .toList(),
                onChanged: (v) => setS(() => proto = v ?? 'IPv4v6'),
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: Text(ar ? 'إلغاء' : 'Cancel'),
            ),
            FilledButton(
              onPressed: () async {
                final res = await ctrl.saveApn(
                  apnName: apnC.text.trim(),
                  username: userC.text.trim(),
                  protocol: proto,
                );
                if (ctx.mounted) {
                  Navigator.pop(ctx);
                  ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(content: Text(ar ? res.messageAr : res.messageEn)),
                  );
                }
              },
              child: Text(ar ? 'حفظ' : 'Save'),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final ctrl = context.watch<AppController>();
    final s = AppStrings.of(context);
    final ar = ctrl.isArabic;
    final sig = ctrl.lteSignal;
    final st = ctrl.status;

    if (sig != null) _syncInitialBands(sig.lockedBands);

    final score = sig?.placementScore ?? 0;
    Color scoreColor = AppTheme.successGreen;
    if (score < 45) {
      scoreColor = AppTheme.dangerRed;
    } else if (score < 70) {
      scoreColor = AppTheme.warningAmber;
    }

    return RefreshIndicator(
      onRefresh: ctrl.refreshLiveMetrics,
      child: ListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 28),
        children: [
          // Signal Quality & Placement Assistant Hero
          AppCard(
            child: Column(
              children: [
                Row(
                  children: [
                    Container(
                      width: 68,
                      height: 68,
                      decoration: BoxDecoration(
                        color: scoreColor.withValues(alpha: 0.16),
                        shape: BoxShape.circle,
                        border: Border.all(color: scoreColor, width: 3),
                      ),
                      child: Center(
                        child: Text(
                          '$score',
                          style: TextStyle(
                            fontSize: 22,
                            fontWeight: FontWeight.w900,
                            color: scoreColor,
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 14),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            s.positioningHelper,
                            style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 15),
                          ),
                          const SizedBox(height: 4),
                          Text(
                            sig != null
                                ? (ar
                                    ? 'جودة الإشارة: ${sig.qualityLabel(arabic: true)} • التردد: ${sig.currentBand}'
                                    : 'Quality: ${sig.qualityLabel(arabic: false)} • Band: ${sig.currentBand}')
                                : '—',
                            style: TextStyle(color: scoreColor, fontWeight: FontWeight.w700, fontSize: 13),
                          ),
                          const SizedBox(height: 4),
                          Text(
                            ar
                                ? 'حرّك الراوتر قرب الشباك وراقب ارتفاع RSRP (الأقرب للصفر أفضل) و SINR.'
                                : 'Move router near a window and watch RSRP (closer to 0 is better) & SINR rise.',
                            style: const TextStyle(fontSize: 11.5, color: Colors.grey),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 14),
                Row(
                  children: [
                    Expanded(
                      child: _SignalGauge(
                        label: 'RSRP',
                        value: '${sig?.rsrp ?? 0} dBm',
                        good: (sig?.rsrp ?? -120) >= -90,
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: _SignalGauge(
                        label: 'RSRQ',
                        value: '${sig?.rsrq ?? 0} dB',
                        good: (sig?.rsrq ?? -20) >= -12,
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: _SignalGauge(
                        label: 'SINR',
                        value: '${sig?.sinr ?? 0} dB',
                        good: (sig?.sinr ?? 0) >= 13,
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: _SignalGauge(
                        label: 'RSSI',
                        value: '${sig?.rssi ?? 0} dBm',
                        good: (sig?.rssi ?? -100) >= -70,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                SizedBox(
                  width: double.infinity,
                  child: FilledButton.tonalIcon(
                    onPressed: () async {
                      setState(() => _placementLive = !_placementLive);
                      await ctrl.refreshLiveMetrics();
                    },
                    icon: Icon(_placementLive ? Icons.radar_rounded : Icons.refresh_rounded),
                    label: Text(
                      ar ? 'تحديث قراءة البرج فوراً' : 'Refresh Live Tower Reading',
                    ),
                  ),
                ),
              ],
            ),
          ),

          const SizedBox(height: 16),

          // Mobile Data & Network Mode
          SectionHeader(title: s.networkMode),
          AppCard(
            child: Column(
              children: [
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  secondary: const Icon(Icons.swap_vert_circle_rounded, color: AppTheme.vodafoneCrimson),
                  title: Text(s.mobileData, style: const TextStyle(fontWeight: FontWeight.w700)),
                  subtitle: Text(
                    (st?.mobileDataEnabled ?? true)
                        ? (ar ? 'اتصال الشريحة نشط' : 'Cellular connection active')
                        : (ar ? 'بيانات الشريحة متوقفة' : 'Cellular data paused'),
                  ),
                  value: st?.mobileDataEnabled ?? true,
                  onChanged: (v) async {
                    final res = await ctrl.toggleMobileData(v);
                    if (context.mounted) {
                      ScaffoldMessenger.of(context).showSnackBar(
                        SnackBar(content: Text(ar ? res.messageAr : res.messageEn)),
                      );
                    }
                  },
                ),
                const Divider(),
                const SizedBox(height: 8),
                SegmentedButton<String>(
                  segments: [
                    ButtonSegment(value: '4G_ONLY', label: Text(ar ? '4G فقط' : '4G Only')),
                    ButtonSegment(value: 'AUTO', label: Text(ar ? 'تلقائي' : 'Auto')),
                    ButtonSegment(value: '3G_ONLY', label: Text(ar ? '3G فقط' : '3G Only')),
                  ],
                  selected: {sig?.networkMode ?? '4G_ONLY'},
                  onSelectionChanged: (vals) async {
                    final res = await ctrl.changeNetworkMode(vals.first);
                    if (context.mounted) {
                      ScaffoldMessenger.of(context).showSnackBar(
                        SnackBar(content: Text(ar ? res.messageAr : res.messageEn)),
                      );
                    }
                  },
                ),
              ],
            ),
          ),

          const SizedBox(height: 16),

          // LTE Band Locking
          Row(
            children: [
              Expanded(
                child: Text(
                  s.bandLocking,
                  style: Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w800),
                ),
              ),
              CapabilityBadge(support: ctrl.capabilities.lteBandLock, isArabic: ar),
            ],
          ),
          const SizedBox(height: 8),
          AppCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  ar
                      ? 'اختر الترددات لتثبيتها (فودافون مصر غالباً تعمل على B3 1800MHz و B1 2100MHz و B8 900MHz):'
                      : 'Select LTE bands to lock (Vodafone EG commonly uses B3, B1, B8):',
                  style: const TextStyle(fontSize: 12.5, color: Colors.grey),
                ),
                const SizedBox(height: 10),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: (sig?.supportedBands ?? const ['B1', 'B3', 'B7', 'B8', 'B20', 'B28', 'B38', 'B40'])
                      .map((band) {
                    final sel = _selectedBands.contains(band);
                    return FilterChip(
                      label: Text(band, style: const TextStyle(fontWeight: FontWeight.w700)),
                      selected: sel,
                      onSelected: (v) {
                        setState(() {
                          if (v) {
                            _selectedBands.add(band);
                          } else {
                            _selectedBands.remove(band);
                          }
                        });
                      },
                    );
                  }).toList(),
                ),
                const SizedBox(height: 12),
                Row(
                  children: [
                    Expanded(
                      child: OutlinedButton(
                        onPressed: () async {
                          setState(() => _selectedBands.clear());
                          final res = await ctrl.applyBandLock([]);
                          if (context.mounted) {
                            ScaffoldMessenger.of(context).showSnackBar(
                              SnackBar(content: Text(ar ? res.messageAr : res.messageEn)),
                            );
                          }
                        },
                        child: Text(ar ? 'تلقائي (Auto)' : 'Reset Auto'),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: FilledButton(
                        onPressed: () async {
                          final res = await ctrl.applyBandLock(_selectedBands.toList());
                          if (context.mounted) {
                            ScaffoldMessenger.of(context).showSnackBar(
                              SnackBar(content: Text(ar ? res.messageAr : res.messageEn)),
                            );
                          }
                        },
                        child: Text(ar ? 'تثبيت الترددات' : 'Lock Bands'),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),

          const SizedBox(height: 16),

          // SIM, Tower & APN Card
          SectionHeader(
            title: s.simInfo,
            actionLabel: ar ? 'تعديل APN' : 'Edit APN',
            onAction: () => _showApnDialog(context, ctrl),
          ),
          AppCard(
            child: Column(
              children: [
                _InfoRow(ar ? 'المشغّل' : 'Operator', st?.operatorName ?? 'Vodafone EG'),
                _InfoRow(ar ? 'حالة الشريحة' : 'SIM Status', st?.simStatus ?? 'Ready'),
                _InfoRow('Cell ID / PCI', '${sig?.cellId ?? "—"} / ${sig?.pci ?? "—"}'),
                _InfoRow('EARFCN', sig?.earfcn ?? '—'),
                _InfoRow('IMEI', st?.imei ?? '—'),
                _InfoRow('APN', '${sig?.apnName ?? "—"} (${sig?.apnProtocol ?? "IPv4v6"})'),
              ],
            ),
          ),

          const SizedBox(height: 14),
          FilledButton.tonalIcon(
            onPressed: () => Navigator.of(context).push(
              MaterialPageRoute<void>(builder: (_) => const SmsInboxScreen()),
            ),
            icon: const Icon(Icons.sms_rounded),
            label: Text(
              ar
                  ? 'فتح صندوق رسائل الشريحة SMS (${ctrl.smsInbox.length})'
                  : 'Open SIM SMS Inbox (${ctrl.smsInbox.length})',
            ),
          ),
        ],
      ),
    );
  }
}

class _SignalGauge extends StatelessWidget {
  final String label;
  final String value;
  final bool good;

  const _SignalGauge({
    required this.label,
    required this.value,
    required this.good,
  });

  @override
  Widget build(BuildContext context) {
    final c = good ? AppTheme.successGreen : AppTheme.warningAmber;
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 6),
      decoration: BoxDecoration(
        color: c.withValues(alpha: 0.1),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: c.withValues(alpha: 0.3)),
      ),
      child: Column(
        children: [
          Text(label, style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: c)),
          const SizedBox(height: 4),
          Text(
            value,
            style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w900),
            textAlign: TextAlign.center,
          ),
        ],
      ),
    );
  }
}

class _InfoRow extends StatelessWidget {
  final String label;
  final String value;

  const _InfoRow(this.label, this.value);

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Text(label, style: const TextStyle(color: Colors.grey, fontSize: 13)),
          Text(value, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13)),
        ],
      ),
    );
  }
}
