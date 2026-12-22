import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:provider/provider.dart';

import 'core/storage/local_storage_service.dart';
import 'core/theme/app_theme.dart';
import 'providers/app_controller.dart';
import 'ui/screens/home_shell.dart';
import 'ui/screens/login_screen.dart';
import 'ui/widgets/app_lock_overlay.dart';

class RouterPulseApp extends StatelessWidget {
  final AppController? controller;

  const RouterPulseApp({super.key, this.controller});

  @override
  Widget build(BuildContext context) {
    return ChangeNotifierProvider<AppController>(
      create: (_) {
        if (controller != null) return controller!;
        final c = AppController(storage: LocalStorageService());
        c.init();
        return c;
      },
      child: Consumer<AppController>(
        builder: (context, ctrl, _) {
          return MaterialApp(
            title: 'RouterPulse D2',
            debugShowCheckedModeBanner: false,
            theme: AppTheme.lightTheme(),
            darkTheme: AppTheme.darkTheme(),
            themeMode: ctrl.darkMode ? ThemeMode.dark : ThemeMode.light,
            locale: ctrl.locale,
            supportedLocales: const [Locale('ar'), Locale('en')],
            localizationsDelegates: const [
              GlobalMaterialLocalizations.delegate,
              GlobalWidgetsLocalizations.delegate,
              GlobalCupertinoLocalizations.delegate,
            ],
            home: !ctrl.initialized
                ? const Scaffold(
                    body: Center(child: CircularProgressIndicator()),
                  )
                : (ctrl.isAppLocked
                    ? const AppLockOverlay()
                    : (ctrl.isLoggedIn ? const HomeShell() : const LoginScreen())),
          );
        },
      ),
    );
  }
}
