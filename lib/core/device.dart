import 'dart:io';

import 'package:device_info_plus/device_info_plus.dart';

enum DeviceKind { phone, tv }

/// Force the TV layout, e.g. on the desktop:
/// `flutter run -d linux --dart-define=TVSRAEL_TV=true`
const _forceTv = bool.fromEnvironment('TVSRAEL_TV');

/// Android TV devices advertise the "leanback" system feature.
Future<DeviceKind> detectDeviceKind() async {
  if (_forceTv) return DeviceKind.tv;
  if (!Platform.isAndroid) return DeviceKind.phone;
  try {
    final info = await DeviceInfoPlugin().androidInfo;
    final features = info.systemFeatures;
    if (features.contains('android.software.leanback') ||
        features.contains('android.hardware.type.television')) {
      return DeviceKind.tv;
    }
  } catch (_) {
    // Fall back to phone UI.
  }
  return DeviceKind.phone;
}

/// Short OS description for bug reports, e.g. "Android 12 (SDK 31)".
Future<String> describeOs() async {
  try {
    if (Platform.isAndroid) {
      final v = (await DeviceInfoPlugin().androidInfo).version;
      return 'Android ${v.release} (SDK ${v.sdkInt})';
    }
  } catch (_) {
    // Fall through.
  }
  return Platform.operatingSystem;
}
