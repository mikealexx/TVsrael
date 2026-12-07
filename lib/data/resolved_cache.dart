import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import 'models.dart';
import 'stream_resolver.dart';

/// Remembers the last stream URL that actually played for a discovered
/// (scrape/sniff) source, so the next tune-in can skip discovery — which for
/// a WebView sniff takes several seconds.
///
/// Entries expire after [ttl], are tied to the source definition (editing
/// the source in the config invalidates them), and are dropped as soon as
/// they fail to play. Token-signed sources (`auth`) are never cached since
/// their URLs expire.
class ResolvedUrlCache {
  ResolvedUrlCache(
    this._prefs, {
    this.ttl = const Duration(hours: 6),
    DateTime Function()? clock,
  }) : _clock = clock ?? DateTime.now;

  final SharedPreferences _prefs;
  final Duration ttl;
  final DateTime Function() _clock;

  static bool isCacheable(StreamSource s) => s.isDiscovered && s.auth == null;

  String _key(String channelId, StreamSource s) =>
      'resolved:$channelId:${_fnv1a(s.signature)}';

  ResolvedStream? get(String channelId, StreamSource source) {
    if (!isCacheable(source)) return null;
    final key = _key(channelId, source);
    final raw = _prefs.getString(key);
    if (raw == null) return null;
    try {
      final j = jsonDecode(raw) as Map<String, dynamic>;
      final saved = DateTime.fromMillisecondsSinceEpoch(j['at'] as int);
      if (_clock().difference(saved) > ttl) {
        _prefs.remove(key);
        return null;
      }
      return ResolvedStream(
        j['url'] as String,
        Map<String, String>.from(j['headers'] as Map),
      );
    } catch (_) {
      _prefs.remove(key);
      return null;
    }
  }

  Future<void> put(String channelId, StreamSource source, ResolvedStream s) {
    if (!isCacheable(source)) return Future.value();
    return _prefs.setString(
      _key(channelId, source),
      jsonEncode({
        'url': s.url,
        'headers': s.headers,
        'at': _clock().millisecondsSinceEpoch,
      }),
    );
  }

  Future<void> remove(String channelId, StreamSource source) =>
      _prefs.remove(_key(channelId, source));
}

/// Stable 32-bit FNV-1a hash (String.hashCode isn't stable across runs).
String _fnv1a(String s) {
  var h = 0x811c9dc5;
  for (final c in utf8.encode(s)) {
    h ^= c;
    h = (h * 0x01000193) & 0xffffffff;
  }
  return h.toRadixString(16);
}
