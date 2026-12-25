import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';

import '../../core/l10n/app_strings.dart';
import '../../core/theme/app_theme.dart';
import '../../core/utils/formatters.dart';
import '../../models/connected_device.dart';
import '../../models/network_tools_models.dart';
import '../../models/router_capabilities.dart';
import '../../providers/app_controller.dart';
import '../widgets/common_widgets.dart';
import 'router_webview_screen.dart';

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

    final mf = ctrl.macFilterState;
    final mfColor = switch (mf.mode) {
      MacFilterMode.disabled => Colors.grey,
      MacFilterMode.blacklist => AppTheme.dangerRed,
      MacFilterMode.whitelist => AppTheme.infoBlue,
    };
    final mfLabel = switch (mf.mode) {
      MacFilterMode.disabled => ar ? 'الفلتر: متوقف' : 'Filter: Off',
      MacFilterMode.blacklist => ar ? 'القائمة السوداء (${mf.macs.length})' : 'Blacklist (${mf.macs.length})',
      MacFilterMode.whitelist => ar ? 'القائمة البيضاء (${mf.macs.length})' : 'Whitelist (${mf.macs.length})',
    };

    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 6),
          child: TextField(
            decoration: InputDecoration(
              hintText: ar ? 'ابحث بالاسم أو الـ IP أو MAC...' : 'Search by name, IP, or MAC...',
              prefixIcon: const Icon(Icons.search_rounded),
              isDense: true,
            ),
            onChanged: (v) => setState(() => _search = v),
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
          child: AppCard(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    StatusPill(
                      label: mfLabel,
                      color: mfColor,
                      icon: switch (mf.mode) {
                        MacFilterMode.disabled => Icons.filter_alt_off_rounded,
                        MacFilterMode.blacklist => Icons.block_rounded,
                        MacFilterMode.whitelist => Icons.verified_user_rounded,
                      },
                    ),
                    const Spacer(),
                    if (mf.source != 'none')
                      Text(
                        mf.source,
                        style: const TextStyle(fontSize: 10.5, color: Colors.grey),
                      ),
                  ],
                ),
                const SizedBox(height: 8),
                Row(
                  children: [
                    Expanded(
                      child: FilledButton.tonalIcon(
                        style: FilledButton.styleFrom(
                          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                          textStyle: const TextStyle(fontSize: 12, fontWeight: FontWeight.w800),
                        ),
                        onPressed: () => _showMacFilterManagerSheet(context, ctrl),
                        icon: const Icon(Icons.shield_rounded, size: 16),
                        label: Text(
                          ar ? 'القائمة البيضاء / السوداء' : 'Whitelist / Blacklist',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: OutlinedButton.icon(
                        style: OutlinedButton.styleFrom(
                          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                          textStyle: const TextStyle(fontSize: 12, fontWeight: FontWeight.w800),
                        ),
                        onPressed: () => _showBulkSpeedLimitSheet(context, ctrl),
                        icon: const Icon(Icons.speed_rounded, size: 16),
                        label: Text(
                          ar ? 'تحديد السرعة الجماعي' : 'Bulk Speed Limit',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ),
                  ],
                ),
              ],
            ),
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

                if (ctrl.capabilities.perDeviceSpeedLimit == FeatureSupport.unsupported) ...[
                  const SizedBox(height: 8),
                  Container(
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: AppTheme.warningAmber.withValues(alpha: 0.14),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Text(
                          ar
                              ? 'تحديد السرعة لكل جهاز يتطلب QoS أو جسر Telnet/SSH مفتوحاً، وهو مغلق في سوفتوير فودافون مصر الحالي. يمكنك تقليل سرعة الراوتر بالكامل عبر 3G أو العودة إلى 4G:'
                              : 'Per-device speed capping requires HTTP QoS or open Telnet/SSH, which Vodafone Egypt firmware closes. You can throttle the whole router via 3G or switch back to 4G:',
                          style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
                        ),
                        const SizedBox(height: 8),
                        Wrap(
                          spacing: 6,
                          runSpacing: 6,
                          children: [
                            FilledButton.tonalIcon(
                              onPressed: () async {
                                final res = await ctrl.changeNetworkMode('3G_ONLY');
                                if (ctx.mounted) Navigator.pop(ctx);
                                if (context.mounted) {
                                  ScaffoldMessenger.of(context).showSnackBar(
                                    SnackBar(content: Text(ar ? res.messageAr : res.messageEn)),
                                  );
                                }
                              },
                              icon: const Icon(Icons.network_cell_rounded, size: 16),
                              label: Text(ar ? 'تقليل السرعة بـ 3G' : 'Switch to 3G'),
                            ),
                            OutlinedButton.icon(
                              onPressed: () async {
                                final res = await ctrl.changeNetworkMode('4G_ONLY');
                                if (ctx.mounted) Navigator.pop(ctx);
                                if (context.mounted) {
                                  ScaffoldMessenger.of(context).showSnackBar(
                                    SnackBar(content: Text(ar ? res.messageAr : res.messageEn)),
                                  );
                                }
                              },
                              icon: const Icon(Icons.four_g_mobiledata_rounded, size: 18),
                              label: Text(ar ? 'العودة إلى 4G' : 'Back to 4G'),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ],

                const SizedBox(height: 12),

                // Block / Unblock Button with Admin Self-Block Warning Dialog
                if (!device.isBlocked)
                  FilledButton.icon(
                    style: FilledButton.styleFrom(
                      backgroundColor: device.isAdminDevice
                          ? AppTheme.warningAmber
                          : AppTheme.dangerRed,
                    ),
                    onPressed: () async {
                      bool allowSelf = false;
                      if (device.isAdminDevice) {
                        final confirm = await showDialog<bool>(
                          context: ctx,
                          builder: (dCtx) => AlertDialog(
                            title: Row(
                              children: [
                                const Icon(Icons.warning_amber_rounded, color: AppTheme.dangerRed),
                                const SizedBox(width: 8),
                                Expanded(
                                  child: Text(
                                    ar ? 'تحذير: حظر جهازك أنت!' : 'Warning: Blocking Your Own Phone!',
                                    style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w900),
                                  ),
                                ),
                              ],
                            ),
                            content: Text(
                              ar
                                  ? 'هذا هو الهاتف الذي تتحكم منه بالراوتر حالياً (${device.ip}). إذا حظرته سينقطع اتصالك بالراوتر فوراً ولن تتمكن من فك الحظر إلا من جهاز آخر أو بإعادة ضبط الراوتر! هل أنت متأكد؟'
                                  : 'This is the phone currently managing the router (${device.ip}). Blocking it will immediately disconnect you from the router. Are you sure?',
                            ),
                            actions: [
                              TextButton(
                                onPressed: () => Navigator.pop(dCtx, false),
                                child: Text(ar ? 'إلغاء' : 'Cancel'),
                              ),
                              FilledButton(
                                style: FilledButton.styleFrom(backgroundColor: AppTheme.dangerRed),
                                onPressed: () => Navigator.pop(dCtx, true),
                                child: Text(ar ? 'تأكيد الحظر' : 'Confirm Block'),
                              ),
                            ],
                          ),
                        );
                        if (confirm != true) return;
                        allowSelf = true;
                      }
                      final res = await ctrl.blockDevice(
                        device,
                        allowAdminSelfBlock: allowSelf,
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
                    icon: const Icon(Icons.block_rounded),
                    label: Text(
                      device.isAdminDevice
                          ? (ar ? 'حظر جهازي (مع تحذير)' : 'Block My Phone (Warning)')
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

  void _showMacFilterManagerSheet(BuildContext context, AppController ctrl) {
    final ar = ctrl.isArabic;
    final initial = ctrl.macFilterState;
    MacFilterMode mode = initial.mode;
    final selectedMacs = initial.macs.map(Formatters.normalizeMac).toSet();
    final manualMacCtrl = TextEditingController();
    final adminMacs = ctrl.devices
        .where((d) => d.isAdminDevice)
        .map((d) => d.normalizedMac)
        .toSet();
    final knownMap = <String, ConnectedDevice>{
      for (final d in ctrl.devices) d.normalizedMac: d,
    };
    bool applying = false;
    bool onlineOnly = false;

    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setS) {
          final onlineDevices = ctrl.devices.where((d) => d.isOnline).toList();
          final offlineDevices = ctrl.devices.where((d) => !d.isOnline).toList();
          final manualOnlyMacs =
              selectedMacs.where((m) => !knownMap.containsKey(m)).toList();
          final allMacs = <String>[
            ...onlineDevices.map((d) => d.normalizedMac),
            ...offlineDevices.map((d) => d.normalizedMac),
            ...manualOnlyMacs,
          ];
          final onlineMacs = onlineDevices.map((d) => d.normalizedMac).toList();
          final offlineEntries = <String>[
            ...offlineDevices.map((d) => d.normalizedMac),
            ...manualOnlyMacs,
          ];

          Future<void> submit() async {
            var macList = selectedMacs.toList();

            if (mode == MacFilterMode.blacklist && macList.any(adminMacs.contains)) {
              final choice = await showDialog<String>(
                context: ctx,
                builder: (dCtx) => AlertDialog(
                  title: Row(
                    children: [
                      const Icon(Icons.warning_amber_rounded, color: AppTheme.dangerRed),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          ar ? 'تحذير: جهازك في القائمة السوداء!' : 'Warning: Admin Phone Blacklisted!',
                          style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w900),
                        ),
                      ),
                    ],
                  ),
                  content: Text(
                    ar
                        ? 'لقد اخترت هاتفك الحالي ضمن القائمة السوداء (Blacklist)! عند التطبيق سيتم حظر اتصالك بالراوتر فوراً. هل تريد إزالة جهازك والمتابعة أم تأكيد الحظر؟'
                        : 'Your current admin phone is included in the Blacklist! Applying this will immediately cut off your connection. Remove your phone and continue, or proceed anyway?',
                  ),
                  actions: [
                    TextButton(
                      onPressed: () => Navigator.pop(dCtx, 'cancel'),
                      child: Text(ar ? 'إلغاء' : 'Cancel'),
                    ),
                    FilledButton.tonal(
                      onPressed: () => Navigator.pop(dCtx, 'remove_admin'),
                      child: Text(ar ? 'إزالة جهازي والمتابعة' : 'Remove My Phone & Apply'),
                    ),
                    FilledButton(
                      style: FilledButton.styleFrom(backgroundColor: AppTheme.dangerRed),
                      onPressed: () => Navigator.pop(dCtx, 'proceed'),
                      child: Text(ar ? 'تأكيد الحظر' : 'Confirm Block'),
                    ),
                  ],
                ),
              );
              if (choice == null || choice == 'cancel') return;
              if (choice == 'remove_admin') {
                selectedMacs.removeAll(adminMacs);
                macList = selectedMacs.toList();
              }
            }

            if (!ctx.mounted) return;
            if (mode == MacFilterMode.whitelist &&
                adminMacs.isNotEmpty &&
                !macList.any(adminMacs.contains)) {
              final choice = await showDialog<String>(
                context: ctx,
                builder: (dCtx) => AlertDialog(
                  title: Row(
                    children: [
                      const Icon(Icons.shield_outlined, color: AppTheme.dangerRed),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          ar ? 'تحذير: ستفقد اتصالك بالراوتر!' : 'Warning: Self-Lockout Detected!',
                          style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w900),
                        ),
                      ),
                    ],
                  ),
                  content: Text(
                    ar
                        ? 'القائمة البيضاء (Whitelist) تسمح فقط للأجهزة المختارة بالاتصال وتمنع الباقي، وجهازك الحالي غير مضاف فيها! نوصي بإضافة جهازك تلقائياً قبل التطبيق.'
                        : 'Whitelist only allows selected devices and blocks everyone else, and your current admin phone is NOT in the list! We recommend adding your phone automatically first.',
                  ),
                  actions: [
                    TextButton(
                      onPressed: () => Navigator.pop(dCtx, 'cancel'),
                      child: Text(ar ? 'إلغاء' : 'Cancel'),
                    ),
                    FilledButton(
                      style: FilledButton.styleFrom(backgroundColor: AppTheme.successGreen),
                      onPressed: () => Navigator.pop(dCtx, 'add_admin'),
                      child: Text(ar ? 'إضافة جهازي تلقائياً والمتابعة' : 'Add My Phone & Apply'),
                    ),
                    TextButton(
                      onPressed: () => Navigator.pop(dCtx, 'proceed'),
                      child: Text(
                        ar ? 'المتابعة بدون جهازي' : 'Continue Anyway',
                        style: const TextStyle(color: AppTheme.dangerRed),
                      ),
                    ),
                  ],
                ),
              );
              if (choice == null || choice == 'cancel') return;
              if (choice == 'add_admin') {
                selectedMacs.addAll(adminMacs);
                macList = selectedMacs.toList();
              }
            }

            if (!ctx.mounted) return;
            setS(() => applying = true);
            final res = await ctrl.applyMacFilter(mode: mode, macs: macList);
            if (!ctx.mounted) return;
            setS(() => applying = false);
            Navigator.pop(ctx);
            if (!mounted) return;
            final nav = Navigator.of(context);
            ScaffoldMessenger.of(context).showSnackBar(
              SnackBar(
                backgroundColor: res.success ? null : AppTheme.warningAmber,
                duration: Duration(seconds: res.success ? 4 : 8),
                content: Text(ar ? res.messageAr : res.messageEn),
                action: res.success
                    ? null
                    : SnackBarAction(
                        label: ar ? 'صفحة الراوتر' : 'Router Page',
                        textColor: Colors.black,
                        onPressed: () {
                          nav.push(
                            MaterialPageRoute<void>(
                              builder: (_) => RouterWebViewScreen(
                                initialUrl: ctrl.activeProfile.baseUrl,
                                helperMacs: macList,
                                helperTitle: ar
                                    ? 'انسخ MAC وأرسله من صفحة الراوتر ليتعلم التطبيق الصيغة'
                                    : 'Copy MAC & tap Submit once so RouterPulse learns your router format',
                              ),
                            ),
                          );
                        },
                      ),
              ),
            );
          }

          Widget buildMacTile(String mac, {required bool isOnlineEntry}) {
            final d = knownMap[mac];
            final isAdmin = d?.isAdminDevice ?? false;
            final isBlocked = d?.isBlocked ?? false;
            final checked = selectedMacs.contains(mac);
            final subtitleParts = <String>[
              if (d != null && d.vendor.isNotEmpty) d.vendor,
              if (d != null && d.connectionType.isNotEmpty) d.connectionType,
              if (isOnlineEntry && d != null) '${d.signalDbm} dBm',
              if (d != null && d.ip.isNotEmpty && d.ip != '—') d.ip,
              mac,
            ];
            return Padding(
              padding: const EdgeInsets.only(bottom: 6),
              child: Material(
                color: isOnlineEntry
                    ? AppTheme.successGreen.withValues(alpha: checked ? 0.14 : 0.07)
                    : Colors.grey.withValues(alpha: 0.06),
                clipBehavior: Clip.antiAlias,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(12),
                  side: BorderSide(
                    color: isOnlineEntry
                        ? AppTheme.successGreen.withValues(alpha: checked ? 0.6 : 0.3)
                        : Colors.grey.withValues(alpha: 0.2),
                  ),
                ),
                child: CheckboxListTile(
                  dense: true,
                  contentPadding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                  value: checked,
                  secondary: CircleAvatar(
                    radius: 17,
                    backgroundColor: isOnlineEntry
                        ? AppTheme.successGreen.withValues(alpha: 0.18)
                        : Colors.grey.withValues(alpha: 0.16),
                    child: Icon(
                      d != null ? deviceIconFromKey(d.effectiveIcon) : Icons.devices_other_rounded,
                      size: 18,
                      color: isOnlineEntry ? AppTheme.successGreen : Colors.grey,
                    ),
                  ),
                  title: Wrap(
                    spacing: 6,
                    runSpacing: 4,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      Text(
                        d?.displayName ?? mac,
                        style: TextStyle(
                          fontWeight: FontWeight.w800,
                          fontSize: 13.5,
                          color: isOnlineEntry ? null : Colors.grey,
                        ),
                      ),
                      StatusPill(
                        label: isOnlineEntry
                            ? (ar ? 'متصل الآن' : 'Online')
                            : (ar ? 'غير متصل' : 'Offline'),
                        color: isOnlineEntry ? AppTheme.successGreen : Colors.grey,
                      ),
                      if (isAdmin)
                        StatusPill(
                          label: ar ? 'أنت (الأدمن)' : 'Your Phone',
                          color: AppTheme.cyanAccent,
                        ),
                      if (isBlocked)
                        StatusPill(
                          label: ar ? 'محظور' : 'Blocked',
                          color: AppTheme.dangerRed,
                        ),
                    ],
                  ),
                  subtitle: Text(
                    subtitleParts.join(' • '),
                    style: TextStyle(
                      fontSize: 11,
                      color: isOnlineEntry ? Colors.grey.shade400 : Colors.grey,
                    ),
                  ),
                  onChanged: (v) {
                    setS(() {
                      if (v == true) {
                        selectedMacs.add(mac);
                      } else {
                        selectedMacs.remove(mac);
                      }
                    });
                  },
                ),
              ),
            );
          }

          return DraggableScrollableSheet(
            expand: false,
            initialChildSize: 0.85,
            maxChildSize: 0.95,
            minChildSize: 0.5,
            builder: (ctx, scrollCtrl) => Padding(
              padding: EdgeInsets.fromLTRB(
                18,
                4,
                18,
                MediaQuery.of(ctx).viewInsets.bottom + 18,
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Expanded(
                    child: ListView(
                      controller: scrollCtrl,
                      children: [
                        Text(
                          ar ? 'إدارة القائمة البيضاء والسوداء (MAC)' : 'Whitelist & Blacklist Manager',
                          style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w900),
                        ),
                        const SizedBox(height: 10),
                        SegmentedButton<MacFilterMode>(
                          segments: [
                            ButtonSegment(
                              value: MacFilterMode.disabled,
                              label: Text(ar ? 'معطل' : 'Off'),
                            ),
                            ButtonSegment(
                              value: MacFilterMode.blacklist,
                              label: Text(ar ? 'سوداء (حظر)' : 'Blacklist'),
                            ),
                            ButtonSegment(
                              value: MacFilterMode.whitelist,
                              label: Text(ar ? 'بيضاء (سماح)' : 'Whitelist'),
                            ),
                          ],
                          selected: {mode},
                          onSelectionChanged: (sel) => setS(() => mode = sel.first),
                        ),
                        const SizedBox(height: 8),
                        Container(
                          padding: const EdgeInsets.all(10),
                          decoration: BoxDecoration(
                            color: (mode == MacFilterMode.whitelist
                                    ? AppTheme.infoBlue
                                    : (mode == MacFilterMode.blacklist
                                        ? AppTheme.dangerRed
                                        : Colors.grey))
                                .withValues(alpha: 0.12),
                            borderRadius: BorderRadius.circular(10),
                          ),
                          child: Text(
                            switch (mode) {
                              MacFilterMode.disabled => ar
                                  ? 'الفلتر متوقف: يُسمح لجميع الأجهزة بالاتصال بالراوتر.'
                                  : 'Filter off: all devices may connect to the router.',
                              MacFilterMode.blacklist => ar
                                  ? 'القائمة السوداء (Blacklist): اختر الأجهزة التي تريد حظرها ومنعها من الإنترنت.'
                                  : 'Blacklist: select the devices you want to BLOCK from the router.',
                              MacFilterMode.whitelist => ar
                                  ? 'القائمة البيضاء (Whitelist): اختر الأجهزة المسموح لها فقط؛ أي جهاز غير مختار سيتم منعه!'
                                  : 'Whitelist: select the ONLY devices allowed to connect; all others are blocked!',
                            },
                            style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700),
                          ),
                        ),
                        const SizedBox(height: 8),
                        Row(
                          children: [
                            Expanded(
                              child: TextField(
                                controller: manualMacCtrl,
                                decoration: InputDecoration(
                                  labelText: ar
                                      ? 'إضافة MAC يدوياً (AA:BB:CC:DD:EE:FF)'
                                      : 'Add MAC manually',
                                  isDense: true,
                                ),
                              ),
                            ),
                            const SizedBox(width: 8),
                            FilledButton.tonal(
                              onPressed: () {
                                final norm = Formatters.normalizeMac(manualMacCtrl.text);
                                if (RegExp(r'^[0-9A-F]{2}(:[0-9A-F]{2}){5}$').hasMatch(norm)) {
                                  setS(() {
                                    selectedMacs.add(norm);
                                    manualMacCtrl.clear();
                                  });
                                } else {
                                  ScaffoldMessenger.of(context).showSnackBar(
                                    SnackBar(
                                      content: Text(
                                        ar ? 'صيغة MAC غير صحيحة' : 'Invalid MAC address format',
                                      ),
                                    ),
                                  );
                                }
                              },
                              child: Text(ar ? 'إضافة' : 'Add'),
                            ),
                          ],
                        ),
                        const SizedBox(height: 6),
                        Wrap(
                          spacing: 6,
                          runSpacing: 4,
                          children: [
                            FilterChip(
                              label: Text(ar ? 'الكل (${allMacs.length})' : 'All (${allMacs.length})'),
                              selected: !onlineOnly,
                              onSelected: (_) => setS(() => onlineOnly = false),
                            ),
                            FilterChip(
                              label: Text(
                                ar
                                    ? 'المتصلين الآن فقط (${onlineMacs.length})'
                                    : 'Online Only (${onlineMacs.length})',
                              ),
                              selected: onlineOnly,
                              selectedColor: AppTheme.successGreen.withValues(alpha: 0.25),
                              onSelected: (_) => setS(() => onlineOnly = true),
                            ),
                            ActionChip(
                              label: Text(ar ? 'تحديد المتصلين الآن' : 'Select Online'),
                              onPressed: () => setS(() => selectedMacs.addAll(onlineMacs)),
                            ),
                            ActionChip(
                              label: Text(ar ? 'تحديد الكل' : 'Select All'),
                              onPressed: () => setS(() => selectedMacs.addAll(allMacs)),
                            ),
                            ActionChip(
                              label: Text(ar ? 'مسح التحديد' : 'Clear'),
                              onPressed: () => setS(selectedMacs.clear),
                            ),
                            if (adminMacs.isNotEmpty)
                              ActionChip(
                                label: Text(ar ? 'إضافة جهازي' : 'Add My Phone'),
                                onPressed: () => setS(() => selectedMacs.addAll(adminMacs)),
                              ),
                          ],
                        ),
                        const SizedBox(height: 6),
                        if (onlineMacs.isNotEmpty) ...[
                          Padding(
                            padding: const EdgeInsets.symmetric(vertical: 6),
                            child: Text(
                              ar
                                  ? '🟢 الأجهزة المتصلة الآن (${onlineMacs.length})'
                                  : '🟢 Currently Online (${onlineMacs.length})',
                              style: const TextStyle(
                                fontWeight: FontWeight.w900,
                                fontSize: 13.5,
                                color: AppTheme.successGreen,
                              ),
                            ),
                          ),
                          for (final mac in onlineMacs) buildMacTile(mac, isOnlineEntry: true),
                        ],
                        if (!onlineOnly && offlineEntries.isNotEmpty) ...[
                          Padding(
                            padding: const EdgeInsets.only(top: 10, bottom: 6),
                            child: Text(
                              ar
                                  ? '⚪ أجهزة غير متصلة / محفوظة (${offlineEntries.length})'
                                  : '⚪ Offline / Saved (${offlineEntries.length})',
                              style: const TextStyle(
                                fontWeight: FontWeight.w800,
                                fontSize: 13,
                                color: Colors.grey,
                              ),
                            ),
                          ),
                          for (final mac in offlineEntries)
                            buildMacTile(mac, isOnlineEntry: false),
                        ],
                        if (onlineMacs.isEmpty && (onlineOnly || offlineEntries.isEmpty))
                          Padding(
                            padding: const EdgeInsets.symmetric(vertical: 24),
                            child: Text(
                              ar ? 'لا توجد أجهزة متصلة حالياً.' : 'No devices currently online.',
                              textAlign: TextAlign.center,
                              style: const TextStyle(color: Colors.grey),
                            ),
                          ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 10),
                  FilledButton.icon(
                    onPressed: applying ? null : submit,
                    icon: applying
                        ? const SizedBox(
                            width: 18,
                            height: 18,
                            child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                          )
                        : const Icon(Icons.check_circle_rounded),
                    label: Text(
                      ar
                          ? 'تطبيق على الراوتر (${selectedMacs.length} جهاز)'
                          : 'Apply to Router (${selectedMacs.length} device(s))',
                    ),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }

  void _showBulkSpeedLimitSheet(BuildContext context, AppController ctrl) {
    final ar = ctrl.isArabic;
    bool targetAll = true;
    final selectedMacs = <String>{};
    double speedCap = 2.0; // 0 = unlimited
    bool applying = false;

    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setS) {
          final candidates = ctrl.devices.where((d) => d.isOnline && !d.isBlocked).toList();
          return Padding(
            padding: EdgeInsets.fromLTRB(
              18,
              4,
              18,
              MediaQuery.of(ctx).viewInsets.bottom + 20,
            ),
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          ar ? 'تحديد السرعة الجماعي (QoS)' : 'Bulk Speed Limit (QoS)',
                          style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w900),
                        ),
                      ),
                      CapabilityBadge(
                        support: ctrl.capabilities.perDeviceSpeedLimit,
                        isArabic: ar,
                      ),
                    ],
                  ),
                  if (ctrl.capabilities.perDeviceSpeedLimit == FeatureSupport.unsupported)
                    Container(
                      margin: const EdgeInsets.only(top: 10),
                      padding: const EdgeInsets.all(10),
                      decoration: BoxDecoration(
                        color: AppTheme.warningAmber.withValues(alpha: 0.14),
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Text(
                            ar
                                ? 'تحديد السرعة لكل جهاز يتطلب QoS أو جسر Telnet/SSH مفتوحاً، وهو مغلق في سوفتوير فودافون مصر الحالي. إليك بدائل حقيقية تعمل الآن عبر HTTP:'
                                : 'Per-device Mbps capping requires HTTP QoS or open Telnet/SSH, which Vodafone Egypt firmware closes. Working native HTTP alternatives:',
                            style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
                          ),
                          const SizedBox(height: 8),
                          Wrap(
                            spacing: 6,
                            runSpacing: 6,
                            children: [
                              FilledButton.tonalIcon(
                                onPressed: () async {
                                  final res = await ctrl.changeNetworkMode('3G_ONLY');
                                  if (ctx.mounted) Navigator.pop(ctx);
                                  if (context.mounted) {
                                    ScaffoldMessenger.of(context).showSnackBar(
                                      SnackBar(content: Text(ar ? res.messageAr : res.messageEn)),
                                    );
                                  }
                                },
                                icon: const Icon(Icons.network_cell_rounded, size: 16),
                                label: Text(ar ? 'تقليل السرعة بـ 3G' : 'Switch to 3G'),
                              ),
                              OutlinedButton.icon(
                                onPressed: () async {
                                  final res = await ctrl.changeNetworkMode('4G_ONLY');
                                  if (ctx.mounted) Navigator.pop(ctx);
                                  if (context.mounted) {
                                    ScaffoldMessenger.of(context).showSnackBar(
                                      SnackBar(content: Text(ar ? res.messageAr : res.messageEn)),
                                    );
                                  }
                                },
                                icon: const Icon(Icons.four_g_mobiledata_rounded, size: 18),
                                label: Text(ar ? 'العودة إلى 4G' : 'Back to 4G'),
                              ),
                              OutlinedButton.icon(
                                onPressed: () async {
                                  final res = await ctrl.toggleMobileData(false);
                                  if (ctx.mounted) Navigator.pop(ctx);
                                  if (context.mounted) {
                                    ScaffoldMessenger.of(context).showSnackBar(
                                      SnackBar(content: Text(ar ? res.messageAr : res.messageEn)),
                                    );
                                  }
                                },
                                icon: const Icon(Icons.portable_wifi_off_rounded, size: 16),
                                label: Text(ar ? 'إيقاف بيانات 4G' : 'Pause 4G Data'),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                  const SizedBox(height: 12),
                  SegmentedButton<bool>(
                    segments: [
                      ButtonSegment(
                        value: true,
                        label: Text(ar ? 'كل الأجهزة المتصلة' : 'All Online Devices'),
                      ),
                      ButtonSegment(
                        value: false,
                        label: Text(ar ? 'أجهزة محددة' : 'Selected Devices'),
                      ),
                    ],
                    selected: {targetAll},
                    onSelectionChanged: (sel) => setS(() => targetAll = sel.first),
                  ),
                  const SizedBox(height: 12),
                  Text(
                    speedCap <= 0
                        ? (ar ? 'إلغاء الحد (سرعة مفتوحة)' : 'Unlimited Speed (Remove Limit)')
                        : '${ar ? "الحد المختار:" : "Selected Cap:"} ${speedCap.toStringAsFixed(1)} Mbps',
                    style: const TextStyle(fontWeight: FontWeight.w800, color: AppTheme.vodafoneCrimson),
                  ),
                  Slider(
                    value: speedCap.clamp(0, 50),
                    min: 0,
                    max: 50,
                    divisions: 50,
                    onChanged: (v) => setS(() => speedCap = v),
                  ),
                  Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    children: [1.0, 2.0, 5.0, 10.0, 20.0, 0.0].map((m) {
                      return ChoiceChip(
                        label: Text(m == 0 ? (ar ? 'مفتوح' : 'Unlimited') : '${m.toStringAsFixed(0)} Mbps'),
                        selected: (speedCap - m).abs() < 0.05,
                        onSelected: (_) => setS(() => speedCap = m),
                      );
                    }).toList(),
                  ),
                  if (!targetAll) ...[
                    const SizedBox(height: 12),
                    ...candidates.map(
                      (d) => CheckboxListTile(
                        dense: true,
                        contentPadding: EdgeInsets.zero,
                        value: selectedMacs.contains(d.normalizedMac),
                        title: Text(d.isAdminDevice ? '${d.displayName} (أنت)' : d.displayName),
                        subtitle: Text('${d.ip} • ${d.normalizedMac}', style: const TextStyle(fontSize: 11)),
                        onChanged: (v) {
                          setS(() {
                            if (v == true) {
                              selectedMacs.add(d.normalizedMac);
                            } else {
                              selectedMacs.remove(d.normalizedMac);
                            }
                          });
                        },
                      ),
                    ),
                  ],
                  const SizedBox(height: 14),
                  FilledButton.icon(
                    onPressed: applying
                        ? null
                        : () async {
                            final targets = targetAll
                                ? candidates.where((d) => !d.isAdminDevice).toList()
                                : candidates
                                    .where((d) => selectedMacs.contains(d.normalizedMac))
                                    .toList();
                            setS(() => applying = true);
                            final res = await ctrl.applySpeedLimitToDevices(
                              targets: targets,
                              downloadMbps: speedCap <= 0 ? null : speedCap,
                            );
                            if (!ctx.mounted) return;
                            setS(() => applying = false);
                            Navigator.pop(ctx);
                            ScaffoldMessenger.of(context).showSnackBar(
                              SnackBar(
                                backgroundColor: res.success ? null : AppTheme.warningAmber,
                                content: Text(ar ? res.messageAr : res.messageEn),
                              ),
                            );
                          },
                    icon: const Icon(Icons.speed_rounded),
                    label: Text(ar ? 'تطبيق السرعة' : 'Apply Speed Limit'),
                  ),
                ],
              ),
            ),
          );
        },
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
