import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'telnet_router_helper.dart';

Future<bool> isPortReachable(String host, int port) async {
  try {
    final socket = await Socket.connect(
      host,
      port,
      timeout: const Duration(seconds: 2),
    );
    await socket.close();
    return true;
  } catch (_) {
    return false;
  }
}

Future<TelnetCommandResult> executeCommand({
  required String host,
  required int port,
  required String username,
  required String password,
  required String command,
}) async {
  Socket? socket;
  try {
    socket = await Socket.connect(
      host,
      port,
      timeout: const Duration(seconds: 4),
    );
    final buffer = StringBuffer();
    final sub = socket.listen((data) {
      buffer.write(utf8.decode(data, allowMalformed: true));
    });

    await Future<void>.delayed(const Duration(milliseconds: 350));
    socket.write('$username\r\n');
    await Future<void>.delayed(const Duration(milliseconds: 350));
    socket.write('$password\r\n');
    await Future<void>.delayed(const Duration(milliseconds: 450));
    socket.write('$command\r\n');
    await Future<void>.delayed(const Duration(milliseconds: 700));
    socket.write('exit\r\n');
    await Future<void>.delayed(const Duration(milliseconds: 200));

    await sub.cancel();
    await socket.close();
    final out = buffer.toString();
    final lower = out.toLowerCase();
    final failedAuth = lower.contains('login incorrect') ||
        lower.contains('authentication failure') ||
        lower.contains('access denied') ||
        lower.contains('permission denied');
    final ok = !failedAuth &&
        (out.contains('OK') ||
            out.contains('RP_OK') ||
            out.contains('#') ||
            out.contains(r'$') ||
            out.contains('>'));
    return TelnetCommandResult(success: ok, output: out);
  } catch (e) {
    try {
      await socket?.close();
    } catch (_) {}
    return TelnetCommandResult(
      success: false,
      output: '',
      error: e.toString(),
    );
  }
}
