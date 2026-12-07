/// Data models for the remote channel configuration (schema v2).
///
/// The JSON format is documented in the README. Parsing is lenient on
/// purpose: unknown fields are ignored and malformed channels/sources are
/// skipped rather than failing the whole config, so a single typo in the
/// remote file can't take the app down.
library;

class ConfigFormatException implements Exception {
  ConfigFormatException(this.message);
  final String message;
  @override
  String toString() => 'ConfigFormatException: $message';
}

/// Instructions for discovering the current stream URL from a web page.
class ScrapeSpec {
  const ScrapeSpec({required this.page, required this.pattern});

  /// Page to download (usually the broadcaster's own live page).
  final String page;

  /// Regular expression applied to the page body. If it has a capture group,
  /// group 1 is the URL; otherwise the whole match is used.
  final String pattern;

  static ScrapeSpec? fromJson(Object? json) {
    if (json is! Map) return null;
    final page = json['page'];
    final pattern = json['pattern'];
    if (page is! String || pattern is! String) return null;
    return ScrapeSpec(page: page, pattern: pattern);
  }
}

/// Instructions for discovering the stream URL by loading a web page in a
/// hidden WebView and capturing the playlist request its player makes.
/// Used for sites that build the URL in JavaScript or block plain requests.
class SniffSpec {
  const SniffSpec({required this.page, required this.match, this.timeout});

  final String page;

  /// Regex a captured request URL must match (also used to skip ads).
  final String match;

  final Duration? timeout;

  static SniffSpec? fromJson(Object? json) {
    if (json is! Map) return null;
    final page = json['page'];
    final match = json['match'] ?? r'\.m3u8';
    final timeout = json['timeoutSeconds'];
    if (page is! String || match is! String) return null;
    return SniffSpec(
      page: page,
      match: match,
      timeout: timeout is int ? Duration(seconds: timeout) : null,
    );
  }
}

/// One way of playing a channel. A channel has an ordered list of these;
/// the player falls back to the next one when a source fails.
class StreamSource {
  const StreamSource({
    this.url,
    this.scrape,
    this.sniff,
    this.auth,
    this.headers = const {},
  });

  /// Static stream URL. When [scrape] is set this acts as the fallback used
  /// if scraping fails.
  final String? url;

  /// Optional: discover the URL at play time from a web page.
  final ScrapeSpec? scrape;

  /// Optional: discover the URL with a hidden WebView (Android only).
  final SniffSpec? sniff;

  /// True if the URL is discovered at play time rather than fixed.
  bool get isDiscovered => scrape != null || sniff != null;

  /// True if resolving again may give a different, working URL.
  bool get isDynamic => isDiscovered || auth != null;

  /// Identifies the source definition; changes when the config changes it.
  String get signature => [
        url,
        scrape?.page,
        scrape?.pattern,
        sniff?.page,
        sniff?.match,
        auth,
        ...headers.entries.map((e) => '${e.key}=${e.value}'),
      ].join('|');

  /// Optional token provider applied to the final URL (e.g. `mako`).
  final String? auth;

  /// HTTP headers sent with every playlist/segment request.
  final Map<String, String> headers;

  static StreamSource? fromJson(Object? json) {
    if (json is! Map) return null;
    final url = json['url'];
    final scrape = ScrapeSpec.fromJson(json['scrape']);
    final sniff = SniffSpec.fromJson(json['sniff']);
    if (url is! String? || (url == null && scrape == null && sniff == null)) {
      return null;
    }
    final auth = json['auth'];
    final rawHeaders = json['headers'];
    final headers = <String, String>{};
    if (rawHeaders is Map) {
      rawHeaders.forEach((k, v) {
        if (k is String && v is String) headers[k] = v;
      });
    }
    return StreamSource(
      url: url,
      scrape: scrape,
      sniff: sniff,
      auth: auth is String ? auth : null,
      headers: Map.unmodifiable(headers),
    );
  }
}

class Channel {
  const Channel({
    required this.id,
    required this.names,
    required this.sources,
    this.number,
    this.logo,
    this.category,
  });

  final String id;

  /// Localized names keyed by language code (`he`, `en`).
  final Map<String, String> names;
  final List<StreamSource> sources;
  final int? number;

  /// Either a path relative to `assets/` (e.g. `logos/kan11.png`, bundled in
  /// the app and mirrored on GitHub) or an absolute http(s) URL.
  final String? logo;
  final String? category;

  /// Identifies this channel's stream setup; changes when sources change.
  String get sourcesSignature => sources.map((s) => s.signature).join('||');

  String nameFor(String languageCode) =>
      names[languageCode] ?? names['he'] ?? names['en'] ?? id;

  static Channel? fromJson(Object? json) {
    if (json is! Map) return null;
    final id = json['id'];
    if (id is! String || id.isEmpty) return null;

    final names = <String, String>{};
    final rawName = json['name'];
    if (rawName is String) {
      names['he'] = rawName;
    } else if (rawName is Map) {
      rawName.forEach((k, v) {
        if (k is String && v is String) names[k] = v;
      });
    }

    final rawSources = json['sources'];
    final sources = <StreamSource>[
      if (rawSources is List)
        for (final s in rawSources) ?StreamSource.fromJson(s),
    ];
    if (sources.isEmpty) return null;

    final number = json['number'];
    final logo = json['logo'];
    final category = json['category'];
    return Channel(
      id: id,
      names: Map.unmodifiable(names),
      sources: List.unmodifiable(sources),
      number: number is int ? number : null,
      logo: logo is String ? logo : null,
      category: category is String ? category : null,
    );
  }
}

class ChannelConfig {
  const ChannelConfig({
    required this.channels,
    this.minAppVersion,
    this.updated,
    this.reportUrl,
  });

  final List<Channel> channels;
  final String? minAppVersion;
  final String? updated;

  /// Endpoint of the report relay (see `report-relay/`). Lives in the
  /// remote list so it can be set or moved without an app release.
  final String? reportUrl;

  static const supportedSchema = 2;

  /// Throws [ConfigFormatException] if the document is unusable.
  factory ChannelConfig.fromJson(Object? json) {
    if (json is! Map) throw ConfigFormatException('root is not an object');
    final schema = json['schema'];
    if (schema is! int || schema > supportedSchema) {
      throw ConfigFormatException('unsupported schema: $schema');
    }
    final raw = json['channels'];
    if (raw is! List) throw ConfigFormatException('missing channels');

    final seen = <String>{};
    final channels = <Channel>[];
    for (final c in raw) {
      final channel = Channel.fromJson(c);
      if (channel != null && seen.add(channel.id)) channels.add(channel);
    }
    if (channels.isEmpty) throw ConfigFormatException('no valid channels');

    final minApp = json['minAppVersion'];
    final updated = json['updated'];
    final report = json['reportUrl'];
    return ChannelConfig(
      channels: List.unmodifiable(channels),
      minAppVersion: minApp is String ? minApp : null,
      updated: updated is String ? updated : null,
      reportUrl: report is String && report.startsWith('https://')
          ? report
          : null,
    );
  }
}

/// Compares dotted version strings numerically (`3.10.0` > `3.9.1`).
/// Non-numeric suffixes (`-beta`) are ignored.
int compareVersions(String a, String b) {
  List<int> parts(String v) => v
      .split(RegExp(r'[-+ ]')).first
      .split('.')
      .map((p) => int.tryParse(p) ?? 0)
      .toList();
  final pa = parts(a), pb = parts(b);
  for (var i = 0; i < 3; i++) {
    final x = i < pa.length ? pa[i] : 0;
    final y = i < pb.length ? pb[i] : 0;
    if (x != y) return x.compareTo(y);
  }
  return 0;
}
