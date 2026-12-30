import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:tvsrael/data/report_service.dart';

import '../helpers.dart';

void main() {
  late SharedPreferences prefs;
  late DateTime now;
  final bodies = <Map<String, Object?>>[];
  final headers = <Map<String, dynamic>>[];
  var status = 200;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    prefs = await SharedPreferences.getInstance();
    now = DateTime.utc(2026, 12, 7, 10);
    bodies.clear();
    headers.clear();
    status = 200;
  });

  ReportService service({String? url = 'https://relay/report'}) =>
      ReportService(
        dio: fakeDio({
          'https://relay': (o) {
            bodies.add(Map<String, Object?>.from(
                o.data is String ? jsonDecode(o.data as String) : o.data as Map));
            headers.add(o.headers);
            return (status, '{"ok":true}');
          },
        }),
        prefs: prefs,
        endpoint: () => url,
        clock: () => now,
      );

  ChannelReport report({bool automatic = true, String id = 'kan11'}) =>
      ChannelReport(
        channelId: id,
        appVersion: '3.0.0',
        platform: 'android-tv',
        osVersion: 'Android 12 (SDK 31)',
        sources: 2,
        error: 'x' * 2000,
        automatic: automatic,
      );

  test('posts an anonymous report to the relay', () async {
    expect(await service().send(report()), ReportResult.sent);
    expect(bodies.single, {
      'channelId': 'kan11',
      'appVersion': '3.0.0',
      'platform': 'android-tv',
      'osVersion': 'Android 12 (SDK 31)',
      'sources': 2,
      'error': 'x' * 1500,
      'kind': 'auto',
    });
    expect(headers.single['X-TVsrael-Client'], '1');
  });

  test('without a relay, reports are unavailable', () async {
    final s = service(url: null);
    expect(s.available, isFalse);
    expect(await s.send(report()), ReportResult.unavailable);
  });

  test('automatic reports are sent once per 6 hours per channel', () async {
    final s = service();
    expect(await s.send(report()), ReportResult.sent);
    now = now.add(const Duration(hours: 5));
    expect(await s.send(report()), ReportResult.alreadyReported);
    expect(await s.send(report(id: 'now14')), ReportResult.sent);
    now = now.add(const Duration(hours: 2));
    expect(await s.send(report()), ReportResult.sent);
    expect(bodies, hasLength(3));
  });

  test('manual reports are only debounced for a few minutes', () async {
    final s = service();
    expect(await s.send(report()), ReportResult.sent);
    now = now.add(const Duration(minutes: 5));
    expect(await s.send(report(automatic: false)),
        ReportResult.alreadyReported);
    now = now.add(const Duration(minutes: 10));
    expect(await s.send(report(automatic: false)), ReportResult.sent);
  });

  test('a failed report is not remembered, so it can be retried', () async {
    final s = service();
    status = 502;
    expect(await s.send(report()), ReportResult.failed);
    status = 200;
    expect(await s.send(report()), ReportResult.sent);
  });

  test('rate-limited counts as already reported', () async {
    status = 429;
    expect(await service().send(report()), ReportResult.alreadyReported);
  });
}
