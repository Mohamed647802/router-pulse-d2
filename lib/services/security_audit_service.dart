import '../core/utils/formatters.dart';
import '../models/connected_device.dart';
import '../models/network_tools_models.dart';
import '../models/router_status.dart';
import '../models/wifi_config.dart';

class SecurityAuditReport {
  final int score; // 0..100
  final List<SecurityAuditItem> items;

  const SecurityAuditReport({required this.score, required this.items});
}

class SecurityAuditService {
  static SecurityAuditReport evaluate({
    required WifiConfig? wifi,
    required RouterStatus? status,
    required List<ConnectedDevice> devices,
    required String? adminPasswordUsed,
    required bool appLockEnabled,
  }) {
    final items = <SecurityAuditItem>[];
    int score = 100;

    // 1) WPS Check
    if (wifi != null && wifi.wpsEnabled) {
      score -= 22;
      items.add(
        const SecurityAuditItem(
          id: 'wps',
          titleAr: 'ثغرة زر WPS مفعّلة',
          titleEn: 'WPS Button is Enabled',
          detailAr: 'يُنصح بإغلاق WPS فوراً لحماية الشبكة من تطبيقات تخمين الـ PIN.',
          detailEn: 'Disable WPS immediately to prevent PIN brute-force attacks.',
          severity: AuditSeverity.critical,
          actionRoute: 'wifi',
        ),
      );
    } else {
      items.add(
        const SecurityAuditItem(
          id: 'wps_ok',
          titleAr: 'زر WPS مغلق وآمن',
          titleEn: 'WPS is Disabled',
          detailAr: 'ممتاز! الشبكة محمية من هجمات WPS.',
          detailEn: 'Great! Your Wi-Fi is protected against WPS attacks.',
          severity: AuditSeverity.pass,
        ),
      );
    }

    // 2) Wi-Fi Password Strength
    final pwdScore = Formatters.passwordStrengthScore(wifi?.password24 ?? '');
    if (wifi != null && wifi.password24.isNotEmpty) {
      if (pwdScore < 50) {
        score -= 20;
        items.add(
          const SecurityAuditItem(
            id: 'wifi_pwd_weak',
            titleAr: 'كلمة مرور الواي فاي ضعيفة',
            titleEn: 'Weak Wi-Fi Password',
            detailAr: 'استخدم 10 أحرف على الأقل تشمل أرقاماً ورموزاً وحروفاً كبيرة.',
            detailEn: 'Use at least 10 characters with uppercase, digits, and symbols.',
            severity: AuditSeverity.critical,
            actionRoute: 'wifi',
          ),
        );
      } else if (pwdScore < 75) {
        score -= 8;
        items.add(
          const SecurityAuditItem(
            id: 'wifi_pwd_med',
            titleAr: 'كلمة مرور الواي فاي متوسطة القوة',
            titleEn: 'Moderate Wi-Fi Password',
            detailAr: 'يمكنك تقويتها بإضافة رموز خاصة مثل # أو @.',
            detailEn: 'Strengthen it by adding special symbols like # or @.',
            severity: AuditSeverity.warning,
            actionRoute: 'wifi',
          ),
        );
      } else {
        items.add(
          SecurityAuditItem(
            id: 'wifi_pwd_ok',
            titleAr: 'كلمة مرور الواي فاي قوية',
            titleEn: 'Strong Wi-Fi Password',
            detailAr: 'درجة قوة كلمة المرور ممتازة ($pwdScore/100).',
            detailEn: 'Password strength is strong ($pwdScore/100).',
            severity: AuditSeverity.pass,
          ),
        );
      }
    }

    // 3) Default Admin Password
    const weakAdmins = {'admin', '1234', '123456', 'password', 'vodafone', ''};
    if (adminPasswordUsed != null &&
        weakAdmins.contains(adminPasswordUsed.trim().toLowerCase())) {
      score -= 18;
      items.add(
        const SecurityAuditItem(
          id: 'admin_default',
          titleAr: 'كلمة مرور لوحة الراوتر افتراضية أو سهلة',
          titleEn: 'Default or Weak Admin Password',
          detailAr: 'غيّر كلمة مرور الأدمن من صفحة الراوتر لمنع أي متصل من تعديل الإعدادات.',
          detailEn: 'Change your router admin password to stop LAN users from altering settings.',
          severity: AuditSeverity.critical,
          actionRoute: 'webview',
        ),
      );
    } else {
      items.add(
        const SecurityAuditItem(
          id: 'admin_ok',
          titleAr: 'حساب إدارة الراوتر محمي',
          titleEn: 'Router Admin Credentials Look Safe',
          detailAr: 'لا تستخدم كلمة مرور افتراضية شائعة.',
          detailEn: 'Not using a common default password.',
          severity: AuditSeverity.pass,
        ),
      );
    }

    // 4) UPnP check
    if (status != null && status.upnpEnabled) {
      score -= 10;
      items.add(
        const SecurityAuditItem(
          id: 'upnp_on',
          titleAr: 'بروتوكول UPnP مفتوح',
          titleEn: 'UPnP is Enabled',
          detailAr: 'قد يفتح منافذ تلقائياً دون علمك؛ يُفضل إغلاقه إذا لم تحتاجه للألعاب.',
          detailEn: 'UPnP auto-opens ports; disable it if not needed for console gaming.',
          severity: AuditSeverity.warning,
          actionRoute: 'tools',
        ),
      );
    } else {
      items.add(
        const SecurityAuditItem(
          id: 'upnp_off',
          titleAr: 'UPnP مغلق بأمان',
          titleEn: 'UPnP is Disabled',
          detailAr: 'لا توجد منافذ تُفتح تلقائياً بدون إذنك.',
          detailEn: 'No unauthorized automatic port mappings.',
          severity: AuditSeverity.pass,
        ),
      );
    }

    // 5) Randomized / Unknown devices
    final unknownCount = devices
        .where((d) => d.isOnline && !d.isBlocked && d.customName == null && d.isRandomizedMac)
        .length;
    if (unknownCount > 0) {
      score -= 8;
      items.add(
        SecurityAuditItem(
          id: 'unknown_mac',
          titleAr: 'يوجد $unknownCount جهاز بعناوين MAC عشوائية غير مسمّاة',
          titleEn: '$unknownCount unnamed device(s) using Randomized MAC',
          detailAr: 'راجع قائمة المتصلين وسمِّ الأجهزة الموثوقة أو احظر الغريبة.',
          detailEn: 'Review connected devices, label trusted ones, or block strangers.',
          severity: AuditSeverity.warning,
          actionRoute: 'devices',
        ),
      );
    }

    // 6) App Lock
    if (!appLockEnabled) {
      score -= 7;
      items.add(
        const SecurityAuditItem(
          id: 'app_lock',
          titleAr: 'قفل التطبيق بالبصمة/PIN غير مفعّل',
          titleEn: 'App Biometric / PIN Lock is Off',
          detailAr: 'فعّل قفل التطبيق لحماية إعدادات الراوتر إذا استخدم أحد هاتفك.',
          detailEn: 'Enable App Lock so others using your phone cannot alter router settings.',
          severity: AuditSeverity.warning,
          actionRoute: 'settings',
        ),
      );
    } else {
      items.add(
        const SecurityAuditItem(
          id: 'app_lock_ok',
          titleAr: 'التطبيق محمي بقفل البصمة / PIN',
          titleEn: 'App Lock is Active',
          detailAr: 'إعدادات الراوتر وبيانات الدخول محمية داخل التطبيق.',
          detailEn: 'Router settings and saved credentials are lock-protected.',
          severity: AuditSeverity.pass,
        ),
      );
    }

    return SecurityAuditReport(score: score.clamp(0, 100), items: items);
  }
}
