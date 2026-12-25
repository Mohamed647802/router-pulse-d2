import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:qr_flutter/qr_flutter.dart';

import '../../core/theme/app_theme.dart';
import '../../models/wifi_config.dart';
import '../../providers/app_controller.dart';

/// Shared Wi-Fi QR dialog that works even when router Wi-Fi config hasn't loaded
/// or when the router masks passwords. Stores user-entered password locally so
/// QR sharing stays accurate across restarts.
Future<void> showWifiQrDialog(
  BuildContext context,
  AppController ctrl, {
  WifiConfig? overrideConfig,
  bool fiveGhz = false,
  bool guest = false,
}) async {
  final bandKey = guest ? 'guest' : (fiveGhz ? '5g' : '24g');
  final baseCfg = overrideConfig ?? ctrl.wifiConfig;
  final detectedSsid = ctrl.currentWifiSsid ?? '';

  final initialSsid = guest
      ? (baseCfg?.guestSsid ?? '')
      : (fiveGhz && (baseCfg?.ssid5 ?? '').isNotEmpty
          ? baseCfg!.ssid5
          : ((baseCfg?.ssid24 ?? '').isNotEmpty ? baseCfg!.ssid24 : detectedSsid));

  final routerPass = guest
      ? (baseCfg?.guestPassword ?? '')
      : (fiveGhz ? (baseCfg?.password5 ?? '') : (baseCfg?.password24 ?? ''));

  String initialPass = routerPass;
  if (initialPass.isEmpty) {
    final cached = await ctrl.storage.getWifiQrPassword(ctrl.activeProfile.id, bandKey);
    if (cached != null && cached.isNotEmpty) {
      initialPass = cached;
    }
  }

  final initialHidden = guest
      ? false
      : (fiveGhz ? (baseCfg?.hidden5 ?? false) : (baseCfg?.hidden24 ?? false));

  if (!context.mounted) return;

  await showDialog<void>(
    context: context,
    builder: (ctx) => _WifiQrDialogBody(
      ctrl: ctrl,
      bandKey: bandKey,
      fiveGhz: fiveGhz,
      guest: guest,
      baseConfig: baseCfg ??
          WifiConfig(
            ssid24: initialSsid,
            password24: initialPass,
            hidden24: initialHidden,
          ),
      initialSsid: initialSsid,
      initialPassword: initialPass,
      initialHidden: initialHidden,
    ),
  );
}

class _WifiQrDialogBody extends StatefulWidget {
  final AppController ctrl;
  final String bandKey;
  final bool fiveGhz;
  final bool guest;
  final WifiConfig baseConfig;
  final String initialSsid;
  final String initialPassword;
  final bool initialHidden;

  const _WifiQrDialogBody({
    required this.ctrl,
    required this.bandKey,
    required this.fiveGhz,
    required this.guest,
    required this.baseConfig,
    required this.initialSsid,
    required this.initialPassword,
    required this.initialHidden,
  });

  @override
  State<_WifiQrDialogBody> createState() => _WifiQrDialogBodyState();
}

class _WifiQrDialogBodyState extends State<_WifiQrDialogBody> {
  late TextEditingController _ssidCtrl;
  late TextEditingController _passCtrl;
  late bool _hidden;
  bool _obscurePass = true;
  bool _editing = false;

  @override
  void initState() {
    super.initState();
    _ssidCtrl = TextEditingController(text: widget.initialSsid);
    _passCtrl = TextEditingController(text: widget.initialPassword);
    _hidden = widget.initialHidden;
    _editing = widget.initialSsid.trim().isEmpty;
  }

  @override
  void dispose() {
    _ssidCtrl.dispose();
    _passCtrl.dispose();
    super.dispose();
  }

  String _buildQrData() {
    final cfg = widget.guest
        ? widget.baseConfig.copyWith(
            guestSsid: _ssidCtrl.text.trim(),
            guestPassword: _passCtrl.text,
          )
        : (widget.fiveGhz
            ? widget.baseConfig.copyWith(
                ssid5: _ssidCtrl.text.trim(),
                password5: _passCtrl.text,
                hidden5: _hidden,
              )
            : widget.baseConfig.copyWith(
                ssid24: _ssidCtrl.text.trim(),
                password24: _passCtrl.text,
                hidden24: _hidden,
              ));
    return cfg.qrPayload(
      fiveGhz: widget.fiveGhz,
      guest: widget.guest,
      overrideSsid: _ssidCtrl.text.trim(),
      overridePassword: _passCtrl.text,
    );
  }

  Future<void> _saveLocalPassword() async {
    await widget.ctrl.storage.saveWifiQrPassword(
      widget.ctrl.activeProfile.id,
      widget.bandKey,
      _passCtrl.text,
    );
    if (!mounted) return;
    setState(() => _editing = false);
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          widget.ctrl.isArabic
              ? 'تم تحديث الكود وحفظ كلمة المرور محلياً للـ QR'
              : 'QR updated and password saved locally',
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final ar = widget.ctrl.isArabic;
    final ssid = _ssidCtrl.text.trim();
    final pass = _passCtrl.text;
    final qrData = _buildQrData();

    return AlertDialog(
      title: Row(
        children: [
          const Icon(Icons.qr_code_2_rounded, color: AppTheme.vodafoneCrimson),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              widget.guest
                  ? (ar ? 'QR شبكة الضيوف' : 'Guest Wi-Fi QR')
                  : (widget.fiveGhz
                      ? (ar ? 'QR شبكة 5 GHz' : '5 GHz Wi-Fi QR')
                      : (ar ? 'مشاركة الواي فاي بـ QR' : 'Share Wi-Fi via QR')),
              style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w800),
            ),
          ),
          IconButton(
            tooltip: ar ? 'تعديل البيانات' : 'Edit credentials',
            onPressed: () => setState(() => _editing = !_editing),
            icon: Icon(_editing ? Icons.check_rounded : Icons.edit_rounded),
          ),
        ],
      ),
      content: SizedBox(
        width: 320,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (ssid.isEmpty || pass.isEmpty)
                Container(
                  width: double.infinity,
                  margin: const EdgeInsets.only(bottom: 12),
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: AppTheme.warningAmber.withValues(alpha: 0.14),
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: AppTheme.warningAmber.withValues(alpha: 0.5)),
                  ),
                  child: Text(
                    ssid.isEmpty
                        ? (ar
                            ? 'لم يُعثر على اسم الشبكة تلقائياً. أدخله بالأسفل لتوليد كود QR صحيح.'
                            : 'SSID not detected automatically. Enter it below to generate a valid QR.')
                        : (ar
                            ? 'الراوتر يخفي كلمة مرور الواي فاي. إن كانت الشبكة محمية بباسورد، اضغط أيقونة التعديل وأدخلها مرة واحدة ليُحفظ الكود الصحيح.'
                            : 'Router hid the Wi-Fi password. If this network is password-protected, tap Edit and enter it once to save a valid QR.'),
                    style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700),
                    textAlign: TextAlign.center,
                  ),
                ),
              if (ssid.isNotEmpty)
                Container(
                  padding: const EdgeInsets.all(20),
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(18),
                  ),
                  child: QrImageView(
                    data: qrData,
                    version: QrVersions.auto,
                    size: 220,
                    gapless: true,
                    errorCorrectionLevel: QrErrorCorrectLevel.M,
                    backgroundColor: Colors.white,
                    eyeStyle: const QrEyeStyle(
                      eyeShape: QrEyeShape.square,
                      color: Colors.black,
                    ),
                    dataModuleStyle: const QrDataModuleStyle(
                      dataModuleShape: QrDataModuleShape.square,
                      color: Colors.black,
                    ),
                  ),
                )
              else
                Container(
                  width: 220,
                  height: 140,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: Colors.grey.withValues(alpha: 0.12),
                    borderRadius: BorderRadius.circular(16),
                  ),
                  child: Text(
                    ar ? 'أدخل اسم الشبكة أولاً' : 'Enter SSID first',
                    style: const TextStyle(color: Colors.grey, fontWeight: FontWeight.w700),
                  ),
                ),
              const SizedBox(height: 12),
              if (!_editing) ...[
                Text(
                  ssid.isEmpty ? '—' : ssid,
                  style: const TextStyle(fontWeight: FontWeight.w900, fontSize: 16),
                  textAlign: TextAlign.center,
                ),
                if (_hidden)
                  Padding(
                    padding: const EdgeInsets.only(top: 4),
                    child: Text(
                      ar ? 'شبكة مخفية (H:true)' : 'Hidden Network (H:true)',
                      style: const TextStyle(fontSize: 11.5, color: AppTheme.warningAmber),
                    ),
                  ),
                const SizedBox(height: 8),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                  decoration: BoxDecoration(
                    color: Colors.grey.withValues(alpha: 0.12),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Row(
                    children: [
                      const Icon(Icons.lock_outline_rounded, size: 16, color: Colors.grey),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          pass.isEmpty
                              ? (ar ? 'بدون كلمة مرور / غير مُدخلة' : 'No password / Not set')
                              : (_obscurePass ? '••••••••' : pass),
                          style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13.5),
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      if (pass.isNotEmpty) ...[
                        IconButton(
                          visualDensity: VisualDensity.compact,
                          onPressed: () => setState(() => _obscurePass = !_obscurePass),
                          icon: Icon(
                            _obscurePass ? Icons.visibility_rounded : Icons.visibility_off_rounded,
                            size: 18,
                          ),
                        ),
                        IconButton(
                          visualDensity: VisualDensity.compact,
                          tooltip: ar ? 'نسخ كلمة المرور' : 'Copy password',
                          onPressed: () {
                            Clipboard.setData(ClipboardData(text: pass));
                            ScaffoldMessenger.of(context).showSnackBar(
                              SnackBar(
                                content: Text(ar ? 'تم نسخ كلمة المرور' : 'Password copied'),
                              ),
                            );
                          },
                          icon: const Icon(Icons.copy_rounded, size: 18),
                        ),
                      ],
                    ],
                  ),
                ),
                const SizedBox(height: 8),
                Text(
                  ar
                      ? 'امسح الكود بكاميرا أي هاتف للاتصال مباشرة بالشبكة'
                      : 'Scan with any phone camera to join directly',
                  textAlign: TextAlign.center,
                  style: const TextStyle(fontSize: 12, color: Colors.grey),
                ),
              ] else ...[
                TextField(
                  controller: _ssidCtrl,
                  onChanged: (_) => setState(() {}),
                  decoration: InputDecoration(
                    labelText: ar ? 'اسم الشبكة (SSID)' : 'Network Name (SSID)',
                    prefixIcon: const Icon(Icons.wifi_rounded),
                    isDense: true,
                  ),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: _passCtrl,
                  onChanged: (_) => setState(() {}),
                  decoration: InputDecoration(
                    labelText: ar ? 'كلمة مرور الواي فاي' : 'Wi-Fi Password',
                    prefixIcon: const Icon(Icons.lock_outline_rounded),
                    isDense: true,
                  ),
                ),
                const SizedBox(height: 6),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  dense: true,
                  title: Text(ar ? 'شبكة مخفية' : 'Hidden Network'),
                  value: _hidden,
                  onChanged: (v) => setState(() => _hidden = v),
                ),
                const SizedBox(height: 8),
                SizedBox(
                  width: double.infinity,
                  child: FilledButton.tonalIcon(
                    onPressed: _saveLocalPassword,
                    icon: const Icon(Icons.save_rounded, size: 18),
                    label: Text(ar ? 'حفظ وتحديث الكود' : 'Save & Update QR'),
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
      actions: [
        if (!_editing)
          TextButton.icon(
            onPressed: () => setState(() => _editing = true),
            icon: const Icon(Icons.edit_rounded, size: 16),
            label: Text(ar ? 'تعديل' : 'Edit'),
          ),
        FilledButton(
          onPressed: () => Navigator.pop(context),
          child: Text(ar ? 'إغلاق' : 'Close'),
        ),
      ],
    );
  }
}
