enum RouterDriverType {
  greenpacketD2('greenpacket_d2', 'Vodafone Greenpacket D2-220G1'),
  demo('demo', 'Interactive Demo (D2-220G1 Simulation)');

  final String id;
  final String displayName;
  const RouterDriverType(this.id, this.displayName);

  static RouterDriverType fromId(String? id) {
    return RouterDriverType.values.firstWhere(
      (e) => e.id == id,
      orElse: () => RouterDriverType.greenpacketD2,
    );
  }
}

class RouterProfile {
  final String id;
  final String name;
  final String host;
  final bool useHttps;
  final String username;
  final RouterDriverType driverType;
  final bool enableTelnet;
  final int telnetPort;
  final String telnetUsername;

  const RouterProfile({
    required this.id,
    required this.name,
    required this.host,
    this.useHttps = true,
    this.username = 'Vodafone',
    this.driverType = RouterDriverType.greenpacketD2,
    this.enableTelnet = false,
    this.telnetPort = 23,
    this.telnetUsername = 'root',
  });

  String get baseUrl {
    final cleanHost = host
        .trim()
        .replaceFirst(RegExp(r'^https?://'), '')
        .replaceAll(RegExp(r'/+$'), '');
    final scheme = useHttps ? 'https' : 'http';
    return '$scheme://$cleanHost';
  }

  RouterProfile copyWith({
    String? id,
    String? name,
    String? host,
    bool? useHttps,
    String? username,
    RouterDriverType? driverType,
    bool? enableTelnet,
    int? telnetPort,
    String? telnetUsername,
  }) {
    return RouterProfile(
      id: id ?? this.id,
      name: name ?? this.name,
      host: host ?? this.host,
      useHttps: useHttps ?? this.useHttps,
      username: username ?? this.username,
      driverType: driverType ?? this.driverType,
      enableTelnet: enableTelnet ?? this.enableTelnet,
      telnetPort: telnetPort ?? this.telnetPort,
      telnetUsername: telnetUsername ?? this.telnetUsername,
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'host': host,
        'useHttps': useHttps,
        'username': username,
        'driverType': driverType.id,
        'enableTelnet': enableTelnet,
        'telnetPort': telnetPort,
        'telnetUsername': telnetUsername,
      };

  factory RouterProfile.fromJson(Map<String, dynamic> json) => RouterProfile(
        id: json['id'] as String? ?? 'default',
        name: json['name'] as String? ?? 'Vodafone Home',
        host: json['host'] as String? ?? '192.168.0.1',
        useHttps: json['useHttps'] as bool? ?? true,
        username: json['username'] as String? ?? 'Vodafone',
        driverType: RouterDriverType.fromId(json['driverType'] as String?),
        enableTelnet: json['enableTelnet'] as bool? ?? false,
        telnetPort: json['telnetPort'] as int? ?? 23,
        telnetUsername: json['telnetUsername'] as String? ?? 'root',
      );
}
