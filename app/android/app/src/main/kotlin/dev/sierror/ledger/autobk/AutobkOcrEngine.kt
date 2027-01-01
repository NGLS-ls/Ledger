package dev.sierror.ledger.autobk

import android.content.Context
import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.ColorMatrix
import android.graphics.ColorMatrixColorFilter
import android.graphics.Paint
import android.graphics.Rect
import android.os.Handler
import android.os.Looper
import android.os.SystemClock
import dev.sierror.ledger.ReceiptOcr
import java.util.concurrent.Executors
import java.util.concurrent.atomic.AtomicBoolean
import kotlin.math.abs
import kotlin.math.roundToInt

/**
 * Offline screen OCR facade reusing Ledger's bundled PP-OCRv6 tiny models (assets/ocr/det.onnx & rec.onnx).
 * Zero additional APK size, zero GMS or network dependency.
 */
internal object AutobkOcrEngine {
    fun interface Callback {
        fun onResult(lines: List<String>, elapsedMs: Long, error: String?)
    }

    const val BUSY_ERROR = "OCR正在处理中"
    const val WALLET_NOT_READY = "wallet_layout"
    const val WALLET_HINT = "wallet_hint"
    const val WALLET_LOADING = "wallet_loading"
    const val WALLET_LIST = "wallet_list"
    const val WALLET_UNCHANGED = "wallet_unchanged"
    const val PAY_NOT_READY = "pay_layout"
    const val PAY_LOADING = "pay_loading"

    private const val DET_SIDE_PACKET = 736
    private const val DET_SIDE_GENERAL = 960
    private const val DET_SIDE_TALL = 1280
    private const val MICRO_REREAD_MIN_CHAR_SCORE = 0.88f

    private val HAS_DIGIT = Regex("\\d")
    private val NUMBER_SPAN = Regex("\\d+(?:[.,]\\d+)*")
    private val COMMA_CENTS_ONLY = Regex("^\\D*\\d+,\\d{2}\\D*$")
    private val ROI_CONFLICT_CUE = Regex("(原价|优惠|立减|满减|抵扣|余额|可用|额度|退款|总计|手续费|汇率)")
    private val WAITING_UNANCHORED = Regex("(?:红包[金全][额額颜]|等[待侍传]对方[领領]取).*\\d|\\d.*等[待侍传]对方[领領]取")
    private val WALLET_AMOUNT_PATTERN = Regex("^[+＋−－–—-]\\s*[¥￥]?\\s*(?:\\d{1,3}(?:,\\d{3}){1,2}|\\d{1,8})[.．]\\d{2}$")
    private val PAY_AMOUNT_PATTERN = Regex("^[¥￥]?\\s*(?:\\d{1,3}(?:,\\d{3}){1,2}|\\d{1,8})[.．]\\d{2}$")

    private val BUSY = AtomicBoolean(false)
    private val WARMED = AtomicBoolean(false)
    private val MAIN_HANDLER = Handler(Looper.getMainLooper())
    private val WORKER = Executors.newSingleThreadExecutor { r ->
        Thread(r, "ledger-autobk-ocr").apply { isDaemon = true }
    }
    @Volatile private var engine: ReceiptOcr? = null
    @Volatile private var lastInitError: String? = null

    private enum class Mode { GENERAL, PACKET, WALLET, WALLET_FALLBACK, PAY_SUCCESS_WECHAT, PAY_SUCCESS_ALIPAY }

    fun isBusy(): Boolean = BUSY.get()

    @Synchronized
    private fun getEngine(context: Context): ReceiptOcr? {
        engine?.let { return it }
        return try {
            val app = context.applicationContext
            ReceiptOcr.open { name -> app.assets.open("ocr/$name.onnx").use { it.readBytes() } }.also {
                engine = it
                lastInitError = null
            }
        } catch (t: Throwable) {
            lastInitError = "${t.javaClass.simpleName}: ${t.message}"
            null
        }
    }

    fun warmUp(context: Context) {
        if (WARMED.get() || !WARMED.compareAndSet(false, true)) return
        val app = context.applicationContext
        WORKER.execute {
            if (getEngine(app) == null) WARMED.set(false)
        }
    }

    fun recognize(context: Context, bitmap: Bitmap?, recycleBitmap: Boolean, callback: Callback) =
        recognize(context, bitmap, recycleBitmap, Mode.GENERAL, null, callback)

    fun recognizePacket(context: Context, bitmap: Bitmap?, callback: Callback) =
        recognize(context, bitmap, true, Mode.PACKET, null, callback)

    fun recognizeWallet(
        context: Context,
        bitmap: Bitmap?,
        allowFallback: Boolean,
        labels: WalletLabels?,
        callback: Callback,
    ) = recognize(context, bitmap, true, if (allowFallback) Mode.WALLET_FALLBACK else Mode.WALLET, labels, callback)

    fun recognizePaySuccess(context: Context, bitmap: Bitmap?, wechat: Boolean, callback: Callback) =
        recognize(context, bitmap, true, if (wechat) Mode.PAY_SUCCESS_WECHAT else Mode.PAY_SUCCESS_ALIPAY, null, callback)

    private fun recognize(
        context: Context?,
        bitmap: Bitmap?,
        recycleBitmap: Boolean,
        mode: Mode,
        labels: WalletLabels?,
        callback: Callback,
    ) {
        val packet = mode == Mode.PACKET
        if (context == null || bitmap == null || bitmap.isRecycled) {
            if (recycleBitmap && bitmap != null && !bitmap.isRecycled) bitmap.recycle()
            callback.onResult(emptyList(), 0L, if (context == null) "上下文为空" else "位图为空")
            return
        }
        if (!BUSY.compareAndSet(false, true)) {
            if (recycleBitmap && !bitmap.isRecycled) bitmap.recycle()
            callback.onResult(emptyList(), 0L, BUSY_ERROR)
            return
        }
        val app = context.applicationContext
        val startMs = SystemClock.elapsedRealtime()
        try {
            WORKER.execute {
                var safeBmp: Bitmap? = null
                var ownSafe = recycleBitmap
                var ocrBmp: Bitmap? = null
                var ownOcr = false
                var lines: List<String> = emptyList()
                var error: String? = null
                try {
                    val ocr = getEngine(app)
                    if (ocr == null) {
                        error = "OCR初始化失败: $lastInitError"
                        return@execute
                    }
                    if (bitmap.config == Bitmap.Config.HARDWARE) {
                        safeBmp = bitmap.copy(Bitmap.Config.ARGB_8888, false)
                        ownSafe = true
                        if (recycleBitmap && !bitmap.isRecycled) bitmap.recycle()
                    } else {
                        safeBmp = bitmap
                        ownSafe = recycleBitmap
                    }
                    val src = safeBmp
                    if (src == null || src.isRecycled) {
                        error = "位图转换失败"
                        return@execute
                    }

                    if (mode == Mode.PAY_SUCCESS_WECHAT) {
                        val layout = WechatPaySuccessLayout.locate(src)
                        if (layout.loading) { error = PAY_LOADING; return@execute }
                        if (!layout.matched || layout.regions.isEmpty()) { error = PAY_NOT_READY; return@execute }
                        val pixels = bitmapPixels(src)
                        val fields = layout.regions.mapNotNull { r ->
                            ocr.recognizeRegion(pixels, src.width, r.left, r.top, r.width(), r.height())
                        }.toMutableList()
                        val amountRect = layout.amount
                        for (fi in fields.indices) {
                            val field = fields[fi]
                            if (amountRect == null || !matchesRect(field, amountRect)) continue
                            val trimmed = field.text.trim()
                            val matched = PAY_AMOUNT_PATTERN.matches(trimmed)
                            if (!matched || field.minCharScore < MICRO_REREAD_MIN_CHAR_SCORE) {
                                val reread = microRereadBox(ocr, src, amountRect, 10, 5, 1.25f)
                                if (reread != null && PAY_AMOUNT_PATTERN.matches(reread.text.trim()) &&
                                    reread.score >= 0.85f && reread.minCharScore >= 0.72f &&
                                    (!matched || (isSafeNumericReplacement(field.text, reread.text) &&
                                        reread.minCharScore > field.minCharScore + 0.03f))) {
                                    fields[fi] = reread
                                }
                            }
                            break
                        }
                        lines = groupByBaseline(refineLowConfidenceBoxes(ocr, src, fields, false))
                        return@execute
                    }

                    if (mode == Mode.WALLET || mode == Mode.WALLET_FALLBACK) {
                        val layout = WechatBillLayout.locate(src)
                        if (layout.list || layout.loading || (layout.amount == null && mode == Mode.WALLET)) {
                            error = when {
                                layout.list -> WALLET_LIST
                                layout.loading -> WALLET_LOADING
                                layout.receiptHint -> WALLET_HINT
                                else -> WALLET_NOT_READY
                            }
                            return@execute
                        }
                        val lbl = labels ?: WalletLabels(null)
                        lbl.current = null
                        val amountRect = layout.amount
                        if (amountRect != null && lbl.unchanged(src, layout)) {
                            error = WALLET_UNCHANGED
                            return@execute
                        }
                        val pixels = bitmapPixels(src)
                        val fields = if (amountRect == null) mutableListOf()
                        else lbl.read(ocr, src, pixels, layout).toMutableList()
                        var validHero = false
                        if (amountRect != null) {
                            for (fi in fields.indices) {
                                var field = fields[fi]
                                if (!matchesRect(field, amountRect)) continue
                                val trimmed = field.text.trim()
                                var matched = WALLET_AMOUNT_PATTERN.matches(trimmed)
                                if (!matched || field.minCharScore < MICRO_REREAD_MIN_CHAR_SCORE) {
                                    val reread = microRereadBox(ocr, src, amountRect, 10, 5, 1.25f)
                                    if (reread != null && WALLET_AMOUNT_PATTERN.matches(reread.text.trim()) &&
                                        reread.score >= 0.85f && reread.minCharScore >= 0.72f &&
                                        (!matched || (isSafeNumericReplacement(field.text, reread.text) &&
                                            reread.minCharScore > field.minCharScore + 0.03f))) {
                                        field = reread
                                        fields[fi] = reread
                                        matched = true
                                    }
                                }
                                if (matched && field.score >= 0.85f && field.minCharScore >= 0.65f) validHero = true
                                break
                            }
                        }
                        if (validHero) {
                            lines = groupByBaseline(refineLowConfidenceBoxes(ocr, src, fields, false))
                        }
                        if (mode == Mode.WALLET) return@execute
                        val text = BillTrigger.compact(lines)
                        if (AutobkAccessibilityService.sensitive(lines) || BillTrigger.blocked(text) ||
                            (BillTrigger.evidence(ParsedRecord.PKG_WECHAT, text) && BillTrigger.settled(text))) {
                            return@execute
                        }
                    }

                    if (src.height >= 800 && src.width >= 400) {
                        val topCrop = (src.height * 0.045f).roundToInt()
                        val bottomCrop = (src.height * 0.04f).roundToInt()
                        val cropH = maxOf(100, src.height - topCrop - bottomCrop)
                        ocrBmp = Bitmap.createBitmap(src, 0, topCrop, src.width, cropH)
                        ownOcr = true
                        if (ownSafe && !src.isRecycled) src.recycle()
                        safeBmp = null
                        ownSafe = false
                    } else {
                        ocrBmp = src
                        ownOcr = ownSafe
                        safeBmp = null
                        ownSafe = false
                    }

                    val target = ocrBmp!!
                    val maxDetSide = when {
                        packet || mode == Mode.PAY_SUCCESS_ALIPAY -> DET_SIDE_PACKET
                        target.height > target.width * 2.2f -> DET_SIDE_TALL
                        else -> DET_SIDE_GENERAL
                    }
                    val pixels = bitmapPixels(target)
                    var boxes = ocr.readBoxes(pixels, target.width, target.height, maxDetSide)
                    boxes = refineLowConfidenceBoxes(ocr, target, boxes, packet)
                    lines = groupByBaseline(boxes)
                    if (packet) lines = verifyPacketRowsIfNeeded(ocr, target, boxes, lines)
                } catch (t: Throwable) {
                    lines = emptyList()
                    error = "${t.javaClass.simpleName}: ${t.message}"
                } finally {
                    if (ownOcr && ocrBmp != null && !ocrBmp!!.isRecycled) ocrBmp!!.recycle()
                    if (ownSafe && safeBmp != null && !safeBmp!!.isRecycled) safeBmp!!.recycle()
                    if (recycleBitmap && !bitmap.isRecycled) bitmap.recycle()
                    BUSY.set(false)
                    val elapsed = SystemClock.elapsedRealtime() - startMs
                    val finalLines = lines
                    val finalError = error
                    MAIN_HANDLER.post { callback.onResult(finalLines, elapsed, finalError) }
                }
            }
        } catch (submitError: Throwable) {
            if (recycleBitmap && !bitmap.isRecycled) bitmap.recycle()
            BUSY.set(false)
            val elapsed = SystemClock.elapsedRealtime() - startMs
            MAIN_HANDLER.post { callback.onResult(emptyList(), elapsed, "${submitError.javaClass.simpleName}: ${submitError.message}") }
        }
    }

    private fun bitmapPixels(bmp: Bitmap): IntArray =
        IntArray(bmp.width * bmp.height).also { bmp.getPixels(it, 0, bmp.width, 0, 0, bmp.width, bmp.height) }

    private fun matchesRect(box: ReceiptOcr.OcrBox, rect: Rect): Boolean =
        box.left == rect.left && box.top == rect.top && box.right == rect.right && box.bottom == rect.bottom

    private fun refineLowConfidenceBoxes(
        ocr: ReceiptOcr,
        src: Bitmap,
        boxes: List<ReceiptOcr.OcrBox>,
        packet: Boolean,
    ): List<ReceiptOcr.OcrBox> {
        if (boxes.isEmpty()) return emptyList()
        val out = ArrayList<ReceiptOcr.OcrBox>(boxes.size)
        var refinedCount = 0
        for (item in boxes) {
            val compact = item.text.replace(Regex("\\s+"), "")
            if (packet && (RuleEngine.MISSING_PACKET_POINT.matcher(compact).matches() ||
                    RuleEngine.WAITING_ROW.matcher(compact).matches() ||
                    WAITING_UNANCHORED.containsMatchIn(compact))) {
                out.add(item)
                continue
            }
            val lowConfDigit = HAS_DIGIT.containsMatchIn(compact) &&
                item.minCharScore < MICRO_REREAD_MIN_CHAR_SCORE && refinedCount < 3
            if (!lowConfDigit) {
                out.add(item)
                continue
            }
            refinedCount++
            val reread = microRereadBox(ocr, src, Rect(item.left, item.top, item.right, item.bottom), 12, 6, 1.0f)
            if (reread != null && isSafeNumericReplacement(item.text, reread.text) &&
                reread.score >= item.score && reread.minCharScore > item.minCharScore + 0.04f) {
                out.add(reread)
            } else {
                out.add(item)
            }
        }
        return out
    }

    private fun isSafeNumericReplacement(original: String, replacement: String): Boolean {
        val orig = original.trim()
        val repl = replacement.trim()
        if (orig.isEmpty() || repl.isEmpty() || orig == repl) return false
        if (ROI_CONFLICT_CUE.containsMatchIn(orig) || ROI_CONFLICT_CUE.containsMatchIn(repl)) return false
        val origCompact = orig.replace(Regex("\\s+"), "")
        val replCompact = repl.replace(Regex("\\s+"), "")
        if (origCompact.length != replCompact.length) return false
        if (NUMBER_SPAN.findAll(origCompact).count() != 1 || NUMBER_SPAN.findAll(replCompact).count() != 1) return false
        if (leadingSign(origCompact) != leadingSign(replCompact)) return false
        val origDot = origCompact.indexOf('.')
        val replDot = replCompact.indexOf('.')
        if (origDot >= 0 && origDot != replDot) return false
        val allowCommaToDot = origDot < 0 && replDot >= 0 && COMMA_CENTS_ONLY.matches(origCompact)
        if (origDot < 0 && replDot >= 0 && (origCompact[replDot] != ',' || !allowCommaToDot)) return false
        if ((origCompact.contains("¥") || origCompact.contains("￥")) !=
            (replCompact.contains("¥") || replCompact.contains("￥"))) return false
        var diffs = 0
        for (i in origCompact.indices) {
            val a = origCompact[i]
            val b = replCompact[i]
            if (a == b) continue
            if (++diffs > 2) return false
            if (a == ',' && b == '.') {
                if (!allowCommaToDot || i != replDot) return false
            } else if ("0123456789OoIlSB".indexOf(a) < 0 || !b.isDigit()) {
                return false
            }
        }
        return diffs > 0
    }

    private fun leadingSign(s: String): String = when {
        s.startsWith("+") -> "+"
        s.startsWith("-") || s.startsWith("−") || s.startsWith("－") -> "-"
        else -> ""
    }

    private fun microRereadBox(
        ocr: ReceiptOcr,
        src: Bitmap,
        box: Rect,
        padXDiv: Int,
        padYDiv: Int,
        scale: Float,
    ): ReceiptOcr.OcrBox? {
        if (box.width() < 8 || box.height() < 8) return null
        val padX = (box.width() / maxOf(1, padXDiv)).coerceIn(4, 18)
        val padY = (box.height() / maxOf(1, padYDiv)).coerceIn(3, 12)
        val left = maxOf(0, box.left - padX)
        val top = maxOf(0, box.top - padY)
        val right = minOf(src.width, box.right + padX)
        val bottom = minOf(src.height, box.bottom + padY)
        val w = right - left
        val h = bottom - top
        if (w < 8 || h < 8) return null
        val dstW = maxOf(8, (w * scale).roundToInt())
        val dstH = maxOf(8, (h * scale).roundToInt())
        val darkBg = isDarkRegion(src, left, top, w, h)
        val enhanced = Bitmap.createBitmap(dstW, dstH, Bitmap.Config.ARGB_8888)
        return try {
            val c = Canvas(enhanced)
            c.drawColor(if (darkBg) Color.BLACK else Color.WHITE)
            val p = Paint(Paint.FILTER_BITMAP_FLAG)
            val contrast = 1.18f
            val translate = (1f - contrast) * 128f
            p.colorFilter = ColorMatrixColorFilter(ColorMatrix(floatArrayOf(
                contrast, 0f, 0f, 0f, translate,
                0f, contrast, 0f, 0f, translate,
                0f, 0f, contrast, 0f, translate,
                0f, 0f, 0f, 1f, 0f,
            )))
            c.drawBitmap(src, Rect(left, top, right, bottom), Rect(0, 0, dstW, dstH), p)
            val pixels = bitmapPixels(enhanced)
            val hit = ocr.recognizeRegion(pixels, dstW, 0, 0, dstW, dstH) ?: return null
            ReceiptOcr.OcrBox(hit.text, box.left, box.top, box.right, box.bottom, hit.score, hit.minCharScore)
        } catch (_: Throwable) {
            null
        } finally {
            enhanced.recycle()
        }
    }

    private fun isDarkRegion(src: Bitmap, left: Int, top: Int, w: Int, h: Int): Boolean {
        val xs = intArrayOf(left + 1, left + w / 2, maxOf(left, left + w - 2))
        val ys = intArrayOf(top + 1, maxOf(top, top + h - 2))
        var lumaSum = 0
        var count = 0
        for (y in ys) {
            if (y !in 0 until src.height) continue
            for (x in xs) {
                if (x !in 0 until src.width) continue
                val p = src.getPixel(x, y)
                lumaSum += (((p ushr 16) and 0xff) * 77 + ((p ushr 8) and 0xff) * 150 + (p and 0xff) * 29) ushr 8
                count++
            }
        }
        return count > 0 && (lumaSum / count) < 110
    }

    private fun verifyPacketRowsIfNeeded(
        ocr: ReceiptOcr,
        src: Bitmap,
        boxes: List<ReceiptOcr.OcrBox>,
        initialLines: List<String>,
    ): List<String> {
        var lines = initialLines
        if (lines.isEmpty()) return emptyList()
        var waitingBoxCount = 0
        var singleWaitingBox: ReceiptOcr.OcrBox? = null
        for (item in boxes) {
            val compact = item.text.replace(Regex("\\s+"), "")
            val rect = Rect(item.left, item.top, item.right, item.bottom)
            if (RuleEngine.MISSING_PACKET_POINT.matcher(compact).matches()) {
                val reread = microRereadBox(ocr, src, rect, 10, 4, 1.35f)
                if (reread != null && reread.text.isNotEmpty()) {
                    lines = RuleEngine.restorePacketPoint(lines, item.text.trim(), listOf(reread.text))
                }
            }
            if (RuleEngine.WAITING_ROW.matcher(compact).matches() || WAITING_UNANCHORED.containsMatchIn(compact)) {
                waitingBoxCount++
                singleWaitingBox = if (waitingBoxCount == 1) item else null
            }
        }
        var waitingLineCount = 0
        for (line in lines) {
            val compact = line.replace(Regex("\\s+"), "")
            if (RuleEngine.WAITING_ROW.matcher(compact).matches() || WAITING_UNANCHORED.containsMatchIn(compact)) {
                waitingLineCount++
            }
        }
        if (waitingBoxCount == 0 && waitingLineCount == 0) return lines
        val waitingBox = singleWaitingBox
        val target = waitingBox?.text?.trim()
        if (waitingBoxCount == 1 && waitingLineCount == 1 && waitingBox != null && target != null &&
            RuleEngine.WAITING_ROW.matcher(target.replace(Regex("\\s+"), "")).matches() &&
            target in lines) {
            val rect = Rect(waitingBox.left, waitingBox.top, waitingBox.right, waitingBox.bottom)
            val readings = mutableListOf(target)
            microRereadBox(ocr, src, rect, 12, 5, 1.0f)?.text?.takeIf { it.isNotEmpty() }?.let(readings::add)
            microRereadBox(ocr, src, rect, 8, 3, 1.2f)?.text?.takeIf { it.isNotEmpty() }?.let(readings::add)
            microRereadBox(ocr, src, rect, 6, 3, 1.4f)?.text?.takeIf { it.isNotEmpty() }?.let(readings::add)
            val verified = RuleEngine.verifyWaiting(lines, target, readings)
            return if (verified.isEmpty()) redactWaitingAmount(lines, target) else verified
        }
        return redactWaitingAmount(lines, target)
    }

    private fun redactWaitingAmount(baseLines: List<String>, rawTarget: String?): List<String> {
        val rawCompact = rawTarget?.replace(Regex("\\s+"), "") ?: ""
        return baseLines.map { line ->
            val compact = line.replace(Regex("\\s+"), "")
            if (line == rawTarget || (rawCompact.isNotEmpty() && compact.contains(rawCompact)) ||
                RuleEngine.WAITING_ROW.matcher(compact).matches() || WAITING_UNANCHORED.containsMatchIn(compact)) {
                "红包金额待复核"
            } else line
        }
    }

    fun groupByBaseline(boxes: List<ReceiptOcr.OcrBox>): List<String> {
        val sorted = boxes.filter { it.text.trim().isNotEmpty() }
            .sortedWith(compareBy<ReceiptOcr.OcrBox> { (it.top + it.bottom) / 2 }.thenBy { it.left })
        if (sorted.isEmpty()) return emptyList()
        val out = mutableListOf<String>()
        val row = mutableListOf<ReceiptOcr.OcrBox>()
        var anchor: ReceiptOcr.OcrBox? = null
        fun flush() {
            if (row.isEmpty()) return
            row.sortBy { it.left }
            val line = row.joinToString(" ") { it.text.trim() }.trim()
            if (line.isNotEmpty()) out.add(line)
            row.clear()
        }
        for (item in sorted) {
            val a = anchor
            if (a == null || row.isEmpty()) {
                row.add(item)
                anchor = item
                continue
            }
            val minH = maxOf(1, minOf(a.bottom - a.top, item.bottom - item.top))
            val overlap = minOf(a.bottom, item.bottom) - maxOf(a.top, item.top)
            val sameRow = overlap >= minH * 0.45f ||
                abs((a.top + a.bottom) / 2 - (item.top + item.bottom) / 2) <= minH * 0.50f
            if (sameRow) row.add(item) else { flush(); row.add(item); anchor = item }
        }
        flush()
        return out
    }
}
