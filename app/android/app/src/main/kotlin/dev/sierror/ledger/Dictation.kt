package dev.sierror.ledger

import android.Manifest
import android.app.Activity
import android.content.Intent
import android.content.pm.PackageManager
import android.os.Build
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.speech.RecognitionListener
import android.speech.RecognizerIntent
import android.speech.SpeechRecognizer
import io.flutter.plugin.common.MethodChannel

/** Only the on-device recognizer is eligible. An offline hint alone is insufficient. */
internal class Dictation(private val activity: Activity) {
    companion object { const val permissionCode = 839 }
    private var waiting: MethodChannel.Result? = null
    private var recognizer: SpeechRecognizer? = null
    private val handler = Handler(Looper.getMainLooper())
    private val timeout = Runnable { finish(error = "没听清，请再试一次") }

    fun start(reply: MethodChannel.Result) {
        if (waiting != null) { reply.error("busy", "正在听", null); return }
        waiting = reply
        if (Build.VERSION.SDK_INT < 31 || !runCatching { SpeechRecognizer.isOnDeviceRecognitionAvailable(activity) }.getOrDefault(false)) {
            finish(error = "未找到离线语音，可用键盘听写")
            return
        }
        if (activity.checkSelfPermission(Manifest.permission.RECORD_AUDIO) != PackageManager.PERMISSION_GRANTED) {
            activity.requestPermissions(arrayOf(Manifest.permission.RECORD_AUDIO), permissionCode)
        } else permissionResult()
    }

    fun permissionResult() {
        if (waiting == null || Build.VERSION.SDK_INT < 31) return
        if (activity.checkSelfPermission(Manifest.permission.RECORD_AUDIO) != PackageManager.PERMISSION_GRANTED) {
            finish(error = "麦克风未开启"); return
        }
        try {
            val instance = SpeechRecognizer.createOnDeviceSpeechRecognizer(activity)
            recognizer = instance
            instance.setRecognitionListener(object : RecognitionListener {
                override fun onResults(data: Bundle?) {
                    if (instance === recognizer) finish(data?.getStringArrayList(SpeechRecognizer.RESULTS_RECOGNITION)?.firstOrNull())
                }
                override fun onError(code: Int) {
                    if (instance !== recognizer) return
                    finish(error = when (code) {
                        SpeechRecognizer.ERROR_NO_MATCH, SpeechRecognizer.ERROR_SPEECH_TIMEOUT -> "没听清，请再试一次"
                        SpeechRecognizer.ERROR_LANGUAGE_UNAVAILABLE, SpeechRecognizer.ERROR_LANGUAGE_NOT_SUPPORTED -> "缺少离线中文语音包"
                        else -> "离线语音暂不可用"
                    })
                }
                override fun onReadyForSpeech(data: Bundle?) {}
                override fun onBeginningOfSpeech() {}
                override fun onRmsChanged(rms: Float) {}
                override fun onBufferReceived(buffer: ByteArray?) {}
                override fun onEndOfSpeech() {}
                override fun onPartialResults(data: Bundle?) {}
                override fun onEvent(type: Int, data: Bundle?) {}
            })
            handler.postDelayed(timeout, 20000)
            instance.startListening(Intent(RecognizerIntent.ACTION_RECOGNIZE_SPEECH).apply {
                putExtra(RecognizerIntent.EXTRA_LANGUAGE_MODEL, RecognizerIntent.LANGUAGE_MODEL_FREE_FORM)
                putExtra(RecognizerIntent.EXTRA_LANGUAGE, "zh-CN")
                putExtra(RecognizerIntent.EXTRA_PREFER_OFFLINE, true)
                putExtra(RecognizerIntent.EXTRA_MAX_RESULTS, 1)
            })
        } catch (_: Exception) { finish(error = "离线语音暂不可用") }
    }

    fun cancel() = finish()
    private fun finish(text: String? = null, error: String? = null) {
        val result = waiting ?: return
        waiting = null
        handler.removeCallbacks(timeout)
        val previous = recognizer
        recognizer = null
        runCatching { previous?.cancel() }
        runCatching { previous?.destroy() }
        if (error != null) result.error("speech", error, null) else result.success(text)
    }
}
