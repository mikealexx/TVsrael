import 'dart:typed_data';

import 'package:dio/dio.dart';

/// A Dio adapter that answers from a map of URL prefix → handler, and
/// records every request it received.
class FakeHttp implements HttpClientAdapter {
  FakeHttp(this.routes);

  final Map<String, (int, String) Function(RequestOptions)> routes;
  final requests = <Uri>[];

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    requests.add(options.uri);
    final url = options.uri.toString();
    for (final entry in routes.entries) {
      if (url.startsWith(entry.key)) {
        final (status, body) = entry.value(options);
        return ResponseBody.fromString(body, status, headers: {
          Headers.contentTypeHeader: ['text/plain; charset=utf-8'],
        });
      }
    }
    return ResponseBody.fromString('not found', 404);
  }

  @override
  void close({bool force = false}) {}
}

Dio fakeDio(Map<String, (int, String) Function(RequestOptions)> routes) =>
    Dio()..httpClientAdapter = FakeHttp(routes);

const sampleConfig = '''
{
  "schema": 2,
  "minAppVersion": "3.0.0",
  "channels": [
    {"id": "a", "number": 1, "name": {"he": "א", "en": "A"},
     "sources": [{"url": "https://a/1.m3u8"}, {"url": "https://a/2.m3u8"}]},
    {"id": "b", "number": 2, "name": {"he": "ב", "en": "B"},
     "sources": [{"url": "https://b/1.m3u8"}]},
    {"id": "c", "number": 3, "name": {"he": "ג", "en": "C"},
     "sources": [{"url": "https://c/1.m3u8"}]}
  ]
}
''';
