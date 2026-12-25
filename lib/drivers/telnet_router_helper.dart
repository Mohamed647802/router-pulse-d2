import 'telnet_router_helper_stub.dart'
    if (dart.library.io) 'telnet_router_helper_io.dart' as impl;

class TelnetCommandResult {
  final bool success;
  final String output;
  final String? error;

  const TelnetCommandResult({
    required this.success,
    required this.output,
    this.error,
  });
}

/// Optional real Telnet bridge for Greenpacket D2 routers that expose port 23.
/// Used for genuine LTE Band Locking (AT commands) and Linux `tc` / `iptables` QoS & byte counters.
abstract class TelnetRouterHelper {
  static Future<bool> isPortReachable(String host, int port) =>
      impl.isPortReachable(host, port);

  static Future<TelnetCommandResult> executeCommand({
    required String host,
    required int port,
    required String username,
    required String password,
    required String command,
  }) =>
      impl.executeCommand(
        host: host,
        port: port,
        username: username,
        password: password,
        command: command,
      );

  /// Builds Linux `tc` (Token Bucket / HTB) command for genuine IP bandwidth throttling.
  static String buildTcSpeedLimitCommand({
    required String ip,
    double? downloadMbps,
    double? uploadMbps,
    String lanInterface = 'br0',
  }) {
    final safeIp = ip.replaceAll(RegExp(r'[^0-9.]'), '');
    final octets = safeIp.split('.');
    final classId = octets.length == 4 ? octets.last : '10';
    if (downloadMbps == null || downloadMbps <= 0) {
      return 'tc filter del dev $lanInterface parent 1: protocol ip prio 1 u32 match ip dst $safeIp/32 2>/dev/null; '
          'tc class del dev $lanInterface classid 1:$classId 2>/dev/null; echo OK';
    }
    final rateKbit = (downloadMbps * 1000).round();
    return 'tc qdisc add dev $lanInterface root handle 1: htb default 999 2>/dev/null; '
        'tc class replace dev $lanInterface parent 1: classid 1:$classId htb rate ${rateKbit}kbit ceil ${rateKbit}kbit; '
        'tc filter replace dev $lanInterface protocol ip parent 1: prio 1 u32 match ip dst $safeIp/32 flowid 1:$classId; '
        'echo OK';
  }

  /// Builds Greenpacket / Quectel / Fibocom AT band-lock command over modem serial TTY.
  static String buildBandLockCommand(List<String> bands) {
    if (bands.isEmpty) {
      return 'echo -e "AT+QCFG=\\"band\\",0,7FFFFFFFFFFFFFFF,0\\r" > /dev/ttyUSB2 && echo OK';
    }
    int mask = 0;
    for (final b in bands) {
      final numPart = int.tryParse(b.replaceAll(RegExp(r'[^0-9]'), ''));
      if (numPart != null && numPart >= 1 && numPart <= 62) {
        mask |= (1 << (numPart - 1));
      }
    }
    final hexMask = mask.toRadixString(16).toUpperCase();
    return 'echo -e "AT+QCFG=\\"band\\",0,$hexMask,0\\r" > /dev/ttyUSB2 && echo OK';
  }

  /// Non-destructive per-IP byte accounting via a dedicated iptables `RP_ACCT` chain.
  /// Rules only use `-j RETURN` so no packets are ever blocked or dropped.
  static String buildPerIpAccountingCommand(List<String> ips) {
    final safeIps = ips
        .map((ip) => ip.replaceAll(RegExp(r'[^0-9.]'), ''))
        .where((ip) => ip.split('.').length == 4)
        .toSet()
        .toList();
    final buf = StringBuffer()
      ..write('iptables -N RP_ACCT 2>/dev/null; ')
      ..write('iptables -C FORWARD -j RP_ACCT 2>/dev/null || iptables -I FORWARD 1 -j RP_ACCT; ');
    for (final ip in safeIps) {
      buf
        ..write('iptables -C RP_ACCT -d $ip -j RETURN 2>/dev/null || iptables -A RP_ACCT -d $ip -j RETURN; ')
        ..write('iptables -C RP_ACCT -s $ip -j RETURN 2>/dev/null || iptables -A RP_ACCT -s $ip -j RETURN; ');
    }
    buf.write('iptables -L RP_ACCT -v -n -x; echo RP_OK');
    return buf.toString();
  }

  /// Parses `iptables -L RP_ACCT -v -n -x` output into exact RX/TX bytes per LAN IP.
  static Map<String, ({int rx, int tx})> parseIptablesAccounting(
    String output,
    Set<String> targetIps,
  ) {
    final rxMap = <String, int>{};
    final txMap = <String, int>{};
    final lineRe = RegExp(
      r'^\s*\d+\s+(\d+)\s+\S+\s+\S+\s+\S+\s+\S+\s+\S+\s+([0-9./]+)\s+([0-9./]+)',
    );
    for (final rawLine in output.split('\n')) {
      final m = lineRe.firstMatch(rawLine);
      if (m == null) continue;
      final bytes = int.tryParse(m.group(1) ?? '') ?? 0;
      final src = (m.group(2) ?? '').split('/').first;
      final dst = (m.group(3) ?? '').split('/').first;
      if (targetIps.contains(dst)) {
        rxMap[dst] = (rxMap[dst] ?? 0) + bytes;
      } else if (targetIps.contains(src)) {
        txMap[src] = (txMap[src] ?? 0) + bytes;
      }
    }
    final result = <String, ({int rx, int tx})>{};
    for (final ip in targetIps) {
      final rx = rxMap[ip] ?? 0;
      final tx = txMap[ip] ?? 0;
      if (rx > 0 || tx > 0) {
        result[ip] = (rx: rx, tx: tx);
      }
    }
    return result;
  }
}
