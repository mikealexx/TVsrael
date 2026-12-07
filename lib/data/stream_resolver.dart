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

/// Turns a [StreamSource] from the config into a playable URL.
///
/// Steps:
/// 1. If the source has a `scrape` spec, download the page and extract the
///    current URL with the regex. On failure fall back to the static `url`.
/// 2. If the source has an `auth` provider, let it sign the URL.
class StreamResolver {
  StreamResolver(this._dio, {Map<String, AuthProvider>? authProviders})
      : _auth = authProviders ?? defaultAuthProviders;

  final Dio _dio;
  final Map<String, AuthProvider> _auth;

  static const defaultAuthProviders = <String, AuthProvider>{
    'mako': makoAuth,
  };

  Future<ResolvedStream> resolve(StreamSource source) async {
    var url = source.url;
    if (source.scrape != null) {
      try {
        url = await _scrape(source.scrape!);
      } catch (_) {
        if (url == null) rethrow;
        // Fall through to the static URL.
      }
    }
    if (url == null) throw ResolveException('source has no URL');

    final auth = source.auth;
    if (auth != null) {
      final provider = _auth[auth];
      if (provider == null) throw ResolveException('unknown auth "$auth"');
      url = await provider(_dio, url);
    }
    return ResolvedStream(url, source.headers);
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
    .replaceAll(r'&', '&')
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
