class TrafficPoint {
  final DateTime timestamp;
  final double downloadMbps;
  final double uploadMbps;

  const TrafficPoint({
    required this.timestamp,
    required this.downloadMbps,
    required this.uploadMbps,
  });
}

class DnsPreset {
  final String id;
  final String nameAr;
  final String nameEn;
  final String descriptionAr;
  final String descriptionEn;
  final String primary;
  final String secondary;
  final String tag;

  const DnsPreset({
    required this.id,
    required this.nameAr,
    required this.nameEn,
    required this.descriptionAr,
    required this.descriptionEn,
    required this.primary,
    required this.secondary,
    required this.tag,
  });

  static const List<DnsPreset> defaults = [
    DnsPreset(
      id: 'cloudflare_family',
      nameAr: 'Cloudflare لحماية العائلة',
      nameEn: 'Cloudflare Family Safe',
      descriptionAr: 'حجب المواقع الإباحية والبرمجيات الخبيثة تلقائياً',
      descriptionEn: 'Blocks malware and adult content automatically',
      primary: '1.1.1.3',
      secondary: '1.0.0.3',
      tag: 'Family',
    ),
    DnsPreset(
      id: 'adguard',
      nameAr: 'AdGuard لحجب الإعلانات',
      nameEn: 'AdGuard Ad-Blocking',
      descriptionAr: 'يقلل الإعلانات المزعجة والتتبع على كل الأجهزة بالمنزل',
      descriptionEn: 'Blocks ads & trackers across all connected devices',
      primary: '94.140.14.14',
      secondary: '94.140.15.15',
      tag: 'AdBlock',
    ),
    DnsPreset(
      id: 'adguard_family',
      nameAr: 'AdGuard العائلي + حجب إعلانات',
      nameEn: 'AdGuard Family + Ads',
      descriptionAr: 'حجب الإعلانات + المواقع غير الآمنة والبحث الآمن',
      descriptionEn: 'Blocks ads, adult sites & enforces safe search',
      primary: '94.140.14.15',
      secondary: '94.140.15.16',
      tag: 'Family+',
    ),
    DnsPreset(
      id: 'cloudflare_fast',
      nameAr: 'Cloudflare السريع للألعاب',
      nameEn: 'Cloudflare Fast Gaming',
      descriptionAr: 'أسرع استجابة DNS لتقليل التقطيع وتحسين التصفح والألعاب',
      descriptionEn: 'Ultra-low latency DNS for fast browsing & gaming',
      primary: '1.1.1.1',
      secondary: '1.0.0.1',
      tag: 'Gaming',
    ),
    DnsPreset(
      id: 'google',
      nameAr: 'Google Public DNS',
      nameEn: 'Google Public DNS',
      descriptionAr: 'موثوق ومستقر لجميع الخدمات والتطبيقات',
      descriptionEn: 'Reliable & stable worldwide DNS resolution',
      primary: '8.8.8.8',
      secondary: '8.8.4.4',
      tag: 'Stable',
    ),
  ];
}

class StaticDhcpLease {
  final String mac;
  final String ip;
  final String label;

  const StaticDhcpLease({
    required this.mac,
    required this.ip,
    required this.label,
  });

  Map<String, dynamic> toJson() => {'mac': mac, 'ip': ip, 'label': label};

  factory StaticDhcpLease.fromJson(Map<String, dynamic> json) =>
      StaticDhcpLease(
        mac: json['mac'] as String? ?? '',
        ip: json['ip'] as String? ?? '',
        label: json['label'] as String? ?? '',
      );
}

class PortForwardRule {
  final String id;
  final String name;
  final String internalIp;
  final int externalPort;
  final int internalPort;
  final String protocol; // TCP, UDP, TCP/UDP
  final bool enabled;

  const PortForwardRule({
    required this.id,
    required this.name,
    required this.internalIp,
    required this.externalPort,
    required this.internalPort,
    this.protocol = 'TCP/UDP',
    this.enabled = true,
  });

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'internalIp': internalIp,
        'externalPort': externalPort,
        'internalPort': internalPort,
        'protocol': protocol,
        'enabled': enabled,
      };

  factory PortForwardRule.fromJson(Map<String, dynamic> json) =>
      PortForwardRule(
        id: json['id'] as String? ?? '',
        name: json['name'] as String? ?? '',
        internalIp: json['internalIp'] as String? ?? '',
        externalPort: json['externalPort'] as int? ?? 80,
        internalPort: json['internalPort'] as int? ?? 80,
        protocol: json['protocol'] as String? ?? 'TCP/UDP',
        enabled: json['enabled'] as bool? ?? true,
      );
}

class ParentalSchedule {
  final String id;
  final String title;
  final String targetMac;
  final String targetName;
  final String startTime; // "22:00"
  final String endTime; // "07:00"
  final List<int> weekdays; // 1=Mon .. 7=Sun
  final bool enabled;

  const ParentalSchedule({
    required this.id,
    required this.title,
    required this.targetMac,
    required this.targetName,
    required this.startTime,
    required this.endTime,
    this.weekdays = const [1, 2, 3, 4, 5, 6, 7],
    this.enabled = true,
  });

  ParentalSchedule copyWith({bool? enabled}) => ParentalSchedule(
        id: id,
        title: title,
        targetMac: targetMac,
        targetName: targetName,
        startTime: startTime,
        endTime: endTime,
        weekdays: weekdays,
        enabled: enabled ?? this.enabled,
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'title': title,
        'targetMac': targetMac,
        'targetName': targetName,
        'startTime': startTime,
        'endTime': endTime,
        'weekdays': weekdays,
        'enabled': enabled,
      };

  factory ParentalSchedule.fromJson(Map<String, dynamic> json) =>
      ParentalSchedule(
        id: json['id'] as String? ?? '',
        title: json['title'] as String? ?? '',
        targetMac: json['targetMac'] as String? ?? '',
        targetName: json['targetName'] as String? ?? '',
        startTime: json['startTime'] as String? ?? '22:00',
        endTime: json['endTime'] as String? ?? '07:00',
        weekdays: (json['weekdays'] as List<dynamic>? ?? [1, 2, 3, 4, 5, 6, 7])
            .map((e) => (e as num).toInt())
            .toList(),
        enabled: json['enabled'] as bool? ?? true,
      );
}

enum AuditSeverity { pass, warning, critical }

class SecurityAuditItem {
  final String id;
  final String titleAr;
  final String titleEn;
  final String detailAr;
  final String detailEn;
  final AuditSeverity severity;
  final String? actionRoute; // 'wifi', 'tools', 'devices'

  const SecurityAuditItem({
    required this.id,
    required this.titleAr,
    required this.titleEn,
    required this.detailAr,
    required this.detailEn,
    required this.severity,
    this.actionRoute,
  });
}

class AutoRebootConfig {
  final bool enabled;
  final String timeHHmm; // e.g. "04:00"
  final List<int> weekdays; // 1..7

  const AutoRebootConfig({
    this.enabled = false,
    this.timeHHmm = '04:00',
    this.weekdays = const [1, 4],
  });

  AutoRebootConfig copyWith({
    bool? enabled,
    String? timeHHmm,
    List<int>? weekdays,
  }) =>
      AutoRebootConfig(
        enabled: enabled ?? this.enabled,
        timeHHmm: timeHHmm ?? this.timeHHmm,
        weekdays: weekdays ?? this.weekdays,
      );

  Map<String, dynamic> toJson() => {
        'enabled': enabled,
        'timeHHmm': timeHHmm,
        'weekdays': weekdays,
      };

  factory AutoRebootConfig.fromJson(Map<String, dynamic> json) =>
      AutoRebootConfig(
        enabled: json['enabled'] as bool? ?? false,
        timeHHmm: json['timeHHmm'] as String? ?? '04:00',
        weekdays: (json['weekdays'] as List<dynamic>? ?? [1, 4])
            .map((e) => (e as num).toInt())
            .toList(),
      );
}

class EndpointLogEntry {
  final DateTime timestamp;
  final String method;
  final String path;
  final int? statusCode;
  final int durationMs;
  final bool success;
  final String snippet;

  const EndpointLogEntry({
    required this.timestamp,
    required this.method,
    required this.path,
    this.statusCode,
    required this.durationMs,
    required this.success,
    required this.snippet,
  });

  Map<String, dynamic> toJson() => {
        'timestamp': timestamp.toIso8601String(),
        'method': method,
        'path': path,
        'statusCode': statusCode,
        'durationMs': durationMs,
        'success': success,
        'snippet': snippet,
      };
}

enum MacFilterMode { disabled, blacklist, whitelist }

class MacFilterState {
  final MacFilterMode mode;
  final List<String> macs;
  final String rawModeValue;
  final String source; // 'firewall', 'wifi', 'none'

  const MacFilterState({
    this.mode = MacFilterMode.disabled,
    this.macs = const [],
    this.rawModeValue = '',
    this.source = 'none',
  });

  MacFilterState copyWith({
    MacFilterMode? mode,
    List<String>? macs,
    String? rawModeValue,
    String? source,
  }) =>
      MacFilterState(
        mode: mode ?? this.mode,
        macs: macs ?? this.macs,
        rawModeValue: rawModeValue ?? this.rawModeValue,
        source: source ?? this.source,
      );
}
