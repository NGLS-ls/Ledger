package dev.sierror.ledger

import android.content.ContentResolver
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.Canvas
import android.graphics.Matrix
import android.graphics.Paint
import android.media.ExifInterface
import android.net.Uri
import android.os.Build
import android.util.Base64
import java.io.ByteArrayOutputStream
import java.io.IOException

/** Only a thumbnail is kept. No URI grant, original file, EXIF or path is persisted. */
internal object EmblemImage {
    private const val EDGE = 160
    private const val MAX_INPUT = 24 * 1024 * 1024

    fun thumbnail(resolver: ContentResolver, uri: Uri): String {
        val bytes = resolver.openInputStream(uri)?.use { input ->
            val buffer = ByteArray(32768)
            val output = ByteArrayOutputStream()
            while (true) {
                val n = input.read(buffer)
                if (n < 0) break
                if (output.size() + n > MAX_INPUT) throw IOException()
                output.write(buffer, 0, n)
            }
            output.toByteArray()
        } ?: throw IOException()
        val info = BitmapFactory.Options().apply { inJustDecodeBounds = true }
        BitmapFactory.decodeByteArray(bytes, 0, bytes.size, info)
        if (info.outWidth !in 1..32768 || info.outHeight !in 1..32768) throw IOException()
        var factor = 1
        while (maxOf(info.outWidth, info.outHeight) / factor > 768) factor *= 2
        val source = BitmapFactory.decodeByteArray(bytes, 0, bytes.size, BitmapFactory.Options().apply {
            inSampleSize = factor
        }) ?: throw IOException()
        val target = Bitmap.createBitmap(EDGE, EDGE, Bitmap.Config.ARGB_8888)
        try {
            val orientation = if (Build.VERSION.SDK_INT >= 24) runCatching {
                bytes.inputStream().use {
                    ExifInterface(it).getAttributeInt(ExifInterface.TAG_ORIENTATION, 1)
                }
            }.getOrDefault(1) else 1
            val scale = EDGE.toFloat() / minOf(source.width, source.height)
            val transform = Matrix().apply {
                postTranslate(-source.width * .5f, -source.height * .5f)
                if (orientation in listOf(2, 4, 5, 7)) postScale(-1f, 1f)
                postRotate(when (orientation) {
                    3, 4 -> 180f
                    6, 7 -> 90f
                    5, 8 -> -90f
                    else -> 0f
                })
                postScale(scale, scale)
                postTranslate(EDGE * .5f, EDGE * .5f)
            }
            Canvas(target).drawBitmap(source, transform, Paint(Paint.FILTER_BITMAP_FLAG))
            val png = ByteArrayOutputStream()
            if (!target.compress(Bitmap.CompressFormat.PNG, 100, png) || png.size() > 120000) throw IOException()
            return Base64.encodeToString(png.toByteArray(), Base64.NO_WRAP)
        } finally {
            target.recycle()
            source.recycle()
        }
    }
}
