import 'package:dio/dio.dart';

import 'constants.dart';

Dio createDio() => Dio(
      BaseOptions(
        connectTimeout: const Duration(seconds: 6),
        receiveTimeout: const Duration(seconds: 10),
        headers: {'User-Agent': AppConstants.userAgent},
      ),
    );
