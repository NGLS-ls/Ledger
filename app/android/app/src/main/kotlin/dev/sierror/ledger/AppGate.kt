package dev.sierror.ledger

import android.app.Activity
import android.app.KeyguardManager
import android.content.Context
import android.content.res.Configuration
import android.graphics.Color
import android.hardware.biometrics.BiometricManager
import android.hardware.biometrics.BiometricPrompt
import android.os.Build
import android.os.CancellationSignal
import android.os.SystemClock
import android.view.Gravity
import android.view.View
import android.view.ViewGroup
import android.view.WindowManager
import android.view.inputmethod.InputMethodManager
import android.widget.LinearLayout
import android.widget.TextView
import io.flutter.plugin.common.MethodChannel

/** Device-local policy. Never exported with a book or inherited from a restore. */
internal class AppGate(private val activity: Activity, private val released: () -> Unit) {
    companion object {
        const val credentialRequest = 843
        private const val PREFS = "ledger_local_gate"
        private const val KEY = "minutes"
        fun minutes(context: Context) = context.getSharedPreferences(PREFS, Context.MODE_PRIVATE).getInt(KEY, -1)
        fun enabled(context: Context) = minutes(context) >= 0
    }

    private val keys = activity.getSystemService(KeyguardManager::class.java)
    private var shield: LinearLayout? = null
    private var task: ((Boolean) -> Unit)? = null
    private var signal: CancellationSignal? = null
    private var lastExit: Long? = null
    private var credential = false
    private var live = false
    private var unlocked = !enabled(activity)
    private val content get() = activity.findViewById<ViewGroup>(android.R.id.content)
    val locked get() = enabled(activity) && (!unlocked || shield != null)
    private val coverFlags = WindowManager.LayoutParams.FLAG_SECURE

    fun attach() {
        if (enabled(activity)) {
            activity.window.addFlags(coverFlags)
            cover()
        }
    }

    fun resume() {
        live = true
        if (!locked) return
        val grace = minutes(activity) * 60000L
        val left = lastExit
        lastExit = null
        if (unlocked && left != null && grace > 0 && SystemClock.elapsedRealtime() - left in 0 until grace) {
            reveal()
            return
        }
        unlocked = false
        cover()
        // Post after the window is attached. A cancelled check leaves an
        // explicit unlock action and never reveals the previous activity.
        shield?.post { if (live && locked && task == null) unlock() }
    }

    fun stop() {
        live = false
        if (!credential) invalidate()
        if (!enabled(activity)) return
        if (unlocked && shield == null) lastExit = SystemClock.elapsedRealtime()
        cover()
    }

    private fun cover() {
        if (shield != null) return
        val dark = activity.resources.configuration.uiMode and Configuration.UI_MODE_NIGHT_MASK == Configuration.UI_MODE_NIGHT_YES
        val scale = activity.resources.displayMetrics.density
        val shadow = if (dark) Color.rgb(21,22,25) else Color.rgb(248,248,246)
        val ink = if (dark) Color.WHITE else Color.rgb(32,36,42)
        val panel = LinearLayout(activity).apply {
            orientation = LinearLayout.VERTICAL
            gravity = Gravity.CENTER
            isClickable = true
            setBackgroundColor(shadow)
            isFocusableInTouchMode = true
            addView(TextView(activity).apply {
                text = "Ledger"
                textSize = 32f
                setTextColor(ink)
                setTypeface(typeface, android.graphics.Typeface.BOLD)
            })
            addView(TextView(activity).apply {
                text = if (keys.isDeviceSecure) "解锁账本" else "请先在系统设置中开启屏幕锁"
                textSize = 17f
                val pad = (scale * 20).toInt()
                setPadding(pad, pad, pad, pad)
                setTextColor(if (dark) Color.rgb(118,178,255) else Color.rgb(20,92,185))
                setOnClickListener { unlock() }
            })
        }
        val views = content
        for (i in 0 until views.childCount) {
            views.getChildAt(i).importantForAccessibility = View.IMPORTANT_FOR_ACCESSIBILITY_NO_HIDE_DESCENDANTS
        }
        shield = panel
        views.addView(panel, ViewGroup.LayoutParams(-1, -1))
        panel.requestFocus()
        activity.getSystemService(InputMethodManager::class.java).hideSoftInputFromWindow(panel.windowToken, 0)
    }

    private fun reveal() {
        unlocked = true
        lastExit = null
        shield?.let { content.removeView(it) }
        shield = null
        for (i in 0 until content.childCount) {
            content.getChildAt(i).importantForAccessibility = View.IMPORTANT_FOR_ACCESSIBILITY_AUTO
        }
        released()
    }

    private fun unlock() {
        if (!live || !locked || task != null) return
        verify { ok -> if (ok) reveal() }
    }

    fun configure(minutes: Int, reply: MethodChannel.Result) {
        if (locked || task != null || !live || minutes !in setOf(-1, 0, 1, 5)) {
            reply.error("busy","请先解锁账本",null)
            return
        }
        if (!keys.isDeviceSecure) {
            reply.error("secure","请先设置系统锁屏密码",null)
            return
        }
        verify { ok ->
            if (!ok) { reply.success(null); return@verify }
            val store = activity.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
            val old = minutes(activity)
            if (!store.edit().putInt(KEY,minutes).commit()) {
                store.edit().putInt(KEY,old).apply()
                reply.error("storage","设置未保存",null)
                return@verify
            }
            unlocked = true
            if (minutes < 0) activity.window.clearFlags(coverFlags) else {
                activity.window.addFlags(coverFlags)
                HomeWidgets.mask(activity.applicationContext)
                activity.getSystemService(android.app.NotificationManager::class.java).cancelAll()
            }
            if (shield != null) reveal()
            reply.success(minutes)
        }
    }

    private fun complete(ok: Boolean) {
        val callback = task ?: return
        task = null
        signal = null
        credential = false
        callback(ok)
    }

    @Suppress("DEPRECATION")
    private fun verify(finish: (Boolean) -> Unit) {
        if (task != null || !keys.isDeviceSecure) { finish(false); return }
        task = finish
        try {
            if (Build.VERSION.SDK_INT >= 30) {
                val token = CancellationSignal()
                signal = token
                BiometricPrompt.Builder(activity).setTitle("验证身份")
                    .setAllowedAuthenticators(BiometricManager.Authenticators.BIOMETRIC_STRONG or
                        BiometricManager.Authenticators.DEVICE_CREDENTIAL)
                    .build().authenticate(token, activity.mainExecutor,
                        object : BiometricPrompt.AuthenticationCallback() {
                            override fun onAuthenticationSucceeded(result: BiometricPrompt.AuthenticationResult) {
                                if (signal === token && live) complete(true)
                            }
                            override fun onAuthenticationError(code: Int, message: CharSequence) {
                                if (signal === token) complete(false)
                            }
                        })
            } else {
                val intent = keys.createConfirmDeviceCredentialIntent("Ledger", "验证身份")
                credential = true
                activity.startActivityForResult(intent ?: error("lock"), credentialRequest)
            }
        } catch (_: Exception) { complete(false) }
    }

    fun credentialResult(ok: Boolean) { if (credential) complete(ok) }
    fun invalidate() {
        val old = signal
        complete(false)
        old?.cancel()
    }
}
