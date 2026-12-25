import '../models/router_profile.dart';
import 'demo_router_driver.dart';
import 'greenpacket_d2_driver.dart';
import 'router_driver.dart';

class RouterDriverRegistry {
  static RouterDriver create({
    required RouterProfile profile,
    Map<String, String>? endpointOverrides,
    List<Map<String, dynamic>>? learnedMacSchemas,
  }) {
    switch (profile.driverType) {
      case RouterDriverType.demo:
        return DemoRouterDriver(profile: profile);
      case RouterDriverType.greenpacketD2:
        return GreenpacketD2Driver(
          profile: profile,
          endpointOverrides: endpointOverrides,
          learnedMacSchemas: learnedMacSchemas,
        );
    }
  }
}
