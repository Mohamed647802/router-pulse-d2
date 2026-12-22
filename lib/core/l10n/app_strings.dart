import 'package:flutter/material.dart';

class AppStrings {
  final bool isArabic;

  const AppStrings(this.isArabic);

  static AppStrings of(BuildContext context) {
    final code = Localizations.localeOf(context).languageCode;
    return AppStrings(code == 'ar');
  }

  String t(String ar, String en) => isArabic ? ar : en;

  // App identity
  String get appName => t('RouterPulse D2', 'RouterPulse D2');
  String get appSubtitle => t('التحكم الاحترافي براوتر فودافون D2-220G1',
      'Pro Control for Vodafone D2-220G1');

  // Navigation tabs
  String get navDashboard => t('الرئيسية', 'Home');
  String get navDevices => t('المتصلين', 'Devices');
  String get navWifi => t('الواي فاي', 'Wi-Fi');
  String get navSignal => t('إشارة 4G', '4G LTE');
  String get navTools => t('الأدوات', 'Tools');

  // Login & Connection
  String get connectRouter => t('الاتصال بالراوتر', 'Connect to Router');
  String get routerIp => t('عنوان الراوتر (IP)', 'Router Gateway IP');
  String get username => t('اسم المستخدم', 'Username');
  String get password => t('كلمة المرور', 'Password');
  String get autoDetectIp => t('اكتشاف تلقائي', 'Auto Detect');
  String get rememberCredentials =>
      t('حفظ بيانات الدخول مشفّرة بأمان', 'Save credentials securely');
  String get demoMode => t('تجربة الوضع التفاعلي (Demo)', 'Launch Interactive Demo');
  String get openWebFallback => t('فتح صفحة الراوتر الأصلية', 'Open Native Admin Page');
  String get savedRouters => t('الراوترات المحفوظة', 'Saved Routers');
  String get addRouterProfile => t('إضافة راوتر جديد', 'Add Router Profile');
  String get loginButton => t('تسجيل الدخول للراوتر', 'Sign In to Router');
  String get connected => t('متصل', 'Connected');
  String get disconnected => t('غير متصل', 'Disconnected');
  String get demoBanner =>
      t('الوضع التجريبي التفاعلي (بيانات محاكاة لراوتر D2-220G1)',
          'Interactive Demo Mode (Simulated D2-220G1)');

  // Dashboard & Quota
  String get liveSpeed => t('السرعة الحية', 'Live Speed');
  String get download => t('تحميل', 'Download');
  String get upload => t('رفع', 'Upload');
  String get uptime => t('مدة التشغيل', 'Uptime');
  String get wanIp => t('عنوان WAN IP', 'WAN IP');
  String get quotaTitle => t('باقة الإنترنت المرنة', 'Flexible Data Quota');
  String get remaining => t('المتبقي', 'Remaining');
  String get used => t('المستهلك', 'Used');
  String get dailyBudget => t('المعدل اليومي المقترح', 'Daily Budget');
  String get daysLeft => t('أيام متبقية', 'Days Left');
  String get configureQuota => t('ضبط الباقة', 'Configure Quota');
  String get speedTest => t('اختبار السرعة', 'Speed Test');
  String get quickReboot => t('إعادة تشغيل', 'Reboot');
  String get shareWifiQr => t('مشاركة QR', 'Wi-Fi QR');
  String get smsInbox => t('رسائل SMS', 'SMS Inbox');
  String get liveTrafficChart => t('حركة البيانات الحية', 'Live Traffic');

  // Devices
  String get connectedDevices => t('الأجهزة المتصلة', 'Connected Devices');
  String get blockedDevices => t('الأجهزة المحظورة', 'Blocked Devices');
  String get deviceHistory => t('السجل', 'History');
  String get peopleGroups => t('الأشخاص والمجموعات', 'People & MAC Groups');
  String get block => t('حظر', 'Block');
  String get unblock => t('فك الحظر', 'Unblock');
  String get adminProtected => t('هاتف الأدمن محمي', 'Admin Phone Protected');
  String get renameDevice => t('تسمية الجهاز وتخصيص الأيقونة', 'Rename & Icon');
  String get speedLimit => t('تحديد السرعة (QoS)', 'Speed Limit (QoS)');
  String get perUserUsage => t('استهلاك الجهاز', 'Device Usage');
  String get nativeSupported => t('مدعوم بالراوتر', 'Router Native');
  String get telnetSupported => t('عبر Telnet/tc', 'Via Telnet/tc');
  String get firmwareLimited =>
      t('يعتمد على السوفتوير', 'Firmware Dependent');

  // Wi-Fi
  String get wifiSettings => t('إعدادات الواي فاي', 'Wi-Fi Settings');
  String get ssid => t('اسم الشبكة (SSID)', 'Network Name (SSID)');
  String get hideSsid => t('إخفاء الشبكة (Hidden SSID)', 'Hide Network (SSID)');
  String get guestWifi => t('شبكة الضيوف (Guest Wi-Fi)', 'Guest Wi-Fi');
  String get wpsProtection => t('تفعيل زر WPS (يُنصح بالإغلاق)', 'WPS Button (Keep Off)');
  String get maxClients => t('أقصى عدد للمتصلين', 'Max Connected Clients');
  String get wifiChannel => t('قناة الواي فاي (Channel)', 'Wi-Fi Channel');
  String get securityMode => t('نوع التشفير', 'Security Encryption');
  String get saveChanges => t('حفظ وتطبيق', 'Save & Apply');
  String get signalMeter => t('مقياس إشارة الواي فاي', 'Wi-Fi Signal Meter');

  // 4G LTE
  String get signalMonitor => t('مراقبة إشارة 4G LTE', '4G LTE Signal Monitor');
  String get positioningHelper =>
      t('مساعد توجيه الراوتر لأقوى إشارة', 'Router Placement Assistant');
  String get networkMode => t('وضع الشبكة', 'Network Mode');
  String get mobileData => t('بيانات الشريحة (Mobile Data)', 'Mobile Data');
  String get bandLocking => t('تثبيت الترددات (LTE Band Lock)', 'LTE Band Locking');
  String get apnSettings => t('إعدادات نقطة الوصول (APN)', 'APN Settings');
  String get simInfo => t('معلومات الشريحة والبرج', 'SIM & Cell Tower Info');

  // Tools & Security
  String get securityAudit => t('فحص أمان الشبكة', 'Network Security Audit');
  String get parentalControl => t('التحكم الأبوي والجدولة', 'Parental Schedules');
  String get smartDns => t('قوالب الـ DNS الذكية', 'Smart DNS Presets');
  String get advancedNetwork =>
      t('أدوات الشبكة المتقدمة (DHCP / Ports)', 'Advanced Network (DHCP / Ports)');
  String get endpointInspector =>
      t('فاحص ومطابق API الراوتر', 'D2-220G1 Endpoint Inspector');
  String get autoRebootSchedule => t('جدولة إعادة التشغيل', 'Auto-Reboot Schedule');
  String get backupRestore => t('نسخ احتياطي واستعادة', 'Backup & Restore');
  String get appSettings => t('إعدادات التطبيق والخصوصية', 'App & Privacy Settings');
  String get darkMode => t('الوضع الداكن', 'Dark Mode');
  String get language => t('اللغة', 'Language');
  String get appLock => t('قفل التطبيق (بصمة / PIN)', 'App Lock (Biometric / PIN)');
  String get logout => t('تسجيل الخروج', 'Sign Out');
}
