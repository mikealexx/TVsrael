import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:video_player_media_kit/video_player_media_kit.dart';

import 'app.dart';
import 'car/car_bridge.dart';
import 'core/device.dart';
import 'state/providers.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  // video_player has no Linux backend; use libmpv (media_kit) there so the
  // app can be run and tested on the desktop. Android keeps ExoPlayer.
  VideoPlayerMediaKit.ensureInitialized(linux: true);

  final (prefs, kind, info, os) = await (
    SharedPreferences.getInstance(),
    detectDeviceKind(),
    PackageInfo.fromPlatform(),
    describeOs(),
  ).wait;

  runApp(
    ProviderScope(
      overrides: [
        sharedPreferencesProvider.overrideWithValue(prefs),
        deviceKindProvider.overrideWithValue(kind),
        appVersionProvider.overrideWithValue(info.version),
        osVersionProvider.overrideWithValue(os),
      ],
      child: const TVsraelApp(),
    ),
  );
}

/// Entry point for the background engine started by Android Auto
/// (see `CarDartBridge.kt`). Must live in this library to be found.
@pragma('vm:entry-point')
Future<void> carMain() => runCarBridge();
