// Checks every stream source in assets/channels.json.
//
//   dart run tool/health_check.dart [--report report.md] [--config path]
//       [--from "where the check runs"]
//
// --from is shown in the last line of the report ("Checked from ...").
//
// For each source it runs the same resolver the app uses (scrape + auth),
// downloads the playlist with the source's headers, and — for master
// playlists — also the first variant, which catches token/header problems
// that only show up one level down.
//
// Exit code: 0 if every channel has at least one working source, 1 otherwise.
// Used by .github/workflows/health-check.yml.

import 'dart:convert';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:tvsrael/data/models.dart';
import 'package:tvsrael/data/stream_resolver.dart';

const _ua = 'Mozilla/5.0 (Linux; Android 14) AppleWebKit/537.36 '
    '(KHTML, like Gecko) Chrome/149.0.0.0 Mobile Safari/537.36';

Future<void> main(List<String> args) async {
  String? opt(String name) {
    final i = args.indexOf(name);
    return i >= 0 && i + 1 < args.length ? args[i + 1] : null;
  }

  final configPath = opt('--config') ?? 'assets/channels.json';
  final reportPath = opt('--report');
  final from = opt('--from');

  final config =
      ChannelConfig.fromJson(jsonDecode(File(configPath).readAsStringSync()));
  final dio = Dio(BaseOptions(
    connectTimeout: const Duration(seconds: 10),
    receiveTimeout: const Duration(seconds: 15),
    headers: {'User-Agent': _ua},
    responseType: ResponseType.plain,
    validateStatus: (_) => true,
  ));
  final resolver = StreamResolver(dio);

  final rows = <String>[];
  final brokenChannels = <String>[];
  var degraded = 0;

  for (final channel in config.channels) {
    final results = <String>[];
    var working = 0;
    var checked = 0;
    for (var i = 0; i < channel.sources.length; i++) {
      final source = channel.sources[i];
      // The WebView sniff step only runs on Android; here we can only check
      // the source's fallback URL.
      final note = source.sniff != null ? ' (WebView step not checked)' : '';
      final error = await _check(dio, resolver, source);
      if (error == _skipped) {
        results.add('⏭ #${i + 1}: needs an Android WebView, not checked');
        continue;
      }
      checked++;
      if (error == null) {
        working++;
        results.add('✅ #${i + 1}$note');
      } else {
        results.add('❌ #${i + 1}: $error$note');
      }
    }
    final name = '${channel.nameFor('en')} (`${channel.id}`)';
    if (checked > 0 && working == 0) {
      brokenChannels.add(name);
    } else if (working < checked) {
      degraded++;
    }
    final status = checked == 0
        ? '⚪'
        : working == 0
            ? '🔴'
            : (working < checked ? '🟡' : '🟢');
    rows.add('| $status | $name | ${results.join('<br>')} |');
    stdout.writeln('$status $name\n    ${results.join('\n    ')}');
  }

  final report = StringBuffer()
    ..writeln('## Stream health — ${DateTime.now().toUtc().toIso8601String()}')
    ..writeln()
    ..writeln(brokenChannels.isEmpty
        ? 'All ${config.channels.length} channels have at least one working source'
            '${degraded > 0 ? ' ($degraded with a broken fallback)' : ''}.'
        : '**${brokenChannels.length} channel(s) down:** ${brokenChannels.join(', ')}')
    ..writeln()
    ..writeln('| | Channel | Sources |')
    ..writeln('|---|---|---|')
    ..writeAll(rows, '\n')
    ..writeln()
    ..writeln()
    ..writeln(from != null
        ? 'Checked from $from.'
        : 'Checked from outside Israel — a geo-blocked source may fail here '
            'but work for users in Israel.');

  if (reportPath != null) File(reportPath).writeAsStringSync(report.toString());
  dio.close();
  exit(brokenChannels.isEmpty ? 0 : 1);
}

const _skipped = '__skipped__';

/// Returns null if the source plays, [_skipped] if it can't be checked here,
/// otherwise a short reason.
Future<String?> _check(Dio dio, StreamResolver resolver, StreamSource source) async {
  try {
    final stream = await resolver.resolve(source);
    final master = await _fetchPlaylist(dio, stream.url, stream.headers);
    if (master.$1 != null) return master.$1;

    final body = master.$2!;
    if (!body.contains('#EXT-X-STREAM-INF')) return null; // media playlist

    final variant = body
        .split('\n')
        .map((l) => l.trim())
        .firstWhere((l) => l.isNotEmpty && !l.startsWith('#'), orElse: () => '');
    if (variant.isEmpty) return 'master playlist has no variants';
    final variantUrl = Uri.parse(master.$3!).resolve(variant).toString();
    final v = await _fetchPlaylist(dio, variantUrl, stream.headers);
    return v.$1 == null ? null : 'variant: ${v.$1}';
  } on SniffUnavailableException {
    return _skipped;
  } catch (e) {
    final msg = e.toString().split('\n').first;
    return msg.length > 120 ? '${msg.substring(0, 120)}…' : msg;
  }
}

/// (error, body, finalUrl)
Future<(String?, String?, String?)> _fetchPlaylist(
    Dio dio, String url, Map<String, String> headers) async {
  final res = await dio.get<String>(url, options: Options(headers: headers));
  final finalUrl = res.realUri.toString();
  if (res.statusCode != 200) return ('HTTP ${res.statusCode}', null, finalUrl);
  final body = res.data ?? '';
  if (!body.trimLeft().startsWith('#EXTM3U')) return ('not an HLS playlist', null, finalUrl);
  return (null, body, finalUrl);
}
