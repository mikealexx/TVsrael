import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import 'core/theme.dart';
import 'features/home/home_screen.dart';
import 'l10n/strings.dart';
import 'state/providers.dart';

class TVsraelApp extends ConsumerWidget {
  const TVsraelApp({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return MaterialApp(
      title: 'TVsrael',
      debugShowCheckedModeBanner: false,
      theme: buildTheme(),
      locale: ref.watch(localeProvider),
      supportedLocales: S.supportedLocales,
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      // Remote-control "OK" / D-pad center activates the focused widget.
      shortcuts: {
        ...WidgetsApp.defaultShortcuts,
        const SingleActivator(LogicalKeyboardKey.select): const ActivateIntent(),
      },
      home: const HomeScreen(),
    );
  }
}
