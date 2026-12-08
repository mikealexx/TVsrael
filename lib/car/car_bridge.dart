import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../core/constants.dart';
import '../core/http.dart';
import '../data/channel_repository.dart';
import '../data/models.dart';
import '../data/preferences.dart';
import '../data/resolved_cache.dart';
import '../data/stream_resolver.dart';
import '../data/webview_sniffer.dart';
import '../l10n/strings.dart';

/// Channel name shared with the native Android Auto screen
/// (`android/app/src/main/kotlin/.../car/`).
const carChannel = MethodChannel('tvsrael/car');

/// Entry point of the background Flutter engine started by the Android Auto
/// screen. The car UI and video player are native (the Car App Library
/// can't host Flutter widgets); this side reuses the app's channel list,
/// stream resolution and URL cache so fixes in channels.json reach the car.
Future<void> runCarBridge() async {
  WidgetsFlutterBinding.ensureInitialized();
  final prefs = await SharedPreferences.getInstance();
  final dio = createDio();
  final bridge = CarBridge(
    repository: ChannelRepository(dio: dio, prefs: prefs),
    resolver: StreamResolver(dio, sniffer: WebViewSniffer()),
    cache: ResolvedUrlCache(prefs),
    preferences: UserPreferences(prefs),
  );
  carChannel.setMethodCallHandler(bridge.handle);
  await carChannel.invokeMethod<void>('ready');
}

class CarBridge {
  CarBridge({
    required this._repository,
    required this._resolver,
    required this._cache,
    required this._preferences,
    this.remoteTimeout = const Duration(seconds: 4),
  });

  final ChannelRepository _repository;
  final StreamResolver _resolver;
  final ResolvedUrlCache _cache;
  final UserPreferences _preferences;
  final Duration remoteTimeout;

  ChannelConfig? _config;

  Future<Object?> handle(MethodCall call) async {
    final args = (call.arguments as Map?) ?? const {};
    switch (call.method) {
      case 'init':
        return init();
      case 'resolve':
        return resolve(args['id'] as String, args['index'] as int);
      case 'failed':
        await failed(args['id'] as String, args['index'] as int);
      case 'played':
        await _preferences.setLastChannelId(args['id'] as String);
      default:
        throw MissingPluginException(call.method);
    }
    return null;
  }

  /// Channel list, UI strings and the last watched channel. Waits briefly
  /// for the remote list so a car session gets current fixes.
  Future<Map<String, Object?>> init() async {
    _config = await _repository.loadLocal();
    try {
      final remote = await _repository.fetchRemote().timeout(remoteTimeout);
      if (remote != null) _config = remote.config;
    } on TimeoutException {
      // Keep the local copy; the next session will have the update.
    }
    final lang = _preferences.language ?? 'he';
    final s = S.forCode(lang);
    return {
      'lang': lang,
      'lastChannelId': _preferences.lastChannelId,
      'userAgent': AppConstants.userAgent,
      'labels': {
        'channels': s.carChannels,
        'loading': s.carLoading,
        'parkedOnly': s.carParkedOnly,
        'noSpeed': s.carNoSpeed,
        'unavailable': s.playbackError,
        'previous': s.previousChannel,
        'next': s.nextChannel,
        'playPause': s.playPause,
      },
      'channels': [
        for (final c in _config!.channels)
          {
            'id': c.id,
            'name': c.nameFor(lang),
            'number': c.number,
            'sources': c.sources.length,
            // Bundled asset path (assets/...) or null for remote-only logos.
            'logo': c.logo == null || c.logo!.startsWith('http')
                ? null
                : 'assets/${c.logo}',
          },
      ],
    };
  }

  /// Stream URL + headers for source [index] of channel [id], using the
  /// last-good cached URL when there is one. Errors are reported to the
  /// native side as a failed source so it moves on to the next one.
  Future<Map<String, Object?>> resolve(String id, int index) async {
    final channel = _channel(id);
    if (index >= channel.sources.length) {
      throw PlatformException(code: 'exhausted', message: 'no more sources');
    }
    final source = channel.sources[index];
    var stream = _cache.get(channel.id, source);
    if (stream == null) {
      try {
        stream = await _resolver.resolve(source);
      } on ResolveException catch (e) {
        throw PlatformException(code: 'resolve', message: e.message);
      }
      if (ResolvedUrlCache.isCacheable(source)) {
        await _cache.put(channel.id, source, stream);
      }
    }
    return {
      'url': stream.url,
      'headers': stream.headers,
      'count': channel.sources.length,
    };
  }

  /// The player couldn't play what [resolve] returned: forget the cached
  /// URL so the next attempt discovers a fresh one.
  Future<void> failed(String id, int index) async {
    final channel = _channel(id);
    if (index < channel.sources.length) {
      await _cache.remove(channel.id, channel.sources[index]);
    }
  }

  Channel _channel(String id) {
    final config = _config;
    if (config == null) {
      throw PlatformException(code: 'not-ready', message: 'call init first');
    }
    for (final c in config.channels) {
      if (c.id == id) return c;
    }
    throw PlatformException(code: 'unknown', message: 'unknown channel $id');
  }
}
