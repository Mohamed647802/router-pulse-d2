class QuotaConfig {
  final double totalPackageGb;
  final DateTime cycleStartDate;
  final int cycleLengthDays;
  final int baselineWanBytes;
  final double manualOffsetGb;
  final bool alert50;
  final bool alert80;
  final bool alert95;
  final Map<String, double> dailyUsageGb; // key: 'YYYY-MM-DD'

  // Real daily byte-delta tracking & daily cap auto-actions
  final int lastTrackedWanBytes;
  final String lastTrackedDate;
  final bool dailyLimitEnabled;
  final double dailyLimitGb;
  final String dailyLimitAction; // alert_only | throttle_all | throttle_selected | block_selected | switch_3g | pause_data
  final double dailyThrottleMbps;
  final List<String> dailyActionTargetMacs;
  final String lastDailyActionTriggeredDate;

  const QuotaConfig({
    this.totalPackageGb = 300.0,
    required this.cycleStartDate,
    this.cycleLengthDays = 30,
    this.baselineWanBytes = 0,
    this.manualOffsetGb = 0.0,
    this.alert50 = true,
    this.alert80 = true,
    this.alert95 = true,
    this.dailyUsageGb = const {},
    this.lastTrackedWanBytes = 0,
    this.lastTrackedDate = '',
    this.dailyLimitEnabled = false,
    this.dailyLimitGb = 5.0,
    this.dailyLimitAction = 'alert_only',
    this.dailyThrottleMbps = 2.0,
    this.dailyActionTargetMacs = const [],
    this.lastDailyActionTriggeredDate = '',
  });

  factory QuotaConfig.defaults() {
    final now = DateTime.now();
    final start = DateTime(now.year, now.month, 1);
    return QuotaConfig(
      totalPackageGb: 300.0,
      cycleStartDate: start,
      cycleLengthDays: 30,
      manualOffsetGb: 0.0,
    );
  }

  static const double maxSaneDailyGb = 2000.0;
  static const int maxSaneWanBytes = 20 * 1024 * 1024 * 1024 * 1024; // 20 TB

  static String dateKey(DateTime d) =>
      '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

  /// Removes corrupt/overflowed entries (e.g. 171799 GB spikes) and resets impossible WAN baselines.
  QuotaConfig sanitized() {
    final cleanDays = <String, double>{};
    for (final entry in dailyUsageGb.entries) {
      if (entry.value >= 0 && entry.value <= maxSaneDailyGb) {
        cleanDays[entry.key] = entry.value;
      }
    }
    final cleanLastBytes = (lastTrackedWanBytes >= 0 && lastTrackedWanBytes <= maxSaneWanBytes)
        ? lastTrackedWanBytes
        : 0;
    final cleanLastDate = cleanLastBytes == 0 ? '' : lastTrackedDate;
    return copyWith(
      dailyUsageGb: cleanDays,
      lastTrackedWanBytes: cleanLastBytes,
      lastTrackedDate: cleanLastDate,
    );
  }

  double todayUsageGb(DateTime now) => dailyUsageGb[dateKey(now)] ?? 0.0;

  bool isDailyLimitReached(DateTime now) =>
      dailyLimitEnabled && dailyLimitGb > 0 && todayUsageGb(now) >= dailyLimitGb;

  double sumSelectedDaysGb(Iterable<String> keys) {
    var total = 0.0;
    for (final k in keys) {
      total += dailyUsageGb[k] ?? 0.0;
    }
    return total;
  }

  List<MapEntry<String, double>> entriesInRange(
    DateTime startDate,
    DateTime endDate,
  ) {
    final s = dateKey(startDate);
    final e = dateKey(endDate);
    final lo = s.compareTo(e) <= 0 ? s : e;
    final hi = s.compareTo(e) <= 0 ? e : s;
    final filtered = dailyUsageGb.entries
        .where((en) => en.key.compareTo(lo) >= 0 && en.key.compareTo(hi) <= 0)
        .toList()
      ..sort((a, b) => a.key.compareTo(b.key));
    return filtered;
  }

  double sumRangeGb(DateTime startDate, DateTime endDate) {
    var total = 0.0;
    for (final en in entriesInRange(startDate, endDate)) {
      total += en.value;
    }
    return total;
  }

  /// Compute active billing cycle start & end automatically based on user's chosen start date.
  DateTime activeCycleStart(DateTime now) {
    final base = DateTime(
      cycleStartDate.year,
      cycleStartDate.month,
      cycleStartDate.day,
    );
    final today = DateTime(now.year, now.month, now.day);
    if (today.isBefore(base)) return base;
    final diffDays = today.difference(base).inDays;
    final completedCycles = diffDays ~/ cycleLengthDays;
    return base.add(Duration(days: completedCycles * cycleLengthDays));
  }

  DateTime activeCycleEnd(DateTime now) {
    return activeCycleStart(now).add(Duration(days: cycleLengthDays));
  }

  int daysElapsed(DateTime now) {
    final start = activeCycleStart(now);
    final today = DateTime(now.year, now.month, now.day);
    final d = today.difference(start).inDays + 1;
    return d.clamp(1, cycleLengthDays);
  }

  int daysRemaining(DateTime now) {
    final end = activeCycleEnd(now);
    final today = DateTime(now.year, now.month, now.day);
    final d = end.difference(today).inDays;
    return d.clamp(0, cycleLengthDays);
  }

  /// Calculates real consumed GB in current cycle from router WAN bytes + baseline + manual offset.
  double computeUsedGb(int currentRouterWanBytes) {
    final deltaBytes = currentRouterWanBytes >= baselineWanBytes
        ? (currentRouterWanBytes - baselineWanBytes)
        : currentRouterWanBytes; // router rebooted and reset counter
    final routerDeltaGb = deltaBytes / (1024 * 1024 * 1024);
    final used = routerDeltaGb + manualOffsetGb;
    return used < 0 ? 0 : used;
  }

  double computeRemainingGb(int currentRouterWanBytes) {
    final rem = totalPackageGb - computeUsedGb(currentRouterWanBytes);
    return rem < 0 ? 0 : rem;
  }

  double computeUsedPercent(int currentRouterWanBytes) {
    if (totalPackageGb <= 0) return 0;
    return (computeUsedGb(currentRouterWanBytes) / totalPackageGb * 100)
        .clamp(0, 100);
  }

  double recommendedDailyGb(int currentRouterWanBytes, DateTime now) {
    final remDays = daysRemaining(now);
    final remGb = computeRemainingGb(currentRouterWanBytes);
    if (remDays <= 0) return remGb;
    return remGb / remDays;
  }

  double averageDailyUsageGb(int currentRouterWanBytes, DateTime now) {
    final elapsed = daysElapsed(now);
    return computeUsedGb(currentRouterWanBytes) / elapsed;
  }

  String? activeAlertLevel(int currentRouterWanBytes) {
    final pct = computeUsedPercent(currentRouterWanBytes);
    if (alert95 && pct >= 95) return '95%';
    if (alert80 && pct >= 80) return '80%';
    if (alert50 && pct >= 50) return '50%';
    return null;
  }

  QuotaConfig copyWith({
    double? totalPackageGb,
    DateTime? cycleStartDate,
    int? cycleLengthDays,
    int? baselineWanBytes,
    double? manualOffsetGb,
    bool? alert50,
    bool? alert80,
    bool? alert95,
    Map<String, double>? dailyUsageGb,
    int? lastTrackedWanBytes,
    String? lastTrackedDate,
    bool? dailyLimitEnabled,
    double? dailyLimitGb,
    String? dailyLimitAction,
    double? dailyThrottleMbps,
    List<String>? dailyActionTargetMacs,
    String? lastDailyActionTriggeredDate,
  }) {
    return QuotaConfig(
      totalPackageGb: totalPackageGb ?? this.totalPackageGb,
      cycleStartDate: cycleStartDate ?? this.cycleStartDate,
      cycleLengthDays: cycleLengthDays ?? this.cycleLengthDays,
      baselineWanBytes: baselineWanBytes ?? this.baselineWanBytes,
      manualOffsetGb: manualOffsetGb ?? this.manualOffsetGb,
      alert50: alert50 ?? this.alert50,
      alert80: alert80 ?? this.alert80,
      alert95: alert95 ?? this.alert95,
      dailyUsageGb: dailyUsageGb ?? this.dailyUsageGb,
      lastTrackedWanBytes: lastTrackedWanBytes ?? this.lastTrackedWanBytes,
      lastTrackedDate: lastTrackedDate ?? this.lastTrackedDate,
      dailyLimitEnabled: dailyLimitEnabled ?? this.dailyLimitEnabled,
      dailyLimitGb: dailyLimitGb ?? this.dailyLimitGb,
      dailyLimitAction: dailyLimitAction ?? this.dailyLimitAction,
      dailyThrottleMbps: dailyThrottleMbps ?? this.dailyThrottleMbps,
      dailyActionTargetMacs: dailyActionTargetMacs ?? this.dailyActionTargetMacs,
      lastDailyActionTriggeredDate:
          lastDailyActionTriggeredDate ?? this.lastDailyActionTriggeredDate,
    );
  }

  Map<String, dynamic> toJson() => {
        'totalPackageGb': totalPackageGb,
        'cycleStartDate': cycleStartDate.toIso8601String(),
        'cycleLengthDays': cycleLengthDays,
        'baselineWanBytes': baselineWanBytes,
        'manualOffsetGb': manualOffsetGb,
        'alert50': alert50,
        'alert80': alert80,
        'alert95': alert95,
        'dailyUsageGb': dailyUsageGb,
        'lastTrackedWanBytes': lastTrackedWanBytes,
        'lastTrackedDate': lastTrackedDate,
        'dailyLimitEnabled': dailyLimitEnabled,
        'dailyLimitGb': dailyLimitGb,
        'dailyLimitAction': dailyLimitAction,
        'dailyThrottleMbps': dailyThrottleMbps,
        'dailyActionTargetMacs': dailyActionTargetMacs,
        'lastDailyActionTriggeredDate': lastDailyActionTriggeredDate,
      };

  factory QuotaConfig.fromJson(Map<String, dynamic> json) => QuotaConfig(
        totalPackageGb: (json['totalPackageGb'] as num?)?.toDouble() ?? 300.0,
        cycleStartDate:
            DateTime.tryParse(json['cycleStartDate'] as String? ?? '') ??
                DateTime(DateTime.now().year, DateTime.now().month, 1),
        cycleLengthDays: json['cycleLengthDays'] as int? ?? 30,
        baselineWanBytes: json['baselineWanBytes'] as int? ?? 0,
        manualOffsetGb: (json['manualOffsetGb'] as num?)?.toDouble() ?? 0.0,
        alert50: json['alert50'] as bool? ?? true,
        alert80: json['alert80'] as bool? ?? true,
        alert95: json['alert95'] as bool? ?? true,
        dailyUsageGb: (json['dailyUsageGb'] as Map<String, dynamic>? ?? {})
            .map((k, v) => MapEntry(k, (v as num).toDouble())),
        lastTrackedWanBytes: json['lastTrackedWanBytes'] as int? ?? 0,
        lastTrackedDate: json['lastTrackedDate'] as String? ?? '',
        dailyLimitEnabled: json['dailyLimitEnabled'] as bool? ?? false,
        dailyLimitGb: (json['dailyLimitGb'] as num?)?.toDouble() ?? 5.0,
        dailyLimitAction: json['dailyLimitAction'] as String? ?? 'alert_only',
        dailyThrottleMbps: (json['dailyThrottleMbps'] as num?)?.toDouble() ?? 2.0,
        dailyActionTargetMacs:
            (json['dailyActionTargetMacs'] as List<dynamic>? ?? const [])
                .map((e) => e.toString())
                .toList(),
        lastDailyActionTriggeredDate:
            json['lastDailyActionTriggeredDate'] as String? ?? '',
      );
}
