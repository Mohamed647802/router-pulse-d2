import 'telnet_router_helper.dart';

Future<bool> isPortReachable(String host, int port) async => false;

Future<TelnetCommandResult> executeCommand({
  required String host,
  required int port,
  required String username,
  required String password,
  required String command,
}) async {
  return const TelnetCommandResult(
    success: false,
    output: '',
    error: 'Telnet raw sockets are only available on Android/iOS/Desktop builds.',
  );
}
