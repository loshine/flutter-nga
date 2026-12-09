import 'package:dio/dio.dart';

import 'dio_connection_resetter_stub.dart'
    if (dart.library.io) 'dio_connection_resetter_io.dart'
    as impl;

/// 关闭并重建 [Dio] 默认的底层 HTTP 连接池（仅在 IO 平台且使用默认
/// `IOHttpClientAdapter` 时生效，不影响 Web 或测试中注入的自定义 Adapter）。
void resetDioConnectionPool(Dio dio) => impl.resetDioConnectionPool(dio);
