package com.mikealexx.tvsrael.car

import android.content.Context
import io.flutter.FlutterInjector
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.embedding.engine.dart.DartExecutor
import io.flutter.plugin.common.MethodChannel

/**
 * Runs the app's Dart code (`carMain` in lib/main.dart) in a background
 * Flutter engine, so the car screen uses the same channel list, stream
 * discovery and URL cache as the phone app. See lib/car/car_bridge.dart.
 *
 * All calls and callbacks happen on the main thread.
 */
class CarDartBridge(context: Context) {
    private val engine: FlutterEngine
    private val channel: MethodChannel
    private var ready = false
    private var destroyed = false
    private val pending = mutableListOf<() -> Unit>()

    init {
        val app = context.applicationContext
        val loader = FlutterInjector.instance().flutterLoader()
        loader.startInitialization(app)
        loader.ensureInitializationComplete(app, null)
        engine = FlutterEngine(app) // registers plugins (prefs, WebView sniffer)
        channel = MethodChannel(engine.dartExecutor.binaryMessenger, CHANNEL)
        channel.setMethodCallHandler { call, result ->
            if (call.method == "ready") {
                ready = true
                pending.forEach { it() }
                pending.clear()
                result.success(null)
            } else {
                result.notImplemented()
            }
        }
        engine.dartExecutor.executeDartEntrypoint(
            DartExecutor.DartEntrypoint(loader.findAppBundlePath(), "carMain"),
        )
    }

    /** Calls a Dart method; queued until the Dart side reports it's ready. */
    fun call(
        method: String,
        args: Any? = null,
        onError: (String) -> Unit = {},
        onResult: (Any?) -> Unit = {},
    ) {
        val run = {
            channel.invokeMethod(method, args, object : MethodChannel.Result {
                override fun success(result: Any?) {
                    if (!destroyed) onResult(result)
                }

                override fun error(code: String, message: String?, details: Any?) {
                    if (!destroyed) onError(message ?: code)
                }

                override fun notImplemented() {
                    if (!destroyed) onError("$method not implemented")
                }
            })
        }
        if (ready) run() else pending += run
    }

    fun destroy() {
        destroyed = true
        pending.clear()
        engine.destroy()
    }

    companion object {
        const val CHANNEL = "tvsrael/car"
    }
}
