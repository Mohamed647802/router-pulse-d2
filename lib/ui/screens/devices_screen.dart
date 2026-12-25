import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';

import '../../core/l10n/app_strings.dart';
import '../../core/theme/app_theme.dart';
import '../../core/utils/formatters.dart';
import '../../models/connected_device.dart';
import '../../providers/app_controller.dart';
import '../widgets/common_widgets.dart';

class DevicesScreen extends StatefulWidget {
  const DevicesScreen({super.key});

  @override
  State<DevicesScreen> createState() => _DevicesScreenState();
}

class _DevicesScreenState extends State<DevicesScreen>
    with SingleTickerProviderStateMixin {
  late TabController _tabCtrl;
  String _search = '';

  @override
  void initState() {
    super.initState();
    _tabCtrl = TabController(length: 4, vsync: this);
  }

  @override
  void dispose() {
    _tabCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final ctrl = context.watch<AppController>();
    final s = AppStrings.of(context);
    final ar = ctrl.isArabic;

    final query = _search.trim().toLowerCase();
    bool matches(ConnectedDevice d) {
      if (query.isEmpty) return true;
      return d.displayName.toLowerCase().contains(query) ||
          d.mac.toLowerCase().contains(query) ||
          d.ip.toLowerCase().contains(query) ||
          d.vendor.toLowerCase().contains(query);
    }

    final onlineDevices =
        ctrl.devices.where((d) => !d.isBlocked && d.isOnline && matches(d)).toList();
    final blockedDevices =
        ctrl.devices.where((d) => d.isBlocked && matches(d)).toList();

    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
          child: TextField(
            decoration: InputDecoration(
              hintText: ar ? 'ابحث بالاسم أو الـ IP أو MAC...' : 'Search by name, IP, or MAC...',
              prefixIcon: const Icon(Icons.search_rounded),
              isDense: true,
            ),
            onChanged: (v) => setState(() => _search = v),
          ),
        ),
        TabBar(
          controller: _tabCtrl,
          isScrollable: true,
          tabAlignment: TabAlignment.start,
          tabs: [
            Tab(text: '${s.connectedDevices} (${onlineDevices.length})'),
            Tab(text: '${s.blockedDevices} (${blockedDevices.length})'),
            Tab(text: '${s.peopleGroups} (${ctrl.personGroups.length})'),
            Tab(text: s.deviceHistory),
          ],
        ),
        Expanded(
          child: TabBarView(
            controller: _tabCtrl,
            children: [
              _DeviceListTab(
                devices: onlineDevices,
                emptyText: ar ? 'لا توجد أجهزة متصلة مطابقة' : 'No matching connected devices',
                onManage: (d) => _showDeviceControlSheet(context, ctrl, d),
              ),
              _DeviceListTab(
                devices: blockedDevices,
                emptyText: ar ? 'لا توجد أجهزة محظورة حالياً' : 'No blocked devices',
                onManage: (d) => _showDeviceControlSheet(context, ctrl, d),
              ),
              _PersonGroupsTab(ctrl: ctrl),
              _HistoryTab(ctrl: ctrl),
            ],
          ),
        ),
      ],
    );
  }

  void _showDeviceControlSheet(
    BuildContext context,
    AppController ctrl,
    ConnectedDevice device,
  ) {
    final ar = ctrl.isArabic;
    final meta = ctrl.deviceMetadata[device.normalizedMac];
    final nameCtrl = TextEditingController(text: meta?.customName ?? device.displayName);
    final quotaLimitCtrl = TextEditingController(
      text: meta?.quotaLimitGb?.toStringAsFixed(0) ?? '',
    );
    String selectedIcon = device.effectiveIcon;
    String? selectedGroup =
        ctrl.personGroups.any((g) => g.id == device.personGroupId)
            ? device.personGroupId
            : null;
    double speedSlider = device.downloadLimitMbps ?? 0; // 0 = unlimited

    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setS) => Padding(
          padding: EdgeInsets.fromLTRB(
            20,
            6,
            20,
            MediaQuery.of(ctx).viewInsets.bottom + 24,
          ),
          child: SingleChildScrollView(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              mainAxisSize: MainAxisSize.min,
              children: [
                Row(
                  children: [
                    CircleAvatar(
                      radius: 24,
                      backgroundColor: AppTheme.vodafoneCrimson.withValues(alpha: 0.16),
                      child: Icon(
                        deviceIconFromKey(selectedIcon),
                        color: AppTheme.vodafoneCrimson,
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            device.displayName,
                            style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 17),
                          ),
                          Text(
                            '${device.ip} • ${device.normalizedMac}',
                            style: const TextStyle(fontSize: 12, color: Colors.grey),
                          ),
                          Text(
                            '${device.vendor} • ${device.connectionType}',
                            style: const TextStyle(fontSize: 12, color: Colors.grey),
                          ),
                        ],
                      ),
                    ),
                    if (device.isAdminDevice)
                      StatusPill(
                        label: ar ? 'هاتفك محمي' : 'Admin Safe',
                        color: AppTheme.successGreen,
                        icon: Icons.shield_rounded,
                      ),
                  ],
                ),
                const SizedBox(height: 16),

                // Rename & Icon picker
                TextField(
                  controller: nameCtrl,
                  decoration: InputDecoration(
                    labelText: ar ? 'اسم مخصص للمستخدم / الجهاز' : 'Custom User / Device Name',
                    prefixIcon: const Icon(Icons.edit_rounded),
                  ),
                ),
                const SizedBox(height: 10),
                Wrap(
                  spacing: 8,
                  children: ['phone', 'laptop', 'tv', 'game', 'tablet', 'iot', 'person']
                      .map((iconKey) {
                    return ChoiceChip(
                      label: Icon(deviceIconFromKey(iconKey), size: 18),
                      selected: selectedIcon == iconKey,
                      onSelected: (_) => setS(() => selectedIcon = iconKey),
                    );
                  }).toList(),
                ),

                const SizedBox(height: 12),
                // Optional Personal Quota Allocation
                TextField(
                  controller: quotaLimitCtrl,
                  keyboardType: const TextInputType.numberWithOptions(decimal: true),
                  decoration: InputDecoration(
                    labelText: ar
                        ? 'حصة جيجات مقترحة لهذا المستخدم (اختياري - GB)'
                        : 'Per-User Quota Target (Optional - GB)',
                    prefixIcon: const Icon(Icons.pie_chart_outline_rounded),
                  ),
                ),

                if (ctrl.personGroups.isNotEmpty) ...[
                  const SizedBox(height: 12),
                  DropdownButtonFormField<String?>(
                    initialValue: selectedGroup,
                    decoration: InputDecoration(
                      labelText: ar
                          ? 'ربط بمجموعة شخص (لتجميع MAC العشوائي)'
                          : 'Link to Person Group (Randomized MACs)',
                    ),
                    items: [
                      DropdownMenuItem<String?>(
                        value: null,
                        child: Text(ar ? 'بدون مجموعة' : 'No Group'),
                      ),
                      ...ctrl.personGroups.map(
                        (g) => DropdownMenuItem<String?>(
                          value: g.id,
                          child: Text(g.name),
                        ),
                      ),
                    ],
                    onChanged: (v) => setS(() => selectedGroup = v),
                  ),
                ],

                const SizedBox(height: 12),
                FilledButton.tonalIcon(
                  onPressed: () async {
                    await ctrl.saveDeviceMetadata(
                      mac: device.mac,
                      customName: nameCtrl.text,
                      iconKey: selectedIcon,
                      personGroupId: selectedGroup,
                      quotaLimitGb: double.tryParse(quotaLimitCtrl.text.trim()),
                    );
                    if (ctx.mounted) {
                      ScaffoldMessenger.of(context).showSnackBar(
                        SnackBar(
                          content: Text(ar ? 'تم حفظ بيانات المستخدم بنجاح' : 'User label saved'),
                        ),
                      );
                    }
                  },
                  icon: const Icon(Icons.save_rounded),
                  label: Text(ar ? 'حفظ الاسم والأيقونة' : 'Save Label & Icon'),
                ),

                const Divider(height: 26),

                // Real Speed Limit (QoS) Control
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        ar ? 'تحديد السرعة (QoS)' : 'Speed Limit (QoS)',
                        style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 15),
                      ),
                    ),
                    CapabilityBadge(
                      support: ctrl.capabilities.perDeviceSpeedLimit,
                      isArabic: ar,
                    ),
                  ],
                ),
                const SizedBox(height: 6),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text(
                      speedSlider <= 0
                          ? (ar ? 'سرعة مفتوحة (بلا حد)' : 'Unlimited Speed')
                          : '${speedSlider.toStringAsFixed(1)} Mbps',
                      style: const TextStyle(
                        fontWeight: FontWeight.w800,
                        color: AppTheme.vodafoneCrimson,
                      ),
                    ),
                    if (device.totalGb != null)
                      Text(
                        '${ar ? "الاستهلاك:" : "Used:"} ${Formatters.formatGb(device.totalGb!)}',
                        style: const TextStyle(fontSize: 12.5, color: Colors.grey),
                      ),
                  ],
                ),
                Slider(
                  value: speedSlider.clamp(0, 50),
                  min: 0,
                  max: 50,
                  divisions: 50,
                  label: speedSlider <= 0
                      ? (ar ? 'مفتوح' : 'Unlimited')
                      : '${speedSlider.toStringAsFixed(0)} Mbps',
                  onChanged: (v) => setS(() => speedSlider = v),
                ),
                FilledButton.tonalIcon(
                  onPressed: () async {
                    final res = await ctrl.setSpeedLimit(
                      device,
                      downloadMbps: speedSlider <= 0 ? null : speedSlider,
                      uploadMbps: speedSlider <= 0 ? null : (speedSlider * 0.4),
                    );
                    if (ctx.mounted) {
                      Navigator.pop(ctx);
                      ScaffoldMessenger.of(context).showSnackBar(
                        SnackBar(
                          backgroundColor: res.success ? null : AppTheme.warningAmber,
                          content: Text(ar ? res.messageAr : res.messageEn),
                        ),
                      );
                    }
                  },
                  icon: const Icon(Icons.speed_rounded),
                  label: Text(ar ? 'تطبيق حد السرعة على الراوتر' : 'Apply Speed Limit'),
                ),

                const SizedBox(height: 12),

                // Block / Unblock Button with Admin Phone Safety
                if (!device.isBlocked)
                  FilledButton.icon(
                    style: FilledButton.styleFrom(
                      backgroundColor: device.isAdminDevice
                          ? Colors.grey
                          : AppTheme.dangerRed,
                    ),
                    onPressed: device.isAdminDevice
                        ? null
                        : () async {
                            final res = await ctrl.blockDevice(device);
                            if (ctx.mounted) {
                              Navigator.pop(ctx);
                              ScaffoldMessenger.of(context).showSnackBar(
                                SnackBar(content: Text(ar ? res.messageAr : res.messageEn)),
                              );
                            }
                          },
                    icon: const Icon(Icons.block_rounded),
                    label: Text(
                      device.isAdminDevice
                          ? (ar ? 'لا يمكن حظر هاتف الأدمن الحالي' : 'Cannot block admin phone')
                          : (ar ? 'حظر هذا الجهاز فوراً (MAC Block)' : 'Block Device Immediately'),
                    ),
                  )
                else
                  FilledButton.icon(
                    style: FilledButton.styleFrom(backgroundColor: AppTheme.successGreen),
                    onPressed: () async {
                      final res = await ctrl.unblockDevice(device);
                      if (ctx.mounted) {
                        Navigator.pop(ctx);
                        ScaffoldMessenger.of(context).showSnackBar(
                          SnackBar(content: Text(ar ? res.messageAr : res.messageEn)),
                        );
                      }
                    },
                    icon: const Icon(Icons.check_circle_rounded),
                    label: Text(ar ? 'فك الحظر وإعادة السماح' : 'Unblock Device'),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _DeviceListTab extends StatelessWidget {
  final List<ConnectedDevice> devices;
  final String emptyText;
  final void Function(ConnectedDevice) onManage;

  const _DeviceListTab({
    required this.devices,
    required this.emptyText,
    required this.onManage,
  });

  @override
  Widget build(BuildContext context) {
    final ctrl = context.watch<AppController>();
    final ar = ctrl.isArabic;

    if (devices.isEmpty) {
      return Center(
        child: Text(emptyText, style: const TextStyle(color: Colors.grey)),
      );
    }

    return RefreshIndicator(
      onRefresh: ctrl.refreshLiveMetrics,
      child: ListView.separated(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 28),
        itemCount: devices.length,
        separatorBuilder: (_, _) => const SizedBox(height: 10),
        itemBuilder: (context, idx) {
          final d = devices[idx];
          final meta = ctrl.deviceMetadata[d.normalizedMac];
          final userQuotaLimit = meta?.quotaLimitGb;

          return AppCard(
            onTap: () => onManage(d),
            padding: const EdgeInsets.all(14),
            child: Column(
              children: [
                Row(
                  children: [
                    CircleAvatar(
                      radius: 22,
                      backgroundColor: d.isBlocked
                          ? AppTheme.dangerRed.withValues(alpha: 0.16)
                          : AppTheme.vodafoneCrimson.withValues(alpha: 0.14),
                      child: Icon(
                        deviceIconFromKey(d.effectiveIcon),
                        color: d.isBlocked ? AppTheme.dangerRed : AppTheme.vodafoneCrimson,
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Flexible(
                                child: Text(
                                  d.displayName,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    fontWeight: FontWeight.w800,
                                    fontSize: 14.5,
                                  ),
                                ),
                              ),
                              if (d.isAdminDevice) ...[
                                const SizedBox(width: 6),
                                StatusPill(
                                  label: ar ? 'أنت' : 'You',
                                  color: AppTheme.successGreen,
                                ),
                              ],
                              if (d.isRandomizedMac) ...[
                                const SizedBox(width: 6),
                                StatusPill(
                                  label: 'Rand MAC',
                                  color: AppTheme.warningAmber,
                                ),
                              ],
                            ],
                          ),
                          const SizedBox(height: 3),
                          Text(
                            '${d.ip} • ${d.vendor} • ${d.connectionType}',
                            style: const TextStyle(fontSize: 12, color: Colors.grey),
                          ),
                        ],
                      ),
                    ),
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.end,
                      children: [
                        if (d.currentSpeedMbps != null && d.isOnline && !d.isBlocked)
                          Text(
                            Formatters.formatSpeedMbps(d.currentSpeedMbps!),
                            style: const TextStyle(
                              fontWeight: FontWeight.w800,
                              fontSize: 12.5,
                              color: AppTheme.cyanAccent,
                            ),
                          ),
                        if (d.totalGb != null)
                          Text(
                            Formatters.formatGb(d.totalGb!),
                            style: const TextStyle(fontSize: 11.5, color: Colors.grey),
                          ),
                      ],
                    ),
                  ],
                ),
                if (d.downloadLimitMbps != null || userQuotaLimit != null) ...[
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      if (d.downloadLimitMbps != null)
                        StatusPill(
                          label: '${ar ? "الحد:" : "Cap:"} ${d.downloadLimitMbps!.toStringAsFixed(0)} Mbps',
                          color: AppTheme.infoBlue,
                          icon: Icons.speed_rounded,
                        ),
                      if (d.downloadLimitMbps != null && userQuotaLimit != null)
                        const SizedBox(width: 6),
                      if (userQuotaLimit != null && d.totalGb != null)
                        StatusPill(
                          label:
                              '${Formatters.formatGb(d.totalGb!)} / ${userQuotaLimit.toStringAsFixed(0)} GB',
                          color: d.totalGb! >= userQuotaLimit
                              ? AppTheme.dangerRed
                              : AppTheme.successGreen,
                        ),
                    ],
                  ),
                ],
              ],
            ),
          );
        },
      ),
    );
  }
}

class _PersonGroupsTab extends StatelessWidget {
  final AppController ctrl;

  const _PersonGroupsTab({required this.ctrl});

  void _showAddGroupDialog(BuildContext context) {
    final ar = ctrl.isArabic;
    final nameC = TextEditingController();
    final selectedMacs = <String>{};

    showDialog<void>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setS) => AlertDialog(
          title: Text(ar ? 'إنشاء مجموعة شخص (MAC Grouping)' : 'Create Person Group'),
          content: SizedBox(
            width: 360,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    ar
                        ? 'اجمع عدة عناوين MAC لنفس الشخص (خاصة مع ميزة Random MAC في الموبايلات الحديثة) لمتابعة استهلاكه وحظره بسهولة.'
                        : 'Group multiple MAC addresses belonging to the same person (handles randomized MACs).',
                    style: const TextStyle(fontSize: 12, color: Colors.grey),
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: nameC,
                    decoration: InputDecoration(
                      labelText: ar ? 'اسم الشخص (مثلاً: أحمد)' : 'Person Name',
                    ),
                  ),
                  const SizedBox(height: 12),
                  ...ctrl.devices.map((d) {
                    final checked = selectedMacs.contains(d.normalizedMac);
                    return CheckboxListTile(
                      dense: true,
                      value: checked,
                      title: Text(d.displayName),
                      subtitle: Text(d.normalizedMac, style: const TextStyle(fontSize: 11)),
                      onChanged: (v) {
                        setS(() {
                          if (v == true) {
                            selectedMacs.add(d.normalizedMac);
                          } else {
                            selectedMacs.remove(d.normalizedMac);
                          }
                        });
                      },
                    );
                  }),
                ],
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: Text(ar ? 'إلغاء' : 'Cancel'),
            ),
            FilledButton(
              onPressed: () async {
                if (nameC.text.trim().isEmpty) return;
                await ctrl.savePersonGroup(
                  PersonGroup(
                    id: 'grp_${DateTime.now().millisecondsSinceEpoch}',
                    name: nameC.text.trim(),
                    macAddresses: selectedMacs.toList(),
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

  @override
  Widget build(BuildContext context) {
    final ar = ctrl.isArabic;
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        FilledButton.tonalIcon(
          onPressed: () => _showAddGroupDialog(context),
          icon: const Icon(Icons.group_add_rounded),
          label: Text(ar ? 'إضافة شخص وتجميع أجهزته' : 'Add Person & Group MACs'),
        ),
        const SizedBox(height: 14),
        if (ctrl.personGroups.isEmpty)
          AppCard(
            child: Text(
              ar
                  ? 'يمكنك تجميع أجهزة كل فرد بالبيت (موبايل، لابتوب، أو عناوين MAC العشوائية) في ملف شخصي واحد لمتابعة استهلاكه بالكامل.'
                  : 'Group all devices & randomized MACs of a family member to monitor combined usage.',
              style: const TextStyle(color: Colors.grey),
            ),
          )
        else
          ...ctrl.personGroups.map((g) {
            final matching = ctrl.devices
                .where((d) => g.macAddresses.contains(d.normalizedMac) || d.personGroupId == g.id)
                .toList();
            final totalBytes = matching.fold<int>(0, (sum, d) => sum + (d.totalBytes ?? 0));
            return Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: AppCard(
                child: Row(
                  children: [
                    CircleAvatar(
                      backgroundColor: AppTheme.infoBlue.withValues(alpha: 0.16),
                      child: const Icon(Icons.person_rounded, color: AppTheme.infoBlue),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(g.name, style: const TextStyle(fontWeight: FontWeight.w800)),
                          Text(
                            ar
                                ? '${g.macAddresses.length} عناوين MAC • الاستهلاك: ${Formatters.formatBytes(totalBytes)}'
                                : '${g.macAddresses.length} MAC(s) • Usage: ${Formatters.formatBytes(totalBytes)}',
                            style: const TextStyle(fontSize: 12, color: Colors.grey),
                          ),
                        ],
                      ),
                    ),
                    IconButton(
                      icon: const Icon(Icons.delete_outline_rounded, color: AppTheme.dangerRed),
                      onPressed: () => ctrl.deletePersonGroup(g.id),
                    ),
                  ],
                ),
              ),
            );
          }),
      ],
    );
  }
}

class _HistoryTab extends StatelessWidget {
  final AppController ctrl;

  const _HistoryTab({required this.ctrl});

  @override
  Widget build(BuildContext context) {
    final ar = ctrl.isArabic;
    if (ctrl.deviceHistory.isEmpty) {
      return Center(
        child: Text(
          ar ? 'سيظهر هنا سجل اتصال وحظر الأجهزة تلقائياً' : 'Connection & block history will appear here',
          style: const TextStyle(color: Colors.grey),
        ),
      );
    }
    return ListView.separated(
      padding: const EdgeInsets.all(16),
      itemCount: ctrl.deviceHistory.length,
      separatorBuilder: (_, _) => const SizedBox(height: 8),
      itemBuilder: (context, idx) {
        final h = ctrl.deviceHistory[idx];
        final isBlock = h.event == 'blocked';
        final isNew = h.event == 'new_device';
        return AppCard(
          padding: const EdgeInsets.all(12),
          child: Row(
            children: [
              Icon(
                isBlock
                    ? Icons.block_rounded
                    : (isNew ? Icons.fiber_new_rounded : Icons.history_rounded),
                color: isBlock
                    ? AppTheme.dangerRed
                    : (isNew ? AppTheme.warningAmber : AppTheme.successGreen),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(h.displayName, style: const TextStyle(fontWeight: FontWeight.w700)),
                    Text(
                      '${h.mac} • ${h.event.toUpperCase()}',
                      style: const TextStyle(fontSize: 11.5, color: Colors.grey),
                    ),
                  ],
                ),
              ),
              Text(
                DateFormat('MM/dd HH:mm').format(h.timestamp),
                style: const TextStyle(fontSize: 11, color: Colors.grey),
              ),
            ],
          ),
        );
      },
    );
  }
}
