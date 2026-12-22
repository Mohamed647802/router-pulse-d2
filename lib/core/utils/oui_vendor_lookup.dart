class OuiVendorLookup {
  static const Map<String, String> _ouiMap = {
    '00:1A:11': 'Google',
    '3C:5A:B4': 'Google',
    'F0:18:98': 'Apple',
    'A4:83:E7': 'Apple',
    '28:6A:BA': 'Apple',
    'DC:A9:04': 'Apple',
    '8C:85:90': 'Apple',
    'BC:3D:85': 'Samsung',
    'CC:07:AB': 'Samsung',
    '50:C8:E5': 'Samsung',
    '84:25:DB': 'Samsung',
    '24:4B:81': 'Samsung',
    '64:CC:2E': 'Xiaomi',
    'F8:A4:5F': 'Xiaomi',
    '7C:1D:D9': 'Huawei',
    '48:46:FB': 'Huawei',
    'E0:24:7F': 'Huawei',
    'B0:55:08': 'OPPO / Realme',
    'A0:91:69': 'LG Electronics',
    'D8:0D:17': 'TP-Link',
    '50:C7:BF': 'TP-Link',
    '00:1B:63': 'Apple',
    '00:50:56': 'VMware',
    'B8:27:EB': 'Raspberry Pi',
    'DC:A6:32': 'Raspberry Pi',
    '30:5A:3A': 'ASUS',
    '18:31:BF': 'ASUS',
    '4C:CC:6A': 'MSI',
    '98:FA:9B': 'Lenovo',
    'D4:BE:D9': 'Dell',
    '3C:D9:2B': 'HP',
    'FC:F1:52': 'Sony PlayStation',
    '7C:ED:8D': 'Microsoft Xbox',
    '40:F4:07': 'Nintendo',
    'C8:3A:35': 'Tenda',
    '70:4D:7B': 'Greenpacket',
  };

  static String lookupVendor(String mac, {String? hostname}) {
    final clean = mac.trim().toUpperCase().replaceAll('-', ':');
    if (clean.length >= 8) {
      final prefix = clean.substring(0, 8);
      if (_ouiMap.containsKey(prefix)) {
        return _ouiMap[prefix]!;
      }
      // Check locally administered bit (2nd hex char has bit 1 set -> Randomized MAC)
      final secondChar = clean.length >= 2 ? clean[1] : '';
      if (['2', '6', 'A', 'E'].contains(secondChar)) {
        return _guessFromHostname(hostname) ?? 'Private / Randomized MAC';
      }
    }
    return _guessFromHostname(hostname) ?? 'Unknown Device';
  }

  static bool isRandomizedMac(String mac) {
    final clean = mac.trim().toUpperCase().replaceAll('-', ':');
    if (clean.length < 2) return false;
    return ['2', '6', 'A', 'E'].contains(clean[1]);
  }

  static String? _guessFromHostname(String? hostname) {
    if (hostname == null || hostname.trim().isEmpty) return null;
    final h = hostname.toLowerCase();
    if (h.contains('iphone') || h.contains('ipad') || h.contains('macbook')) {
      return 'Apple';
    }
    if (h.contains('galaxy') || h.contains('samsung') || h.startsWith('sm-')) {
      return 'Samsung';
    }
    if (h.contains('redmi') || h.contains('poco') || h.contains('xiaomi') || h.contains('mi-')) {
      return 'Xiaomi';
    }
    if (h.contains('huawei') || h.contains('honor')) return 'Huawei';
    if (h.contains('oppo') || h.contains('realme')) return 'OPPO / Realme';
    if (h.contains('tv') || h.contains('bravia') || h.contains('tizen') || h.contains('webos')) {
      return 'Smart TV';
    }
    if (h.contains('ps4') || h.contains('ps5') || h.contains('playstation')) {
      return 'PlayStation';
    }
    if (h.contains('xbox')) return 'Xbox';
    if (h.contains('desktop') || h.contains('laptop') || h.contains('win')) {
      return 'PC / Laptop';
    }
    return null;
  }

  static String defaultIconKey(String vendor, String? hostname) {
    final combined = '${vendor.toLowerCase()} ${(hostname ?? '').toLowerCase()}';
    if (combined.contains('tv') || combined.contains('lg') || combined.contains('tizen')) {
      return 'tv';
    }
    if (combined.contains('playstation') || combined.contains('xbox') || combined.contains('nintendo')) {
      return 'game';
    }
    if (combined.contains('macbook') || combined.contains('dell') || combined.contains('hp') || combined.contains('lenovo') || combined.contains('pc') || combined.contains('laptop')) {
      return 'laptop';
    }
    if (combined.contains('ipad') || combined.contains('tab')) {
      return 'tablet';
    }
    return 'phone';
  }
}
