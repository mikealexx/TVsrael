abstract final class AppConstants {
  static const repoUrl = 'https://github.com/mikealexx/TVsrael';
  static const releasesUrl = '$repoUrl/releases/latest';
  static const privacyUrl = '$repoUrl/blob/main/PRIVACY.md';

  static const _rawBase =
      'https://raw.githubusercontent.com/mikealexx/TVsrael/main/assets';

  /// Remote channel list. Edit `assets/channels.json` on `main` to update
  /// every installed app without a release.
  static const channelsUrl = '$_rawBase/channels.json';

  /// Base URL for logos referenced with a relative path in the config, used
  /// when the logo isn't bundled in this build of the app.
  static const assetsBaseUrl = _rawBase;

  static const userAgent =
      'Mozilla/5.0 (Linux; Android 14) AppleWebKit/537.36 (KHTML, like Gecko) '
      'Chrome/149.0.0.0 Mobile Safari/537.36';
}
