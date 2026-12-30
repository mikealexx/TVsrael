import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:tvsrael/data/models.dart';
import 'package:tvsrael/data/resolved_cache.dart';
import 'package:tvsrael/data/stream_resolver.dart';
import 'package:tvsrael/features/player/playback_controller.dart';
import 'package:video_player/video_player.dart';

import '../helpers.dart';

const decoderError = 'ERROR_CODE_DECODER_INIT_FAILED MediaCodecVideoRenderer error';

/// Minimal stand-in for the platform video player.
class FakeVideo extends ValueNotifier<VideoPlayerValue>
    implements VideoPlayerController {
  FakeVideo(this.url,
      {this.failInit = false,
      this.failDecode = false,
      this.view = VideoViewType.textureView})
      : super(const VideoPlayerValue(duration: Duration.zero));

  final String url;
  final bool failInit;
  final bool failDecode;
  final VideoViewType view;
  bool disposed = false;
  bool playing = false;

  @override
  Future<void> initialize() async {
    if (failInit) throw Exception('cannot open $url');
    if (failDecode) throw Exception(decoderError);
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

  void emitError([String e = 'boom']) =>
      value = value.copyWith(errorDescription: e);
  void emitBuffering(bool b) => value = value.copyWith(isBuffering: b);

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  final channels = ChannelConfig.fromJson(jsonDecode(sampleConfig)).channels;
  late List<FakeVideo> created;
  late Set<String> broken;
  late Set<VideoViewType> badViews;

  PlaybackController make({int index = 0, Duration? stall}) => PlaybackController(
        channels: channels,
        initialIndex: index,
        resolver: StreamResolver(fakeDio({})),
        stallTimeout: stall ?? const Duration(seconds: 15),
        createVideo: (s, view) {
          final v = FakeVideo(s.url,
              view: view,
              failInit: broken.contains(s.url),
              failDecode: badViews.contains(view));
          created.add(v);
          return v;
        },
      );

  Future<void> settle() => Future<void>.delayed(const Duration(milliseconds: 5));

  setUp(() {
    created = [];
    broken = {};
    badViews = {};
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

  group('decoder errors', () {
    test('reopen the same stream with the other view type, and keep it',
        () async {
      badViews = {VideoViewType.textureView};
      final p = make();
      await p.play();
      expect(p.phase, PlaybackPhase.playing);
      expect(p.sourceIndex, 0);
      expect(created.map((v) => v.view),
          [VideoViewType.textureView, VideoViewType.platformView]);
      expect(created.first.disposed, isTrue);
      await p.next();
      expect(created, hasLength(3), reason: 'next channel starts with it');
      expect(created.last.view, VideoViewType.platformView);
    });

    test('mid-play, reopen the same source once', () async {
      final p = make();
      await p.play();
      created.last.emitError(decoderError);
      await settle();
      expect(p.sourceIndex, 0);
      expect(created.last.view, VideoViewType.platformView);
      created.last.emitError(decoderError);
      await settle();
      expect(p.sourceIndex, 1);
    });

    test('give up when neither view type works', () async {
      badViews = VideoViewType.values.toSet();
      final p = make();
      await p.play();
      expect(p.phase, PlaybackPhase.error);
      expect(created, hasLength(3), reason: '2 sources + 1 extra try');
      expect(created.every((v) => v.disposed), isTrue);
    });

    test('other errors keep the view type', () async {
      broken = {'https://a/1.m3u8'};
      await make().play();
      expect(created.map((v) => v.view).toSet(), {VideoViewType.textureView});
    });
  });

  test('failureSummary lists every source without URL paths', () async {
    broken = {'https://a/1.m3u8', 'https://a/2.m3u8'};
    final p = make();
    await p.play();
    expect(p.failureSummary,
        '#1 texture: Exception: cannot open https://a • '
        '#2 texture: Exception: cannot open https://a');
    broken = {};
    await p.play();
    expect(p.failureSummary, isNull);
  });

  group('discovered sources', () {
    // Channel whose first source is scraped from a page, second is static.
    const scraped = StreamSource(
      scrape: ScrapeSpec(page: 'https://page', pattern: 'src="([^"]+)"'),
    );
    const dyn = Channel(
      id: 'dyn',
      names: {'en': 'Dyn'},
      sources: [scraped, StreamSource(url: 'https://static/backup.m3u8')],
    );
    late String pageUrl; // what the "page" currently advertises
    late int pageHits;
    late ResolvedUrlCache cache;
    var now = DateTime(2026, 12, 7);

    setUp(() async {
      pageUrl = 'https://cdn/v1.m3u8';
      pageHits = 0;
      now = DateTime(2026, 12, 7);
      SharedPreferences.setMockInitialValues({});
      cache = ResolvedUrlCache(await SharedPreferences.getInstance());
    });

    PlaybackController makeDyn({
      List<Channel> chans = const [dyn],
      ChannelRefresher? refresh,
      bool skipStatic = false,
    }) =>
        PlaybackController(
          channels: chans,
          initialIndex: 0,
          resolver: StreamResolver(fakeDio({
            'https://page': (_) {
              pageHits++;
              return (200, '<video src="$pageUrl">');
            },
          })),
          cache: cache,
          refreshChannels: refresh,
          clock: () => now,
          skipStaticSources: skipStatic,
          createVideo: (s, view) {
            final v = FakeVideo(s.url,
              view: view,
              failInit: broken.contains(s.url),
              failDecode: badViews.contains(view));
            created.add(v);
            return v;
          },
        );

    test('a working discovered URL is cached and reused without scraping',
        () async {
      await makeDyn().play();
      expect(pageHits, 1);
      final p2 = makeDyn();
      await p2.play();
      expect(pageHits, 1, reason: 'second tune-in should skip discovery');
      expect((p2.video! as FakeVideo).url, 'https://cdn/v1.m3u8');
    });

    test('a stale cached URL is dropped and the page is scraped again',
        () async {
      await makeDyn().play();
      broken = {'https://cdn/v1.m3u8'};
      pageUrl = 'https://cdn/v2.m3u8';
      final p = makeDyn();
      await p.play();
      expect(p.sourceIndex, 0);
      expect((p.video! as FakeVideo).url, 'https://cdn/v2.m3u8');
      expect(pageHits, 2);
    });

    test('mid-play failure re-resolves the same dynamic source first',
        () async {
      final p = makeDyn();
      await p.play();
      pageUrl = 'https://cdn/v2.m3u8'; // the site moved the stream
      created.last.emitError();
      await settle();
      expect(p.sourceIndex, 0);
      expect((p.video! as FakeVideo).url, 'https://cdn/v2.m3u8');

      // A second failure soon after moves on to the backup source.
      created.last.emitError();
      await settle();
      expect(p.sourceIndex, 1);
    });

    test('after playing healthily for a while it may re-resolve again',
        () async {
      final p = makeDyn();
      await p.play();
      created.last.emitError();
      await settle();
      now = now.add(const Duration(minutes: 11));
      created.last.emitError();
      await settle();
      expect(p.sourceIndex, 0);
    });

    test('when all sources fail, fetches the list and retries new sources',
        () async {
      broken = {'https://cdn/v1.m3u8', 'https://static/backup.m3u8'};
      var refreshes = 0;
      final p = makeDyn(refresh: () async {
        refreshes++;
        return const [
          Channel(id: 'dyn', names: {'en': 'Dyn'}, sources: [
            StreamSource(url: 'https://fixed/new.m3u8'),
          ]),
        ];
      });
      await p.play();
      expect(refreshes, 1);
      expect(p.phase, PlaybackPhase.playing);
      expect((p.video! as FakeVideo).url, 'https://fixed/new.m3u8');
      expect(p.channel.sources.single.url, 'https://fixed/new.m3u8');
    });

    test('unchanged list after refresh still ends in the error screen',
        () async {
      broken = {'https://cdn/v1.m3u8', 'https://static/backup.m3u8'};
      var refreshes = 0;
      final p = makeDyn(refresh: () async {
        refreshes++;
        return const [dyn];
      });
      await p.play();
      expect(refreshes, 1);
      expect(p.phase, PlaybackPhase.error);
    });

    test('skipStaticSources only uses discovered sources', () async {
      broken = {'https://cdn/v1.m3u8'};
      final p = makeDyn(skipStatic: true);
      await p.play();
      expect(p.phase, PlaybackPhase.error);
      expect(created.map((v) => v.url), isNot(contains('https://static/backup.m3u8')));
    });
  });
}
