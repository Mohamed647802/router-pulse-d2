class WifiConfig {
  final String ssid24;
  final String password24;
  final bool hidden24;
  final bool enabled24;
  final String channel24; // 'Auto', '1'..'13'
  final String securityMode; // 'WPA2-PSK', 'WPA2/WPA3', 'WPA3-SAE', 'OPEN'
  final int maxClients;
  final bool wpsEnabled;

  final bool dualBandSupported;
  final String ssid5;
  final String password5;
  final bool hidden5;
  final bool enabled5;
  final String channel5; // 'Auto', '36', '40', '44', '48', '149'

  final bool guestEnabled;
  final String guestSsid;
  final String guestPassword;

  const WifiConfig({
    required this.ssid24,
    required this.password24,
    this.hidden24 = false,
    this.enabled24 = true,
    this.channel24 = 'Auto',
    this.securityMode = 'WPA2-PSK',
    this.maxClients = 32,
    this.wpsEnabled = false,
    this.dualBandSupported = true,
    this.ssid5 = '',
    this.password5 = '',
    this.hidden5 = false,
    this.enabled5 = true,
    this.channel5 = 'Auto',
    this.guestEnabled = false,
    this.guestSsid = 'Vodafone_Guest',
    this.guestPassword = '',
  });

  /// Standard Wi-Fi QR payload readable by Android & iOS cameras.
  String qrPayload({
    bool fiveGhz = false,
    bool guest = false,
    String? overrideSsid,
    String? overridePassword,
  }) {
    final s = (overrideSsid ??
            (guest
                ? guestSsid
                : (fiveGhz && ssid5.isNotEmpty ? ssid5 : ssid24)))
        .trim();
    final p = overridePassword ??
        (guest
            ? guestPassword
            : (fiveGhz && password5.isNotEmpty ? password5 : password24));
    final h = guest ? false : (fiveGhz ? hidden5 : hidden24);
    final hiddenPart = h ? 'H:true;' : '';
    if (p.isEmpty) {
      return 'WIFI:T:nopass;S:${_escape(s)};$hiddenPart;';
    }
    final t = securityMode.toUpperCase().contains('WEP') ? 'WEP' : 'WPA';
    return 'WIFI:T:$t;S:${_escape(s)};P:${_escape(p)};$hiddenPart;';
  }

  String _escape(String v) => v
      .replaceAll(r'\', r'\\')
      .replaceAll(';', r'\;')
      .replaceAll(',', r'\,')
      .replaceAll(':', r'\:')
      .replaceAll('"', r'\"');

  WifiConfig copyWith({
    String? ssid24,
    String? password24,
    bool? hidden24,
    bool? enabled24,
    String? channel24,
    String? securityMode,
    int? maxClients,
    bool? wpsEnabled,
    bool? dualBandSupported,
    String? ssid5,
    String? password5,
    bool? hidden5,
    bool? enabled5,
    String? channel5,
    bool? guestEnabled,
    String? guestSsid,
    String? guestPassword,
  }) {
    return WifiConfig(
      ssid24: ssid24 ?? this.ssid24,
      password24: password24 ?? this.password24,
      hidden24: hidden24 ?? this.hidden24,
      enabled24: enabled24 ?? this.enabled24,
      channel24: channel24 ?? this.channel24,
      securityMode: securityMode ?? this.securityMode,
      maxClients: maxClients ?? this.maxClients,
      wpsEnabled: wpsEnabled ?? this.wpsEnabled,
      dualBandSupported: dualBandSupported ?? this.dualBandSupported,
      ssid5: ssid5 ?? this.ssid5,
      password5: password5 ?? this.password5,
      hidden5: hidden5 ?? this.hidden5,
      enabled5: enabled5 ?? this.enabled5,
      channel5: channel5 ?? this.channel5,
      guestEnabled: guestEnabled ?? this.guestEnabled,
      guestSsid: guestSsid ?? this.guestSsid,
      guestPassword: guestPassword ?? this.guestPassword,
    );
  }
}
