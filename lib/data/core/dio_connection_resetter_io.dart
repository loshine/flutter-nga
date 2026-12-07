import 'package:dio/dio.dart';
import 'package:dio/io.dart';

void resetDioConnectionPool(Dio dio) {
  final adapter = dio.httpClientAdapter;
  if (adapter is IOHttpClientAdapter) {
    adapter.close(force: false);
    dio.httpClientAdapter = IOHttpClientAdapter();
  }
}
