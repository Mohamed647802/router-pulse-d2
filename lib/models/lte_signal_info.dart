class LteSignalInfo {
  final int rsrp; // dBm, e.g., -85 (Excellent >= -80, Good -80..-90, Fair -90..-100, Poor < -100)
  final int rsrq; // dB, e.g., -9 (Excellent >= -10, Good -10..-15, Fair -15..-20, Poor < -20)
  final double sinr; // dB, e.g., 16.5 (Excellent >= 20, Good 13..20, Fair 0..13, Poor < 0)
  final int rssi; // dBm, e.g., -62
  final String cellId;
  final String pci;
  final String currentBand; // e.g. B3 (1800 MHz)
  final String earfcn;
  final String networkMode; // '4G_ONLY', 'AUTO', '3G_ONLY'
  final List<String> lockedBands; // empty = Auto
  final List<String> supportedBands;
  final String apnName;
  final String apnUsername;
  final String apnProtocol; // IPv4, IPv6, IPv4v6
  final bool roamingEnabled;

  const LteSignalInfo({
    required this.rsrp,
    required this.rsrq,
    required this.sinr,
    required this.rssi,
    required this.cellId,
    required this.pci,
    required this.currentBand,
    required this.earfcn,
    this.networkMode = '4G_ONLY',
    this.lockedBands = const [],
    this.supportedBands = const ['B1', 'B3', 'B7', 'B8', 'B20', 'B28', 'B38', 'B40'],
    this.apnName = 'internet.vodafone.net',
    this.apnUsername = 'internet',
    this.apnProtocol = 'IPv4v6',
    this.roamingEnabled = false,
  });

  /// Overall placement score from 0 to 100 combining RSRP, SINR, and RSRQ.
  int get placementScore {
    // RSRP: -120 (0) to -70 (100)
    final rsrpScore = ((rsrp + 120) / 50 * 100).clamp(0, 100);
    // SINR: -5 (0) to 25 (100)
    final sinrScore = ((sinr + 5) / 30 * 100).clamp(0, 100);
    // RSRQ: -20 (0) to -5 (100)
    final rsrqScore = ((rsrq + 20) / 15 * 100).clamp(0, 100);
    return (rsrpScore * 0.45 + sinrScore * 0.35 + rsrqScore * 0.20).round();
  }

  String qualityLabel({bool arabic = true}) {
    final s = placementScore;
    if (s >= 80) return arabic ? 'ممتازة' : 'Excellent';
    if (s >= 60) return arabic ? 'جيدة جداً' : 'Good';
    if (s >= 40) return arabic ? 'متوسطة' : 'Fair';
    return arabic ? 'ضعيفة' : 'Poor';
  }

  int get signalBars {
    final s = placementScore;
    if (s >= 80) return 5;
    if (s >= 65) return 4;
    if (s >= 45) return 3;
    if (s >= 25) return 2;
    return 1;
  }

  LteSignalInfo copyWith({
    int? rsrp,
    int? rsrq,
    double? sinr,
    int? rssi,
    String? cellId,
    String? pci,
    String? currentBand,
    String? earfcn,
    String? networkMode,
    List<String>? lockedBands,
    List<String>? supportedBands,
    String? apnName,
    String? apnUsername,
    String? apnProtocol,
    bool? roamingEnabled,
  }) {
    return LteSignalInfo(
      rsrp: rsrp ?? this.rsrp,
      rsrq: rsrq ?? this.rsrq,
      sinr: sinr ?? this.sinr,
      rssi: rssi ?? this.rssi,
      cellId: cellId ?? this.cellId,
      pci: pci ?? this.pci,
      currentBand: currentBand ?? this.currentBand,
      earfcn: earfcn ?? this.earfcn,
      networkMode: networkMode ?? this.networkMode,
      lockedBands: lockedBands ?? this.lockedBands,
      supportedBands: supportedBands ?? this.supportedBands,
      apnName: apnName ?? this.apnName,
      apnUsername: apnUsername ?? this.apnUsername,
      apnProtocol: apnProtocol ?? this.apnProtocol,
      roamingEnabled: roamingEnabled ?? this.roamingEnabled,
    );
  }
}
