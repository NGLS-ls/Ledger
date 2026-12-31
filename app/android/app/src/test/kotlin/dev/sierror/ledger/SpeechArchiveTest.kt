package dev.sierror.ledger

import java.io.ByteArrayInputStream
import java.io.ByteArrayOutputStream
import java.io.File
import java.nio.file.Files
import java.util.concurrent.CancellationException
import java.util.zip.ZipEntry
import java.util.zip.ZipOutputStream

/** Run with SpeechArchive.kt on the JVM, optionally passing the actual release ZIP path. */
fun main(args: Array<String>) {
    val tmp = Files.createTempDirectory("ledger-speech-test").toFile()
    val root = tmp.resolve("speech")
    val store = SpeechArchive(root)
    val entries = listOf("tokens.txt", "decoder.onnx", "encoder.int8.onnx",
        "joiner.int8.onnx", "Apache-2.0.txt", "NOTICE.txt")
    fun invalid(name: String = "tokens.txt", size: Int = 59240): ByteArray {
        val out = ByteArrayOutputStream()
        ZipOutputStream(out).use { zip ->
            for ((index, entry) in entries.withIndex()) {
                zip.putNextEntry(ZipEntry(if (index == 0) name else entry))
                zip.write(ByteArray(if (index == 0) size else 1))
                zip.closeEntry()
            }
        }
        return out.toByteArray()
    }
    fun reject(bytes: ByteArray, length: Long = bytes.size.toLong()) {
        val active = if (store.ready) store.open { it } else null
        val error = runCatching {
            store.install(ByteArrayInputStream(bytes), length, {}, progress = {})
        }.exceptionOrNull()
        check(error is IllegalArgumentException || error is java.util.zip.ZipException)
        check(!root.resolve("incoming.part").exists() && !tmp.resolve("outside").exists())
        if (active == null) check(!store.ready)
        else check(store.open { it } == active)
    }
    try {
        check(!store.ready && runCatching { store.open { it } }.isFailure)
        val zeros = invalid()
        reject(zeros, Long.MAX_VALUE)
        reject(zeros, zeros.size - 1L)
        reject(zeros.copyOf(zeros.size - 4))
        reject(zeros + 0.toByte(), -1L)
        reject(invalid("../../outside"))
        reject(invalid("tokens.txt", 59241))
        reject(invalid("other.txt"))
        reject(zeros) // right first name, length and CRC, wrong SHA-256
        var cancelled = false
        val stopped = runCatching {
            store.install(zeros.inputStream(), -1L, {
                if (cancelled) throw CancellationException()
            }) { cancelled = true }
        }.exceptionOrNull()
        check(stopped is CancellationException && !store.ready)

        if (args.isNotEmpty()) {
            val file = File(args.single())
            fun deploy(cancelAtEnd: Boolean) {
                var last = 0.0
                file.inputStream().use { input ->
                    store.install(input, file.length(), {
                        if (cancelAtEnd && last >= .989) throw CancellationException()
                    }) {
                        check(it in last..1.0)
                        last = it
                    }
                }
                check(store.ready && last >= .989)
                store.open { dir -> check(dir.list()!!.toSet() == entries.toSet()) }
            }
            deploy(false)
            val original = store.open { it }
            reject(zeros)
            check(runCatching { deploy(true) }.exceptionOrNull() is CancellationException)
            check(store.open { it } == original && !root.resolve("incoming.part").exists())
            deploy(false)
            check(store.open { it } != original && !original.exists())
            store.open { it.resolve("tokens.txt").writeText("short") }
            check(!store.ready)
        }
        check(store.remove() && store.remove() && !store.ready)
        println("Speech archive checks passed (release ZIP: " + args.isNotEmpty() + ")")
    } finally {
        tmp.deleteRecursively()
    }
}
