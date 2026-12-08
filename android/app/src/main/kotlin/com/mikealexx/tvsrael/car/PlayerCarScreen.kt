package com.mikealexx.tvsrael.car

import android.content.pm.PackageManager
import android.os.Handler
import android.os.Looper
import android.util.Log
import androidx.car.app.AppManager
import androidx.car.app.CarContext
import androidx.car.app.Screen
import androidx.car.app.SurfaceCallback
import androidx.car.app.SurfaceContainer
import androidx.car.app.hardware.CarHardwareManager
import androidx.car.app.hardware.common.CarValue
import androidx.car.app.hardware.common.OnCarDataAvailableListener
import androidx.car.app.hardware.info.Speed
import androidx.car.app.model.Action
import androidx.car.app.model.ActionStrip
import androidx.car.app.model.CarIcon
import androidx.car.app.model.Template
import androidx.car.app.navigation.model.NavigationTemplate
import androidx.car.app.versioning.CarAppApiLevels
import androidx.core.content.ContextCompat
import androidx.core.graphics.drawable.IconCompat
import androidx.lifecycle.DefaultLifecycleObserver
import androidx.lifecycle.LifecycleOwner
import androidx.media3.common.PlaybackException
import androidx.media3.common.Player
import com.mikealexx.tvsrael.R
import kotlin.math.abs

/**
 * The car screen: video (or a status message) fills the display, with an
 * action strip for the channel list, previous, play/pause and next.
 *
 * Safety rule: video is drawn only while the car reports a speed of ~0.
 * While moving, or if the car doesn't share its speed, the channel keeps
 * playing as audio only, with a message where the video would be.
 */
class PlayerCarScreen(carContext: CarContext) : Screen(carContext), DefaultLifecycleObserver {
    private val bridge = CarDartBridge(carContext)
    private val video = CarVideoPlayer(
        carContext,
        onNext = { tune(index + 1) },
        onPrevious = { tune(index - 1) },
    )
    private val handler = Handler(Looper.getMainLooper())

    private var labels: Map<String, String> = emptyMap()
    private var channels: List<CarChannel> = emptyList()
    private var userAgent = "TVsrael"

    private var index = -1
    private var sourceIndex = 0
    private var generation = 0 // bumps on every tune; stale callbacks are dropped
    private var status: String? = null

    private var speedKnown = false
    private var parked = false
    private var speedListener: OnCarDataAvailableListener<Speed>? = null

    private val surfaceCallback = object : SurfaceCallback {
        override fun onSurfaceAvailable(surfaceContainer: SurfaceContainer) =
            video.attach(surfaceContainer)

        override fun onSurfaceDestroyed(surfaceContainer: SurfaceContainer) = video.detach()
    }

    private val playerListener = object : Player.Listener {
        override fun onPlaybackStateChanged(playbackState: Int) {
            if (playbackState == Player.STATE_READY) {
                handler.removeCallbacks(openTimeout)
                setStatus(null)
            }
        }

        override fun onPlayerError(error: PlaybackException) {
            Log.w(TAG, "playback failed", error)
            sourceFailed()
        }

        override fun onPlayWhenReadyChanged(playWhenReady: Boolean, reason: Int) = invalidate()
    }

    /** A source that never gets ready counts as failed. */
    private val openTimeout = Runnable {
        if (video.player.playbackState != Player.STATE_READY) sourceFailed()
    }

    init {
        lifecycle.addObserver(this)
    }

    override fun onCreate(owner: LifecycleOwner) {
        carContext.getCarService(AppManager::class.java).setSurfaceCallback(surfaceCallback)
        video.player.addListener(playerListener)
        setStatus(FALLBACK_LOADING)
        bridge.call("init", onError = { setStatus(it) }) { onInit(it as Map<*, *>) }
        startSpeedUpdates()
    }

    override fun onDestroy(owner: LifecycleOwner) {
        handler.removeCallbacksAndMessages(null)
        stopSpeedUpdates()
        carContext.getCarService(AppManager::class.java).setSurfaceCallback(null)
        video.player.removeListener(playerListener)
        video.release()
        bridge.destroy()
    }

    override fun onGetTemplate(): Template {
        val strip = ActionStrip.Builder()
            .addAction(
                Action.Builder()
                    .setTitle(labels["channels"] ?: "ערוצים")
                    .setIcon(icon(R.drawable.ic_car_list))
                    .setOnClickListener { openChannelList() }
                    .build(),
            )
            .addAction(iconAction(R.drawable.ic_car_previous) { tune(index - 1) })
            .addAction(
                iconAction(if (video.isPlaying) R.drawable.ic_car_pause else R.drawable.ic_car_play) {
                    video.togglePause()
                },
            )
            .addAction(iconAction(R.drawable.ic_car_next) { tune(index + 1) })
            .build()
        return NavigationTemplate.Builder().setActionStrip(strip).build()
    }

    // ---- Channels -----------------------------------------------------------

    private fun onInit(result: Map<*, *>) {
        labels = (result["labels"] as? Map<*, *>)
            ?.entries?.associate { it.key.toString() to it.value.toString() }
            ?: emptyMap()
        userAgent = result["userAgent"] as? String ?: userAgent
        channels = (result["channels"] as? List<*>).orEmpty()
            .mapNotNull { (it as? Map<*, *>)?.let(CarChannel::from) }
        if (channels.isEmpty()) {
            setStatus(labels["unavailable"])
            return
        }
        val last = result["lastChannelId"] as? String
        tune(channels.indexOfFirst { it.id == last }.coerceAtLeast(0))
    }

    private fun openChannelList() {
        if (channels.isEmpty()) return
        screenManager.push(
            ChannelListScreen(carContext, labels["channels"] ?: "ערוצים", channels) { tune(it) },
        )
    }

    private fun tune(target: Int) {
        if (channels.isEmpty()) return
        index = Math.floorMod(target, channels.size)
        sourceIndex = 0
        generation++
        handler.removeCallbacks(openTimeout)
        video.stop()
        val channel = channels[index]
        bridge.call("played", mapOf("id" to channel.id))
        setStatus("${channel.title}\n${labels["loading"] ?: FALLBACK_LOADING}")
        tryCurrentSource(generation)
        invalidate()
    }

    /** Resolves and plays the current source; on failure moves to the next. */
    private fun tryCurrentSource(gen: Int) {
        val channel = channels[index]
        if (sourceIndex >= channel.sources) {
            handler.removeCallbacks(openTimeout)
            video.stop()
            setStatus("${channel.title}\n${labels["unavailable"] ?: ""}")
            return
        }
        val args = mapOf("id" to channel.id, "index" to sourceIndex)
        bridge.call(
            "resolve",
            args,
            onError = {
                if (gen == generation) {
                    Log.w(TAG, "resolve ${channel.id}#$sourceIndex: $it")
                    sourceIndex++
                    tryCurrentSource(gen)
                }
            },
        ) { result ->
            if (gen != generation) return@call
            val map = result as Map<*, *>
            val headers = (map["headers"] as? Map<*, *>)
                ?.entries?.associate { it.key.toString() to it.value.toString() }
                ?: emptyMap()
            video.play(map["url"] as String, headers, userAgent, channel.title)
            handler.removeCallbacks(openTimeout)
            handler.postDelayed(openTimeout, OPEN_TIMEOUT_MS)
        }
    }

    private fun sourceFailed() {
        if (index < 0) return
        handler.removeCallbacks(openTimeout)
        val channel = channels[index]
        bridge.call("failed", mapOf("id" to channel.id, "index" to sourceIndex))
        sourceIndex++
        tryCurrentSource(generation)
    }

    // ---- Parked-only video --------------------------------------------------

    private fun startSpeedUpdates() {
        // Car speed needs Car App API level 3+ and the CAR_SPEED permission.
        if (carContext.carAppApiLevel < CarAppApiLevels.LEVEL_3) return refreshMessage()
        val granted = ContextCompat.checkSelfPermission(carContext, CAR_SPEED) ==
            PackageManager.PERMISSION_GRANTED
        if (granted) {
            listenToSpeed()
        } else {
            carContext.requestPermissions(listOf(CAR_SPEED)) { approved, _ ->
                if (CAR_SPEED in approved) listenToSpeed()
            }
        }
    }

    private fun listenToSpeed() {
        val listener = OnCarDataAvailableListener<Speed> { speed ->
            val raw = speed.rawSpeedMetersPerSecond
            val value = raw.value
            if (raw.status == CarValue.STATUS_SUCCESS && value != null) {
                speedKnown = true
                setParked(abs(value) < PARKED_MAX_MPS)
            } else {
                speedKnown = false
                setParked(false)
            }
        }
        try {
            carContext.getCarService(CarHardwareManager::class.java).carInfo
                .addSpeedListener(ContextCompat.getMainExecutor(carContext), listener)
            speedListener = listener
        } catch (e: Exception) {
            Log.w(TAG, "car speed unavailable", e)
        }
    }

    private fun stopSpeedUpdates() {
        val listener = speedListener ?: return
        try {
            carContext.getCarService(CarHardwareManager::class.java).carInfo
                .removeSpeedListener(listener)
        } catch (_: Exception) {
        }
        speedListener = null
    }

    private fun setParked(value: Boolean) {
        parked = value
        video.setVideoAllowed(value)
        refreshMessage()
    }

    // ---- UI helpers -----------------------------------------------------------

    private fun setStatus(text: String?) {
        status = text
        refreshMessage()
    }

    private fun refreshMessage() {
        val channel = channels.getOrNull(index)
        val text = status ?: when {
            channel == null || parked -> null
            else -> {
                val why = if (speedKnown) labels["parkedOnly"] else labels["noSpeed"]
                listOfNotNull(channel.title, why).joinToString("\n")
            }
        }
        video.setMessage(text)
    }

    private fun icon(res: Int) =
        CarIcon.Builder(IconCompat.createWithResource(carContext, res)).build()

    private fun iconAction(res: Int, onClick: () -> Unit) =
        Action.Builder().setIcon(icon(res)).setOnClickListener(onClick).build()

    companion object {
        private const val TAG = "TVsraelCar"
        private const val CAR_SPEED = "com.google.android.gms.permission.CAR_SPEED"
        private const val PARKED_MAX_MPS = 0.5f // ~2 km/h
        private const val OPEN_TIMEOUT_MS = 25_000L
        private const val FALLBACK_LOADING = "טוען…"
    }
}

/** A channel as sent by lib/car/car_bridge.dart. */
data class CarChannel(
    val id: String,
    val name: String,
    val number: Int?,
    val logo: String?,
    val sources: Int,
) {
    val title: String get() = if (number != null) "$number · $name" else name

    companion object {
        fun from(map: Map<*, *>): CarChannel? {
            val id = map["id"] as? String ?: return null
            return CarChannel(
                id = id,
                name = map["name"] as? String ?: id,
                number = (map["number"] as? Number)?.toInt(),
                logo = map["logo"] as? String,
                sources = (map["sources"] as? Number)?.toInt() ?: 1,
            )
        }
    }
}
