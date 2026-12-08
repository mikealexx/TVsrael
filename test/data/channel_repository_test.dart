import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:tvsrael/data/channel_repository.dart';

import '../helpers.dart';

const _remote = '''
{"schema": 2, "channels": [{"id": "remote", "sources": [{"url": "https://r"}]}]}
''';

void main() {
  late SharedPreferences prefs;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    prefs = await SharedPreferences.getInstance();
  });

  ChannelRepository repo(int status, String body) => ChannelRepository(
        dio: fakeDio({'https://remote': (_) => (status, body)}),
        prefs: prefs,
        loadBundled: () async => sampleConfig,
        remoteUrl: 'https://remote/channels.json',
      );

  test('first launch: local load uses the bundled list', () async {
    final c = await repo(200, _remote).loadLocal();
    expect(c.channels.map((c) => c.id), ['a', 'b', 'c']);
  });

  test('successful remote fetch is returned and cached for next launch', () async {
    final r = repo(200, _remote);
    final remote = await r.fetchRemote();
    expect(remote!.config.channels.single.id, 'remote');
    expect(remote.changed, isTrue);
    expect((await r.loadLocal()).channels.single.id, 'remote');
  });

  test('fetching the same list again reports unchanged', () async {
    final r = repo(200, _remote);
    await r.fetchRemote();
    expect((await r.fetchRemote())!.changed, isFalse);
  });

  test('remote identical to the bundled list reports unchanged', () async {
    expect((await repo(200, sampleConfig).fetchRemote())!.changed, isFalse);
  });

  test('network error returns null and keeps the cache', () async {
    await repo(200, _remote).fetchRemote();
    final failing = repo(500, 'oops');
    expect(await failing.fetchRemote(), isNull);
    expect((await failing.loadLocal()).channels.single.id, 'remote');
  });

  test('malformed remote JSON is rejected and never cached', () async {
    final r = repo(200, '{"schema": 2, "channels": [');
    expect(await r.fetchRemote(), isNull);
    expect((await r.loadLocal()).channels.first.id, 'a');
  });

  test('corrupted cache falls back to bundled', () async {
    SharedPreferences.setMockInitialValues({'channels_cache_v2': 'not json'});
    prefs = await SharedPreferences.getInstance();
    expect((await repo(200, _remote).loadLocal()).channels.first.id, 'a');
  });
}
