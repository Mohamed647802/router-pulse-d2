enum FeatureSupport {
  native,
  viaTelnet,
  unsupported,
}

class RouterCapabilities {
  final FeatureSupport macFiltering;
  final FeatureSupport perDeviceSpeedLimit;
  final FeatureSupport perDeviceTraffic;
  final FeatureSupport lteBandLock;
  final FeatureSupport smsInbox;
  final FeatureSupport guestWifi;
  final FeatureSupport dualBandWifi;
  final FeatureSupport dnsSettings;
  final FeatureSupport portForwarding;
  final FeatureSupport staticDhcp;
  final FeatureSupport parentalSchedule;
  final String notes;

  const RouterCapabilities({
    this.macFiltering = FeatureSupport.native,
    this.perDeviceSpeedLimit = FeatureSupport.unsupported,
    this.perDeviceTraffic = FeatureSupport.unsupported,
    this.lteBandLock = FeatureSupport.viaTelnet,
    this.smsInbox = FeatureSupport.native,
    this.guestWifi = FeatureSupport.native,
    this.dualBandWifi = FeatureSupport.native,
    this.dnsSettings = FeatureSupport.native,
    this.portForwarding = FeatureSupport.native,
    this.staticDhcp = FeatureSupport.native,
    this.parentalSchedule = FeatureSupport.native,
    this.notes = '',
  });

  static const RouterCapabilities fullDemo = RouterCapabilities(
    macFiltering: FeatureSupport.native,
    perDeviceSpeedLimit: FeatureSupport.native,
    perDeviceTraffic: FeatureSupport.native,
    lteBandLock: FeatureSupport.native,
    smsInbox: FeatureSupport.native,
    guestWifi: FeatureSupport.native,
    dualBandWifi: FeatureSupport.native,
    dnsSettings: FeatureSupport.native,
    portForwarding: FeatureSupport.native,
    staticDhcp: FeatureSupport.native,
    parentalSchedule: FeatureSupport.native,
    notes: 'Demo mode simulates full Vodafone D2-220G1 capabilities.',
  );

  RouterCapabilities copyWith({
    FeatureSupport? macFiltering,
    FeatureSupport? perDeviceSpeedLimit,
    FeatureSupport? perDeviceTraffic,
    FeatureSupport? lteBandLock,
    FeatureSupport? smsInbox,
    FeatureSupport? guestWifi,
    FeatureSupport? dualBandWifi,
    FeatureSupport? dnsSettings,
    FeatureSupport? portForwarding,
    FeatureSupport? staticDhcp,
    FeatureSupport? parentalSchedule,
    String? notes,
  }) {
    return RouterCapabilities(
      macFiltering: macFiltering ?? this.macFiltering,
      perDeviceSpeedLimit: perDeviceSpeedLimit ?? this.perDeviceSpeedLimit,
      perDeviceTraffic: perDeviceTraffic ?? this.perDeviceTraffic,
      lteBandLock: lteBandLock ?? this.lteBandLock,
      smsInbox: smsInbox ?? this.smsInbox,
      guestWifi: guestWifi ?? this.guestWifi,
      dualBandWifi: dualBandWifi ?? this.dualBandWifi,
      dnsSettings: dnsSettings ?? this.dnsSettings,
      portForwarding: portForwarding ?? this.portForwarding,
      staticDhcp: staticDhcp ?? this.staticDhcp,
      parentalSchedule: parentalSchedule ?? this.parentalSchedule,
      notes: notes ?? this.notes,
    );
  }
}
