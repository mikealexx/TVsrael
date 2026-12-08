import 'package:material_ui/material_ui.dart';

import '../core/constants.dart';
import '../data/models.dart';

/// Shows a channel logo, trying in order:
/// 1. the copy bundled in the app (`assets/<logo>`),
/// 2. the same path on GitHub (for channels added after this build),
/// 3. the channel name as text.
class ChannelLogo extends StatelessWidget {
  const ChannelLogo({super.key, required this.channel, required this.label});

  final Channel channel;
  final String label;

  @override
  Widget build(BuildContext context) {
    final logo = channel.logo;
    final fallback = _TextLogo(label);
    if (logo == null || logo.isEmpty) return fallback;

    Widget network(String url) => Image.network(
          url,
          fit: BoxFit.contain,
          errorBuilder: (_, _, _) => fallback,
        );

    if (logo.startsWith('http')) return network(logo);
    return Image.asset(
      'assets/$logo',
      fit: BoxFit.contain,
      errorBuilder: (_, _, _) => network('${AppConstants.assetsBaseUrl}/$logo'),
    );
  }
}

class _TextLogo extends StatelessWidget {
  const _TextLogo(this.label);
  final String label;

  @override
  Widget build(BuildContext context) => Center(
        child: Text(
          label,
          textAlign: TextAlign.center,
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(
            color: Colors.black87,
            fontWeight: FontWeight.w800,
            fontSize: 20,
          ),
        ),
      );
}
