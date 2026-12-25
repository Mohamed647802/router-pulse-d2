class RouterStatus {
  final bool isOnline;
  final String modelName;
  final String firmwareVersion;
  final String serialNumber;
  final String wanIp;
  final String gatewayIp;
  final Duration uptime;
  final double rxSpeedMbps;
  final double txSpeedMbps;
  final int totalRxBytes;
  final int totalTxBytes;
  final String operatorName;
  final String networkType; // 4G+, 4G LTE, 3G
  final String simStatus; // Ready, Missing, PIN Locked
  final String imei;
  final bool mobileDataEnabled;
  final int connectedDevicesCount;
  final int unreadSmsCount;
  final String primaryDns;
  final String secondaryDns;
  final bool upnpEnabled;
  final int sessionBytes;

  const RouterStatus({
    required this.isOnline,
    required this.modelName,
    required this.firmwareVersion,
    required this.serialNumber,
    required this.wanIp,
    required this.gatewayIp,
    required this.uptime,
    required this.rxSpeedMbps,
    required this.txSpeedMbps,
    required this.totalRxBytes,
    required this.totalTxBytes,
    required this.operatorName,
    required this.networkType,
    required this.simStatus,
    required this.imei,
    required this.mobileDataEnabled,
    required this.connectedDevicesCount,
    this.unreadSmsCount = 0,
    this.primaryDns = '1.1.1.1',
    this.secondaryDns = '1.0.0.1',
    this.upnpEnabled = false,
    this.sessionBytes = 0,
  });

  int get totalWanBytes => totalRxBytes + totalTxBytes;
  double get totalWanGb => totalWanBytes / (1024 * 1024 * 1024);

  RouterStatus copyWith({
    bool? isOnline,
    String? modelName,
    String? firmwareVersion,
    String? serialNumber,
    String? wanIp,
    String? gatewayIp,
    Duration? uptime,
    double? rxSpeedMbps,
    double? txSpeedMbps,
    int? totalRxBytes,
    int? totalTxBytes,
    String? operatorName,
    String? networkType,
    String? simStatus,
    String? imei,
    bool? mobileDataEnabled,
    int? connectedDevicesCount,
    int? unreadSmsCount,
    String? primaryDns,
    String? secondaryDns,
    bool? upnpEnabled,
    int? sessionBytes,
  }) {
    return RouterStatus(
      isOnline: isOnline ?? this.isOnline,
      modelName: modelName ?? this.modelName,
      firmwareVersion: firmwareVersion ?? this.firmwareVersion,
      serialNumber: serialNumber ?? this.serialNumber,
      wanIp: wanIp ?? this.wanIp,
      gatewayIp: gatewayIp ?? this.gatewayIp,
      uptime: uptime ?? this.uptime,
      rxSpeedMbps: rxSpeedMbps ?? this.rxSpeedMbps,
      txSpeedMbps: txSpeedMbps ?? this.txSpeedMbps,
      totalRxBytes: totalRxBytes ?? this.totalRxBytes,
      totalTxBytes: totalTxBytes ?? this.totalTxBytes,
      operatorName: operatorName ?? this.operatorName,
      networkType: networkType ?? this.networkType,
      simStatus: simStatus ?? this.simStatus,
      imei: imei ?? this.imei,
      mobileDataEnabled: mobileDataEnabled ?? this.mobileDataEnabled,
      connectedDevicesCount:
          connectedDevicesCount ?? this.connectedDevicesCount,
      unreadSmsCount: unreadSmsCount ?? this.unreadSmsCount,
      primaryDns: primaryDns ?? this.primaryDns,
      secondaryDns: secondaryDns ?? this.secondaryDns,
      upnpEnabled: upnpEnabled ?? this.upnpEnabled,
      sessionBytes: sessionBytes ?? this.sessionBytes,
    );
  }
}
