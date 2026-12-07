import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter/services.dart' show rootBundle;
import 'package:shared_preferences/shared_preferences.dart';

import '../core/constants.dart';
import 'models.dart';

/// Result of a remote fetch.
class RemoteFetch {
  const RemoteFetch(this.config, {required this.changed});
  final ChannelConfig config;

  /// False if the downloaded list is identical to what the app already had.
  final bool changed;
}

/// Loads the channel list with a three-level fallback:
///
///   remote (GitHub)  →  cached last-good copy  →  copy bundled in the APK
///
/// [loadLocal] never touches the network so the UI can render immediately;
/// [fetchRemote] is called afterwards to pick up updates.
class ChannelRepository {
  ChannelRepository({
    required this._dio,
    required this._prefs,
    Future<String> Function()? loadBundled,
    this.remoteUrl = AppConstants.channelsUrl,
  }) : _loadBundled =
            loadBundled ?? (() => rootBundle.loadString('assets/channels.json'));

  static const _cacheKey = 'channels_cache_v2';

  final Dio _dio;
  final SharedPreferences _prefs;
  final Future<String> Function() _loadBundled;
  final String remoteUrl;

  /// Cached copy if valid, otherwise the bundled one.
  Future<ChannelConfig> loadLocal() async {
    final cached = _prefs.getString(_cacheKey);
    if (cached != null) {
      try {
        return ChannelConfig.fromJson(jsonDecode(cached));
      } catch (_) {
        await _prefs.remove(_cacheKey);
      }
    }
    return ChannelConfig.fromJson(jsonDecode(await _loadBundled()));
  }

  /// Downloads the latest list. Returns null (and keeps the cache) on any
  /// failure, including a malformed document.
  Future<RemoteFetch?> fetchRemote() async {
    try {
      final res = await _dio.get<String>(
        remoteUrl,
        options: Options(
          responseType: ResponseType.plain,
          receiveTimeout: const Duration(seconds: 8),
          // Bypass GitHub's CDN cache as much as it allows.
          headers: {'Cache-Control': 'no-cache'},
        ),
      );
      final body = res.data;
      if (body == null) return null;
      final config = ChannelConfig.fromJson(jsonDecode(body));
      final previous = _prefs.getString(_cacheKey) ?? await _loadBundled();
      await _prefs.setString(_cacheKey, body);
      return RemoteFetch(config, changed: body.trim() != previous.trim());
    } catch (_) {
      return null;
    }
  }
}
