import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/l10n/app_strings.dart';
import '../../core/theme/app_theme.dart';
import '../../models/router_profile.dart';
import '../../providers/app_controller.dart';
import '../widgets/common_widgets.dart';
import 'router_webview_screen.dart';

class LoginScreen extends StatefulWidget {
  const LoginScreen({super.key});

  @override
  State<LoginScreen> createState() => _LoginScreenState();
}

class _LoginScreenState extends State<LoginScreen> {
  final _nameCtrl = TextEditingController();
  final _hostCtrl = TextEditingController();
  final _userCtrl = TextEditingController();
  final _passCtrl = TextEditingController();
  final _telnetPassCtrl = TextEditingController();

  bool _useHttps = false;
  bool _remember = true;
  bool _obscure = true;
  bool _enableTelnet = false;
  bool _showAdvanced = false;
  bool _detecting = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _loadActiveProfile());
  }

  Future<void> _loadActiveProfile() async {
    final ctrl = context.read<AppController>();
    final p = ctrl.activeProfile;
    _nameCtrl.text = p.name;
    _hostCtrl.text = p.host;
    _userCtrl.text = p.username;
    _useHttps = p.useHttps;
    _enableTelnet = p.enableTelnet;
    _remember = ctrl.rememberCreds;

    final savedPass = await ctrl.storage.getRouterPassword(p.id);
    final savedTelnet = await ctrl.storage.getTelnetPassword(p.id);
    if (mounted) {
      setState(() {
        _passCtrl.text = savedPass ?? '';
        _telnetPassCtrl.text = savedTelnet ?? '';
      });
    }
  }

  Future<void> _autoDetect() async {
    setState(() => _detecting = true);
    final ctrl = context.read<AppController>();
    final info = await ctrl.detectNetworkInfo();
    if (!mounted) return;
    setState(() {
      _detecting = false;
      if (info.gatewayIp != null && info.gatewayIp!.isNotEmpty) {
        _hostCtrl.text = info.gatewayIp!;
      }
    });
    final ar = ctrl.isArabic;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          ar
              ? 'تم اكتشاف العنوان: ${info.gatewayIp ?? "192.168.1.1"}${info.wifiSsid != null ? " (شبكة: ${info.wifiSsid})" : ""}'
              : 'Detected Gateway: ${info.gatewayIp ?? "192.168.1.1"}${info.wifiSsid != null ? " (Wi-Fi: ${info.wifiSsid})" : ""}',
        ),
      ),
    );
  }

  Future<void> _handleLogin() async {
    final ctrl = context.read<AppController>();
    final host = _hostCtrl.text.trim().isEmpty ? '192.168.1.1' : _hostCtrl.text.trim();
    final user = _userCtrl.text.trim().isEmpty ? 'admin' : _userCtrl.text.trim();
    final profile = ctrl.activeProfile.copyWith(
      name: _nameCtrl.text.trim().isEmpty ? 'Vodafone D2-220G1' : _nameCtrl.text.trim(),
      host: host,
      username: user,
      useHttps: _useHttps,
      driverType: RouterDriverType.greenpacketD2,
      enableTelnet: _enableTelnet,
    );

    final res = await ctrl.connect(
      profile: profile,
      username: user,
      password: _passCtrl.text,
      telnetPassword: _enableTelnet ? _telnetPassCtrl.text : null,
      rememberCredentials: _remember,
    );

    if (!mounted) return;
    if (!res.success) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          backgroundColor: AppTheme.dangerRed,
          content: Text(ctrl.isArabic ? res.messageAr : res.messageEn),
        ),
      );
    }
  }

  void _showAddProfileDialog() {
    final ctrl = context.read<AppController>();
    final ar = ctrl.isArabic;
    final nameC = TextEditingController();
    final hostC = TextEditingController(text: '192.168.1.1');
    final userC = TextEditingController(text: 'admin');

    showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(ar ? 'إضافة راوتر جديد' : 'Add Router Profile'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: nameC,
              decoration: InputDecoration(
                labelText: ar ? 'الاسم (مثلاً: راوتر الشغل)' : 'Label (e.g. Office Router)',
              ),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: hostC,
              decoration: InputDecoration(labelText: ar ? 'عنوان IP' : 'Gateway IP'),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: userC,
              decoration: InputDecoration(labelText: ar ? 'اسم المستخدم' : 'Username'),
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
              final id = 'router_${DateTime.now().millisecondsSinceEpoch}';
              final p = RouterProfile(
                id: id,
                name: nameC.text.trim().isEmpty ? 'Vodafone D2' : nameC.text.trim(),
                host: hostC.text.trim().isEmpty ? '192.168.1.1' : hostC.text.trim(),
                username: userC.text.trim().isEmpty ? 'admin' : userC.text.trim(),
              );
              await ctrl.upsertProfile(p);
              if (ctx.mounted) Navigator.pop(ctx);
              await _loadActiveProfile();
            },
            child: Text(ar ? 'حفظ' : 'Save'),
          ),
        ],
      ),
    );
  }

  @override
  void dispose() {
    _nameCtrl.dispose();
    _hostCtrl.dispose();
    _userCtrl.dispose();
    _passCtrl.dispose();
    _telnetPassCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final ctrl = context.watch<AppController>();
    final s = AppStrings.of(context);
    final ar = ctrl.isArabic;

    return Scaffold(
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 16),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 480),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  // Top language & theme bar
                  Row(
                    mainAxisAlignment: MainAxisAlignment.end,
                    children: [
                      IconButton(
                        tooltip: ar ? 'تغيير اللغة' : 'Switch Language',
                        onPressed: () => ctrl.setLocaleCode(ar ? 'en' : 'ar'),
                        icon: Text(
                          ar ? 'EN' : 'ع',
                          style: const TextStyle(fontWeight: FontWeight.w800),
                        ),
                      ),
                      IconButton(
                        tooltip: s.darkMode,
                        onPressed: () => ctrl.setDarkMode(!ctrl.darkMode),
                        icon: Icon(
                          ctrl.darkMode
                              ? Icons.light_mode_rounded
                              : Icons.dark_mode_rounded,
                        ),
                      ),
                    ],
                  ),
                  // Hero branding
                  AppCard(
                    gradient: const LinearGradient(
                      begin: Alignment.topLeft,
                      end: Alignment.bottomRight,
                      colors: [AppTheme.vodafoneRed, Color(0xFF8B0000)],
                    ),
                    borderColor: Colors.transparent,
                    padding: const EdgeInsets.all(22),
                    child: Row(
                      children: [
                        Container(
                          width: 58,
                          height: 58,
                          decoration: BoxDecoration(
                            color: Colors.white.withValues(alpha: 0.16),
                            borderRadius: BorderRadius.circular(18),
                          ),
                          child: const Icon(
                            Icons.router_rounded,
                            color: Colors.white,
                            size: 32,
                          ),
                        ),
                        const SizedBox(width: 16),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                s.appName,
                                style: const TextStyle(
                                  color: Colors.white,
                                  fontSize: 22,
                                  fontWeight: FontWeight.w900,
                                ),
                              ),
                              const SizedBox(height: 4),
                              Text(
                                s.appSubtitle,
                                style: TextStyle(
                                  color: Colors.white.withValues(alpha: 0.9),
                                  fontSize: 13,
                                ),
                              ),
                              if (ctrl.currentWifiSsid != null) ...[
                                const SizedBox(height: 8),
                                StatusPill(
                                  label: 'Wi-Fi: ${ctrl.currentWifiSsid}',
                                  color: Colors.white,
                                  icon: Icons.wifi_rounded,
                                ),
                              ],
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 18),

                  // Multi-router selector chips
                  Row(
                    children: [
                      Text(
                        s.savedRouters,
                        style: Theme.of(context)
                            .textTheme
                            .labelLarge
                            ?.copyWith(fontWeight: FontWeight.w700),
                      ),
                      const Spacer(),
                      TextButton.icon(
                        onPressed: _showAddProfileDialog,
                        icon: const Icon(Icons.add_rounded, size: 18),
                        label: Text(ar ? 'جديد' : 'Add'),
                      ),
                    ],
                  ),
                  SizedBox(
                    height: 40,
                    child: ListView.separated(
                      scrollDirection: Axis.horizontal,
                      itemCount: ctrl.profiles.length,
                      separatorBuilder: (_, _) => const SizedBox(width: 8),
                      itemBuilder: (context, idx) {
                        final p = ctrl.profiles[idx];
                        final selected = p.id == ctrl.activeProfile.id;
                        return ChoiceChip(
                          label: Text(p.name),
                          selected: selected,
                          onSelected: (_) async {
                            await ctrl.selectProfile(p);
                            await _loadActiveProfile();
                          },
                        );
                      },
                    ),
                  ),
                  const SizedBox(height: 16),

                  // Main login form card
                  AppCard(
                    padding: const EdgeInsets.all(18),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Row(
                          children: [
                            Expanded(
                              child: TextField(
                                controller: _hostCtrl,
                                keyboardType: TextInputType.url,
                                decoration: InputDecoration(
                                  labelText: s.routerIp,
                                  prefixIcon: const Icon(Icons.lan_rounded),
                                ),
                              ),
                            ),
                            const SizedBox(width: 8),
                            FilledButton.tonal(
                              onPressed: _detecting ? null : _autoDetect,
                              style: FilledButton.styleFrom(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 12,
                                  vertical: 16,
                                ),
                              ),
                              child: _detecting
                                  ? const SizedBox(
                                      width: 18,
                                      height: 18,
                                      child: CircularProgressIndicator(strokeWidth: 2),
                                    )
                                  : const Icon(Icons.my_location_rounded),
                            ),
                          ],
                        ),
                        const SizedBox(height: 12),
                        TextField(
                          controller: _userCtrl,
                          decoration: InputDecoration(
                            labelText: s.username,
                            prefixIcon: const Icon(Icons.person_outline_rounded),
                          ),
                        ),
                        const SizedBox(height: 12),
                        TextField(
                          controller: _passCtrl,
                          obscureText: _obscure,
                          decoration: InputDecoration(
                            labelText: s.password,
                            prefixIcon: const Icon(Icons.key_rounded),
                            suffixIcon: IconButton(
                              onPressed: () => setState(() => _obscure = !_obscure),
                              icon: Icon(
                                _obscure
                                    ? Icons.visibility_rounded
                                    : Icons.visibility_off_rounded,
                              ),
                            ),
                          ),
                          onSubmitted: (_) => _handleLogin(),
                        ),
                        const SizedBox(height: 10),
                        CheckboxListTile(
                          value: _remember,
                          onChanged: (v) => setState(() => _remember = v ?? true),
                          title: Text(
                            s.rememberCredentials,
                            style: const TextStyle(fontSize: 13.5),
                          ),
                          contentPadding: EdgeInsets.zero,
                          controlAffinity: ListTileControlAffinity.leading,
                        ),

                        // Advanced options (HTTPS / Telnet for Band Lock & QoS)
                        InkWell(
                          onTap: () => setState(() => _showAdvanced = !_showAdvanced),
                          borderRadius: BorderRadius.circular(10),
                          child: Padding(
                            padding: const EdgeInsets.symmetric(vertical: 6),
                            child: Row(
                              children: [
                                Icon(
                                  _showAdvanced
                                      ? Icons.expand_less_rounded
                                      : Icons.expand_more_rounded,
                                  size: 20,
                                ),
                                const SizedBox(width: 6),
                                Expanded(
                                  child: Text(
                                    ar
                                        ? 'خيارات متقدمة (HTTPS / Telnet للـ Band Lock و QoS)'
                                        : 'Advanced (HTTPS / Telnet for Band Lock & QoS)',
                                    style: const TextStyle(
                                      fontSize: 12.5,
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                        if (_showAdvanced) ...[
                          SwitchListTile(
                            value: _useHttps,
                            onChanged: (v) => setState(() => _useHttps = v),
                            title: const Text('HTTPS (Self-Signed LAN)', style: TextStyle(fontSize: 13)),
                            contentPadding: EdgeInsets.zero,
                          ),
                          SwitchListTile(
                            value: _enableTelnet,
                            onChanged: (v) => setState(() => _enableTelnet = v),
                            title: Text(
                              ar
                                  ? 'تفعيل جسر Telnet (لتثبيت الترددات وتحديد السرعة الحقيقي)'
                                  : 'Enable Telnet Bridge (Real Band Lock & tc QoS)',
                              style: const TextStyle(fontSize: 13),
                            ),
                            contentPadding: EdgeInsets.zero,
                          ),
                          if (_enableTelnet)
                            TextField(
                              controller: _telnetPassCtrl,
                              obscureText: true,
                              decoration: InputDecoration(
                                labelText: ar
                                    ? 'كلمة مرور Telnet (اختياري)'
                                    : 'Telnet Password (optional)',
                                prefixIcon: const Icon(Icons.terminal_rounded),
                              ),
                            ),
                        ],
                        const SizedBox(height: 16),
                        FilledButton.icon(
                          onPressed: ctrl.loading ? null : _handleLogin,
                          icon: ctrl.loading
                              ? const SizedBox(
                                  width: 18,
                                  height: 18,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                    color: Colors.white,
                                  ),
                                )
                              : const Icon(Icons.login_rounded),
                          label: Text(s.loginButton),
                        ),
                      ],
                    ),
                  ),

                  const SizedBox(height: 14),
                  // Demo mode CTA
                  OutlinedButton.icon(
                    onPressed: ctrl.loading
                        ? null
                        : () async {
                            await ctrl.launchDemoMode();
                          },
                    style: OutlinedButton.styleFrom(
                      padding: const EdgeInsets.symmetric(vertical: 14),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(14),
                      ),
                    ),
                    icon: const Icon(Icons.play_circle_outline_rounded),
                    label: Text(
                      s.demoMode,
                      style: const TextStyle(fontWeight: FontWeight.w700),
                    ),
                  ),
                  const SizedBox(height: 8),
                  TextButton.icon(
                    onPressed: () {
                      final ip = _hostCtrl.text.trim().isEmpty
                          ? '192.168.1.1'
                          : _hostCtrl.text.trim();
                      final url = '${_useHttps ? 'https' : 'http'}://$ip';
                      Navigator.of(context).push(
                        MaterialPageRoute<void>(
                          builder: (_) => RouterWebViewScreen(initialUrl: url),
                        ),
                      );
                    },
                    icon: const Icon(Icons.open_in_browser_rounded, size: 18),
                    label: Text(s.openWebFallback),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
