import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:tvsrael/data/models.dart';
import 'package:tvsrael/data/resolved_cache.dart';
import 'package:tvsrael/data/stream_resolver.dart';

void main() {
  late SharedPreferences prefs;
  var now = DateTime(2026, 12, 7, 12);

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    prefs = await SharedPreferences.getInstance();
    now = DateTime(2026, 12, 7, 12);
  });

  ResolvedUrlCache cache() => ResolvedUrlCache(prefs, clock: () => now);

  const scraped = StreamSource(
    scrape: ScrapeSpec(page: 'https://p', pattern: 'x'),
    url: 'https://static',
  );
  const stream = ResolvedStream('https://found.m3u8', {'Referer': 'https://p/'});

  test('stores and returns the last working stream', () async {
    await cache().put('ch', scraped, stream);
    final hit = cache().get('ch', scraped)!;
    expect(hit.url, stream.url);
    expect(hit.headers, stream.headers);
  });

  test('entries expire after the TTL', () async {
    await cache().put('ch', scraped, stream);
    now = now.add(const Duration(hours: 7));
    expect(cache().get('ch', scraped), isNull);
  });

  test('editing the source in the config invalidates the entry', () async {
    await cache().put('ch', scraped, stream);
    const edited = StreamSource(
      scrape: ScrapeSpec(page: 'https://p', pattern: 'y'),
      url: 'https://static',
    );
    expect(cache().get('ch', edited), isNull);
  });

  test('static and token-signed sources are never cached', () async {
    const direct = StreamSource(url: 'https://x');
    const signed = StreamSource(
      scrape: ScrapeSpec(page: 'https://p', pattern: 'x'),
      auth: 'mako',
    );
    await cache().put('ch', direct, stream);
    await cache().put('ch', signed, stream);
    expect(cache().get('ch', direct), isNull);
    expect(cache().get('ch', signed), isNull);
    expect(prefs.getKeys(), isEmpty);
  });

  test('remove drops the entry', () async {
    await cache().put('ch', scraped, stream);
    await cache().remove('ch', scraped);
    expect(cache().get('ch', scraped), isNull);
  });
}
