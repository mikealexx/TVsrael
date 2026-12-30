import 'package:flutter_test/flutter_test.dart';
import 'package:tvsrael/data/models.dart';
import 'package:tvsrael/data/stream_resolver.dart';

import '../helpers.dart';

void main() {
  test('direct source passes URL and headers through', () async {
    final r = StreamResolver(fakeDio({}));
    final s = await r.resolve(const StreamSource(
      url: 'https://x/live.m3u8',
      headers: {'Referer': 'https://x/'},
    ));
    expect(s.url, 'https://x/live.m3u8');
    expect(s.headers, {'Referer': 'https://x/'});
  });

  group('scrape', () {
    // Shape of the real kankids.org.il live page.
    const page = '<div data-hls-url="https://cdn/kan_edu/playlist.m3u8?renditions&amp;fmp4" '
        'data-is-live=""></div>';

    test('extracts capture group and unescapes HTML entities', () async {
      final r = StreamResolver(fakeDio({'https://page': (_) => (200, page)}));
      final s = await r.resolve(const StreamSource(
        scrape: ScrapeSpec(page: 'https://page', pattern: 'data-hls-url="([^"]+)"'),
      ));
      expect(s.url, 'https://cdn/kan_edu/playlist.m3u8?renditions&fmp4');
    });

    test('unescapes JSON unicode escapes', () {
      expect(unescapeUrl(r'https:\/\/cdn\/a.m3u8?x\u0026y\u003d1'),
          'https://cdn/a.m3u8?x&y=1');
    });

    test('uses the whole match when there is no group', () async {
      final r = StreamResolver(fakeDio({
        'https://page': (_) => (200, r'var u = "https:\/\/cdn\/a.m3u8";'),
      }));
      final s = await r.resolve(const StreamSource(
        scrape: ScrapeSpec(page: 'https://page', pattern: r'https:[^"]+\.m3u8'),
      ));
      expect(s.url, 'https://cdn/a.m3u8');
    });

    test('falls back to static url when the page changed', () async {
      final r = StreamResolver(fakeDio({'https://page': (_) => (200, 'redesigned')}));
      final s = await r.resolve(const StreamSource(
        url: 'https://fallback.m3u8',
        scrape: ScrapeSpec(page: 'https://page', pattern: 'nope="(.+)"'),
      ));
      expect(s.url, 'https://fallback.m3u8');
    });

    test('throws when scraping fails and there is no fallback', () async {
      final r = StreamResolver(fakeDio({'https://page': (_) => (500, '')}));
      expect(
        r.resolve(const StreamSource(
          scrape: ScrapeSpec(page: 'https://page', pattern: 'x'),
        )),
        throwsA(anything),
      );
    });
  });

  group('mako auth', () {
    // Shape of the real entitlement response.
    const ticketJson = '{"caseId":"1","status":"Success","tickets":[{"vendor":"AKAMAI",'
        '"ticket":"hdnea=st%3D1%7Eexp%3D2%7Ehmac%3Dabc","url":"/stream/hls/live/1/k12/"}]}';

    test('requests a ticket for the stream directory and appends it', () async {
      final dio = fakeDio({
        'https://mass.mako.co.il/': (_) => (200, ticketJson),
      });
      final r = StreamResolver(dio);
      final s = await r.resolve(const StreamSource(
        url: 'https://mako-streaming.akamaized.net/stream/hls/live/1/k12/index.m3u8?b-in-range=0-800',
        auth: 'mako',
      ));
      expect(s.url,
          'https://mako-streaming.akamaized.net/stream/hls/live/1/k12/index.m3u8'
          '?b-in-range=0-800&hdnea=st%3D1%7Eexp%3D2%7Ehmac%3Dabc');
      final req = (dio.httpClientAdapter as FakeHttp).requests.single;
      expect(req.queryParameters['lp'], '/stream/hls/live/1/k12/');
    });

    test('uses ? when URL has no query', () async {
      final r = StreamResolver(fakeDio({'https://mass.mako.co.il/': (_) => (200, ticketJson)}));
      final s = await r.resolve(const StreamSource(url: 'https://h/a/b.m3u8', auth: 'mako'));
      expect(s.url, startsWith('https://h/a/b.m3u8?hdnea='));
    });

    test('fails on a response without tickets', () {
      expect(() => parseMakoTicket('{"status":"Fail","tickets":[]}'),
          throwsA(isA<ResolveException>()));
    });
  });

  group('sniff', sniffTests);

  test('unknown auth provider fails the source', () {
    final r = StreamResolver(fakeDio({}));
    expect(r.resolve(const StreamSource(url: 'https://x', auth: 'nope')),
        throwsA(isA<ResolveException>()));
  });
}

class FakeSniffer implements Sniffer {
  FakeSniffer(this.result);
  final SniffedStream? result;
  int calls = 0;

  @override
  Future<SniffedStream> sniff(SniffSpec spec) async {
    calls++;
    final r = result;
    if (r == null) throw ResolveException('nothing matched');
    return r;
  }
}

void sniffTests() {
  const sniffSource = StreamSource(
    sniff: SniffSpec(page: 'https://13tv/live', match: r'\.m3u8'),
    url: 'https://fallback.m3u8',
    headers: {'Referer': 'https://config/'},
  );

  test('sniffed URL wins, page headers merged under config headers', () async {
    final sniffer = FakeSniffer(const SniffedStream('https://cdn/sniffed.m3u8', {
      'Referer': 'https://13tv/',
      'User-Agent': 'WebView',
    }));
    final s = await StreamResolver(fakeDio({}), sniffer: sniffer).resolve(sniffSource);
    expect(s.url, 'https://cdn/sniffed.m3u8');
    expect(s.headers, {'Referer': 'https://config/', 'User-Agent': 'WebView'});
  });

  test('scrape is tried before sniff', () async {
    final sniffer = FakeSniffer(const SniffedStream('https://sniffed', {}));
    final r = StreamResolver(
      fakeDio({'https://page': (_) => (200, 'u="https://scraped.m3u8"')}),
      sniffer: sniffer,
    );
    final s = await r.resolve(const StreamSource(
      scrape: ScrapeSpec(page: 'https://page', pattern: 'u="([^"]+)"'),
      sniff: SniffSpec(page: 'https://page', match: 'm3u8'),
    ));
    expect(s.url, 'https://scraped.m3u8');
    expect(sniffer.calls, 0);
  });

  test('failed sniff falls back to the static URL', () async {
    final s = await StreamResolver(fakeDio({}), sniffer: FakeSniffer(null))
        .resolve(sniffSource);
    expect(s.url, 'https://fallback.m3u8');
  });

  test('without a sniffer (desktop/CI) the static URL is used', () async {
    final s = await StreamResolver(fakeDio({})).resolve(sniffSource);
    expect(s.url, 'https://fallback.m3u8');
  });

  test('sniff-only source without a sniffer reports unavailable', () {
    expect(
      StreamResolver(fakeDio({})).resolve(const StreamSource(
        sniff: SniffSpec(page: 'https://p', match: 'x'),
      )),
      throwsA(isA<SniffUnavailableException>()),
    );
  });

  test('discoveryOnly never falls back to the static URL', () {
    final r = StreamResolver(fakeDio({}), sniffer: FakeSniffer(null), discoveryOnly: true);
    expect(r.resolve(sniffSource), throwsA(isA<ResolveException>()));
  });
}
