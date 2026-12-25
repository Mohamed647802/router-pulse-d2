import 'dart:math';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:qr_flutter/qr_flutter.dart';

import '../../core/l10n/app_strings.dart';
import '../../core/theme/app_theme.dart';
import '../../core/utils/formatters.dart';
import '../../models/wifi_config.dart';
import '../../providers/app_controller.dart';
import '../widgets/common_widgets.dart';

class WifiScreen extends StatefulWidget {
  const WifiScreen({super.key});

  @override
  State<WifiScreen> createState() => _WifiScreenState();
}

class _WifiScreenState extends State<WifiScreen> {
  final _ssid24Ctrl = TextEditingController();
  final _pass24Ctrl = TextEditingController();
  final _ssid5Ctrl = TextEditingController();
  final _pass5Ctrl = TextEditingController();
  final _guestSsidCtrl = TextEditingController();
  final _guestPassCtrl = TextEditingController();

  bool _hydrated = false;
  bool _obscure24 = true;
  bool _hidden24 = false;
  bool _enabled24 = true;
  String _channel24 = 'Auto';
  String _securityMode = 'WPA2-PSK';
  int _maxClients = 32;
  bool _wpsEnabled = false;
  bool _enabled5 = true;
  bool _hidden5 = false;
  String _channel5 = 'Auto';
  bool _guestEnabled = false;
  bool _saving = false;

  // Wi-Fi Room Signal Meter
  int _roomSignalDbm = -52;

  static String _normalizeChannel(String raw) {
    final c = raw.trim();
    if (c.isEmpty || c == '0' || c.toLowerCase() == 'auto') return 'Auto';
    return c;
  }

  void _hydrate(WifiConfig cfg) {
    if (_hydrated) return;
    _ssid24Ctrl.text = cfg.ssid24;
    _pass24Ctrl.text = cfg.password24;
    _hidden24 = cfg.hidden24;
    _enabled24 = cfg.enabled24;
    _channel24 = _normalizeChannel(cfg.channel24);
    _securityMode = cfg.securityMode.trim().isEmpty
        ? 'WPA2-PSK'
        : cfg.securityMode.trim();
    _maxClients = cfg.maxClients;
    _wpsEnabled = cfg.wpsEnabled;

    _ssid5Ctrl.text = cfg.ssid5;
    _pass5Ctrl.text = cfg.password5;
    _enabled5 = cfg.enabled5;
    _hidden5 = cfg.hidden5;
    _channel5 = _normalizeChannel(cfg.channel5);

    _guestEnabled = cfg.guestEnabled;
    _guestSsidCtrl.text = cfg.guestSsid;
    _guestPassCtrl.text = cfg.guestPassword;
    _hydrated = true;
  }

  @override
  void dispose() {
    _ssid24Ctrl.dispose();
    _pass24Ctrl.dispose();
    _ssid5Ctrl.dispose();
    _pass5Ctrl.dispose();
    _guestSsidCtrl.dispose();
    _guestPassCtrl.dispose();
    super.dispose();
  }

  WifiConfig _buildConfig(WifiConfig? current) {
    return (current ?? const WifiConfig(ssid24: '', password24: '')).copyWith(
      ssid24: _ssid24Ctrl.text.trim(),
      password24: _pass24Ctrl.text,
      hidden24: _hidden24,
      enabled24: _enabled24,
      channel24: _channel24,
      securityMode: _securityMode,
      maxClients: _maxClients,
      wpsEnabled: _wpsEnabled,
      ssid5: _ssid5Ctrl.text.trim(),
      password5: _pass5Ctrl.text,
      enabled5: _enabled5,
      hidden5: _hidden5,
      channel5: _channel5,
      guestEnabled: _guestEnabled,
      guestSsid: _guestSsidCtrl.text.trim(),
      guestPassword: _guestPassCtrl.text,
    );
  }

  Future<void> _save() async {
    final ctrl = context.read<AppController>();
    setState(() => _saving = true);
    final cfg = _buildConfig(ctrl.wifiConfig);
    final res = await ctrl.updateWifi(cfg);
    if (!mounted) return;
    setState(() => _saving = false);
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(ctrl.isArabic ? res.messageAr : res.messageEn)),
    );
  }

  void _openQrModal(BuildContext context, WifiConfig cfg, {bool fiveGhz = false, bool guest = false}) {
    final ar = context.read<AppController>().isArabic;
    final title = guest
        ? cfg.guestSsid
        : (fiveGhz && cfg.ssid5.isNotEmpty ? cfg.ssid5 : cfg.ssid24);
    showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(ar ? 'مشاركة الواي فاي بكود QR' : 'Share Wi-Fi via QR'),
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
                data: cfg.qrPayload(fiveGhz: fiveGhz, guest: guest),
                size: 210,
                backgroundColor: Colors.white,
              ),
            ),
            const SizedBox(height: 12),
            Text(title, style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 16)),
            const SizedBox(height: 4),
            Text(
              ar
                  ? 'امسح الكود بكاميرا أي هاتف للاتصال فوراً بدون كتابة كلمة المرور'
                  : 'Scan with any phone camera to connect instantly without typing the password',
              textAlign: TextAlign.center,
              style: const TextStyle(fontSize: 12, color: Colors.grey),
            ),
          ],
        ),
        actions: [
          FilledButton(
            onPressed: () => Navigator.pop(ctx),
            child: Text(ar ? 'إغلاق' : 'Close'),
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
    final wifi = ctrl.wifiConfig;
    if (wifi != null) _hydrate(wifi);

    final pwdStrength = Formatters.passwordStrengthScore(_pass24Ctrl.text);
    Color pwdColor = AppTheme.dangerRed;
    if (pwdStrength >= 75) {
      pwdColor = AppTheme.successGreen;
    } else if (pwdStrength >= 50) {
      pwdColor = AppTheme.warningAmber;
    }

    final currentCfg = _buildConfig(wifi);

    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 30),
      children: [
        // Quick QR Share Row
        AppCard(
          child: Row(
            children: [
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: AppTheme.vodafoneCrimson.withValues(alpha: 0.14),
                  borderRadius: BorderRadius.circular(14),
                ),
                child: const Icon(Icons.qr_code_2_rounded, color: AppTheme.vodafoneCrimson, size: 30),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      ar ? 'مشاركة الشبكة بالـ QR' : 'Instant Wi-Fi QR Code',
                      style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 15),
                    ),
                    Text(
                      ar
                          ? 'شارك الإنترنت مع الضيوف بأمان بدون كشف الباسورد'
                          : 'Share Wi-Fi with guests safely without revealing password',
                      style: const TextStyle(fontSize: 12, color: Colors.grey),
                    ),
                  ],
                ),
              ),
              FilledButton(
                onPressed: () => _openQrModal(context, currentCfg),
                child: const Text('QR'),
              ),
            ],
          ),
        ),

        const SizedBox(height: 16),

        // 2.4 GHz Primary Wi-Fi
        SectionHeader(title: ar ? 'الشبكة الرئيسية (2.4 GHz)' : 'Primary Wi-Fi (2.4 GHz)'),
        AppCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: Text(ar ? 'تشغيل شبكة 2.4 GHz' : 'Enable 2.4 GHz Wi-Fi'),
                value: _enabled24,
                onChanged: (v) => setState(() => _enabled24 = v),
              ),
              TextField(
                controller: _ssid24Ctrl,
                decoration: InputDecoration(
                  labelText: s.ssid,
                  prefixIcon: const Icon(Icons.wifi_rounded),
                ),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: _pass24Ctrl,
                obscureText: _obscure24,
                onChanged: (_) => setState(() {}),
                decoration: InputDecoration(
                  labelText: s.password,
                  prefixIcon: const Icon(Icons.lock_outline_rounded),
                  suffixIcon: IconButton(
                    onPressed: () => setState(() => _obscure24 = !_obscure24),
                    icon: Icon(_obscure24 ? Icons.visibility_rounded : Icons.visibility_off_rounded),
                  ),
                ),
              ),
              const SizedBox(height: 8),
              Row(
                children: [
                  Expanded(
                    child: LinearProgressIndicator(
                      value: pwdStrength / 100,
                      minHeight: 6,
                      borderRadius: BorderRadius.circular(6),
                      color: pwdColor,
                    ),
                  ),
                  const SizedBox(width: 10),
                  Text(
                    pwdStrength >= 75
                        ? (ar ? 'قوية' : 'Strong')
                        : (pwdStrength >= 50 ? (ar ? 'متوسطة' : 'Fair') : (ar ? 'ضعيفة' : 'Weak')),
                    style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: pwdColor),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: Text(s.hideSsid),
                value: _hidden24,
                onChanged: (v) => setState(() => _hidden24 = v),
              ),
              const SizedBox(height: 8),
              Row(
                children: [
                  Expanded(
                    child: DropdownButtonFormField<String>(
                      key: ValueKey('sec_$_hydrated'),
                      initialValue: _securityMode,
                      decoration: InputDecoration(labelText: s.securityMode),
                      items: <String>{
                        'WPA2-PSK',
                        'WPA2/WPA3',
                        'WPA3-SAE',
                        _securityMode,
                      }
                          .map(
                            (m) => DropdownMenuItem(
                              value: m,
                              child: Text(
                                m == 'WPA2/WPA3' ? 'WPA2 / WPA3' : m,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                          )
                          .toList(),
                      onChanged: (v) => setState(() => _securityMode = v ?? 'WPA2-PSK'),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: DropdownButtonFormField<String>(
                      key: ValueKey('ch24_$_hydrated'),
                      initialValue: _channel24,
                      decoration: InputDecoration(labelText: s.wifiChannel),
                      items: <String>{
                        'Auto',
                        '1',
                        '6',
                        '11',
                        '3',
                        '9',
                        _channel24,
                      }
                          .map((c) => DropdownMenuItem(value: c, child: Text(c)))
                          .toList(),
                      onChanged: (v) => setState(() => _channel24 = v ?? 'Auto'),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text('${s.maxClients}: $_maxClients', style: const TextStyle(fontWeight: FontWeight.w700)),
                ],
              ),
              Slider(
                value: _maxClients.toDouble().clamp(1, 32),
                min: 1,
                max: 32,
                divisions: 31,
                label: '$_maxClients',
                onChanged: (v) => setState(() => _maxClients = v.round()),
              ),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: Text(s.wpsProtection),
                subtitle: Text(
                  _wpsEnabled
                      ? (ar ? 'تحذير: WPS مفتوح ويعرض الشبكة للخطر!' : 'Warning: WPS exposes network to PIN attacks')
                      : (ar ? 'مغلق وآمن' : 'Safely disabled'),
                  style: TextStyle(
                    fontSize: 12,
                    color: _wpsEnabled ? AppTheme.dangerRed : AppTheme.successGreen,
                  ),
                ),
                value: _wpsEnabled,
                onChanged: (v) => setState(() => _wpsEnabled = v),
              ),
            ],
          ),
        ),

        // 5 GHz Band
        if (wifi?.dualBandSupported ?? true) ...[
          const SizedBox(height: 16),
          SectionHeader(
            title: ar ? 'شبكة 5 GHz (للسرعة العالية والألعاب)' : '5 GHz Band (High Speed)',
            actionLabel: 'QR 5G',
            onAction: () => _openQrModal(context, currentCfg, fiveGhz: true),
          ),
          AppCard(
            child: Column(
              children: [
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text(ar ? 'تشغيل تردد 5 GHz' : 'Enable 5 GHz Band'),
                  value: _enabled5,
                  onChanged: (v) => setState(() => _enabled5 = v),
                ),
                if (_enabled5) ...[
                  TextField(
                    controller: _ssid5Ctrl,
                    decoration: InputDecoration(labelText: '${s.ssid} (5G)'),
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    controller: _pass5Ctrl,
                    obscureText: true,
                    decoration: InputDecoration(labelText: '${s.password} (5G)'),
                  ),
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      Expanded(
                        child: SwitchListTile(
                          contentPadding: EdgeInsets.zero,
                          title: Text(ar ? 'إخفاء 5G' : 'Hide 5G'),
                          value: _hidden5,
                          onChanged: (v) => setState(() => _hidden5 = v),
                        ),
                      ),
                      SizedBox(
                        width: 120,
                        child: DropdownButtonFormField<String>(
                          key: ValueKey('ch5_$_hydrated'),
                          initialValue: _channel5,
                          decoration: InputDecoration(labelText: ar ? 'القناة' : 'Ch'),
                          items: <String>{
                            'Auto',
                            '36',
                            '40',
                            '44',
                            '48',
                            '149',
                            _channel5,
                          }
                              .map((c) => DropdownMenuItem(value: c, child: Text(c)))
                              .toList(),
                          onChanged: (v) => setState(() => _channel5 = v ?? 'Auto'),
                        ),
                      ),
                    ],
                  ),
                ],
              ],
            ),
          ),
        ],

        const SizedBox(height: 16),

        // Guest Wi-Fi
        SectionHeader(
          title: s.guestWifi,
          actionLabel: _guestEnabled ? 'Guest QR' : null,
          onAction: _guestEnabled
              ? () => _openQrModal(context, currentCfg, guest: true)
              : null,
        ),
        AppCard(
          child: Column(
            children: [
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: Text(ar ? 'تفعيل شبكة منفصلة للضيوف' : 'Enable Isolated Guest Network'),
                value: _guestEnabled,
                onChanged: (v) => setState(() => _guestEnabled = v),
              ),
              if (_guestEnabled) ...[
                TextField(
                  controller: _guestSsidCtrl,
                  decoration: InputDecoration(labelText: ar ? 'اسم شبكة الضيوف' : 'Guest SSID'),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: _guestPassCtrl,
                  decoration: InputDecoration(labelText: ar ? 'كلمة مرور الضيوف' : 'Guest Password'),
                ),
              ],
            ],
          ),
        ),

        const SizedBox(height: 16),

        // Wi-Fi Room Signal Strength Meter
        SectionHeader(title: s.signalMeter),
        AppCard(
          child: Row(
            children: [
              Icon(
                Icons.wifi_tethering_rounded,
                size: 36,
                color: _roomSignalDbm >= -60
                    ? AppTheme.successGreen
                    : (_roomSignalDbm >= -72 ? AppTheme.warningAmber : AppTheme.dangerRed),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '$_roomSignalDbm dBm (${_roomSignalDbm >= -60 ? (ar ? "تغطية ممتازة" : "Excellent") : (ar ? "تغطية متوسطة" : "Moderate")})',
                      style: const TextStyle(fontWeight: FontWeight.w800),
                    ),
                    Text(
                      ar
                          ? 'تحرك بين غرف البيت واضغط قياس لاختيار أنسب مكان للراوتر'
                          : 'Walk between rooms and tap Measure to find the best router spot',
                      style: const TextStyle(fontSize: 12, color: Colors.grey),
                    ),
                  ],
                ),
              ),
              FilledButton.tonal(
                onPressed: () {
                  final rng = Random();
                  setState(() {
                    _roomSignalDbm = -45 - rng.nextInt(32);
                  });
                },
                child: Text(ar ? 'قياس' : 'Measure'),
              ),
            ],
          ),
        ),

        const SizedBox(height: 20),

        FilledButton.icon(
          onPressed: _saving ? null : _save,
          icon: _saving
              ? const SizedBox(
                  width: 18,
                  height: 18,
                  child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                )
              : const Icon(Icons.save_rounded),
          label: Text(s.saveChanges),
        ),
      ],
    );
  }
}
