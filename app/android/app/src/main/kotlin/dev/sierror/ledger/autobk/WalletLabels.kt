package dev.sierror.ledger.autobk

import android.graphics.Bitmap
import android.graphics.Rect
import android.util.Base64
import dev.sierror.ledger.ReceiptOcr
import java.nio.ByteBuffer
import java.nio.charset.StandardCharsets
import java.security.MessageDigest

/** Only fixed labels and digests survive a frame. No bitmaps or transaction text. */
internal class WalletLabels(val previous: String?) {
    private val known = HashMap<String, ReceiptOcr.OcrBox>()
    var current: String? = null

    private fun lookupKnown(key: String): ReceiptOcr.OcrBox? =
        known[key] ?: synchronized(SHARED_KNOWN) { SHARED_KNOWN[key] }

    private fun putKnown(key: String, field: ReceiptOcr.OcrBox) {
        if (known.size < 32) known[key] = field
        synchronized(SHARED_KNOWN) { SHARED_KNOWN[key] = field }
    }

    fun unchanged(src: Bitmap, layout: WechatBillLayout): Boolean {
        val hash = MessageDigest.getInstance("SHA-256")
        val coord = ByteArray(8)
        for (rect in layout.regions) {
            ByteBuffer.wrap(coord).putInt(rect.left).putInt(rect.top)
            hash.update(coord)
            hash.update(fingerprint(src, rect).toByteArray(StandardCharsets.US_ASCII))
        }
        current = Base64.encodeToString(hash.digest(), Base64.NO_WRAP)
        return current == previous
    }

    fun read(
        engine: ReceiptOcr,
        src: Bitmap,
        pixels: IntArray,
        layout: WechatBillLayout,
    ): List<ReceiptOcr.OcrBox> {
        val fresh = mutableListOf<Rect>()
        val fields = mutableListOf<ReceiptOcr.OcrBox>()
        val keys = HashMap<Rect, String>()
        val resolvedLabels = HashMap<Rect, ReceiptOcr.OcrBox>()
        var hasPrimaryTradeNo = false

        for (labelBox in layout.labels) {
            val key = fingerprint(src, labelBox)
            val label = lookupKnown(key)
            if (label != null) {
                resolvedLabels[labelBox] = label
                if (label.text == "交易单号" || label.text == "退款单号") hasPrimaryTradeNo = true
            } else {
                keys[labelBox] = key
            }
        }

        val skippedValues = if (hasPrimaryTradeNo && layout.labels.size == layout.pairValues.size) {
            buildSet {
                for (i in layout.labels.indices) {
                    val lbl = resolvedLabels[layout.labels[i]]
                    if (lbl != null && lbl.text in SKIPPABLE_LABELS) add(layout.pairValues[i])
                }
            }
        } else emptySet()

        for (box in layout.regions) {
            if (box in skippedValues) continue
            val cached = resolvedLabels[box]
            if (cached != null) {
                fields.add(ReceiptOcr.OcrBox(cached.text, box.left, box.top, box.right, box.bottom, cached.score, cached.minCharScore))
                continue
            }
            fresh.add(box)
        }

        for (box in fresh) {
            val recognized = engine.recognizeRegion(pixels, src.width, box.left, box.top, box.width(), box.height())
                ?: continue
            val key = keys[box]
            if (key != null && recognized.minCharScore >= 0.96f && recognized.text in FIXED_LABELS) {
                putKnown(key, recognized)
            }
            fields.add(recognized)
        }
        return fields
    }

    companion object {
        private const val MAX_SHARED_LABELS = 64
        private val SHARED_KNOWN = object : LinkedHashMap<String, ReceiptOcr.OcrBox>(32, 0.75f, true) {
            override fun removeEldestEntry(eldest: MutableMap.MutableEntry<String, ReceiptOcr.OcrBox>?): Boolean =
                size > MAX_SHARED_LABELS
        }
        private val SKIPPABLE_LABELS = setOf("商户单号", "收单机构", "清算机构")
        private val FIXED_LABELS = setOf(
            "当前状态", "支付时间", "交易时间", "收款时间",
            "支付方式", "付款方式", "收款方式", "交易单号",
            "商户单号", "收单机构", "清算机构", "红包详情",
            "商品", "商户全称", "退款时间", "退款状态",
            "退款方式", "退款单号", "原订单",
        )

        fun fingerprint(src: Bitmap, box: Rect): String {
            val w = box.width()
            val h = box.height()
            val pixels = IntArray(w * h)
            src.getPixels(pixels, 0, w, box.left, box.top, w, h)
            val digest = MessageDigest.getInstance("SHA-256")
            val chunk = ByteArray(4096)
            chunk[0] = (w ushr 24).toByte()
            chunk[1] = (w ushr 16).toByte()
            chunk[2] = (w ushr 8).toByte()
            chunk[3] = w.toByte()
            chunk[4] = (h ushr 24).toByte()
            chunk[5] = (h ushr 16).toByte()
            chunk[6] = (h ushr 8).toByte()
            chunk[7] = h.toByte()
            var pos = 8
            for (p in pixels) {
                if (pos + 4 > chunk.size) {
                    digest.update(chunk, 0, pos)
                    pos = 0
                }
                chunk[pos++] = (p ushr 24).toByte()
                chunk[pos++] = (p ushr 16).toByte()
                chunk[pos++] = (p ushr 8).toByte()
                chunk[pos++] = p.toByte()
            }
            if (pos > 0) digest.update(chunk, 0, pos)
            return Base64.encodeToString(digest.digest(), Base64.NO_WRAP)
        }
    }
}
