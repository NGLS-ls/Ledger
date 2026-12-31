package dev.sierror.ledger

import java.io.File
import java.io.IOException
import java.io.InputStream
import java.io.RandomAccessFile
import java.nio.ByteBuffer
import java.nio.ByteOrder
import java.security.MessageDigest
import java.util.zip.CRC32
import java.util.zip.ZipException
import java.util.zip.ZipFile

/** One serial installer. Only a complete, pinned slot is made visible to the recognizer. */
internal class SpeechArchive(private val root: File) {
    class Storage : IOException()

    companion object {
        private data class Part(val size: Long, val sha: String)
        private val parts = mapOf(
            "encoder.int8.onnx" to Part(155278641L, "7cbe8ee82e9124b30f7b4ca3df0d35b1e72ab7d45feed4143119b173e674de4e"),
            "decoder.onnx" to Part(11309084L, "fd2ac10c5936a1411f7a68e669e8cfec882b17791dd2ca44ab9baf69bb8ab855"),
            "joiner.int8.onnx" to Part(2581422L, "82e88dad29301e29144565cd3b7347fa163f07ddb30ea60346b7c4c536adf4ba"),
            "tokens.txt" to Part(59240L, "ad0df596d9cc60c90795409549ccf7d1c4f901bdc060dd6b2b067d9ef2fddfaf"),
        )
        private val names = parts.keys + setOf("NOTICE.txt", "Apache-2.0.txt")
        private val total = parts.values.sumOf { it.size }
        private const val maxZip = 176L * 1024 * 1024
        // Serialize native file opening with publication/deletion, never with network I/O.
        private val modelLock = Any()
    }

    private val a = File(root, "a")
    private val b = File(root, "b")
    private val marker = File(root, "use-b")
    private val zip = File(root, "incoming.part")
    private val current get() = if (marker.exists()) b else a
    private val spare get() = if (marker.exists()) a else b
    private fun complete(dir: File) = parts.all { (name, part) ->
        File(dir, name).run { length() == part.size && isFile }
    }

    val ready get() = complete(current)

    fun <T> open(load: (File) -> T): T = synchronized(modelLock) {
        val active = current
        check(complete(active))
        load(active)
    }

    fun remove(): Boolean = synchronized(modelLock) { root.deleteRecursively() }

    // Clean a killed process's partial download or inactive slot on the same serial worker.
    fun clean() {
        zip.delete()
        spare.deleteRecursively()
    }

    fun install(
        input: InputStream, length: Long, checkActive: () -> Unit,
        beginCommit: () -> Unit = checkActive, progress: (Double) -> Unit,
    ) {
        require(length < 0 || length in 1..maxZip)
        checkActive()
        clean()
        val next = spare
        val expected = if (length > 0) length else maxZip
        val buffer = ByteArray(64 * 1024)
        try {
            if (!next.mkdirs() || root.usableSpace < total + expected + 16_777_216L) throw Storage()
            zip.outputStream().use { output ->
                var size = 0L
                while (true) {
                    checkActive()
                    val n = input.read(buffer)
                    if (n < 0) break
                    size += n
                    require(n > 0 && size <= expected)
                    output.write(buffer, 0, n)
                    progress(.8 * size / expected)
                }
                require(length < 0 || size == length)
            }
            checkActive()
            verifyDirectory()
            unpack(next, buffer, checkActive, progress)
            synchronized(modelLock) {
                beginCommit()
                // A single create/unlink flips slots. On failure the previous slot stays live.
                if (!(if (next == b) marker.createNewFile() else marker.delete())) throw Storage()
            }
        } finally {
            clean()
        }
    }

    // Reject oversized central directories, ZIP64, split/truncated archives and
    // trailing payloads before ZipFile can allocate entries from untrusted counts.
    private fun verifyDirectory() {
        RandomAccessFile(zip, "r").use { file ->
            val end = file.length() - 22L
            require(end >= 4 && file.readInt() == 0x504b0304)
            file.seek(end)
            val tail = ByteArray(22)
            file.readFully(tail)
            val eocd = ByteBuffer.wrap(tail).order(ByteOrder.LITTLE_ENDIAN)
            require(eocd.int == 0x06054b50 && eocd.int == 0)
            require(eocd.short.toInt() == names.size && eocd.short.toInt() == names.size)
            val size = eocd.int
            require(size in 1..131072 && eocd.int.toLong() == end - size && eocd.short.toInt() == 0)
        }
    }

    private fun unpack(dir: File, buffer: ByteArray, checkActive: () -> Unit, progress: (Double) -> Unit) {
        ZipFile(zip).use { source ->
            val remaining = names.toMutableSet()
            var done = 0L
            for (entry in source.entries()) {
                checkActive()
                val name = entry.name
                require(remaining.remove(name) && entry.compressedSize in 1..maxZip)
                val part = parts[name]
                require(if (part == null) entry.size in 1..131072 else entry.size == part.size)
                val digest = MessageDigest.getInstance("SHA-256")
                val crc = CRC32()
                var size = 0L
                source.getInputStream(entry).use { input ->
                    File(dir, name).outputStream().use { output ->
                        while (true) {
                            checkActive()
                            val n = input.read(buffer)
                            if (n < 0) break
                            size += n
                            require(n > 0 && size <= entry.size)
                            crc.update(buffer, 0, n)
                            output.write(buffer, 0, n)
                            if (part != null) {
                                digest.update(buffer, 0, n)
                                done += n
                                progress(.8 + .19 * done / total)
                            }
                        }
                        output.fd.sync()
                    }
                }
                if (size != entry.size || crc.value != entry.crc) throw ZipException()
                if (part != null) require(digest.digest().joinToString("") { "%02x".format(it) } == part.sha)
            }
            require(remaining.isEmpty())
        }
    }
}
