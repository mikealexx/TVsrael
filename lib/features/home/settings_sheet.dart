import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/constants.dart';
import '../../l10n/strings.dart';
import '../../state/providers.dart';

Future<void> showSettingsSheet(BuildContext context) => showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      // Let it grow past half the screen: landscape TVs are short.
      isScrollControlled: true,
      constraints: BoxConstraints(
        maxHeight: MediaQuery.sizeOf(context).height * 0.9,
        maxWidth: 640,
      ),
      builder: (_) => const _SettingsSheet(),
    );

class _SettingsSheet extends ConsumerStatefulWidget {
  const _SettingsSheet();

  @override
  ConsumerState<_SettingsSheet> createState() => _SettingsSheetState();
}

class _SettingsSheetState extends ConsumerState<_SettingsSheet> {
  bool _updating = false;
  RefreshOutcome? _outcome;

  Future<void> _updateChannels() async {
    setState(() {
      _updating = true;
      _outcome = null;
    });
    final outcome = await ref.read(channelsProvider.notifier).refresh();
    if (!mounted) return;
    setState(() {
      _updating = false;
      _outcome = outcome;
    });
  }

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final locale = ref.watch(localeProvider);
    final version = ref.watch(appVersionProvider);
    // Watched so the reporting switch appears once the remote list (which
    // carries the relay URL) arrives.
    final updated = ref.watch(channelsProvider).value?.updated;

    void open(String url) =>
        launchUrl(Uri.parse(url), mode: LaunchMode.externalApplication);

    return SafeArea(
      child: SingleChildScrollView(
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
              autofocus: true,
              leading: _updating
                  ? const SizedBox.square(
                      dimension: 24,
                      child: CircularProgressIndicator(strokeWidth: 2.5))
                  : Icon(switch (_outcome) {
                      RefreshOutcome.updated => Icons.check_circle_outline,
                      RefreshOutcome.unchanged => Icons.check_circle_outline,
                      RefreshOutcome.failed => Icons.cloud_off_rounded,
                      null => Icons.sync_rounded,
                    }),
              title: Text(s.updateChannels),
              subtitle: Text(switch (_outcome) {
                _ when _updating => s.updatingChannels,
                RefreshOutcome.updated => s.channelsUpdated,
                RefreshOutcome.unchanged => s.channelsUpToDate,
                RefreshOutcome.failed => s.channelsUpdateFailed,
                null => s.updateChannelsHint,
              }),
              onTap: _updating ? null : _updateChannels,
            ),
            if (ref.watch(reportServiceProvider).available)
              SwitchListTile(
                secondary: const Icon(Icons.campaign_outlined),
                title: Text(s.autoReport),
                subtitle: Text(s.autoReportHint),
                value: ref.watch(autoReportProvider) ?? false,
                onChanged: (v) => ref.read(autoReportProvider.notifier).set(v),
              ),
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
