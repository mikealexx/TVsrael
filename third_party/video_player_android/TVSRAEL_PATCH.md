# Local patch of video_player_android 2.13.0

Copied from pub.dev (without `example/`, `test/` and `pigeons/`) and used
through `dependency_overrides` in the app's `pubspec.yaml`. Changes, all marked
"TVsrael patch":

- `TextureVideoPlayer.kt`, `PlatformViewVideoPlayer.kt`: turn on ExoPlayer's
  decoder fallback.
- `ExoPlayerEventListener.kt`: include the error code and causes in errors.

To update: copy the new version over this folder and reapply those changes. If
the plugin ever offers both, delete this folder and the override.
