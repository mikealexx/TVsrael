import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:video_player/video_player.dart';

import '../../data/models.dart';
import '../../data/stream_resolver.dart';

enum PlaybackPhase { loading, playing, paused, error }

typedef VideoControllerFactory = VideoPlayerController Function(
    ResolvedStream stream);

VideoPlayerController _defaultFactory(ResolvedStream s) =>
    VideoPlayerController.networkUrl(
      Uri.parse(s.url),
      formatHint: VideoFormat.hls,
      httpHeaders: s.headers,
    );

/// Owns the video player for the player screen and implements:
/// * source failover — tries each of a channel's sources in order,
/// * stall detection — a source stuck buffering is treated as failed,
/// * channel zapping with wrap-around,
/// * suspend/resume for app lifecycle (live streams are reopened on resume
///   so expired tokens are refreshed).
class PlaybackController extends ChangeNotifier {
  PlaybackController({
    required List<Channel> channels,
    required int initialIndex,
    required this.resolver,
    VideoControllerFactory? createVideo,
    this.openTimeout = const Duration(seconds: 20),
    this.stallTimeout = const Duration(seconds: 15),
  })  : assert(channels.isNotEmpty),
        _channels = channels,
        _channelIndex = initialIndex.clamp(0, channels.length - 1),
        _createVideo = createVideo ?? _defaultFactory;

  final List<Channel> _channels;
  final StreamResolver resolver;
  final VideoControllerFactory _createVideo;
  final Duration openTimeout;
  final Duration stallTimeout;

  int _channelIndex;
  int _sourceIndex = 0;
  VideoPlayerController? _video;
  PlaybackPhase _phase = PlaybackPhase.loading;
  Object? _lastError;
  Timer? _stallTimer;

  /// Incremented whenever a new attempt starts; async work belonging to an
  /// older attempt checks it and bails out.
  int _generation = 0;
  bool _disposed = false;

  List<Channel> get channels => _channels;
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
    final sources = channel.sources;
    for (var i = from; i < sources.length; i++) {
      if (gen != _generation) return;
      _sourceIndex = i;
      try {
        final stream = await resolver.resolve(sources[i]).timeout(openTimeout);
        if (gen != _generation) return;
        await _releaseVideo();
        final v = _createVideo(stream);
        _video = v;
        await v.initialize().timeout(openTimeout);
        if (gen != _generation) return; // a newer attempt released it
        v.addListener(_onVideoValue);
        await v.play();
        _phase = PlaybackPhase.playing;
        _notify();
        return;
      } catch (e) {
        _lastError = e;
        debugPrint('[$gen] ${channel.id} source $i failed: $e');
      }
    }
    if (gen != _generation) return;
    await _releaseVideo();
    _phase = PlaybackPhase.error;
    _notify();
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

  /// The current source broke mid-playback: move on to the next one.
  void _failover() {
    _cancelStall();
    _video?.removeListener(_onVideoValue);
    final gen = ++_generation;
    _phase = PlaybackPhase.loading;
    _notify();
    _trySources(gen, _sourceIndex + 1);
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
