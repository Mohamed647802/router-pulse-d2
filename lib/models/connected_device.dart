import '../core/utils/formatters.dart';
import '../core/utils/oui_vendor_lookup.dart';

class ConnectedDevice {
  final String mac;
  final String ip;
  final String hostname;
  final String connectionType; // 'Wi-Fi 5G', 'Wi-Fi 2.4G', 'LAN', 'Guest'
  final int signalDbm; // e.g., -54
  final bool isOnline;
  final bool isBlocked;
  final int? rxBytes; // null if firmware doesn't report per-client bytes
  final int? txBytes;
  final double? currentSpeedMbps;
  final double? downloadLimitMbps; // null = unlimited
  final double? uploadLimitMbps;
  final DateTime? connectedSince;
  final String? customName;
  final String? customIcon; // phone, laptop, tv, game, tablet, iot, person
  final String? personGroupId;
  final bool isAdminDevice;

  const ConnectedDevice({
    required this.mac,
    required this.ip,
    required this.hostname,
    this.connectionType = 'Wi-Fi 2.4G',
    this.signalDbm = -58,
    this.isOnline = true,
    this.isBlocked = false,
    this.rxBytes,
    this.txBytes,
    this.currentSpeedMbps,
    this.downloadLimitMbps,
    this.uploadLimitMbps,
    this.connectedSince,
    this.customName,
    this.customIcon,
    this.personGroupId,
    this.isAdminDevice = false,
  });

  String get normalizedMac => Formatters.normalizeMac(mac);
  String get vendor => OuiVendorLookup.lookupVendor(mac, hostname: hostname);
  bool get isRandomizedMac => OuiVendorLookup.isRandomizedMac(mac);

  String get displayName {
    if (customName != null && customName!.trim().isNotEmpty) {
      return customName!.trim();
    }
    if (hostname.trim().isNotEmpty && hostname != '*' && hostname != 'unknown') {
      return hostname;
    }
    return vendor;
  }

  String get effectiveIcon =>
      customIcon ?? OuiVendorLookup.defaultIconKey(vendor, hostname);

  int? get totalBytes {
    if (rxBytes == null && txBytes == null) return null;
    return (rxBytes ?? 0) + (txBytes ?? 0);
  }

  double? get totalGb {
    final b = totalBytes;
    if (b == null) return null;
    return b / (1024 * 1024 * 1024);
  }

  ConnectedDevice copyWith({
    String? mac,
    String? ip,
    String? hostname,
    String? connectionType,
    int? signalDbm,
    bool? isOnline,
    bool? isBlocked,
    int? rxBytes,
    int? txBytes,
    double? currentSpeedMbps,
    double? downloadLimitMbps,
    bool clearDownloadLimit = false,
    double? uploadLimitMbps,
    bool clearUploadLimit = false,
    DateTime? connectedSince,
    String? customName,
    String? customIcon,
    String? personGroupId,
    bool clearPersonGroup = false,
    bool? isAdminDevice,
  }) {
    return ConnectedDevice(
      mac: mac ?? this.mac,
      ip: ip ?? this.ip,
      hostname: hostname ?? this.hostname,
      connectionType: connectionType ?? this.connectionType,
      signalDbm: signalDbm ?? this.signalDbm,
      isOnline: isOnline ?? this.isOnline,
      isBlocked: isBlocked ?? this.isBlocked,
      rxBytes: rxBytes ?? this.rxBytes,
      txBytes: txBytes ?? this.txBytes,
      currentSpeedMbps: currentSpeedMbps ?? this.currentSpeedMbps,
      downloadLimitMbps: clearDownloadLimit
          ? null
          : (downloadLimitMbps ?? this.downloadLimitMbps),
      uploadLimitMbps: clearUploadLimit
          ? null
          : (uploadLimitMbps ?? this.uploadLimitMbps),
      connectedSince: connectedSince ?? this.connectedSince,
      customName: customName ?? this.customName,
      customIcon: customIcon ?? this.customIcon,
      personGroupId:
          clearPersonGroup ? null : (personGroupId ?? this.personGroupId),
      isAdminDevice: isAdminDevice ?? this.isAdminDevice,
    );
  }
}

class DeviceMetadata {
  final String mac;
  final String customName;
  final String iconKey;
  final String? personGroupId;
  final double? quotaLimitGb;

  const DeviceMetadata({
    required this.mac,
    required this.customName,
    this.iconKey = 'phone',
    this.personGroupId,
    this.quotaLimitGb,
  });

  Map<String, dynamic> toJson() => {
        'mac': mac,
        'customName': customName,
        'iconKey': iconKey,
        'personGroupId': personGroupId,
        'quotaLimitGb': quotaLimitGb,
      };

  factory DeviceMetadata.fromJson(Map<String, dynamic> json) => DeviceMetadata(
        mac: json['mac'] as String? ?? '',
        customName: json['customName'] as String? ?? '',
        iconKey: json['iconKey'] as String? ?? 'phone',
        personGroupId: json['personGroupId'] as String?,
        quotaLimitGb: (json['quotaLimitGb'] as num?)?.toDouble(),
      );
}

class PersonGroup {
  final String id;
  final String name;
  final String iconKey;
  final List<String> macAddresses;
  final double? quotaLimitGb;

  const PersonGroup({
    required this.id,
    required this.name,
    this.iconKey = 'person',
    this.macAddresses = const [],
    this.quotaLimitGb,
  });

  PersonGroup copyWith({
    String? name,
    String? iconKey,
    List<String>? macAddresses,
    double? quotaLimitGb,
    bool clearQuota = false,
  }) {
    return PersonGroup(
      id: id,
      name: name ?? this.name,
      iconKey: iconKey ?? this.iconKey,
      macAddresses: macAddresses ?? this.macAddresses,
      quotaLimitGb: clearQuota ? null : (quotaLimitGb ?? this.quotaLimitGb),
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'iconKey': iconKey,
        'macAddresses': macAddresses,
        'quotaLimitGb': quotaLimitGb,
      };

  factory PersonGroup.fromJson(Map<String, dynamic> json) => PersonGroup(
        id: json['id'] as String? ?? '',
        name: json['name'] as String? ?? '',
        iconKey: json['iconKey'] as String? ?? 'person',
        macAddresses: (json['macAddresses'] as List<dynamic>? ?? [])
            .map((e) => e.toString())
            .toList(),
        quotaLimitGb: (json['quotaLimitGb'] as num?)?.toDouble(),
      );
}

class DeviceHistoryEntry {
  final String mac;
  final String displayName;
  final String event; // 'joined', 'left', 'blocked', 'unblocked', 'new_device'
  final DateTime timestamp;

  const DeviceHistoryEntry({
    required this.mac,
    required this.displayName,
    required this.event,
    required this.timestamp,
  });

  Map<String, dynamic> toJson() => {
        'mac': mac,
        'displayName': displayName,
        'event': event,
        'timestamp': timestamp.toIso8601String(),
      };

  factory DeviceHistoryEntry.fromJson(Map<String, dynamic> json) =>
      DeviceHistoryEntry(
        mac: json['mac'] as String? ?? '',
        displayName: json['displayName'] as String? ?? '',
        event: json['event'] as String? ?? 'joined',
        timestamp: DateTime.tryParse(json['timestamp'] as String? ?? '') ??
            DateTime.now(),
      );
}
