import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tvsrael/data/models.dart';
import 'package:tvsrael/data/stream_resolver.dart';
import 'package:tvsrael/features/player/playback_controller.dart';
import 'package:video_player/video_player.dart';

import '../helpers.dart';

/// Minimal stand-in for the platform video player.
class FakeVideo extends ValueNotifier<VideoPlayerValue>
    implements VideoPlayerController {
  FakeVideo(this.url, {this.failInit = false})
      : super(const VideoPlayerValue(duration: Duration.zero));

  final String url;
  final bool failInit;
  bool disposed = false;
  bool playing = false;

  @override
  Future<void> initialize() async {
    if (failInit) throw Exception('cannot open $url');
    value = value.copyWith(isInitialized: true, size: const Size(16, 9));
  }

  @override
  Future<void> play() async => playing = true;

  @override
  Future<void> pause() async => playing = false;

  @override
  Future<void> dispose() async {
    disposed = true;
    super.dispose();
  }

  void emitError() => value = value.copyWith(errorDescription: 'boom');
  void emitBuffering(bool b) => value = value.copyWith(isBuffering: b);

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  final channels = ChannelConfig.fromJson(jsonDecode(sampleConfig)).channels;
  late List<FakeVideo> created;
  late Set<String> broken;

  PlaybackController make({int index = 0, Duration? stall}) => PlaybackController(
        channels: channels,
        initialIndex: index,
        resolver: StreamResolver(fakeDio({})),
        stallTimeout: stall ?? const Duration(seconds: 15),
        createVideo: (s) {
          final v = FakeVideo(s.url, failInit: broken.contains(s.url));
          created.add(v);
          return v;
        },
      );

  Future<void> settle() => Future<void>.delayed(const Duration(milliseconds: 5));

  setUp(() {
    created = [];
    broken = {};
  });

  test('plays the first source when it works', () async {
    final p = make();
    await p.play();
    expect(p.phase, PlaybackPhase.playing);
    expect(p.sourceIndex, 0);
    expect((p.video! as FakeVideo).url, 'https://a/1.m3u8');
    expect((p.video! as FakeVideo).playing, isTrue);
  });

  test('falls back to the next source when opening fails', () async {
    broken = {'https://a/1.m3u8'};
    final p = make();
    await p.play();
    expect(p.phase, PlaybackPhase.playing);
    expect(p.sourceIndex, 1);
    expect(created.first.disposed, isTrue);
  });

  test('shows error after all sources failed and releases the player', () async {
    broken = {'https://a/1.m3u8', 'https://a/2.m3u8'};
    final p = make();
    await p.play();
    expect(p.phase, PlaybackPhase.error);
    expect(p.video, isNull);
    expect(created.every((v) => v.disposed), isTrue);
  });

  test('error during playback fails over to the next source', () async {
    final p = make();
    await p.play();
    created.first.emitError();
    await settle();
    expect(p.phase, PlaybackPhase.playing);
    expect(p.sourceIndex, 1);
    expect(created.first.disposed, isTrue);
  });

  test('a stream stuck buffering is treated as failed', () async {
    final p = make(stall: const Duration(milliseconds: 20));
    await p.play();
    created.first.emitBuffering(true);
    await Future<void>.delayed(const Duration(milliseconds: 60));
    expect(p.sourceIndex, 1);
    expect(p.phase, PlaybackPhase.playing);
  });

  test('short buffering does not trigger failover', () async {
    final p = make(stall: const Duration(milliseconds: 40));
    await p.play();
    created.first.emitBuffering(true);
    await Future<void>.delayed(const Duration(milliseconds: 10));
    created.first.emitBuffering(false);
    await Future<void>.delayed(const Duration(milliseconds: 60));
    expect(p.sourceIndex, 0);
  });

  test('zapping wraps around in both directions', () async {
    final p = make(index: 2);
    await p.next();
    expect(p.channel.id, 'a');
    await p.previous();
    expect(p.channel.id, 'c');
  });

  test('rapid zapping ends on the last channel and leaks no players', () async {
    final p = make();
    p.play(0);
    p.next();
    p.next();
    await settle();
    expect(p.channel.id, 'c');
    expect(p.phase, PlaybackPhase.playing);
    final live = created.where((v) => !v.disposed).toList();
    expect(live, hasLength(1));
    expect(live.single.url, 'https://c/1.m3u8');
  });

  test('togglePause pauses and resumes', () async {
    final p = make();
    await p.play();
    p.togglePause();
    expect(p.phase, PlaybackPhase.paused);
    expect(created.first.playing, isFalse);
    p.togglePause();
    expect(p.phase, PlaybackPhase.playing);
    expect(created.first.playing, isTrue);
  });

  test('suspend releases the player; play reopens with a fresh one', () async {
    final p = make();
    await p.play();
    await p.suspend();
    expect(p.video, isNull);
    expect(created.first.disposed, isTrue);
    await p.play();
    expect(p.phase, PlaybackPhase.playing);
    expect(created, hasLength(2));
  });
}
