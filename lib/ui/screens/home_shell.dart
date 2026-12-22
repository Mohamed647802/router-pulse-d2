import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:qr_flutter/qr_flutter.dart';

import '../../core/l10n/app_strings.dart';
import '../../core/theme/app_theme.dart';
import '../../providers/app_controller.dart';
import 'dashboard_screen.dart';
import 'devices_screen.dart';
import 'lte_signal_screen.dart';
import 'tools_screen.dart';
import 'wifi_screen.dart';

class HomeShell extends StatefulWidget {
  const HomeShell({super.key});

  @override
  State<HomeShell> createState() => _HomeShellState();
}

class _HomeShellState extends State<HomeShell> {
  int _index = 0;

  void _openQuickWifiQr(BuildContext context, AppController ctrl) {
    final wifi = ctrl.wifiConfig;
    if (wifi == null) return;
    final ar = ctrl.isArabic;
    showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(ar ? 'مسح للاتصال بالواي فاي' : 'Scan to Join Wi-Fi'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(18),
              ),
              child: QrImageView(
                data: wifi.qrPayload(),
                size: 210,
                backgroundColor: Colors.white,
              ),
            ),
            const SizedBox(height: 10),
            Text(wifi.ssid24, style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 16)),
          ],
        ),
        actions: [
          FilledButton(
            onPressed: () => Navigator.pop(ctx),
            child: Text(ar ? 'تم' : 'Done'),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final ctrl = context.watch<AppController>();
    final s = AppStrings.of(context);
    final ar = ctrl.isArabic;

    final screens = [
      DashboardScreen(
        onNavigateTab: (i) => setState(() => _index = i),
        onShowWifiQr: () => _openQuickWifiQr(context, ctrl),
      ),
      const DevicesScreen(),
      const WifiScreen(),
      const LteSignalScreen(),
      ToolsScreen(onNavigateTab: (i) => setState(() => _index = i)),
    ];

    final titles = [
      ctrl.activeProfile.name,
      s.navDevices,
      s.wifiSettings,
      s.signalMonitor,
      s.navTools,
    ];

    return Scaffold(
      appBar: AppBar(
        title: Row(
          children: [
            Container(
              width: 34,
              height: 34,
              decoration: BoxDecoration(
                color: AppTheme.vodafoneRed,
                borderRadius: BorderRadius.circular(10),
              ),
              child: const Icon(Icons.router_rounded, color: Colors.white, size: 19),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    titles[_index],
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 16.5, fontWeight: FontWeight.w800),
                  ),
                  Text(
                    ctrl.isDemoMode
                        ? (ar ? 'D2-220G1 • وضع تجريبي' : 'D2-220G1 • Demo Mode')
                        : '${ctrl.status?.modelName ?? "Vodafone D2-220G1"} • ${ctrl.activeProfile.host}',
                    style: const TextStyle(fontSize: 11, color: Colors.grey),
                    overflow: TextOverflow.ellipsis,
                  ),
                ],
              ),
            ),
          ],
        ),
        actions: [
          IconButton(
            tooltip: ar ? 'تحديث البيانات' : 'Refresh',
            onPressed: ctrl.refreshAll,
            icon: const Icon(Icons.refresh_rounded),
          ),
        ],
      ),
      body: IndexedStack(index: _index, children: screens),
      bottomNavigationBar: NavigationBar(
        selectedIndex: _index,
        onDestinationSelected: (i) => setState(() => _index = i),
        destinations: [
          NavigationDestination(
            icon: const Icon(Icons.dashboard_outlined),
            selectedIcon: const Icon(Icons.dashboard_rounded),
            label: s.navDashboard,
          ),
          NavigationDestination(
            icon: const Icon(Icons.devices_outlined),
            selectedIcon: const Icon(Icons.devices_rounded),
            label: s.navDevices,
          ),
          NavigationDestination(
            icon: const Icon(Icons.wifi_outlined),
            selectedIcon: const Icon(Icons.wifi_rounded),
            label: s.navWifi,
          ),
          NavigationDestination(
            icon: const Icon(Icons.cell_tower_outlined),
            selectedIcon: const Icon(Icons.cell_tower_rounded),
            label: s.navSignal,
          ),
          NavigationDestination(
            icon: const Icon(Icons.tune_outlined),
            selectedIcon: const Icon(Icons.tune_rounded),
            label: s.navTools,
          ),
        ],
      ),
    );
  }
}
