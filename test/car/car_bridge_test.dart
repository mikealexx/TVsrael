import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:tvsrael/car/car_bridge.dart';
import 'package:tvsrael/data/channel_repository.dart';
import 'package:tvsrael/data/preferences.dart';
import 'package:tvsrael/data/resolved_cache.dart';
import 'package:tvsrael/data/stream_resolver.dart';

import '../helpers.dart';

const _config = '''
{
  "schema": 2,
  "channels": [
    {"id": "a", "number": 1, "name": {"he": "א", "en": "A"}, "logo": "logos/a.png",
     "sources": [
       {"scrape": {"page": "https://site/live", "pattern": "https://cdn/[a-z0-9]+\\\\.m3u8"},
        "headers": {"Referer": "https://site/"}},
       {"url": "https://a/static.m3u8"}
     ]},
    {"id": "b", "name": "B", "logo": "https://x/b.png",
     "sources": [{"url": "https://b/1.m3u8"}]}
  ]
}
''';

void main() {
  late SharedPreferences prefs;
  late CarBridge bridge;
  var page = 'player src="https://cdn/abc.m3u8"';
  var remote = (404, '');

  setUp(() async {
    SharedPreferences.setMockInitialValues({'language': 'en', 'last_channel': 'b'});
    prefs = await SharedPreferences.getInstance();
    page = 'player src="https://cdn/abc.m3u8"';
    remote = (404, '');
    final dio = fakeDio({
      'https://remote': (_) => remote,
      'https://site/live': (_) => (200, page),
    });
    bridge = CarBridge(
      repository: ChannelRepository(
        dio: dio,
        prefs: prefs,
        loadBundled: () async => _config,
        remoteUrl: 'https://remote/channels.json',
      ),
      resolver: StreamResolver(dio),
      cache: ResolvedUrlCache(prefs),
      preferences: UserPreferences(prefs),
    );
  });

  Future<Object?> call(String method, [Object? args]) =>
      bridge.handle(MethodCall(method, args));

  test('init returns channels, strings and the last channel', () async {
    final init = await call('init') as Map;
    expect(init['lang'], 'en');
    expect(init['lastChannelId'], 'b');
    expect(init['userAgent'], isNotEmpty);
    expect((init['labels'] as Map)['channels'], 'Channels');
    expect(init['channels'], [
      {'id': 'a', 'name': 'A', 'number': 1, 'sources': 2, 'logo': 'assets/logos/a.png'},
      {'id': 'b', 'name': 'B', 'number': null, 'sources': 1, 'logo': null},
    ]);
  });

  test('init uses the remote list when it arrives', () async {
    remote = (200, sampleConfig);
    final init = await call('init') as Map;
    expect((init['channels'] as List).map((c) => (c as Map)['id']), ['a', 'b', 'c']);
  });

  test('resolve discovers, caches, and forgets failed URLs', () async {
    await call('init');
    final r = await call('resolve', {'id': 'a', 'index': 0}) as Map;
    expect(r['url'], 'https://cdn/abc.m3u8');
    expect(r['headers'], {'Referer': 'https://site/'});
    expect(r['count'], 2);

    // Cached: a changed page doesn't matter until the URL fails.
    page = 'player src="https://cdn/new.m3u8"';
    expect((await call('resolve', {'id': 'a', 'index': 0}) as Map)['url'],
        'https://cdn/abc.m3u8');
    await call('failed', {'id': 'a', 'index': 0});
    expect((await call('resolve', {'id': 'a', 'index': 0}) as Map)['url'],
        'https://cdn/new.m3u8');
  });

  test('resolve errors become PlatformExceptions', () async {
    await call('init');
    page = 'nothing here';
    expect(call('resolve', {'id': 'a', 'index': 0}),
        throwsA(isA<PlatformException>().having((e) => e.code, 'code', 'resolve')));
    expect(call('resolve', {'id': 'a', 'index': 2}),
        throwsA(isA<PlatformException>().having((e) => e.code, 'code', 'exhausted')));
    expect(call('resolve', {'id': 'zzz', 'index': 0}),
        throwsA(isA<PlatformException>().having((e) => e.code, 'code', 'unknown')));
  });

  test('played remembers the channel for the phone app too', () async {
    await call('init');
    await call('played', {'id': 'a'});
    expect(prefs.getString('last_channel'), 'a');
  });
}
