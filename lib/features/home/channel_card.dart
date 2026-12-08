import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/theme.dart';
import '../../data/models.dart';
import '../../widgets/channel_logo.dart';

/// A channel tile: logo on a white card with the name below.
///
/// Works with touch (tap / long-press) and with a TV remote (focus ring,
/// OK to open, menu key to toggle favorite).
class ChannelCard extends StatefulWidget {
  const ChannelCard({
    super.key,
    required this.channel,
    required this.label,
    required this.isFavorite,
    required this.onOpen,
    required this.onToggleFavorite,
    this.autofocus = false,
  });

  final Channel channel;
  final String label;
  final bool isFavorite;
  final VoidCallback onOpen;
  final VoidCallback onToggleFavorite;
  final bool autofocus;

  @override
  State<ChannelCard> createState() => _ChannelCardState();
}

class _ChannelCardState extends State<ChannelCard> {
  bool _focused = false;

  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    if (event is KeyDownEvent &&
        event.logicalKey == LogicalKeyboardKey.contextMenu) {
      widget.onToggleFavorite();
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Semantics(
      button: true,
      label: widget.label,
      child: Focus(
        canRequestFocus: false,
        skipTraversal: true,
        onKeyEvent: _onKey,
        child: InkWell(
          autofocus: widget.autofocus,
          onTap: widget.onOpen,
          onLongPress: widget.onToggleFavorite,
          onFocusChange: (f) => setState(() => _focused = f),
          borderRadius: BorderRadius.circular(18),
          focusColor: Colors.transparent,
          child: AnimatedScale(
            scale: _focused ? 1.08 : 1.0,
            duration: const Duration(milliseconds: 150),
            curve: Curves.easeOut,
            child: Column(
              children: [
                Expanded(
                  child: AnimatedContainer(
                    duration: const Duration(milliseconds: 150),
                    decoration: BoxDecoration(
                      color: Colors.white,
                      borderRadius: BorderRadius.circular(18),
                      border: Border.all(
                        color: _focused ? AppColors.focus : Colors.transparent,
                        width: 3,
                      ),
                      boxShadow: [
                        if (_focused)
                          BoxShadow(
                            color: AppColors.accent.withValues(alpha: 0.6),
                            blurRadius: 22,
                            spreadRadius: 2,
                          ),
                      ],
                    ),
                    child: Stack(
                      children: [
                        Positioned.fill(
                          child: Padding(
                            padding: const EdgeInsets.all(14),
                            child: ChannelLogo(
                              channel: widget.channel,
                              label: widget.label,
                            ),
                          ),
                        ),
                        if (widget.isFavorite)
                          const PositionedDirectional(
                            top: 6,
                            end: 6,
                            child: Icon(Icons.star_rounded,
                                color: Color(0xFFFFB300), size: 22),
                          ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 8),
                Text(
                  widget.label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: _focused ? Colors.white : Colors.white70,
                    fontWeight: _focused ? FontWeight.w700 : FontWeight.w500,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
