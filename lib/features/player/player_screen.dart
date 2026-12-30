import 'dart:async';
import 'dart:io';

import 'package:floating/floating.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:video_player/video_player.dart';
import 'package:wakelock_plus/wakelock_plus.dart';

import '../../core/constants.dart';
import '../../core/device.dart';
import '../../core/theme.dart';
import '../../data/models.dart';
import '../../data/report_service.dart';
import '../../l10n/strings.dart';
import '../../state/providers.dart';
import '../../widgets/channel_logo.dart';
import 'playback_controller.dart';

class PlayerScreen extends ConsumerStatefulWidget {
  const PlayerScreen({
    super.key,
    required this.channels,
    required this.initialIndex,
  });

  final List<Channel> channels;
  final int initialIndex;

  @override
  ConsumerState<PlayerScreen> createState() => _PlayerScreenState();
}

class _PlayerScreenState extends ConsumerState<PlayerScreen>
    with WidgetsBindingObserver {
  late final PlaybackController _playback;
  final _floating = Floating();
  bool _pipAvailable = false;
  bool _suspended = false;

  bool _showInfo = true; // channel name/number banner
  bool _showControls = false; // touch controls
  Timer? _infoTimer;
  Timer? _controlsTimer;
  int _shownChannel = -1;

  PlaybackPhase? _lastPhase;
  _ReportState _reportState = _ReportState.idle;
  bool _consentAsked = false; // ask at most once per session
  final _retryFocus = FocusNode(debugLabel: 'retry');

  bool get _isTv => ref.read(deviceKindProvider) == DeviceKind.tv;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _playback = PlaybackController(
      channels: widget.channels,
      initialIndex: widget.initialIndex,
      resolver: ref.read(streamResolverProvider),
      cache: ref.read(resolvedCacheProvider),
      refreshChannels: _refreshChannels,
      skipStaticSources: discoveryOnly,
    )..addListener(_onPlaybackChanged);
    // Start after the first frame: starting notifies listeners, which update
    // providers, and Riverpod forbids that while the tree is building.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _playback.play();
    });

    WakelockPlus.enable();
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
    if (!_isTv && Platform.isAndroid) {
      SystemChrome.setPreferredOrientations(
          [DeviceOrientation.landscapeLeft, DeviceOrientation.landscapeRight]);
      _floating.isPipAvailable.then((v) {
        if (mounted) setState(() => _pipAvailable = v);
      });
    }
  }

  /// Called by the controller when every source failed: maybe the list on
  /// GitHub already has a fix.
  Future<List<Channel>?> _refreshChannels() async {
    final outcome = await ref.read(channelsProvider.notifier).refresh();
    if (outcome == RefreshOutcome.failed || !mounted) return null;
    return ref.read(channelsProvider).value?.channels;
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _infoTimer?.cancel();
    _controlsTimer?.cancel();
    _retryFocus.dispose();
    _playback
      ..removeListener(_onPlaybackChanged)
      ..dispose();
    WakelockPlus.disable();
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    SystemChrome.setPreferredOrientations(const []);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // `inactive` is also what we get in picture-in-picture, so keep playing
    // then; only release the player once the app is really in background.
    if (state == AppLifecycleState.paused && !_suspended) {
      _suspended = true;
      _playback.suspend();
    } else if (state == AppLifecycleState.resumed && _suspended) {
      _suspended = false;
      _playback.play();
    }
  }

  void _onPlaybackChanged() {
    if (_playback.channelIndex != _shownChannel) {
      _shownChannel = _playback.channelIndex;
      ref.read(lastChannelProvider.notifier).set(_playback.channel.id);
      _reportState = _ReportState.idle;
      _flashInfo();
    }
    final phase = _playback.phase;
    if (phase != _lastPhase) {
      _lastPhase = phase;
      if (phase == PlaybackPhase.error) _onChannelFailed();
    }
  }

  // ---- Reporting -------------------------------------------------------------

  /// Every source failed (and a fresh channel list didn't help): tell the
  /// maintainer, if the user agreed to automatic reports.
  void _onChannelFailed() {
    // Discovery-only builds fail static-only channels on purpose.
    if (discoveryOnly) return;
    if (!ref.read(reportServiceProvider).available) return;
    switch (ref.read(autoReportProvider)) {
      case true:
        _sendReport(automatic: true);
      case null when !_consentAsked:
        _consentAsked = true;
        _askConsent();
      default:
        break;
    }
  }

  Future<void> _askConsent() async {
    final s = S.of(context);
    final yes = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        icon: const Icon(Icons.campaign_outlined),
        title: Text(s.reportConsentTitle),
        content: Text(s.reportConsentBody),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: Text(s.reportConsentNo),
          ),
          FilledButton(
            autofocus: true,
            onPressed: () => Navigator.pop(context, true),
            child: Text(s.reportConsentYes),
          ),
        ],
      ),
    );
    if (!mounted || yes == null) return; // dismissed: ask again next time
    ref.read(autoReportProvider.notifier).set(yes);
    if (yes && _playback.phase == PlaybackPhase.error) {
      _sendReport(automatic: true);
    }
  }

  String get _platform => switch (Platform.operatingSystem) {
        'android' => _isTv ? 'android-tv' : 'android-phone',
        'linux' => 'linux',
        _ => 'other',
      };

  Future<void> _sendReport({required bool automatic}) async {
    final channel = _playback.channel;
    setState(() => _reportState = _ReportState.sending);
    final result = await ref.read(reportServiceProvider).send(ChannelReport(
          channelId: channel.id,
          appVersion: ref.read(appVersionProvider),
          platform: _platform,
          osVersion: ref.read(osVersionProvider),
          sources: channel.sources.length,
          error: _playback.failureSummary ?? _playback.lastError?.toString(),
          automatic: automatic,
        ));
    if (!mounted || _playback.channel.id != channel.id) return;
    setState(() => _reportState = switch (result) {
          ReportResult.sent || ReportResult.alreadyReported =>
            automatic ? _ReportState.autoSent : _ReportState.sent,
          // An automatic attempt failing quietly leaves the button usable.
          ReportResult.failed when automatic => _ReportState.idle,
          ReportResult.failed => _ReportState.failed,
          ReportResult.unavailable => _ReportState.idle,
        });
    // The report button is replaced by a message: keep D-pad focus alive.
    if (_reportState case _ReportState.sent || _ReportState.autoSent) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _retryFocus.context != null) _retryFocus.requestFocus();
      });
    }
  }

  void _flashInfo() {
    _infoTimer?.cancel();
    if (!_showInfo) setState(() => _showInfo = true);
    _infoTimer = Timer(const Duration(seconds: 4), () {
      if (mounted) setState(() => _showInfo = false);
    });
  }

  void _toggleControls() {
    _controlsTimer?.cancel();
    setState(() => _showControls = !_showControls);
    if (_showControls) {
      _controlsTimer = Timer(const Duration(seconds: 5), () {
        if (mounted) setState(() => _showControls = false);
      });
    }
  }

  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
      return KeyEventResult.ignored;
    }
    final key = event.logicalKey;
    final isError = _playback.phase == PlaybackPhase.error;

    if (key == LogicalKeyboardKey.arrowUp ||
        key == LogicalKeyboardKey.channelUp ||
        key == LogicalKeyboardKey.pageUp) {
      _playback.next();
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowDown ||
        key == LogicalKeyboardKey.channelDown ||
        key == LogicalKeyboardKey.pageDown) {
      _playback.previous();
      return KeyEventResult.handled;
    }
    // On the error screen let OK/arrows reach the focused buttons.
    if (isError) return KeyEventResult.ignored;

    if (key == LogicalKeyboardKey.select ||
        key == LogicalKeyboardKey.enter ||
        key == LogicalKeyboardKey.space ||
        key == LogicalKeyboardKey.mediaPlayPause ||
        key == LogicalKeyboardKey.mediaPlay ||
        key == LogicalKeyboardKey.mediaPause) {
      if (event is KeyDownEvent) {
        _playback.togglePause();
        _flashInfo();
      }
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.info ||
        key == LogicalKeyboardKey.contextMenu ||
        key == LogicalKeyboardKey.arrowLeft ||
        key == LogicalKeyboardKey.arrowRight) {
      _flashInfo();
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  void _report() {
    if (ref.read(reportServiceProvider).available) {
      _sendReport(automatic: false);
    } else {
      _openIssueForm();
    }
  }

  /// Fallback when no relay is configured: GitHub's new-issue form.
  void _openIssueForm() {
    final ch = _playback.channel;
    final version = ref.read(appVersionProvider);
    final body = '''
Channel "${ch.nameFor('en')}" (`${ch.id}`) does not play.

Expected Behavior:
The channel plays when selected.

Current Behavior:
All ${ch.sources.length} source(s) failed. Errors: `${_playback.failureSummary ?? _playback.lastError}`

Steps to Reproduce:
1. Open TVsrael $version on ${_isTv ? 'Android TV' : 'Android phone'}
2. Select ${ch.nameFor('en')}
''';
    final uri = Uri.parse('${AppConstants.repoUrl}/issues/new').replace(
      queryParameters: {
        'title': 'bug: ${ch.nameFor('en')} stream not playing',
        'body': body,
      },
    );
    launchUrl(uri, mode: LaunchMode.externalApplication);
  }

  /// Shows only the video while in picture-in-picture. PiP exists only on
  /// Android, and the plugin throws on other platforms.
  Widget _pipAware({required Widget pip, required Widget full}) =>
      Platform.isAndroid
          ? PiPSwitcher(childWhenEnabled: pip, childWhenDisabled: full)
          : full;

  @override
  Widget build(BuildContext context) {
    final player = ListenableBuilder(
      listenable: _playback,
      builder: (context, _) => _VideoSurface(controller: _playback.video),
    );

    return Scaffold(
      backgroundColor: Colors.black,
      body: _pipAware(
        pip: player,
        full: Focus(
          autofocus: true,
          onKeyEvent: _onKey,
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: _toggleControls,
            onVerticalDragEnd: (d) {
              final v = d.primaryVelocity ?? 0;
              if (v < -300) _playback.next();
              if (v > 300) _playback.previous();
            },
            child: ListenableBuilder(
              listenable: _playback,
              builder: (context, _) => Stack(
                fit: StackFit.expand,
                children: [
                  player,
                  if (_playback.isBuffering)
                    const Center(
                        child: CircularProgressIndicator(color: Colors.white)),
                  if (_playback.phase == PlaybackPhase.paused)
                    const Center(
                      child: Icon(Icons.pause_circle_filled_rounded,
                          size: 96, color: Colors.white70),
                    ),
                  if (_playback.phase == PlaybackPhase.error)
                    _ErrorCard(
                      onRetry: _playback.retry,
                      onReport: _report,
                      reportState: _reportState,
                      retryFocus: _retryFocus,
                    ),
                  _ChannelInfo(
                    visible: _showInfo || _showControls,
                    channel: _playback.channel,
                    paused: _playback.phase == PlaybackPhase.paused,
                  ),
                  if (!_isTv)
                    _TouchControls(
                      visible: _showControls,
                      playback: _playback,
                      pipAvailable: _pipAvailable,
                      onPip: () =>
                          _floating.enable(const ImmediatePiP()),
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _VideoSurface extends StatelessWidget {
  const _VideoSurface({required this.controller});
  final VideoPlayerController? controller;

  @override
  Widget build(BuildContext context) {
    final c = controller;
    if (c == null || !c.value.isInitialized) {
      return const ColoredBox(color: Colors.black);
    }
    final ratio = c.value.aspectRatio;
    return ColoredBox(
      color: Colors.black,
      child: Center(
        child: AspectRatio(
          aspectRatio: ratio > 0 ? ratio : 16 / 9,
          // A platform view can take focus; the remote's keys belong to us.
          child: ExcludeFocus(child: VideoPlayer(c, key: ObjectKey(c))),
        ),
      ),
    );
  }
}

class _ChannelInfo extends StatelessWidget {
  const _ChannelInfo({
    required this.visible,
    required this.channel,
    required this.paused,
  });

  final bool visible;
  final Channel channel;
  final bool paused;

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final name = channel.nameFor(s.languageCode);
    return PositionedDirectional(
      top: 24,
      start: 24,
      child: IgnorePointer(
        child: AnimatedOpacity(
          opacity: visible ? 1 : 0,
          duration: const Duration(milliseconds: 250),
          child: Container(
            padding: const EdgeInsets.fromLTRB(10, 10, 18, 10),
            decoration: BoxDecoration(
              color: Colors.black.withValues(alpha: 0.65),
              borderRadius: BorderRadius.circular(16),
            ),
            child: Row(mainAxisSize: MainAxisSize.min, children: [
              Container(
                width: 56,
                height: 56,
                padding: const EdgeInsets.all(6),
                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(10),
                ),
                child: ChannelLogo(channel: channel, label: name),
              ),
              const SizedBox(width: 14),
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    [if (channel.number != null) '${channel.number}', name]
                        .join('  ·  '),
                    style: const TextStyle(
                        fontSize: 20, fontWeight: FontWeight.w700),
                  ),
                  const SizedBox(height: 4),
                  Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                    decoration: BoxDecoration(
                      color: paused ? Colors.white24 : AppColors.live,
                      borderRadius: BorderRadius.circular(4),
                    ),
                    child: Text(
                      s.live,
                      style: const TextStyle(
                          fontSize: 12, fontWeight: FontWeight.w800),
                    ),
                  ),
                ],
              ),
            ]),
          ),
        ),
      ),
    );
  }
}

class _TouchControls extends StatelessWidget {
  const _TouchControls({
    required this.visible,
    required this.playback,
    required this.pipAvailable,
    required this.onPip,
  });

  final bool visible;
  final PlaybackController playback;
  final bool pipAvailable;
  final VoidCallback onPip;

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    return IgnorePointer(
      ignoring: !visible,
      child: AnimatedOpacity(
        opacity: visible ? 1 : 0,
        duration: const Duration(milliseconds: 200),
        child: Stack(children: [
          PositionedDirectional(
            top: 16,
            end: 16,
            child: Row(children: [
              if (pipAvailable)
                IconButton.filledTonal(
                  tooltip: s.pictureInPicture,
                  icon: const Icon(Icons.picture_in_picture_alt_rounded),
                  onPressed: onPip,
                ),
              const SizedBox(width: 8),
              IconButton.filledTonal(
                tooltip: s.back,
                icon: const Icon(Icons.close_rounded),
                onPressed: () => Navigator.of(context).maybePop(),
              ),
            ]),
          ),
          Align(
            alignment: Alignment.bottomCenter,
            child: Padding(
              padding: const EdgeInsets.only(bottom: 24),
              // Media controls keep left-to-right order in Hebrew too:
              // previous on the left, next on the right, like the icons.
              child: Row(
                  mainAxisSize: MainAxisSize.min,
                  textDirection: TextDirection.ltr,
                  children: [
                IconButton.filledTonal(
                  tooltip: s.previousChannel,
                  iconSize: 32,
                  icon: const Icon(Icons.skip_previous_rounded),
                  onPressed: playback.previous,
                ),
                const SizedBox(width: 24),
                IconButton.filled(
                  tooltip: s.playPause,
                  iconSize: 44,
                  icon: Icon(playback.phase == PlaybackPhase.paused
                      ? Icons.play_arrow_rounded
                      : Icons.pause_rounded),
                  onPressed: playback.togglePause,
                ),
                const SizedBox(width: 24),
                IconButton.filledTonal(
                  tooltip: s.nextChannel,
                  iconSize: 32,
                  icon: const Icon(Icons.skip_next_rounded),
                  onPressed: playback.next,
                ),
              ]),
            ),
          ),
        ]),
      ),
    );
  }
}

enum _ReportState { idle, sending, sent, autoSent, failed }

class _ErrorCard extends StatelessWidget {
  const _ErrorCard({
    required this.onRetry,
    required this.onReport,
    required this.reportState,
    required this.retryFocus,
  });
  final VoidCallback onRetry;
  final VoidCallback onReport;
  final _ReportState reportState;
  final FocusNode retryFocus;

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    return Center(
      child: Container(
        constraints: const BoxConstraints(maxWidth: 440),
        margin: const EdgeInsets.all(24),
        padding: const EdgeInsets.all(24),
        decoration: BoxDecoration(
          color: AppColors.surface,
          borderRadius: BorderRadius.circular(20),
        ),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          const Icon(Icons.tv_off_rounded, size: 48, color: Colors.white54),
          const SizedBox(height: 12),
          Text(s.playbackError,
              textAlign: TextAlign.center,
              style: Theme.of(context).textTheme.titleMedium),
          const SizedBox(height: 6),
          Text(s.playbackErrorDetails,
              textAlign: TextAlign.center,
              style: const TextStyle(color: Colors.white60)),
          const SizedBox(height: 20),
          Wrap(spacing: 12, runSpacing: 8, alignment: WrapAlignment.center, children: [
            FilledButton.icon(
              autofocus: true,
              focusNode: retryFocus,
              onPressed: onRetry,
              icon: const Icon(Icons.refresh_rounded),
              label: Text(s.retry),
            ),
            if (reportState
                case _ReportState.idle ||
                    _ReportState.sending ||
                    _ReportState.failed)
              OutlinedButton.icon(
                onPressed:
                    reportState == _ReportState.sending ? null : onReport,
                icon: reportState == _ReportState.sending
                    ? const SizedBox.square(
                        dimension: 18,
                        child: CircularProgressIndicator(strokeWidth: 2))
                    : const Icon(Icons.flag_outlined),
                label: Text(reportState == _ReportState.sending
                    ? s.reportSending
                    : s.reportBroken),
              ),
          ]),
          if (switch (reportState) {
            _ReportState.sent => s.reportSent,
            _ReportState.autoSent => s.reportAutoSent,
            _ReportState.failed => s.reportFailed,
            _ => null,
          }
              case final message?) ...[
            const SizedBox(height: 16),
            Row(mainAxisSize: MainAxisSize.min, children: [
              Icon(
                reportState == _ReportState.failed
                    ? Icons.error_outline_rounded
                    : Icons.check_circle_rounded,
                size: 20,
                color: reportState == _ReportState.failed
                    ? Colors.orangeAccent
                    : Colors.greenAccent,
              ),
              const SizedBox(width: 8),
              Flexible(
                child: Text(message,
                    style: const TextStyle(color: Colors.white70)),
              ),
            ]),
          ],
        ]),
      ),
    );
  }
}
