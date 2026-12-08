import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:tvsrael/app.dart';
import 'package:tvsrael/core/device.dart';
import 'package:tvsrael/data/channel_repository.dart';
import 'package:tvsrael/features/home/channel_card.dart';
import 'package:tvsrael/state/providers.dart';

import '../helpers.dart';

Future<SharedPreferences> _pumpApp(
  WidgetTester tester, {
  DeviceKind kind = DeviceKind.phone,
  Map<String, Object> prefs = const {},
  String? remote,
}) async {
  SharedPreferences.setMockInitialValues(prefs);
  final sp = await SharedPreferences.getInstance();
  await tester.pumpWidget(ProviderScope(
    overrides: [
      sharedPreferencesProvider.overrideWithValue(sp),
      deviceKindProvider.overrideWithValue(kind),
      channelRepositoryProvider.overrideWithValue(ChannelRepository(
        dio: fakeDio({
          if (remote != null) 'https://remote': (_) => (200, remote),
        }),
        prefs: sp,
        loadBundled: () async => sampleConfig,
        remoteUrl: 'https://remote/channels.json',
      )),
    ],
    child: const TVsraelApp(),
  ));
  await tester.pumpAndSettle();
  return sp;
}

String? _focusedCardLabel() {
  final ctx = FocusManager.instance.primaryFocus?.context;
  return ctx?.findAncestorWidgetOfExactType<ChannelCard>()?.label;
}

void main() {
  testWidgets('shows all channels with Hebrew names by default', (tester) async {
    await _pumpApp(tester);
    expect(find.text('כל הערוצים'), findsOneWidget);
    expect(find.byType(ChannelCard), findsNWidgets(3));
    expect(find.text('א'), findsWidgets);
    expect(find.text('מועדפים'), findsNothing);
  });

  testWidgets('long-press adds a favorite section and persists it', (tester) async {
    final sp = await _pumpApp(tester);
    await tester.longPress(find.byType(ChannelCard).at(1));
    await tester.pumpAndSettle();
    expect(find.text('מועדפים'), findsOneWidget);
    expect(find.byType(ChannelCard), findsNWidgets(4));
    expect(sp.getStringList('favorites'), ['b']);
  });

  testWidgets('English locale from saved preference', (tester) async {
    await _pumpApp(tester, prefs: {'language': 'en'});
    expect(find.text('All channels'), findsOneWidget);
    expect(find.text('A'), findsWidgets);
  });

  testWidgets('continue-watching shortcut for the last channel', (tester) async {
    await _pumpApp(tester, prefs: {'last_channel': 'c'});
    expect(find.text('המשך צפייה'), findsOneWidget);
  });

  testWidgets('TV: first channel is focused and D-pad moves focus', (tester) async {
    await _pumpApp(tester, kind: DeviceKind.tv);
    expect(_focusedCardLabel(), 'א');

    // Hebrew is RTL, so the next card is to the left.
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
    await tester.pumpAndSettle();
    expect(_focusedCardLabel(), 'ב');
  });

  testWidgets('TV: menu key toggles favorite on the focused card', (tester) async {
    final sp = await _pumpApp(tester, kind: DeviceKind.tv);
    await tester.sendKeyEvent(LogicalKeyboardKey.contextMenu);
    await tester.pumpAndSettle();
    expect(sp.getStringList('favorites'), ['a']);
  });

  testWidgets('settings: update channel list reports the result', (tester) async {
    await _pumpApp(tester, remote: sampleConfig);
    await tester.tap(find.byIcon(Icons.settings_outlined));
    await tester.pumpAndSettle();
    await tester.tap(find.text('עדכון רשימת הערוצים'));
    await tester.pumpAndSettle();
    expect(find.text('רשימת הערוצים כבר מעודכנת'), findsOneWidget);
  });

  testWidgets('settings: failed update says so', (tester) async {
    await _pumpApp(tester);
    await tester.tap(find.byIcon(Icons.settings_outlined));
    await tester.pumpAndSettle();
    await tester.tap(find.text('עדכון רשימת הערוצים'));
    await tester.pumpAndSettle();
    expect(find.text('לא ניתן לעדכן כרגע — נסו שוב מאוחר יותר'), findsOneWidget);
  });

  testWidgets('settings: auto-report switch appears with a relay and persists',
      (tester) async {
    final withRelay = sampleConfig.replaceFirst(
        '"schema": 2,', '"schema": 2, "reportUrl": "https://relay/report",');
    final sp = await _pumpApp(tester, remote: withRelay);
    await tester.tap(find.byIcon(Icons.settings_outlined));
    await tester.pumpAndSettle();
    final toggle = find.text('דיווח אוטומטי על תקלות');
    expect(toggle, findsOneWidget);
    await tester.tap(toggle);
    await tester.pumpAndSettle();
    expect(sp.getBool('auto_report'), isTrue);
  });

  testWidgets('settings: no auto-report switch without a relay', (tester) async {
    await _pumpApp(tester, remote: sampleConfig);
    await tester.tap(find.byIcon(Icons.settings_outlined));
    await tester.pumpAndSettle();
    expect(find.text('דיווח אוטומטי על תקלות'), findsNothing);
  });
}
