import 'package:dio/dio.dart';

import 'dio_http_config_stub.dart'
    if (dart.library.io) 'dio_http_config_io.dart' as impl;

void configureLocalRouterDio(Dio dio, {bool allowSelfSignedCert = true}) {
  impl.configureLocalRouterDio(dio, allowSelfSignedCert: allowSelfSignedCert);
}
