package dev.sierror.ledger

import android.Manifest
import android.app.Activity
import android.content.pm.PackageManager
import io.flutter.plugin.common.MethodChannel

/** Request microphone access only for an explicit dictation. */
internal class Dictation(private val activity: Activity, private val progress: (String?) -> Unit) {
    private val local = Mandarin(activity.applicationContext)
    companion object { const val permissionCode = 839 }
    private var waiting: MethodChannel.Result? = null

    fun start(reply: MethodChannel.Result) {
        if (waiting != null) { reply.error("busy", "正在听", null); return }
        waiting = reply
        if (activity.checkSelfPermission(Manifest.permission.RECORD_AUDIO) != PackageManager.PERMISSION_GRANTED) {
            activity.requestPermissions(arrayOf(Manifest.permission.RECORD_AUDIO), permissionCode)
        } else permissionResult()
    }

    fun permissionResult() {
        if (waiting == null) return
        if (activity.checkSelfPermission(Manifest.permission.RECORD_AUDIO) != PackageManager.PERMISSION_GRANTED) {
            finish(error = "麦克风未开启"); return
        }
        progress(null)
        local.start(progress) { text, error -> finish(text, error) }
    }

    fun stop() = local.finish()
    fun cancel() = finish()
    fun close() { cancel(); local.close() }
    private fun finish(text: String? = null, error: String? = null) {
        val result = waiting ?: return
        waiting = null
        local.cancel()
        if (error != null) result.error("speech", error, null) else result.success(text)
    }
}
