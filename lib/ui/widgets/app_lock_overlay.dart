import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/theme/app_theme.dart';
import '../../providers/app_controller.dart';

class AppLockOverlay extends StatefulWidget {
  const AppLockOverlay({super.key});

  @override
  State<AppLockOverlay> createState() => _AppLockOverlayState();
}

class _AppLockOverlayState extends State<AppLockOverlay> {
  final _pinController = TextEditingController();
  String? _error;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _tryBiometrics();
    });
  }

  Future<void> _tryBiometrics() async {
    final ctrl = context.read<AppController>();
    final canBio = await ctrl.authLock.canUseBiometrics();
    if (canBio && mounted) {
      await ctrl.unlockWithBiometrics();
    }
  }

  Future<void> _submitPin() async {
    final ctrl = context.read<AppController>();
    final ok = await ctrl.unlockWithPin(_pinController.text.trim());
    if (!ok && mounted) {
      setState(() {
        _error = ctrl.isArabic ? 'رمز PIN غير صحيح' : 'Incorrect PIN';
      });
    }
  }

  @override
  void dispose() {
    _pinController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final ctrl = context.watch<AppController>();
    final ar = ctrl.isArabic;

    return Scaffold(
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 380),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(
                    width: 76,
                    height: 76,
                    decoration: BoxDecoration(
                      gradient: const LinearGradient(
                        colors: [AppTheme.vodafoneRed, AppTheme.vodafoneDarkRed],
                      ),
                      borderRadius: BorderRadius.circular(24),
                    ),
                    child: const Icon(Icons.lock_rounded, color: Colors.white, size: 38),
                  ),
                  const SizedBox(height: 18),
                  Text(
                    ar ? 'التطبيق محمي بقفل الأمان' : 'RouterPulse Locked',
                    style: Theme.of(context).textTheme.headlineSmall?.copyWith(
                          fontWeight: FontWeight.w800,
                        ),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    ar
                        ? 'أدخل رمز PIN أو استخدم البصمة لفتح لوحة تحكم الراوتر'
                        : 'Enter your PIN or use biometrics to access your router controls',
                    textAlign: TextAlign.center,
                    style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                          color: Colors.grey,
                        ),
                  ),
                  const SizedBox(height: 24),
                  TextField(
                    controller: _pinController,
                    obscureText: true,
                    keyboardType: TextInputType.number,
                    maxLength: 6,
                    textAlign: TextAlign.center,
                    style: const TextStyle(
                      fontSize: 22,
                      letterSpacing: 10,
                      fontWeight: FontWeight.w700,
                    ),
                    decoration: InputDecoration(
                      hintText: '••••',
                      counterText: '',
                      errorText: _error,
                    ),
                    onSubmitted: (_) => _submitPin(),
                  ),
                  const SizedBox(height: 16),
                  SizedBox(
                    width: double.infinity,
                    child: FilledButton.icon(
                      onPressed: _submitPin,
                      icon: const Icon(Icons.lock_open_rounded),
                      label: Text(ar ? 'فتح التطبيق' : 'Unlock'),
                    ),
                  ),
                  const SizedBox(height: 10),
                  TextButton.icon(
                    onPressed: _tryBiometrics,
                    icon: const Icon(Icons.fingerprint_rounded),
                    label: Text(ar ? 'استخدام البصمة / Face ID' : 'Use Biometrics'),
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
