import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../../core/l10n/app_strings.dart';
import '../../core/theme/app_theme.dart';
import '../../models/network_tools_models.dart';
import '../../providers/app_controller.dart';
import '../widgets/common_widgets.dart';
import 'endpoint_inspector_screen.dart';
import 'router_webview_screen.dart';

class ToolsScreen extends StatelessWidget {
  final void Function(int tabIndex) onNavigateTab;

  const ToolsScreen({super.key, required this.onNavigateTab});

  @override
  Widget build(BuildContext context) {
    final ctrl = context.watch<AppController>();
    final s = AppStrings.of(context);
    final ar = ctrl.isArabic;
    final audit = ctrl.runSecurityAudit();

    Color auditColor = AppTheme.successGreen;
    if (audit.score < 60) {
      auditColor = AppTheme.dangerRed;
    } else if (audit.score < 85) {
      auditColor = AppTheme.warningAmber;
    }

    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
      children: [
        // 1) Security Audit Card
        SectionHeader(title: s.securityAudit),
        AppCard(
          child: Column(
            children: [
              Row(
                children: [
                  Container(
                    width: 60,
                    height: 60,
                    decoration: BoxDecoration(
                      color: auditColor.withValues(alpha: 0.14),
                      shape: BoxShape.circle,
                      border: Border.all(color: auditColor, width: 2.5),
                    ),
                    child: Center(
                      child: Text(
                        '${audit.score}',
                        style: TextStyle(
                          fontSize: 20,
                          fontWeight: FontWeight.w900,
                          color: auditColor,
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
                          audit.score >= 85
                              ? (ar ? 'أمان الشبكة ممتاز' : 'Strong Network Security')
                              : (ar ? 'توجد توصيات لتحسين الأمان' : 'Security Improvements Needed'),
                          style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 15),
                        ),
                        Text(
                          ar
                              ? 'فحص WPS، قوة الباسورد، UPnP، الأجهزة الغريبة، وقفل التطبيق'
                              : 'Checks WPS, Wi-Fi password, UPnP, unknown devices & App Lock',
                          style: const TextStyle(fontSize: 12, color: Colors.grey),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              ...audit.items.map((item) {
                final icon = item.severity == AuditSeverity.pass
                    ? Icons.check_circle_rounded
                    : (item.severity == AuditSeverity.critical
                        ? Icons.error_rounded
                        : Icons.warning_amber_rounded);
                final color = item.severity == AuditSeverity.pass
                    ? AppTheme.successGreen
                    : (item.severity == AuditSeverity.critical
                        ? AppTheme.dangerRed
                        : AppTheme.warningAmber);
                return ListTile(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  leading: Icon(icon, color: color, size: 20),
                  title: Text(
                    ar ? item.titleAr : item.titleEn,
                    style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13),
                  ),
                  subtitle: Text(
                    ar ? item.detailAr : item.detailEn,
                    style: const TextStyle(fontSize: 11.5),
                  ),
                  trailing: item.actionRoute != null
                      ? const Icon(Icons.chevron_right_rounded, size: 18)
                      : null,
                  onTap: item.actionRoute == null
                      ? null
                      : () {
                          if (item.actionRoute == 'wifi') onNavigateTab(2);
                          if (item.actionRoute == 'devices') onNavigateTab(1);
                          if (item.actionRoute == 'webview') {
                            Navigator.of(context).push(
                              MaterialPageRoute<void>(
                                builder: (_) => RouterWebViewScreen(
                                  initialUrl: ctrl.activeProfile.baseUrl,
                                ),
                              ),
                            );
                          }
                        },
                );
              }),
            ],
          ),
        ),

        const SizedBox(height: 18),

        // 2) Smart DNS Presets
        SectionHeader(title: s.smartDns),
        AppCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                '${ar ? "الـ DNS الحالي:" : "Active DNS:"} ${ctrl.status?.primaryDns ?? "—"} / ${ctrl.status?.secondaryDns ?? "—"}',
                style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13),
              ),
              const SizedBox(height: 10),
              ...DnsPreset.defaults.map((preset) {
                final isActive = ctrl.status?.primaryDns == preset.primary;
                return ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: Icon(
                    isActive ? Icons.radio_button_checked_rounded : Icons.dns_rounded,
                    color: isActive ? AppTheme.vodafoneCrimson : Colors.grey,
                  ),
                  title: Text(
                    ar ? preset.nameAr : preset.nameEn,
                    style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13.5),
                  ),
                  subtitle: Text(
                    '${ar ? preset.descriptionAr : preset.descriptionEn}\n${preset.primary} • ${preset.secondary}',
                    style: const TextStyle(fontSize: 11.5),
                  ),
                  trailing: FilledButton.tonal(
                    onPressed: () async {
                      final res = await ctrl.applyDns(preset.primary, preset.secondary);
                      if (context.mounted) {
                        ScaffoldMessenger.of(context).showSnackBar(
                          SnackBar(content: Text(ar ? res.messageAr : res.messageEn)),
                        );
                      }
                    },
                    child: Text(isActive ? (ar ? 'مفعّل' : 'Active') : (ar ? 'تطبيق' : 'Apply')),
                  ),
                );
              }),
            ],
          ),
        ),

        const SizedBox(height: 18),

        // 3) Parental Control Schedules
        SectionHeader(
          title: s.parentalControl,
          actionLabel: ar ? 'إضافة جدول' : 'Add Schedule',
          onAction: () => _showAddParentalDialog(context, ctrl),
        ),
        AppCard(
          child: ctrl.parentalSchedules.isEmpty
              ? Text(
                  ar
                      ? 'لا توجد جداول تحكم أبوي بعد. يمكنك تحديد ساعات فصل الإنترنت لأجهزة الأطفال أو وقت النوم.'
                      : 'No parental schedules yet. Add bedtime or study-time internet pauses per device.',
                  style: const TextStyle(fontSize: 13, color: Colors.grey),
                )
              : Column(
                  children: ctrl.parentalSchedules.map((sch) {
                    return ListTile(
                      contentPadding: EdgeInsets.zero,
                      leading: const Icon(Icons.family_restroom_rounded, color: AppTheme.infoBlue),
                      title: Text(sch.title, style: const TextStyle(fontWeight: FontWeight.w700)),
                      subtitle: Text('${sch.targetName} • ${sch.startTime} → ${sch.endTime}'),
                      trailing: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Switch(
                            value: sch.enabled,
                            onChanged: (v) => ctrl.saveParentalSchedule(sch.copyWith(enabled: v)),
                          ),
                          IconButton(
                            icon: const Icon(Icons.delete_outline_rounded, size: 19),
                            onPressed: () => ctrl.deleteParentalSchedule(sch.id),
                          ),
                        ],
                      ),
                    );
                  }).toList(),
                ),
        ),

        const SizedBox(height: 18),

        // 4) Advanced Network Tools (Static DHCP, Port Forwarding, UPnP, Auto-Reboot)
        SectionHeader(title: s.advancedNetwork),
        AppCard(
          child: Column(
            children: [
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                secondary: const Icon(Icons.hub_rounded, color: AppTheme.cyanAccent),
                title: const Text('UPnP', style: TextStyle(fontWeight: FontWeight.w700)),
                subtitle: Text(
                  ar ? 'فتح المنافذ التلقائي للألعاب (PlayStation / Xbox)' : 'Auto port mapping for gaming consoles',
                ),
                value: ctrl.status?.upnpEnabled ?? false,
                onChanged: (v) async {
                  final res = await ctrl.toggleUpnp(v);
                  if (context.mounted) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(content: Text(ar ? res.messageAr : res.messageEn)),
                    );
                  }
                },
              ),
              const Divider(),
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.push_pin_rounded, color: AppTheme.infoBlue),
                title: Text(ar ? 'تثبيت الـ IP للأجهزة (Static DHCP)' : 'Static DHCP IP Leases'),
                subtitle: Text('${ctrl.staticLeases.length} ${ar ? "جهاز مثبت" : "reserved"}'),
                trailing: const Icon(Icons.chevron_right_rounded),
                onTap: () => _showStaticDhcpSheet(context, ctrl),
              ),
              const Divider(),
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.alt_route_rounded, color: AppTheme.warningAmber),
                title: Text(ar ? 'فتح المنافذ (Port Forwarding)' : 'Port Forwarding Rules'),
                subtitle: Text('${ctrl.portRules.length} ${ar ? "قاعدة" : "rule(s)"}'),
                trailing: const Icon(Icons.chevron_right_rounded),
                onTap: () => _showPortForwardSheet(context, ctrl),
              ),
              const Divider(),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                secondary: const Icon(Icons.lightbulb_outline_rounded, color: AppTheme.warningAmber),
                title: Text(
                  ar ? 'إضاءة لمبات الراوتر (Router LEDs)' : 'Router LEDs',
                  style: const TextStyle(fontWeight: FontWeight.w700),
                ),
                subtitle: Text(
                  ar
                      ? 'تشغيل أو إطفاء مؤشرات الإضاءة الأمامية للراوتر'
                      : 'Toggle front-panel indicator LEDs on the router',
                ),
                value: ctrl.routerLedEnabled ?? true,
                onChanged: (v) async {
                  final res = await ctrl.toggleRouterLed(v);
                  if (context.mounted) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(content: Text(ar ? res.messageAr : res.messageEn)),
                    );
                  }
                },
              ),
              const Divider(),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                secondary: const Icon(Icons.schedule_rounded, color: AppTheme.vodafoneCrimson),
                title: Text(s.autoRebootSchedule, style: const TextStyle(fontWeight: FontWeight.w700)),
                subtitle: Text(
                  ctrl.autoReboot.enabled
                      ? '${ar ? "مجدول الساعة" : "Scheduled at"} ${ctrl.autoReboot.timeHHmm}'
                      : (ar ? 'إعادة تشغيل دورية فجراً لتنشيط الشبكة' : 'Periodic early-morning refresh'),
                ),
                value: ctrl.autoReboot.enabled,
                onChanged: (v) => ctrl.saveAutoReboot(ctrl.autoReboot.copyWith(enabled: v)),
              ),
            ],
          ),
        ),

        const SizedBox(height: 18),

        // 4.5) Hidden Telnet Bridge (LAN Only)
        SectionHeader(
          title: ar
              ? 'جسر Telnet المخفي (تثبيت الترددات وتحديد السرعة)'
              : 'Hidden Telnet Bridge (Band Lock & QoS)',
        ),
        _TelnetBridgeCard(
          onOpenConfig: () => _showTelnetConfigSheet(context, ctrl),
        ),

        const SizedBox(height: 18),

        // 5) Diagnostics, WebView Fallback & Backup
        SectionHeader(title: ar ? 'التشخيص والتوافق والنسخ الاحتياطي' : 'Diagnostics & Backup'),
        AppCard(
          child: Column(
            children: [
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.api_rounded, color: AppTheme.vodafoneCrimson),
                title: Text(s.endpointInspector, style: const TextStyle(fontWeight: FontWeight.w700)),
                subtitle: Text(
                  ar
                      ? 'فحص استجابة سوفتوير D2-220G1 وتخصيص روابط الـ API'
                      : 'Probe real D2-220G1 endpoints & customize API paths',
                ),
                trailing: const Icon(Icons.chevron_right_rounded),
                onTap: () => Navigator.of(context).push(
                  MaterialPageRoute<void>(builder: (_) => const EndpointInspectorScreen()),
                ),
              ),
              const Divider(),
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.open_in_browser_rounded, color: AppTheme.infoBlue),
                title: Text(s.openWebFallback, style: const TextStyle(fontWeight: FontWeight.w700)),
                subtitle: Text(ctrl.activeProfile.baseUrl),
                trailing: const Icon(Icons.chevron_right_rounded),
                onTap: () => Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (_) => RouterWebViewScreen(initialUrl: ctrl.activeProfile.baseUrl),
                  ),
                ),
              ),
              const Divider(),
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.backup_rounded, color: AppTheme.successGreen),
                title: Text(s.backupRestore, style: const TextStyle(fontWeight: FontWeight.w700)),
                subtitle: Text(
                  ar ? 'تصدير أو استيراد أسماء الأجهزة والباقة وإعداداتك (JSON)' : 'Export or import app config JSON',
                ),
                trailing: const Icon(Icons.chevron_right_rounded),
                onTap: () => _showBackupDialog(context, ctrl),
              ),
            ],
          ),
        ),

        const SizedBox(height: 18),

        // 6) App Settings & Privacy
        SectionHeader(title: s.appSettings),
        AppCard(
          child: Column(
            children: [
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                secondary: const Icon(Icons.dark_mode_rounded),
                title: Text(s.darkMode),
                value: ctrl.darkMode,
                onChanged: ctrl.setDarkMode,
              ),
              const Divider(),
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.translate_rounded),
                title: Text(s.language),
                trailing: SegmentedButton<String>(
                  segments: const [
                    ButtonSegment(value: 'ar', label: Text('العربية')),
                    ButtonSegment(value: 'en', label: Text('EN')),
                  ],
                  selected: {ctrl.locale.languageCode},
                  onSelectionChanged: (vals) => ctrl.setLocaleCode(vals.first),
                ),
              ),
              const Divider(),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                secondary: const Icon(Icons.fingerprint_rounded),
                title: Text(s.appLock),
                subtitle: Text(
                  ar ? 'محلي 100% — بدون أي سيرفر خارجي أو إعلانات' : '100% local — zero cloud servers or ads',
                  style: const TextStyle(fontSize: 11.5),
                ),
                value: ctrl.appLockEnabled,
                onChanged: (v) async {
                  if (v) {
                    _showSetPinDialog(context, ctrl);
                  } else {
                    await ctrl.setAppLockEnabled(false);
                  }
                },
              ),
              const Divider(),
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.logout_rounded, color: AppTheme.dangerRed),
                title: Text(
                  s.logout,
                  style: const TextStyle(color: AppTheme.dangerRed, fontWeight: FontWeight.w700),
                ),
                onTap: () => ctrl.disconnect(),
              ),
            ],
          ),
        ),
      ],
    );
  }

  void _showSetPinDialog(BuildContext context, AppController ctrl) {
    final ar = ctrl.isArabic;
    final pinC = TextEditingController();
    showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(ar ? 'تعيين رمز PIN لقفل التطبيق' : 'Set App Lock PIN'),
        content: TextField(
          controller: pinC,
          keyboardType: TextInputType.number,
          obscureText: true,
          maxLength: 6,
          decoration: InputDecoration(
            labelText: ar ? 'أدخل 4 إلى 6 أرقام' : 'Enter 4-6 digits',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: Text(ar ? 'إلغاء' : 'Cancel'),
          ),
          FilledButton(
            onPressed: () async {
              if (pinC.text.trim().length < 4) return;
              await ctrl.setAppLockEnabled(true, pin: pinC.text.trim());
              if (ctx.mounted) Navigator.pop(ctx);
            },
            child: Text(ar ? 'تفعيل القفل' : 'Enable Lock'),
          ),
        ],
      ),
    );
  }

  void _showAddParentalDialog(BuildContext context, AppController ctrl) {
    final ar = ctrl.isArabic;
    final titleC = TextEditingController(text: ar ? 'وقت النوم' : 'Bedtime Pause');
    final startC = TextEditingController(text: '22:30');
    final endC = TextEditingController(text: '07:00');
    String selectedMac = ctrl.devices.isNotEmpty ? ctrl.devices.first.normalizedMac : '';
    String selectedName = ctrl.devices.isNotEmpty ? ctrl.devices.first.displayName : 'Device';

    showDialog<void>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setS) => AlertDialog(
          title: Text(ar ? 'إضافة جدول تحكم أبوي' : 'Add Parental Schedule'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                controller: titleC,
                decoration: InputDecoration(labelText: ar ? 'عنوان الجدول' : 'Schedule Name'),
              ),
              const SizedBox(height: 10),
              if (ctrl.devices.isNotEmpty)
                DropdownButtonFormField<String>(
                  initialValue: selectedMac,
                  decoration: InputDecoration(labelText: ar ? 'الجهاز المستهدف' : 'Target Device'),
                  items: ctrl.devices
                      .map(
                        (d) => DropdownMenuItem(
                          value: d.normalizedMac,
                          child: Text(d.displayName, overflow: TextOverflow.ellipsis),
                        ),
                      )
                      .toList(),
                  onChanged: (v) {
                    if (v == null) return;
                    final dev = ctrl.devices.firstWhere((e) => e.normalizedMac == v);
                    setS(() {
                      selectedMac = v;
                      selectedName = dev.displayName;
                    });
                  },
                ),
              const SizedBox(height: 10),
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: startC,
                      decoration: InputDecoration(labelText: ar ? 'من (HH:mm)' : 'From'),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: TextField(
                      controller: endC,
                      decoration: InputDecoration(labelText: ar ? 'إلى (HH:mm)' : 'To'),
                    ),
                  ),
                ],
              ),
            ],
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: Text(ar ? 'إلغاء' : 'Cancel')),
            FilledButton(
              onPressed: () async {
                await ctrl.saveParentalSchedule(
                  ParentalSchedule(
                    id: 'ps_${DateTime.now().millisecondsSinceEpoch}',
                    title: titleC.text.trim(),
                    targetMac: selectedMac,
                    targetName: selectedName,
                    startTime: startC.text.trim(),
                    endTime: endC.text.trim(),
                  ),
                );
                if (ctx.mounted) Navigator.pop(ctx);
              },
              child: Text(ar ? 'حفظ' : 'Save'),
            ),
          ],
        ),
      ),
    );
  }

  void _showStaticDhcpSheet(BuildContext context, AppController ctrl) {
    final ar = ctrl.isArabic;
    final macC = TextEditingController();
    final parts = ctrl.activeProfile.host.trim().split('.');
    final ipPrefix = parts.length == 4
        ? '${parts[0]}.${parts[1]}.${parts[2]}.'
        : '192.168.0.';
    final ipC = TextEditingController(text: ipPrefix);
    final labelC = TextEditingController();

    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (ctx) => Padding(
        padding: EdgeInsets.fromLTRB(20, 8, 20, MediaQuery.of(ctx).viewInsets.bottom + 24),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                ar ? 'تثبيت الـ IP للأجهزة (Static DHCP)' : 'Static DHCP Reservations',
                style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 16),
              ),
              const SizedBox(height: 12),
              ...ctrl.staticLeases.map(
                (l) => ListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text('${l.label} (${l.ip})'),
                  subtitle: Text(l.mac),
                  trailing: IconButton(
                    icon: const Icon(Icons.delete_outline_rounded, color: AppTheme.dangerRed),
                    onPressed: () async {
                      await ctrl.removeStaticLease(l.mac);
                      if (ctx.mounted) Navigator.pop(ctx);
                    },
                  ),
                ),
              ),
              const Divider(),
              TextField(controller: labelC, decoration: InputDecoration(labelText: ar ? 'اسم الجهاز' : 'Device Label')),
              const SizedBox(height: 8),
              TextField(controller: macC, decoration: const InputDecoration(labelText: 'MAC Address')),
              const SizedBox(height: 8),
              TextField(controller: ipC, decoration: InputDecoration(labelText: ar ? 'عنوان IP الثابت' : 'Static IP')),
              const SizedBox(height: 12),
              FilledButton(
                onPressed: () async {
                  if (macC.text.trim().isEmpty) return;
                  await ctrl.addStaticLease(
                    StaticDhcpLease(
                      mac: macC.text.trim(),
                      ip: ipC.text.trim(),
                      label: labelC.text.trim().isEmpty ? 'Reserved Device' : labelC.text.trim(),
                    ),
                  );
                  if (ctx.mounted) Navigator.pop(ctx);
                },
                child: Text(ar ? 'حفظ التثبيت' : 'Save Reservation'),
              ),
            ],
          ),
        ),
      ),
    );
  }

  void _showPortForwardSheet(BuildContext context, AppController ctrl) {
    final ar = ctrl.isArabic;
    final nameC = TextEditingController();
    final ipC = TextEditingController(text: '192.168.1.50');
    final portC = TextEditingController(text: '8080');

    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (ctx) => Padding(
        padding: EdgeInsets.fromLTRB(20, 8, 20, MediaQuery.of(ctx).viewInsets.bottom + 24),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                ar ? 'قواعد فتح المنافذ (Port Forwarding)' : 'Port Forwarding Rules',
                style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 16),
              ),
              const SizedBox(height: 12),
              ...ctrl.portRules.map(
                (r) => ListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text('${r.name} (${r.protocol})'),
                  subtitle: Text('${r.internalIp}:${r.internalPort} ← Ext ${r.externalPort}'),
                  trailing: IconButton(
                    icon: const Icon(Icons.delete_outline_rounded, color: AppTheme.dangerRed),
                    onPressed: () async {
                      await ctrl.removePortForward(r.id);
                      if (ctx.mounted) Navigator.pop(ctx);
                    },
                  ),
                ),
              ),
              const Divider(),
              TextField(controller: nameC, decoration: InputDecoration(labelText: ar ? 'اسم القاعدة' : 'Rule Name')),
              const SizedBox(height: 8),
              Row(
                children: [
                  Expanded(child: TextField(controller: ipC, decoration: const InputDecoration(labelText: 'Internal IP'))),
                  const SizedBox(width: 8),
                  SizedBox(
                    width: 110,
                    child: TextField(
                      controller: portC,
                      keyboardType: TextInputType.number,
                      decoration: const InputDecoration(labelText: 'Port'),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              FilledButton(
                onPressed: () async {
                  final p = int.tryParse(portC.text.trim()) ?? 80;
                  await ctrl.addPortForward(
                    PortForwardRule(
                      id: 'pf_${DateTime.now().millisecondsSinceEpoch}',
                      name: nameC.text.trim().isEmpty ? 'Custom Port' : nameC.text.trim(),
                      internalIp: ipC.text.trim(),
                      externalPort: p,
                      internalPort: p,
                    ),
                  );
                  if (ctx.mounted) Navigator.pop(ctx);
                },
                child: Text(ar ? 'إضافة القاعدة' : 'Add Rule'),
              ),
            ],
          ),
        ),
      ),
    );
  }

  void _showBackupDialog(BuildContext context, AppController ctrl) {
    final ar = ctrl.isArabic;
    final backupText = ctrl.storage.exportBackupJson();
    final importCtrl = TextEditingController();

    showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(ar ? 'النسخ الاحتياطي والاستعادة' : 'Backup & Restore'),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              FilledButton.tonalIcon(
                onPressed: () {
                  Clipboard.setData(ClipboardData(text: backupText));
                  ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(content: Text(ar ? 'تم نسخ النسخة الاحتياطية (JSON)' : 'Backup JSON copied')),
                  );
                },
                icon: const Icon(Icons.copy_rounded),
                label: Text(ar ? 'نسخ النسخة الاحتياطية الحالية' : 'Copy Current Backup JSON'),
              ),
              const SizedBox(height: 14),
              TextField(
                controller: importCtrl,
                maxLines: 4,
                decoration: InputDecoration(
                  labelText: ar ? 'الصق JSON هنا للاستعادة' : 'Paste Backup JSON to Restore',
                ),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: Text(ar ? 'إغلاق' : 'Close')),
          FilledButton(
            onPressed: () async {
              if (importCtrl.text.trim().isEmpty) return;
              try {
                await ctrl.storage.importBackupJson(importCtrl.text.trim());
                await ctrl.init();
                if (ctx.mounted) {
                  Navigator.pop(ctx);
                  ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(content: Text(ar ? 'تمت الاستعادة بنجاح' : 'Restored successfully')),
                  );
                }
              } catch (e) {
                if (ctx.mounted) {
                  ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(content: Text(ar ? 'ملف JSON غير صالح' : 'Invalid JSON backup')),
                  );
                }
              }
            },
            child: Text(ar ? 'استعادة' : 'Restore'),
          ),
        ],
      ),
    );
  }

  void _showTelnetConfigSheet(BuildContext context, AppController ctrl) {
    final ar = ctrl.isArabic;
    final userCtrl = TextEditingController(text: ctrl.activeProfile.telnetUsername);
    final portCtrl = TextEditingController(text: ctrl.activeProfile.telnetPort.toString());
    final passCtrl = TextEditingController();
    bool testing = false;
    bool loadedSavedPass = false;

    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setS) {
          if (!loadedSavedPass) {
            loadedSavedPass = true;
            ctrl.storage.getTelnetPassword(ctrl.activeProfile.id).then((saved) {
              if (saved != null && saved.isNotEmpty && ctx.mounted && passCtrl.text.isEmpty) {
                passCtrl.text = saved;
              }
            });
          }

          return Padding(
            padding: EdgeInsets.fromLTRB(
              20,
              8,
              20,
              MediaQuery.of(ctx).viewInsets.bottom + 24,
            ),
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    ar ? 'إعداد وفحص اتصال جسر Telnet' : 'Configure & Test Telnet Bridge',
                    style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 16),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    ar
                        ? 'يعمل محلياً فقط عبر واي فاي المنزل (${ctrl.activeProfile.host}) لتفعيل Band Lock و QoS الحقيقي.'
                        : 'LAN-only bridge over home Wi-Fi (${ctrl.activeProfile.host}) for real Band Lock & QoS.',
                    style: const TextStyle(fontSize: 12, color: Colors.grey),
                  ),
                  const SizedBox(height: 14),
                  Text(
                    ar ? 'اسم المستخدم:' : 'Username:',
                    style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13),
                  ),
                  const SizedBox(height: 6),
                  Wrap(
                    spacing: 8,
                    children: ['root', 'Vodafone', 'admin'].map((preset) {
                      final selected = userCtrl.text.trim() == preset;
                      return ChoiceChip(
                        label: Text(preset),
                        selected: selected,
                        onSelected: (_) => setS(() => userCtrl.text = preset),
                      );
                    }).toList(),
                  ),
                  const SizedBox(height: 8),
                  TextField(
                    controller: userCtrl,
                    decoration: InputDecoration(
                      labelText: ar ? 'اسم مستخدم Telnet' : 'Telnet Username',
                      prefixIcon: const Icon(Icons.person_outline_rounded),
                    ),
                    onChanged: (_) => setS(() {}),
                  ),
                  const SizedBox(height: 12),
                  Text(
                    ar ? 'المنفذ (Port):' : 'Port:',
                    style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13),
                  ),
                  const SizedBox(height: 6),
                  Wrap(
                    spacing: 8,
                    children: ['23', '2323'].map((preset) {
                      final selected = portCtrl.text.trim() == preset;
                      return ChoiceChip(
                        label: Text(preset),
                        selected: selected,
                        onSelected: (_) => setS(() => portCtrl.text = preset),
                      );
                    }).toList(),
                  ),
                  const SizedBox(height: 8),
                  TextField(
                    controller: portCtrl,
                    keyboardType: TextInputType.number,
                    decoration: InputDecoration(
                      labelText: ar ? 'منفذ Telnet' : 'Telnet Port',
                      prefixIcon: const Icon(Icons.numbers_rounded),
                    ),
                    onChanged: (_) => setS(() {}),
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: passCtrl,
                    obscureText: true,
                    decoration: InputDecoration(
                      labelText: ar ? 'كلمة مرور Telnet' : 'Telnet Password',
                      helperText: ar
                          ? 'اتركه فارغاً لاستخدام باسورد صفحة الراوتر تلقائياً'
                          : 'Leave empty to use your router login password',
                      prefixIcon: const Icon(Icons.key_rounded),
                    ),
                  ),
                  const SizedBox(height: 16),
                  FilledButton.icon(
                    onPressed: testing
                        ? null
                        : () async {
                            setS(() => testing = true);
                            final parsedPort =
                                int.tryParse(portCtrl.text.trim()) ?? 23;
                            final res = await ctrl.configureAndTestTelnetBridge(
                              enabled: true,
                              port: parsedPort.clamp(1, 65535),
                              username: userCtrl.text.trim(),
                              password: passCtrl.text.isEmpty ? null : passCtrl.text,
                            );
                            if (ctx.mounted) {
                              setS(() => testing = false);
                              if (res.success) {
                                Navigator.pop(ctx);
                              }
                            }
                            if (context.mounted) {
                              ScaffoldMessenger.of(context).showSnackBar(
                                SnackBar(
                                  backgroundColor: res.success
                                      ? AppTheme.successGreen
                                      : AppTheme.dangerRed,
                                  content: Text(ar ? res.messageAr : res.messageEn),
                                ),
                              );
                            }
                          },
                    icon: testing
                        ? const SizedBox(
                            width: 18,
                            height: 18,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              color: Colors.white,
                            ),
                          )
                        : const Icon(Icons.bolt_rounded),
                    label: Text(
                      ar ? 'فحص وتفعيل الجسر الآن' : 'Test & Activate Bridge',
                    ),
                  ),
                  if (ctrl.activeProfile.enableTelnet || ctrl.isTelnetBridgeActive) ...[
                    const SizedBox(height: 6),
                    TextButton(
                      onPressed: testing
                          ? null
                          : () async {
                              final parsedPort =
                                  int.tryParse(portCtrl.text.trim()) ?? 23;
                              final res = await ctrl.configureAndTestTelnetBridge(
                                enabled: false,
                                port: parsedPort.clamp(1, 65535),
                                username: userCtrl.text.trim(),
                              );
                              if (ctx.mounted) Navigator.pop(ctx);
                              if (context.mounted) {
                                ScaffoldMessenger.of(context).showSnackBar(
                                  SnackBar(
                                    content: Text(ar ? res.messageAr : res.messageEn),
                                  ),
                                );
                              }
                            },
                      child: Text(
                        ar ? 'إيقاف جسر Telnet في التطبيق' : 'Disable Telnet Bridge in App',
                        style: const TextStyle(color: AppTheme.dangerRed),
                      ),
                    ),
                  ],
                ],
              ),
            ),
          );
        },
      ),
    );
  }
}

class _TelnetBridgeCard extends StatefulWidget {
  final VoidCallback onOpenConfig;

  const _TelnetBridgeCard({required this.onOpenConfig});

  @override
  State<_TelnetBridgeCard> createState() => _TelnetBridgeCardState();
}

class _TelnetBridgeCardState extends State<_TelnetBridgeCard> {
  bool _toggling = false;
  bool _togglingSsh = false;

  Future<void> _onToggle(AppController ctrl, bool value) async {
    if (_toggling) return;
    final ar = ctrl.isArabic;
    setState(() => _toggling = true);
    final res = await ctrl.toggleRouterTelnet(value);
    if (!mounted) return;
    setState(() => _toggling = false);
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        backgroundColor: res.success ? AppTheme.successGreen : AppTheme.dangerRed,
        duration: Duration(seconds: res.success ? 4 : 7),
        content: Text(ar ? res.messageAr : res.messageEn),
      ),
    );
  }

  Future<void> _onToggleSsh(AppController ctrl, bool value) async {
    if (_togglingSsh) return;
    final ar = ctrl.isArabic;
    setState(() => _togglingSsh = true);
    final res = await ctrl.toggleRouterSsh(value);
    if (!mounted) return;
    setState(() => _togglingSsh = false);
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        backgroundColor: res.success ? AppTheme.successGreen : AppTheme.dangerRed,
        duration: Duration(seconds: res.success ? 4 : 7),
        content: Text(ar ? res.messageAr : res.messageEn),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final ctrl = context.watch<AppController>();
    final ar = ctrl.isArabic;
    return AppCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              StatusPill(
                label: ctrl.isTelnetBridgeActive
                    ? (ar ? 'Via Telnet نشط' : 'Via Telnet Active')
                    : (ar ? 'غير متصل' : 'Inactive'),
                color: ctrl.isTelnetBridgeActive
                    ? AppTheme.successGreen
                    : AppTheme.warningAmber,
                icon: ctrl.isTelnetBridgeActive
                    ? Icons.check_circle_outline_rounded
                    : Icons.terminal_rounded,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  ar ? 'محلي على الواي فاي فقط (LAN)' : 'Local Wi-Fi only (LAN)',
                  style: const TextStyle(fontSize: 12, color: Colors.grey),
                  textAlign: TextAlign.end,
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            secondary: _toggling
                ? const SizedBox(
                    width: 22,
                    height: 22,
                    child: CircularProgressIndicator(strokeWidth: 2.4),
                  )
                : const Icon(Icons.lock_open_rounded, color: AppTheme.vodafoneCrimson),
            title: Text(
              ar
                  ? 'تفعيل خدمة Telnet المخفية في الراوتر (LAN فقط)'
                  : 'Enable Hidden Router Telnet (LAN Only)',
              style: const TextStyle(fontWeight: FontWeight.w700),
            ),
            subtitle: Text(
              ar
                  ? 'يرسل أمر التفعيل لمسار النظام الداخلي ويتحقق فعلياً من فتح المنافذ 23 / 2323 / 8023'
                  : 'Sends TelnetServiceEnable via system API and verifies LAN ports 23 / 2323 / 8023',
            ),
            value: ctrl.routerTelnetEnabled ?? false,
            onChanged: _toggling ? null : (v) => _onToggle(ctrl, v),
          ),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            secondary: _togglingSsh
                ? const SizedBox(
                    width: 22,
                    height: 22,
                    child: CircularProgressIndicator(strokeWidth: 2.4),
                  )
                : const Icon(Icons.security_rounded, color: AppTheme.cyanAccent),
            title: Text(
              ar
                  ? 'فحص/تفعيل SSH المحلي (منفذ 22 على LAN فقط)'
                  : 'Test/Enable LAN SSH (Port 22 Only)',
              style: const TextStyle(fontWeight: FontWeight.w700),
            ),
            subtitle: Text(
              ar
                  ? 'يضبط SSHServiceEnable محلياً (مع إبقاء WAN مغلقاً) ويتحقق فعلياً من منفذ 22'
                  : 'Sets SSHServiceEnable (WAN kept closed) and probes TCP port 22 on LAN',
            ),
            value: ctrl.routerSshEnabled ?? false,
            onChanged: _togglingSsh ? null : (v) => _onToggleSsh(ctrl, v),
          ),
          Container(
            margin: const EdgeInsets.only(bottom: 8),
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(
              color: AppTheme.warningAmber.withValues(alpha: 0.12),
              borderRadius: BorderRadius.circular(10),
            ),
            child: Text(
              ar
                  ? 'ملاحظة: بعض إصدارات سوفتوير فودافون مصر تُبقي منفذ 23 (Telnet) ومنفذ 22 (SSH) مغلقين حتى بعد قبول الأمر (200 OK). كل المزايا الأساسية (الواي فاي، الأجهزة، القائمة البيضاء/السوداء، SMS، الباقة، DNS) تعمل مباشرةً عبر HTTP بدون الحاجة إلى Telnet.'
                  : 'Note: Some Vodafone Egypt firmware builds keep port 23 (Telnet) and port 22 (SSH) closed even after accepting 200 OK. Core HTTP features work natively without Telnet.',
              style: const TextStyle(fontSize: 11.5),
            ),
          ),
          const Divider(),
          ListTile(
            contentPadding: EdgeInsets.zero,
            leading: const Icon(Icons.terminal_rounded, color: AppTheme.infoBlue),
            title: Text(
              ar ? 'إعداد وفحص اتصال جسر Telnet' : 'Configure & Test Telnet Bridge',
              style: const TextStyle(fontWeight: FontWeight.w700),
            ),
            subtitle: Text(
              '${ctrl.activeProfile.telnetUsername}@${ctrl.activeProfile.host}:${ctrl.activeProfile.telnetPort}',
            ),
            trailing: const Icon(Icons.chevron_right_rounded),
            onTap: widget.onOpenConfig,
          ),
        ],
      ),
    );
  }
}
