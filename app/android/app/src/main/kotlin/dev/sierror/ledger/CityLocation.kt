package dev.sierror.ledger

import android.Manifest
import android.annotation.SuppressLint
import android.app.Activity
import android.content.Context
import android.content.pm.PackageManager
import android.location.Location
import android.location.LocationListener
import android.location.LocationManager
import android.os.Build
import android.os.Bundle
import android.os.CancellationSignal
import android.os.Handler
import android.os.Looper
import androidx.core.app.ActivityCompat
import io.flutter.plugin.common.MethodChannel
import kotlin.math.round

/** One foreground-only coarse request. No polling, background permission or IP lookup. */
internal class CityLocation(private val screen: Activity) {
    private val manager get() = screen.getSystemService(Context.LOCATION_SERVICE) as LocationManager
    private val queue = Handler(Looper.getMainLooper())
    private var active: MethodChannel.Result? = null
    private var signal: CancellationSignal? = null
    private val listener = object : LocationListener {
        override fun onLocationChanged(location: Location) = finish(location)
        override fun onProviderDisabled(provider: String) = finish(null)
        override fun onProviderEnabled(provider: String) {}
        @Deprecated("Unused")
        override fun onStatusChanged(provider: String?, status: Int, extras: Bundle?) {}
    }
    val requestId = 843
    fun state() = mapOf(
        "granted" to (screen.checkSelfPermission(Manifest.permission.ACCESS_COARSE_LOCATION) == PackageManager.PERMISSION_GRANTED),
        "enabled" to runCatching { androidx.core.location.LocationManagerCompat.isLocationEnabled(manager) }.getOrDefault(false)
    )
    fun begin(reply: MethodChannel.Result) {
        if (active != null) {
            reply.error("busy", "正在定位", null)
            return
        }
        active = reply
        if (screen.checkSelfPermission(Manifest.permission.ACCESS_COARSE_LOCATION) != PackageManager.PERMISSION_GRANTED) {
            try {
                ActivityCompat.requestPermissions(screen, arrayOf(Manifest.permission.ACCESS_COARSE_LOCATION), requestId)
            } catch (_: Exception) {
                finish(null)
            }
        } else locate()
    }
    @SuppressLint("MissingPermission")
    @Suppress("DEPRECATION")
    fun locate() {
        if (active == null) return
        if (screen.checkSelfPermission(Manifest.permission.ACCESS_COARSE_LOCATION) != PackageManager.PERMISSION_GRANTED) {
            finish(null)
            return
        }
        try {
            val sources = manager.getProviders(true)
            val name = listOf("fused", LocationManager.NETWORK_PROVIDER).firstOrNull { it in sources }
            if (name == null) {
                finish(null)
                return
            }
            val cached = manager.getLastKnownLocation(name)
            if (cached != null && System.currentTimeMillis() - cached.time in 0L..600000L) {
                finish(cached)
                return
            }
            queue.postDelayed({ finish(null) }, 12500L)
            if (Build.VERSION.SDK_INT >= 30) {
                signal = CancellationSignal()
                manager.getCurrentLocation(name, signal, screen.mainExecutor) { finish(it) }
            } else {
                manager.requestSingleUpdate(name, listener, Looper.getMainLooper())
            }
        } catch (_: Exception) { finish(null) }
    }
    fun finish(value: Location?) {
        val result = active ?: return
        active = null
        queue.removeCallbacksAndMessages(null)
        signal?.cancel()
        signal = null
        try { manager.removeUpdates(listener) } catch (_: Exception) {}
        result.success(value?.let { mapOf(
            "lat" to round(it.latitude * 100) / 100.0,
            "lon" to round(it.longitude * 100) / 100.0
        ) })
    }
}
