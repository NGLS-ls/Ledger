package dev.sierror.ledger

import android.content.Context
import android.net.Uri
import android.os.CancellationSignal
import android.os.Handler
import android.os.Looper
import io.flutter.plugin.common.MethodChannel
import java.io.EOFException
import java.io.File
import java.io.IOException
import java.io.InputStream
import java.net.URL
import java.util.concurrent.CancellationException
import java.util.concurrent.Executors
import java.util.concurrent.atomic.AtomicReference
import java.util.zip.ZipException
import javax.net.ssl.HttpsURLConnection

/** Explicit model install only. The recognizer itself never opens a connection. */
internal class SpeechPack(context: Context, private val progress: (Double) -> Unit) {
    companion object {
        private const val source = "https://github.com/Sierror0908/Ledger/releases/download/v1.1.1/Ledger-voice-xasr-v1.zip"
        // A new Activity can arrive while the old one's cancelled stream unwinds.
        private val worker = Executors.newSingleThreadExecutor()
    }

    private val resolver = context.contentResolver
    private val main = Handler(Looper.getMainLooper())
    val archive = SpeechArchive(File(context.noBackupFilesDir, "speech-xasr-v1"))
    private var active: Job? = null
    private var removal: MethodChannel.Result? = null
    val busy get() = active != null || removal != null
    val ready get() = removal == null && archive.ready

    init { worker.execute { archive.clean() } }

    private enum class Step { COPYING, CANCELLED, COMMITTING, INSTALLED }
    private class Job(val result: MethodChannel.Result) {
        val signal = CancellationSignal()
        val step = AtomicReference(Step.COPYING)
        @Volatile var connection: HttpsURLConnection? = null
        @Volatile var stream: InputStream? = null
        var last = -1
        fun checkActive() { if (step.get() == Step.CANCELLED) throw CancellationException() }
        fun beginCommit() {
            if (!step.compareAndSet(Step.COPYING, Step.COMMITTING)) throw CancellationException()
        }
    }

    private fun installFrom(job: Job, input: InputStream, length: Long) {
        job.stream = input
        input.use {
            archive.install(it, length, job::checkActive, job::beginCommit) { value ->
                val percent = (value * 100).toInt()
                if (percent > job.last) {
                    job.last = percent
                    main.post { if (active === job) progress(value) }
                }
            }
            job.step.set(Step.INSTALLED)
        }
    }

    private fun download(job: Job) {
        var url = URL(source)
        repeat(4) {
            job.checkActive()
            check(url.protocol == "https" && (url.host == "github.com" || url.host.endsWith(".githubusercontent.com")))
            val request = url.openConnection() as HttpsURLConnection
            job.connection = request
            try {
                request.instanceFollowRedirects = false
                request.connectTimeout = 15000
                request.readTimeout = 30000
                request.setRequestProperty("Accept-Encoding", "identity")
                job.checkActive()
                when (request.responseCode) {
                    200 -> {
                        val size = request.getHeaderField("Content-Length")?.toLongOrNull() ?: -1L
                        installFrom(job, request.inputStream, size)
                        return
                    }
                    301, 302, 303, 307, 308 -> url = URL(url, request.getHeaderField("Location") ?: throw IOException())
                    else -> throw IOException()
                }
            } finally {
                runCatching { request.disconnect() }
                job.connection = null
            }
        }
        throw IOException()
    }

    fun install(uri: Uri?, result: MethodChannel.Result) {
        if (busy) { result.error("busy", "正在处理语音包", null); return }
        val job = Job(result)
        active = job
        progress(0.0)
        worker.execute {
            val error = runCatching {
                job.checkActive()
                if (uri == null) download(job)
                else {
                    require(uri.scheme == "content")
                    val file = resolver.openAssetFileDescriptor(uri, "r", job.signal) ?: throw IOException()
                    file.use { installFrom(job, it.createInputStream(), it.length) }
                }
            }.exceptionOrNull().takeUnless { job.step.get() == Step.INSTALLED }
            job.stream = null
            main.post {
                if (active !== job) return@post
                active = null
                when (error) {
                    null -> { progress(1.0); result.success(true) }
                    is SpeechArchive.Storage -> result.error("speechStorage", "存储空间不足", null)
                    is IllegalArgumentException, is ZipException, is EOFException ->
                        result.error("speechArchive", "语音包无效或不完整", null)
                    else -> if (uri == null) result.error("speechDownload", "语音包下载失败", null)
                        else result.error("speechImport", "语音包读取失败", null)
                }
            }
        }
    }

    fun cancel() {
        val job = active ?: return
        // A cancellation just after publication must not report failure. The
        // worker owns that outcome. Never wait on the disk or a provider here.
        if (!job.step.compareAndSet(Step.COPYING, Step.CANCELLED)) return
        active = null
        job.result.success(false)
        // Provider cancellation and network teardown can block the caller.
        Thread {
            runCatching { job.signal.cancel() }
            runCatching { job.connection?.disconnect() }
            runCatching { job.stream?.close() }
        }.start()
    }

    fun remove(result: MethodChannel.Result) {
        if (removal != null) { result.success(false); return }
        cancel()
        removal = result
        worker.execute {
            val ok = runCatching { archive.remove() }.getOrDefault(false)
            main.post {
                if (removal === result) {
                    removal = null
                    result.success(ok)
                }
            }
        }
    }

    fun close() {
        cancel()
        active = null // No progress/result into an engine detached during commit.
        removal?.success(false)
        removal = null
    }
}
