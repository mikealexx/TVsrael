import 'dart:async';

import 'package:flutter_inappwebview_platform_interface/flutter_inappwebview_platform_interface.dart';

import 'models.dart';
import 'stream_resolver.dart';

/// Android implementation of [Sniffer]: loads the broadcaster's live page in
/// a hidden WebView — a real browser, so it runs the site's JavaScript and
/// passes simple bot checks — and captures the first network request whose
/// URL matches [SniffSpec.match]. This is the automated version of opening
/// DevTools → Network and filtering by `m3u8`.
class WebViewSniffer implements Sniffer {
  static const defaultTimeout = Duration(seconds: 20);

  /// Request headers worth replaying from the player's request.
  static const _forwarded = {'referer', 'origin', 'user-agent'};

  @override
  Future<SniffedStream> sniff(SniffSpec spec) async {
    final pattern = RegExp(spec.match);
    final found = Completer<SniffedStream>();

    final view = PlatformHeadlessInAppWebView(
        PlatformHeadlessInAppWebViewCreationParams(
      initialUrlRequest: URLRequest(url: WebUri(spec.page)),
      initialSettings: InAppWebViewSettings(
        javaScriptEnabled: true,
        useShouldInterceptRequest: true,
        // Let the site's player start on its own.
        mediaPlaybackRequiresUserGesture: false,
        // We only need the player's requests; skip images to load faster.
        blockNetworkImage: true,
      ),
      shouldInterceptRequest: (controller, request) async {
        final url = request.url.toString();
        if (!found.isCompleted && pattern.hasMatch(url)) {
          found.complete(SniffedStream(url, _headersFor(spec, request)));
        }
        return null; // never modify the page's traffic
      },
    ));

    try {
      await view.run();
      return await found.future.timeout(
        spec.timeout ?? defaultTimeout,
        onTimeout: () =>
            throw ResolveException('no request matched on ${spec.page}'),
      );
    } finally {
      await view.dispose();
    }
  }

  static Map<String, String> _headersFor(
      SniffSpec spec, WebResourceRequest request) {
    final headers = <String, String>{};
    request.headers?.forEach((k, v) {
      if (_forwarded.contains(k.toLowerCase())) headers[k] = v;
    });
    bool has(String name) =>
        headers.keys.any((k) => k.toLowerCase() == name);
    // Players usually request playlists via XHR from the page itself.
    final page = Uri.parse(spec.page);
    if (!has('referer')) headers['Referer'] = '${page.origin}/';
    if (!has('origin')) headers['Origin'] = page.origin;
    return headers;
  }
}
