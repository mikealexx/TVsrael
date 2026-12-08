import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/constants.dart';
import '../../core/device.dart';
import '../../core/theme.dart';
import '../../data/models.dart';
import '../../l10n/strings.dart';
import '../../state/providers.dart';
import '../../widgets/channel_logo.dart';
import '../player/player_screen.dart';
import 'channel_card.dart';
import 'settings_sheet.dart';

class HomeScreen extends ConsumerStatefulWidget {
  const HomeScreen({super.key});

  @override
  ConsumerState<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends ConsumerState<HomeScreen> {
  DateTime? _lastBackPress;
  late final AppLifecycleListener _lifecycle;

  @override
  void initState() {
    super.initState();
    // TV apps can stay open for days: pick up channel fixes on return.
    _lifecycle = AppLifecycleListener(
      onResume: () => ref
          .read(channelsProvider.notifier)
          .refreshIfStale(const Duration(minutes: 30)),
    );
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    super.dispose();
  }

  bool get _isTv => ref.read(deviceKindProvider) == DeviceKind.tv;

  void _open(List<Channel> channels, Channel channel) {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => PlayerScreen(
          channels: channels,
          initialIndex: channels.indexOf(channel),
        ),
      ),
    );
  }

  void _toggleFavorite(Channel channel) {
    final s = S.of(context);
    final added = ref.read(favoritesProvider.notifier).toggle(channel.id);
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(
        content: Text(
          '${channel.nameFor(s.languageCode)} — '
          '${added ? s.addedToFavorites : s.removedFromFavorites}',
        ),
        duration: const Duration(seconds: 2),
      ));
  }

  /// TV: "press back twice to exit". Phones use normal back behavior.
  void _onBackOnTv() {
    final now = DateTime.now();
    if (_lastBackPress != null &&
        now.difference(_lastBackPress!) < const Duration(seconds: 2)) {
      SystemNavigator.pop();
      return;
    }
    _lastBackPress = now;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(
        content: Text(S.of(context).pressBackAgain),
        duration: const Duration(seconds: 2),
      ));
  }

  @override
  Widget build(BuildContext context) {
    final channels = ref.watch(channelsProvider);
    return PopScope(
      canPop: !_isTv,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _onBackOnTv();
      },
      child: Scaffold(
        body: SafeArea(
          child: switch (channels) {
            AsyncData(:final value) => _content(value.channels),
            AsyncError() => _ErrorView(
                onRetry: () => ref.invalidate(channelsProvider),
              ),
            _ => const Center(child: CircularProgressIndicator()),
          },
        ),
      ),
    );
  }

  Widget _content(List<Channel> all) {
    final s = S.of(context);
    final lang = s.languageCode;
    final isTv = _isTv;
    final favIds = ref.watch(favoritesProvider);
    final lastId = ref.watch(lastChannelProvider);
    final byId = {for (final c in all) c.id: c};
    final favorites = [for (final id in favIds) ?byId[id]];
    final last = lastId == null ? null : byId[lastId];

    Widget grid(List<Channel> list, {bool autofocusFirst = false}) =>
        SliverLayoutBuilder(builder: (context, constraints) {
          final width = constraints.crossAxisExtent;
          final cols = (width / (isTv ? 190 : 120)).floor().clamp(3, 7);
          const spacing = 18.0;
          final itemW = (width - spacing * (cols - 1)) / cols;
          return SliverGrid(
            gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
              crossAxisCount: cols,
              mainAxisSpacing: spacing,
              crossAxisSpacing: spacing,
              childAspectRatio: itemW / (itemW + 30),
            ),
            delegate: SliverChildBuilderDelegate(
              childCount: list.length,
              (context, i) {
                final c = list[i];
                return ChannelCard(
                  channel: c,
                  label: c.nameFor(lang),
                  isFavorite: favIds.contains(c.id),
                  autofocus: isTv && autofocusFirst && i == 0 && last == null,
                  onOpen: () => _open(all, c),
                  onToggleFavorite: () => _toggleFavorite(c),
                );
              },
            ),
          );
        });

    final hPad = isTv ? 48.0 : 20.0;
    final scroll = CustomScrollView(
      slivers: [
        SliverPadding(
          padding: EdgeInsets.fromLTRB(hPad, isTv ? 28 : 12, hPad, 0),
          sliver: SliverList.list(children: [
            _Header(onSettings: () => showSettingsSheet(context)),
            if (ref.watch(updateAvailableProvider)) const _UpdateBanner(),
            if (last != null)
              _ContinueWatching(
                channel: last,
                label: last.nameFor(lang),
                autofocus: isTv,
                onTap: () => _open(all, last),
              ),
          ]),
        ),
        if (favorites.isNotEmpty) ...[
          _SectionTitle(s.favorites, hPad: hPad),
          SliverPadding(
            padding: EdgeInsets.symmetric(horizontal: hPad),
            sliver: grid(favorites, autofocusFirst: true),
          ),
        ],
        _SectionTitle(s.allChannels, hPad: hPad),
        SliverPadding(
          padding: EdgeInsets.symmetric(horizontal: hPad),
          sliver: grid(all, autofocusFirst: favorites.isEmpty),
        ),
        SliverPadding(
          padding: EdgeInsets.fromLTRB(hPad, 32, hPad, 24),
          sliver: SliverToBoxAdapter(
            child: Column(children: [
              if (favorites.isEmpty && !isTv)
                Padding(
                  padding: const EdgeInsets.only(bottom: 12),
                  child: Text(s.favoritesHint,
                      textAlign: TextAlign.center,
                      style: const TextStyle(color: Colors.white54)),
                ),
              Text(s.disclaimer,
                  textAlign: TextAlign.center,
                  style: const TextStyle(color: Colors.white30, fontSize: 12)),
            ]),
          ),
        ),
      ],
    );

    if (isTv) return scroll;
    return RefreshIndicator(
      onRefresh: () => ref.read(channelsProvider.notifier).refresh(),
      child: scroll,
    );
  }
}

class _Header extends StatelessWidget {
  const _Header({required this.onSettings});
  final VoidCallback onSettings;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Row(
        children: [
          Image.asset(
            'assets/images/logo_wordmark.png',
            height: 40,
            color: Colors.white,
            semanticLabel: 'TVsrael',
          ),
          const Spacer(),
          IconButton(
            tooltip: S.of(context).settings,
            icon: const Icon(Icons.settings_outlined),
            onPressed: onSettings,
          ),
        ],
      ),
    );
  }
}

class _SectionTitle extends StatelessWidget {
  const _SectionTitle(this.text, {required this.hPad});
  final String text;
  final double hPad;

  @override
  Widget build(BuildContext context) => SliverPadding(
        padding: EdgeInsets.fromLTRB(hPad, 24, hPad, 14),
        sliver: SliverToBoxAdapter(
          child: Text(
            text,
            style: Theme.of(context)
                .textTheme
                .titleLarge
                ?.copyWith(fontWeight: FontWeight.w700),
          ),
        ),
      );
}

class _ContinueWatching extends StatefulWidget {
  const _ContinueWatching({
    required this.channel,
    required this.label,
    required this.onTap,
    this.autofocus = false,
  });

  final Channel channel;
  final String label;
  final VoidCallback onTap;
  final bool autofocus;

  @override
  State<_ContinueWatching> createState() => _ContinueWatchingState();
}

class _ContinueWatchingState extends State<_ContinueWatching> {
  bool _focused = false;

  @override
  Widget build(BuildContext context) {
    final radius = BorderRadius.circular(16);
    return Padding(
      padding: const EdgeInsets.only(top: 12),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 150),
        decoration: BoxDecoration(
          color: AppColors.surface,
          borderRadius: radius,
          border: Border.all(
            color: _focused ? AppColors.focus : Colors.transparent,
            width: 3,
          ),
        ),
        child: Material(
          type: MaterialType.transparency,
          child: InkWell(
            autofocus: widget.autofocus,
            onTap: widget.onTap,
            onFocusChange: (f) => setState(() => _focused = f),
            focusColor: Colors.transparent,
            borderRadius: radius,
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Row(children: [
                Container(
                  width: 56,
                  height: 56,
                  padding: const EdgeInsets.all(6),
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: ChannelLogo(channel: widget.channel, label: widget.label),
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(S.of(context).continueWatching,
                          style: const TextStyle(color: Colors.white60)),
                      Text(widget.label,
                          style: Theme.of(context)
                              .textTheme
                              .titleMedium
                              ?.copyWith(fontWeight: FontWeight.w700)),
                    ],
                  ),
                ),
                const Icon(Icons.play_circle_fill_rounded,
                    size: 40, color: AppColors.accent),
              ]),
            ),
          ),
        ),
      ),
    );
  }
}

class _UpdateBanner extends StatelessWidget {
  const _UpdateBanner();

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: Card(
        color: AppColors.accent.withValues(alpha: 0.2),
        child: ListTile(
          leading: const Icon(Icons.system_update_rounded),
          title: Text(s.updateAvailable),
          trailing: TextButton(
            onPressed: () => launchUrl(Uri.parse(AppConstants.releasesUrl),
                mode: LaunchMode.externalApplication),
            child: Text(s.download),
          ),
        ),
      ),
    );
  }
}

class _ErrorView extends StatelessWidget {
  const _ErrorView({required this.onRetry});
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    return Center(
      child: Column(mainAxisSize: MainAxisSize.min, children: [
        const Icon(Icons.wifi_off_rounded, size: 56, color: Colors.white54),
        const SizedBox(height: 12),
        Text(s.loadError),
        const SizedBox(height: 16),
        FilledButton(autofocus: true, onPressed: onRetry, child: Text(s.retry)),
      ]),
    );
  }
}
