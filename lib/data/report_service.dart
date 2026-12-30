import 'package:dio/dio.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// An anonymous "this channel doesn't play" report. Holds no personal
/// data: see PRIVACY.md.
class ChannelReport {
  const ChannelReport({
    required this.channelId,
    required this.appVersion,
    required this.platform,
    required this.osVersion,
    required this.sources,
    this.error,
    required this.automatic,
  });

  final String channelId;
  final String appVersion;

  /// `android-tv`, `android-phone`, `linux` or `other`.
  final String platform;
  final String osVersion;
  final int sources;
  final String? error;
  final bool automatic;

  Map<String, Object?> toJson() => {
        'channelId': channelId,
        'appVersion': appVersion,
        'platform': platform,
        'osVersion': osVersion,
        'sources': sources,
        'error': _clip(error ?? '', 1500),
        'kind': automatic ? 'auto' : 'manual',
      };

  static String _clip(String s, int max) =>
      s.length <= max ? s : s.substring(0, max);
}

enum ReportResult {
  /// The relay accepted it.
  sent,

  /// This device already reported this channel recently; nothing sent.
  /// The maintainer already knows, so the UI treats it like [sent].
  alreadyReported,

  /// No relay configured: the caller can fall back to the GitHub form.
  unavailable,

  /// Network or server error.
  failed,
}

/// Sends reports to the relay (`report-relay/`), which files them as
/// GitHub issues. Each device reports a channel at most once per
/// [autoInterval] automatically, and once per [manualInterval] by hand.
class ReportService {
  ReportService({
    required this._dio,
    required this._prefs,
    required this._endpoint,
    this.autoInterval = const Duration(hours: 6),
    this.manualInterval = const Duration(minutes: 10),
    DateTime Function()? clock,
  }) : _clock = clock ?? DateTime.now;

  final Dio _dio;
  final SharedPreferences _prefs;
  final String? Function() _endpoint;
  final DateTime Function() _clock;
  final Duration autoInterval;
  final Duration manualInterval;

  static String _key(String channelId) => 'reported:$channelId';

  bool get available => _endpoint() != null;

  Future<ReportResult> send(ChannelReport report) async {
    final url = _endpoint();
    if (url == null) return ReportResult.unavailable;

    final last = _prefs.getInt(_key(report.channelId));
    if (last != null) {
      final ago = _clock()
          .difference(DateTime.fromMillisecondsSinceEpoch(last));
      final limit = report.automatic ? autoInterval : manualInterval;
      if (ago < limit) return ReportResult.alreadyReported;
    }

    try {
      final res = await _dio.post<Object?>(
        url,
        data: report.toJson(),
        options: Options(
          headers: {'X-TVsrael-Client': '1'},
          contentType: Headers.jsonContentType,
          // The relay answers 4xx for rejected reports; don't throw.
          validateStatus: (_) => true,
        ),
      );
      final ok = (res.statusCode ?? 0) ~/ 100 == 2;
      // 429 = this IP reports too much; the issue exists either way.
      if (!ok && res.statusCode != 429) return ReportResult.failed;
      await _prefs.setInt(
          _key(report.channelId), _clock().millisecondsSinceEpoch);
      return ok ? ReportResult.sent : ReportResult.alreadyReported;
    } on DioException {
      return ReportResult.failed;
    }
  }
}
