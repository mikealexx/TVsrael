import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:video_player/video_player.dart';

import '../../data/models.dart';
import '../../data/resolved_cache.dart';
import '../../data/stream_resolver.dart';

enum PlaybackPhase { loading, playing, paused, error }

typedef VideoControllerFactory = VideoPlayerController Function(
    ResolvedStream stream);

/// Downloads the latest channel list; returns null if that failed.
typedef ChannelRefresher = Future<List<Channel>?> Function();

VideoPlayerController _defaultFactory(ResolvedStream s) =>
    VideoPlayerController.networkUrl(
      Uri.parse(s.url),
      formatHint: VideoFormat.hls,
      httpHeaders: s.headers,
    );

enum _Open { ok, failed, stale }

/// Owns the video player for the player screen.
///
/// For each channel it walks the sources in order. Per source:
///   1. the cached URL that last played (discovered sources only),
///   2. a fresh resolve (scrape / sniff / static URL, then auth).
/// When every source fails it downloads the channel list once and, if this
/// channel's sources changed, starts over with the new ones before giving up.
///
/// While playing, an error or a stall longer than [stallTimeout] fails over:
/// dynamic sources (discovered or token-signed) are re-resolved once first —
/// a fresh token/URL usually fixes them — then the next source is tried.
///
/// Also handles channel zapping with wrap-around and suspend/resume (live
/// streams are reopened on resume so expired tokens are refreshed).
class PlaybackController extends ChangeNotifier {
  PlaybackController({
    required List<Channel> channels,
    required int initialIndex,
    required this.resolver,
    this.cache,
    this.refreshChannels,
    VideoControllerFactory? createVideo,
    this.openTimeout = const Duration(seconds: 20),
    this.resolveTimeout = const Duration(seconds: 40),
    this.stallTimeout = const Duration(seconds: 15),
    this.healthyAfter = const Duration(minutes: 10),
    DateTime Function()? clock,
    this.skipStaticSources = false,
  })  : assert(channels.isNotEmpty),
        _channels = List.of(channels),
        _channelIndex = initialIndex.clamp(0, channels.length - 1),
        _createVideo = createVideo ?? _defaultFactory,
        _clock = clock ?? DateTime.now;

  final List<Channel> _channels;
  final StreamResolver resolver;
  final ResolvedUrlCache? cache;
  final ChannelRefresher? refreshChannels;
  final VideoControllerFactory _createVideo;
  final DateTime Function() _clock;
  final Duration openTimeout;

  /// Discovery can be slow (a WebView sniff loads a whole page).
  final Duration resolveTimeout;
  final Duration stallTimeout;

  /// After playing this long, a source counts as healthy again and may be
  /// re-resolved once more on its next failure.
  final Duration healthyAfter;

  /// Testing aid: only use discovered (scrape/sniff) sources.
  final bool skipStaticSources;

  int _channelIndex;
  int _sourceIndex = 0;
  VideoPlayerController? _video;
  PlaybackPhase _phase = PlaybackPhase.loading;
  Object? _lastError;
  Timer? _stallTimer;
  DateTime? _playingSince;
  bool _refreshTried = false;
  bool _sameSourceRetried = false;

  /// Incremented whenever a new attempt starts; async work belonging to an
  /// older attempt checks it and bails out.
  int _generation = 0;
  bool _disposed = false;

  List<Channel> get channels => List.unmodifiable(_channels);
  int get channelIndex => _channelIndex;
  Channel get channel => _channels[_channelIndex];
  int get sourceIndex => _sourceIndex;
  VideoPlayerController? get video => _video;
  PlaybackPhase get phase => _phase;
  Object? get lastError => _lastError;
  bool get isBuffering =>
      _phase == PlaybackPhase.loading ||
      (_phase == PlaybackPhase.playing && (_video?.value.isBuffering ?? false));

  /// Starts playing channel [index] (defaults to the current one) from its
  /// first source.
  Future<void> play([int? index]) {
    if (index != null) _channelIndex = index % _channels.length;
    final gen = ++_generation;
    _phase = PlaybackPhase.loading;
    _lastError = null;
    _refreshTried = false;
    _sameSourceRetried = false;
    _cancelStall();
    _notify();
    return _trySources(gen, 0);
  }

  Future<void> next() => play(_channelIndex + 1);
  Future<void> previous() => play(_channelIndex - 1 + _channels.length);
  Future<void> retry() => play();

  void togglePause() {
    final v = _video;
    switch (_phase) {
      case PlaybackPhase.playing when v != null:
        v.pause();
        _phase = PlaybackPhase.paused;
        _cancelStall();
      case PlaybackPhase.paused when v != null:
        v.play();
        _phase = PlaybackPhase.playing;
      case PlaybackPhase.error:
        retry();
        return;
      default:
        return;
    }
    _notify();
  }

  /// App went to the background: release the player entirely.
  Future<void> suspend() async {
    ++_generation;
    _cancelStall();
    await _releaseVideo();
    _phase = PlaybackPhase.loading;
    _notify();
  }

  Future<void> _trySources(int gen, int from) async {
    final ch = channel;
    final sources = ch.sources;
    for (var i = from; i < sources.length; i++) {
      if (gen != _generation) return;
      final source = sources[i];
      if (skipStaticSources && !source.isDiscovered) continue;
      _sourceIndex = i;

      final cached = cache?.get(ch.id, source);
      if (cached != null) {
        final r = await _open(gen, cached, i);
        if (r != _Open.failed) return;
        await cache?.remove(ch.id, source);
      }

      final ResolvedStream stream;
      try {
        stream = await resolver.resolve(source).timeout(resolveTimeout);
      } catch (e) {
        _logFailure(gen, i, e);
        continue;
      }
      if (gen != _generation) return;
      final r = await _open(gen, stream, i);
      if (r == _Open.stale) return;
      if (r == _Open.ok) {
        await cache?.put(ch.id, source, stream);
        return;
      }
    }
    if (gen != _generation) return;

    // Every source failed. The list on GitHub may already have a fix.
    if (await _tryRefreshedChannel(gen)) return;
    if (gen != _generation) return;

    await _releaseVideo();
    _phase = PlaybackPhase.error;
    _notify();
  }

  /// Downloads the channel list once per attempt; if this channel's sources
  /// changed, swaps them in and starts over. Returns true if it did.
  Future<bool> _tryRefreshedChannel(int gen) async {
    final refresh = refreshChannels;
    if (refresh == null || _refreshTried) return false;
    _refreshTried = true;
    List<Channel>? fresh;
    try {
      fresh = await refresh();
    } catch (_) {
      return false;
    }
    if (gen != _generation || fresh == null) return false;
    final current = channel;
    final updated = fresh.where((c) => c.id == current.id).firstOrNull;
    if (updated == null ||
        updated.sourcesSignature == current.sourcesSignature) {
      return false;
    }
    debugPrint('[$gen] ${current.id}: sources updated remotely, retrying');
    _channels[_channelIndex] = updated;
    await _trySources(gen, 0);
    return true;
  }

  Future<_Open> _open(int gen, ResolvedStream stream, int index) async {
    try {
      await _releaseVideo();
      final v = _createVideo(stream);
      _video = v;
      await v.initialize().timeout(openTimeout);
      if (gen != _generation) return _Open.stale; // a newer attempt took over
      v.addListener(_onVideoValue);
      await v.play();
      _phase = PlaybackPhase.playing;
      _playingSince = _clock();
      _notify();
      return _Open.ok;
    } catch (e) {
      if (gen != _generation) return _Open.stale;
      _logFailure(gen, index, e);
      return _Open.failed;
    }
  }

  void _logFailure(int gen, int index, Object e) {
    _lastError = e;
    debugPrint('[$gen] ${channel.id} source $index failed: $e');
  }

  void _onVideoValue() {
    final value = _video?.value;
    if (value == null) return;
    if (value.hasError) {
      _lastError = value.errorDescription;
      _failover();
      return;
    }
    if (_phase == PlaybackPhase.playing && value.isBuffering) {
      _stallTimer ??= Timer(stallTimeout, () {
        _lastError = 'stalled for ${stallTimeout.inSeconds}s';
        _failover();
      });
    } else {
      _cancelStall();
    }
    _notify();
  }

  /// The current source broke mid-playback.
  void _failover() {
    _cancelStall();
    _video?.removeListener(_onVideoValue);
    final since = _playingSince;
    if (since != null && _clock().difference(since) >= healthyAfter) {
      _sameSourceRetried = false;
    }
    final source = channel.sources[_sourceIndex];
    final retrySame = source.isDynamic && !_sameSourceRetried;
    if (retrySame) {
      _sameSourceRetried = true;
      cache?.remove(channel.id, source);
    }
    final gen = ++_generation;
    _phase = PlaybackPhase.loading;
    _notify();
    _trySources(gen, retrySame ? _sourceIndex : _sourceIndex + 1);
  }

  void _cancelStall() {
    _stallTimer?.cancel();
    _stallTimer = null;
  }

  Future<void> _releaseVideo() async {
    final old = _video;
    if (old == null) return;
    _video = null;
    old.removeListener(_onVideoValue);
    _notify(); // detach the VideoPlayer widget before disposing
    await old.dispose();
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    ++_generation;
    _cancelStall();
    _releaseVideo();
    super.dispose();
  }
}
