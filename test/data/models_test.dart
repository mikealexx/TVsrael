import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:tvsrael/data/models.dart';

void main() {
  group('bundled assets/channels.json', () {
    final json = jsonDecode(File('assets/channels.json').readAsStringSync());
    final config = ChannelConfig.fromJson(json);

    test('parses with every channel intact', () {
      final rawCount = (json['channels'] as List).length;
      expect(config.channels, hasLength(rawCount));
      expect(config.minAppVersion, isNotNull);
    });

    test('ids are unique and every channel has he+en names and a source', () {
      final ids = config.channels.map((c) => c.id).toSet();
      expect(ids, hasLength(config.channels.length));
      for (final c in config.channels) {
        expect(c.names.keys, containsAll(['he', 'en']), reason: c.id);
        expect(c.sources, isNotEmpty, reason: c.id);
      }
    });

    test('every bundled logo file exists', () {
      for (final c in config.channels) {
        if (c.logo == null || c.logo!.startsWith('http')) continue;
        expect(File('assets/${c.logo}').existsSync(), isTrue, reason: c.logo);
      }
    });

    test('every scrape pattern is a valid regex', () {
      for (final c in config.channels) {
        for (final s in c.sources) {
          if (s.scrape != null) RegExp(s.scrape!.pattern);
        }
      }
    });
  });

  group('lenient parsing', () {
    test('skips malformed channels and sources, keeps the rest', () {
      final config = ChannelConfig.fromJson({
        'schema': 2,
        'channels': [
          {'id': 'ok', 'name': 'שם', 'sources': [{'url': 'https://x'}, 42, {}]},
          {'id': 'no-sources', 'sources': []},
          {'name': 'missing id', 'sources': [{'url': 'https://y'}]},
          'garbage',
          {'id': 'ok', 'sources': [{'url': 'https://duplicate'}]},
        ],
      });
      expect(config.channels.map((c) => c.id), ['ok']);
      expect(config.channels.single.sources, hasLength(1));
      expect(config.channels.single.nameFor('en'), 'שם'); // falls back to he
    });

    test('scrape-only source is valid', () {
      final s = StreamSource.fromJson({
        'scrape': {'page': 'https://p', 'pattern': 'x'},
        'headers': {'Referer': 'https://r/', 'bad': 1},
      })!;
      expect(s.url, isNull);
      expect(s.headers, {'Referer': 'https://r/'});
    });

    test('rejects unusable documents', () {
      expect(() => ChannelConfig.fromJson([]), throwsA(isA<ConfigFormatException>()));
      expect(() => ChannelConfig.fromJson({'schema': 99, 'channels': []}),
          throwsA(isA<ConfigFormatException>()));
      expect(() => ChannelConfig.fromJson({'schema': 2, 'channels': []}),
          throwsA(isA<ConfigFormatException>()));
    });
  });

  test('reportUrl is read from the list, https only', () {
    Map<String, Object?> doc(Object? url) => {
          'schema': 2,
          'reportUrl': url,
          'channels': [
            {'id': 'a', 'name': 'A', 'sources': [{'url': 'https://a'}]},
          ],
        };
    expect(ChannelConfig.fromJson(doc('https://r.example/report')).reportUrl,
        'https://r.example/report');
    expect(ChannelConfig.fromJson(doc('http://r.example')).reportUrl, isNull);
    expect(ChannelConfig.fromJson(doc(null)).reportUrl, isNull);
  });

  test('compareVersions', () {
    expect(compareVersions('3.0.0', '3.0.0'), 0);
    expect(compareVersions('3.10.0', '3.9.9'), greaterThan(0));
    expect(compareVersions('3.0', '3.0.1'), lessThan(0));
    expect(compareVersions('3.1.0-beta', '3.1.0'), 0);
  });
}
