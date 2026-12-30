import 'dart:convert';

import 'package:dio/dio.dart';

import 'models.dart';

/// A stream ready to hand to the player.
class ResolvedStream {
  const ResolvedStream(this.url, this.headers);
  final String url;
  final Map<String, String> headers;

  @override
  String toString() => 'ResolvedStream($url)';
}

class ResolveException implements Exception {
  ResolveException(this.message);
  final String message;
  @override
  String toString() => 'ResolveException: $message';
}

/// Signature of a token provider: takes the discovered URL and returns the
/// URL that can actually be played.
typedef AuthProvider = Future<String> Function(Dio dio, String url);

/// A stream URL captured from a web page, with the headers the page's own
/// player sent (Referer, Origin, User-Agent) so the app can do the same.
class SniffedStream {
  const SniffedStream(this.url, this.headers);
  final String url;
  final Map<String, String> headers;
}

/// Loads a page in a hidden browser and captures the playlist request.
abstract interface class Sniffer {
  Future<SniffedStream> sniff(SniffSpec spec);
}

/// Thrown when a source needs a [Sniffer] and none is available on this
/// platform (desktop, CI).
class SniffUnavailableException extends ResolveException {
  SniffUnavailableException() : super('sniffing needs an Android WebView');
}

/// Turns a [StreamSource] from the config into a playable URL.
///
/// Discovery steps, cheapest first; the first that yields a URL wins:
/// 1. `scrape` — download the page and extract the URL with a regex.
/// 2. `sniff` — load the page in a hidden WebView and capture the request.
/// 3. `url` — the static URL (also the fallback when discovery fails).
/// Then, if the source has an `auth` provider, it signs the URL.
class StreamResolver {
  StreamResolver(
    this._dio, {
    this.sniffer,
    Map<String, AuthProvider>? authProviders,
    this.discoveryOnly = false,
  }) : _auth = authProviders ?? defaultAuthProviders;

  final Dio _dio;
  final Map<String, AuthProvider> _auth;
  final Sniffer? sniffer;

  /// Testing aid: never fall back to a source's static URL, so the
  /// scrape/sniff paths are exercised (`--dart-define=TVSRAEL_DISCOVERY_ONLY=true`).
  final bool discoveryOnly;

  static const defaultAuthProviders = <String, AuthProvider>{
    'mako': makoAuth,
  };

  Future<ResolvedStream> resolve(StreamSource source) async {
    String? url;
    var headers = source.headers;
    Object? discoveryError;

    if (source.scrape != null) {
      try {
        url = await _scrape(source.scrape!);
      } catch (e) {
        discoveryError = e;
      }
    }
    if (url == null && source.sniff != null) {
      try {
        final s = sniffer;
        if (s == null) throw SniffUnavailableException();
        final sniffed = await s.sniff(source.sniff!);
        url = sniffed.url;
        // The config's headers win over what the page sent.
        headers = {...sniffed.headers, ...source.headers};
      } catch (e) {
        discoveryError = e;
      }
    }
    if (url == null && !(discoveryOnly && source.isDiscovered)) {
      url = source.url;
    }
    if (url == null) {
      if (discoveryError != null) throw discoveryError;
      throw ResolveException('source has no URL');
    }

    final auth = source.auth;
    if (auth != null) {
      final provider = _auth[auth];
      if (provider == null) throw ResolveException('unknown auth "$auth"');
      url = await provider(_dio, url);
    }
    return ResolvedStream(url, headers);
  }

  Future<String> _scrape(ScrapeSpec spec) async {
    final res = await _dio.get<String>(
      spec.page,
      options: Options(responseType: ResponseType.plain),
    );
    final body = res.data ?? '';
    final match = RegExp(spec.pattern).firstMatch(body);
    if (match == null) throw ResolveException('pattern not found on page');
    final raw = match.groupCount >= 1 ? match.group(1)! : match.group(0)!;
    return unescapeUrl(raw);
  }
}

/// Undoes HTML / JS escaping commonly found in URLs embedded in pages.
String unescapeUrl(String s) => s
    .replaceAll('&amp;', '&')
    .replaceAllMapped(RegExp(r'\\u([0-9a-fA-F]{4})'),
        (m) => String.fromCharCode(int.parse(m.group(1)!, radix: 16)))
    .replaceAll(r'\/', '/')
    .trim();

/// Keshet 12 (mako): stream URLs are protected by an Akamai token which
/// mako's public entitlement service hands out to anyone (it's what their
/// own web player does). The token is tied to the stream's directory path.
Future<String> makoAuth(Dio dio, String url) async {
  final uri = Uri.parse(url);
  final segments = uri.pathSegments;
  final dir = '/${segments.take(segments.length - 1).join('/')}/';
  final res = await dio.get<String>(
    'https://mass.mako.co.il/ClicksStatistics/entitlementsServicesV2.jsp',
    queryParameters: {'et': 'gt', 'lp': dir, 'rv': 'AKAMAI'},
    options: Options(
      responseType: ResponseType.plain,
      headers: {'Referer': 'https://www.mako.co.il/'},
    ),
  );
  final ticket = parseMakoTicket(res.data ?? '');
  return url.contains('?') ? '$url&$ticket' : '$url?$ticket';
}

/// Extracts the Akamai ticket from an entitlement response.
String parseMakoTicket(String body) {
  final json = jsonDecode(body);
  if (json is Map && json['tickets'] is List) {
    for (final t in json['tickets'] as List) {
      if (t is Map && t['ticket'] is String && (t['ticket'] as String).isNotEmpty) {
        return t['ticket'] as String;
      }
    }
  }
  throw ResolveException('no ticket in mako response');
}
