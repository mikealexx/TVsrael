package com.mikealexx.tvsrael.car

import android.app.Presentation
import android.content.Context
import android.graphics.Color
import android.graphics.drawable.GradientDrawable
import android.hardware.display.DisplayManager
import android.hardware.display.VirtualDisplay
import android.util.TypedValue
import android.view.Gravity
import android.view.View
import android.widget.FrameLayout
import android.widget.TextView
import androidx.annotation.OptIn
import androidx.car.app.SurfaceContainer
import androidx.media3.common.AudioAttributes
import androidx.media3.common.C
import androidx.media3.common.ForwardingPlayer
import androidx.media3.common.MediaItem
import androidx.media3.common.MediaMetadata
import androidx.media3.common.MimeTypes
import androidx.media3.common.Player
import androidx.media3.common.util.UnstableApi
import androidx.media3.datasource.DefaultHttpDataSource
import androidx.media3.exoplayer.ExoPlayer
import androidx.media3.exoplayer.hls.HlsMediaSource
import androidx.media3.session.MediaSession
import androidx.media3.ui.AspectRatioFrameLayout
import androidx.media3.ui.PlayerView

/**
 * Plays a live HLS stream and draws it on the car display.
 *
 * The car hands us a raw [android.view.Surface]. To get normal Android
 * views on it (aspect-ratio-correct video plus a status message) we put a
 * private [VirtualDisplay] on that surface and show a [Presentation] on it.
 *
 * When video is not allowed (car moving, or speed unknown) the video track
 * is disabled entirely, so only audio plays and no video data is downloaded.
 */
@OptIn(UnstableApi::class)
class CarVideoPlayer(
    private val context: Context,
    onNext: () -> Unit,
    onPrevious: () -> Unit,
) {
    val player: ExoPlayer = ExoPlayer.Builder(context).build().apply {
        setAudioAttributes(
            AudioAttributes.Builder()
                .setUsage(C.USAGE_MEDIA)
                .setContentType(C.AUDIO_CONTENT_TYPE_MOVIE)
                .build(),
            /* handleAudioFocus= */ true,
        )
    }

    /**
     * Steering-wheel and car media buttons go to the active media session.
     * There's no playlist and a live stream can't seek, so "next" and
     * "previous" change channel instead; play/pause goes straight to the
     * player.
     */
    private val session: MediaSession = MediaSession.Builder(
        context,
        object : ForwardingPlayer(player) {
            private val extra = listOf(
                Player.COMMAND_SEEK_TO_NEXT,
                Player.COMMAND_SEEK_TO_NEXT_MEDIA_ITEM,
                Player.COMMAND_SEEK_TO_PREVIOUS,
                Player.COMMAND_SEEK_TO_PREVIOUS_MEDIA_ITEM,
            )

            override fun getAvailableCommands(): Player.Commands =
                super.getAvailableCommands().buildUpon().addAll(*extra.toIntArray()).build()

            override fun isCommandAvailable(command: Int): Boolean =
                command in extra || super.isCommandAvailable(command)

            override fun seekToNext() = onNext()
            override fun seekToNextMediaItem() = onNext()
            override fun seekToPrevious() = onPrevious()
            override fun seekToPreviousMediaItem() = onPrevious()
        },
    ).setId("tvsrael-car").build()

    private var display: VirtualDisplay? = null
    private var presentation: Presentation? = null
    private var playerView: PlayerView? = null
    private var messageView: TextView? = null

    private var videoAllowed = false
    private var message: String? = null

    fun attach(container: SurfaceContainer) {
        detach()
        val surface = container.surface ?: return
        if (container.width <= 0 || container.height <= 0) return
        val dm = context.getSystemService(DisplayManager::class.java)
        val vd = dm.createVirtualDisplay(
            "TVsrael", container.width, container.height, container.dpi, surface, 0,
        )
        display = vd
        presentation = Presentation(context, vd.display).apply {
            setContentView(buildLayout(this.context))
            show()
        }
        render()
    }

    fun detach() {
        playerView?.player = null
        playerView = null
        messageView = null
        presentation?.dismiss()
        presentation = null
        display?.release()
        display = null
    }

    fun play(url: String, headers: Map<String, String>, userAgent: String, title: String) {
        val http = DefaultHttpDataSource.Factory()
            .setUserAgent(userAgent)
            .setDefaultRequestProperties(headers)
            .setAllowCrossProtocolRedirects(true)
        val item = MediaItem.Builder()
            .setUri(url)
            .setMimeType(MimeTypes.APPLICATION_M3U8)
            // Shown by the car / phone as the "track" title.
            .setMediaMetadata(
                MediaMetadata.Builder().setTitle(title).setArtist("TVsrael").build(),
            )
            .build()
        val source = HlsMediaSource.Factory(http).createMediaSource(item)
        player.setMediaSource(source)
        player.prepare()
        player.playWhenReady = true
    }

    fun stop() = player.stop()

    fun togglePause() {
        player.playWhenReady = !player.playWhenReady
    }

    /** Only ever true while the car reports it is standing still. */
    fun setVideoAllowed(allowed: Boolean) {
        if (allowed == videoAllowed) return
        videoAllowed = allowed
        player.trackSelectionParameters = player.trackSelectionParameters.buildUpon()
            .setTrackTypeDisabled(C.TRACK_TYPE_VIDEO, !allowed)
            .build()
        render()
    }

    /** Status text over the video area; null hides it. */
    fun setMessage(text: String?) {
        message = text
        render()
    }

    fun release() {
        detach()
        session.release()
        player.release()
    }

    private fun render() {
        playerView?.let { view ->
            view.player = if (videoAllowed) player else null
            view.visibility = if (videoAllowed) View.VISIBLE else View.INVISIBLE
        }
        messageView?.let { view ->
            view.text = message
            view.visibility = if (message.isNullOrEmpty()) View.GONE else View.VISIBLE
        }
    }

    private fun buildLayout(ctx: Context): View {
        fun dp(v: Float) = TypedValue.applyDimension(
            TypedValue.COMPLEX_UNIT_DIP, v, ctx.resources.displayMetrics,
        ).toInt()

        val root = FrameLayout(ctx).apply { setBackgroundColor(Color.BLACK) }
        val video = PlayerView(ctx).apply {
            useController = false
            resizeMode = AspectRatioFrameLayout.RESIZE_MODE_FIT
            setShutterBackgroundColor(Color.BLACK)
            setShowBuffering(PlayerView.SHOW_BUFFERING_NEVER)
        }
        root.addView(video, FrameLayout.LayoutParams(
            FrameLayout.LayoutParams.MATCH_PARENT, FrameLayout.LayoutParams.MATCH_PARENT,
        ))
        val text = TextView(ctx).apply {
            setTextColor(Color.WHITE)
            setTextSize(TypedValue.COMPLEX_UNIT_SP, 22f)
            gravity = Gravity.CENTER
            setPadding(dp(24f), dp(16f), dp(24f), dp(16f))
            background = GradientDrawable().apply {
                setColor(0xCC161B26.toInt())
                cornerRadius = dp(16f).toFloat()
            }
        }
        root.addView(text, FrameLayout.LayoutParams(
            FrameLayout.LayoutParams.WRAP_CONTENT, FrameLayout.LayoutParams.WRAP_CONTENT,
            Gravity.CENTER,
        ).apply { setMargins(dp(48f), dp(48f), dp(48f), dp(48f)) })
        playerView = video
        messageView = text
        return root
    }

    val isPlaying: Boolean
        get() = player.playWhenReady && player.playbackState != Player.STATE_IDLE
}
