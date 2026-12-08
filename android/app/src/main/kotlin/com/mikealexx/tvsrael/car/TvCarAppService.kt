package com.mikealexx.tvsrael.car

import android.content.Intent
import android.content.pm.ApplicationInfo
import androidx.car.app.CarAppService
import androidx.car.app.Screen
import androidx.car.app.Session
import androidx.car.app.validation.HostValidator

/**
 * Android Auto entry point.
 *
 * The app is declared in the navigation category because that is the only
 * way Android Auto hands an app a drawing surface on the car display, which
 * is what the video is rendered into. Video is shown only while the car is
 * parked; see [PlayerCarScreen].
 */
class TvCarAppService : CarAppService() {
    override fun createHostValidator(): HostValidator {
        val debuggable = applicationInfo.flags and ApplicationInfo.FLAG_DEBUGGABLE != 0
        return if (debuggable) {
            HostValidator.ALLOW_ALL_HOSTS_VALIDATOR
        } else {
            // Only Google's Android Auto / Automotive hosts may connect.
            HostValidator.Builder(applicationContext)
                .addAllowedHosts(androidx.car.app.R.array.hosts_allowlist_sample)
                .build()
        }
    }

    override fun onCreateSession(): Session = object : Session() {
        override fun onCreateScreen(intent: Intent): Screen = PlayerCarScreen(carContext)
    }
}
