package dev.sierror.ledger

import android.content.Context
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.net.Uri
import com.googlecode.tesseract.android.TessBaseAPI
import java.io.File

/** Called only on the serial file worker. Never persist the picture or raw OCR. */
internal object ReceiptImage {
    fun read(context: Context, uri: Uri): String {
        require(uri.scheme == "content")
        val resolver = context.contentResolver
        val bounds = BitmapFactory.Options().apply { inJustDecodeBounds = true }
        resolver.openInputStream(uri)!!.use { BitmapFactory.decodeStream(it, null, bounds) }
        require(bounds.outWidth in 48..12000 && bounds.outHeight in 48..16000)
        val options = BitmapFactory.Options().apply {
            inPreferredConfig = Bitmap.Config.ARGB_8888
            while (maxOf(bounds.outHeight, bounds.outWidth) / inSampleSize > 2800 ||
                bounds.outWidth.toLong() * bounds.outHeight / inSampleSize / inSampleSize > 4200000L) {
                inSampleSize *= 2
            }
        }
        val image = resolver.openInputStream(uri)!!.use { BitmapFactory.decodeStream(it, null, options) } ?: error("bitmap")
        try {
            require(image.width.toLong() * image.height <= 4300000L)
            val root = File(context.noBackupFilesDir, "receipt-ocr")
            val dir = File(root, "tessdata").apply { mkdirs() }
            val model = File(dir, "chi_sim.traineddata")
            if (model.length() != 2469156L) {
                val tmp = File(dir, "pending")
                context.assets.open(model.name).use { input -> tmp.outputStream().use { input.copyTo(it) } }
                check(tmp.renameTo(model))
            }
            val engine = TessBaseAPI()
            try {
                check(engine.init(root.absolutePath, "chi_sim"))
                engine.setPageSegMode(TessBaseAPI.PageSegMode.PSM_SPARSE_TEXT) // Sparse text on mobile payment sheets.
                engine.setImage(image)
                return engine.getUTF8Text().orEmpty().take(4096)
            } finally { engine.recycle() }
        } finally { image.recycle() }
    }
}
