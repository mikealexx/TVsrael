import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/constants.dart';
import '../../l10n/strings.dart';
import '../../state/providers.dart';

Future<void> showSettingsSheet(BuildContext context) => showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (_) => const _SettingsSheet(),
    );

class _SettingsSheet extends ConsumerWidget {
  const _SettingsSheet();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = S.of(context);
    final locale = ref.watch(localeProvider);
    final version = ref.watch(appVersionProvider);
    final updated = ref.watch(channelsProvider).value?.updated;

    void open(String url) =>
        launchUrl(Uri.parse(url), mode: LaunchMode.externalApplication);

    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(s.language, style: Theme.of(context).textTheme.titleMedium),
            const SizedBox(height: 8),
            SegmentedButton<String>(
              segments: const [
                ButtonSegment(value: 'he', label: Text('עברית')),
                ButtonSegment(value: 'en', label: Text('English')),
              ],
              selected: {locale.languageCode},
              onSelectionChanged: (v) =>
                  ref.read(localeProvider.notifier).set(v.first),
            ),
            const SizedBox(height: 16),
            const Divider(),
            ListTile(
              leading: const Icon(Icons.info_outline),
              title: Text('${s.version} $version'),
              subtitle: updated == null ? null : Text(updated),
            ),
            ListTile(
              leading: const Icon(Icons.code),
              title: Text(s.sourceCode),
              onTap: () => open(AppConstants.repoUrl),
            ),
            ListTile(
              leading: const Icon(Icons.privacy_tip_outlined),
              title: Text(s.privacyPolicy),
              onTap: () => open(AppConstants.privacyUrl),
            ),
          ],
        ),
      ),
    );
  }
}
