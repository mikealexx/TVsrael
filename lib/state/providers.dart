import 'dart:async';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart' show Locale;
import 'package:shared_preferences/shared_preferences.dart';

import '../core/device.dart';
import '../core/http.dart';
import '../data/channel_repository.dart';
import '../data/models.dart';
import '../data/preferences.dart';
import '../data/report_service.dart';
import '../data/resolved_cache.dart';
import '../data/stream_resolver.dart';
import '../data/webview_sniffer.dart';

// ---- Values provided at startup (overridden in main.dart / tests) ----------

final sharedPreferencesProvider = Provider<SharedPreferences>(
  (ref) => throw UnimplementedError('override in main'),
);

final deviceKindProvider = Provider<DeviceKind>((ref) => DeviceKind.phone);

final appVersionProvider = Provider<String>((ref) => '0.0.0');

/// e.g. "Android 12 (SDK 31)", sent with bug reports.
final osVersionProvider = Provider<String>((ref) => Platform.operatingSystem);

// ---- Services ---------------------------------------------------------------

final dioProvider = Provider<Dio>((ref) => createDio());

final channelRepositoryProvider = Provider<ChannelRepository>(
  (ref) => ChannelRepository(
    dio: ref.watch(dioProvider),
    prefs: ref.watch(sharedPreferencesProvider),
  ),
);

/// Testing aid: force the scrape/sniff paths on a real device with
/// `--dart-define=TVSRAEL_DISCOVERY_ONLY=true`.
const discoveryOnly = bool.fromEnvironment('TVSRAEL_DISCOVERY_ONLY');

final streamResolverProvider = Provider<StreamResolver>(
  (ref) => StreamResolver(
    ref.watch(dioProvider),
    // The WebView sniffer exists only on Android.
    sniffer: Platform.isAndroid ? WebViewSniffer() : null,
    discoveryOnly: discoveryOnly,
  ),
);

final resolvedCacheProvider = Provider<ResolvedUrlCache>(
  (ref) => ResolvedUrlCache(ref.watch(sharedPreferencesProvider)),
);

final userPreferencesProvider = Provider<UserPreferences>(
  (ref) => UserPreferences(ref.watch(sharedPreferencesProvider)),
);

// ---- Channels ---------------------------------------------------------------

enum RefreshOutcome { updated, unchanged, failed }

/// Renders the local (cached/bundled) list immediately, then swaps in the
/// remote list when it arrives.
class ChannelsNotifier extends AsyncNotifier<ChannelConfig> {
  DateTime? _lastRefresh;

  @override
  Future<ChannelConfig> build() async {
    final local = await ref.read(channelRepositoryProvider).loadLocal();
    unawaited(Future.microtask(refresh));
    return local;
  }

  /// Downloads the latest list from GitHub.
  Future<RefreshOutcome> refresh() async {
    _lastRefresh = DateTime.now();
    final remote = await ref.read(channelRepositoryProvider).fetchRemote();
    if (remote == null) return RefreshOutcome.failed;
    if (ref.mounted) state = AsyncData(remote.config);
    return remote.changed ? RefreshOutcome.updated : RefreshOutcome.unchanged;
  }

  /// Refreshes only if the last attempt is older than [maxAge] — used when
  /// the app returns to the foreground (TV apps stay open for days).
  Future<void> refreshIfStale(Duration maxAge) async {
    final last = _lastRefresh;
    if (last == null || DateTime.now().difference(last) > maxAge) {
      await refresh();
    }
  }
}

final channelsProvider =
    AsyncNotifierProvider<ChannelsNotifier, ChannelConfig>(ChannelsNotifier.new);

/// True when the channel list requires a newer app than the one installed.
final updateAvailableProvider = Provider<bool>((ref) {
  final min = ref.watch(channelsProvider).value?.minAppVersion;
  if (min == null) return false;
  return compareVersions(min, ref.watch(appVersionProvider)) > 0;
});

// ---- Reporting --------------------------------------------------------------

/// Relay URL for builds made before `reportUrl` is in the remote list:
/// `--dart-define=TVSRAEL_REPORT_URL=https://...`
const _reportUrlOverride = String.fromEnvironment('TVSRAEL_REPORT_URL');

final reportServiceProvider = Provider<ReportService>(
  (ref) => ReportService(
    dio: ref.watch(dioProvider),
    prefs: ref.watch(sharedPreferencesProvider),
    endpoint: () {
      if (_reportUrlOverride.isNotEmpty) return _reportUrlOverride;
      return ref.read(channelsProvider).value?.reportUrl;
    },
  ),
);

/// The user's answer to "report broken channels automatically?" — null
/// until asked.
class AutoReportNotifier extends Notifier<bool?> {
  @override
  bool? build() => ref.read(userPreferencesProvider).autoReport;

  void set(bool value) {
    state = value;
    ref.read(userPreferencesProvider).setAutoReport(value);
  }
}

final autoReportProvider =
    NotifierProvider<AutoReportNotifier, bool?>(AutoReportNotifier.new);

// ---- User state -------------------------------------------------------------

class FavoritesNotifier extends Notifier<List<String>> {
  @override
  List<String> build() => ref.read(userPreferencesProvider).favorites;

  /// Returns true if the channel is now a favorite.
  bool toggle(String id) {
    final added = !state.contains(id);
    state = added ? [...state, id] : state.where((e) => e != id).toList();
    ref.read(userPreferencesProvider).setFavorites(state);
    return added;
  }
}

final favoritesProvider =
    NotifierProvider<FavoritesNotifier, List<String>>(FavoritesNotifier.new);

class LastChannelNotifier extends Notifier<String?> {
  @override
  String? build() => ref.read(userPreferencesProvider).lastChannelId;

  void set(String id) {
    if (state == id) return;
    state = id;
    ref.read(userPreferencesProvider).setLastChannelId(id);
  }
}

final lastChannelProvider =
    NotifierProvider<LastChannelNotifier, String?>(LastChannelNotifier.new);

class LocaleNotifier extends Notifier<Locale> {
  @override
  Locale build() => Locale(ref.read(userPreferencesProvider).language ?? 'he');

  void set(String code) {
    state = Locale(code);
    ref.read(userPreferencesProvider).setLanguage(code);
  }
}

final localeProvider =
    NotifierProvider<LocaleNotifier, Locale>(LocaleNotifier.new);
