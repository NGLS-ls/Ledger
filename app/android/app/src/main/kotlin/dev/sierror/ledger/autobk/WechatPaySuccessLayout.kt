package dev.sierror.ledger.autobk

import android.graphics.Bitmap
import android.graphics.Rect
import kotlin.math.abs
import kotlin.math.roundToInt

/** 5ms 360px geometric pre-filter for WeChat Pay-Success screens ("支付成功"). */
internal class WechatPaySuccessLayout private constructor() {
    val regions = mutableListOf<Rect>()
    var header: Rect? = null
    var merchant: Rect? = null
    var amount: Rect? = null
    var matched = false
    var loading = false
    private var height = 0
    private var cropLeft = 0
    private var cropWidth = 0
    private var pixels: IntArray? = null
    private var dark = false

    private fun luma(x: Int, y: Int): Int {
        val c = pixels!![y * W + x]
        return ((c shr 16 and 255) + 2 * (c shr 8 and 255) + (c and 255)) ushr 2
    }

    private fun isWeChatGreen(x: Int, y: Int): Boolean {
        val c = pixels!![y * W + x]
        val r = (c shr 16) and 255
        val g = (c shr 8) and 255
        val b = c and 255
        return g >= 120 && g - r >= 45 && g - b >= 20 && r <= 120
    }

    private fun ink(x: Int, y: Int): Boolean {
        val l = luma(x, y)
        return if (dark) l > 98 else l < 185
    }

    private fun detectDarkBackground(): Boolean {
        val xs = intArrayOf(14, W - 15, W / 2)
        val ys = intArrayOf(minOf(height - 1, height / 3), height / 2, minOf(height - 1, height * 2 / 3))
        var darkCount = 0
        for (y in ys) for (x in xs) if (luma(x, y) < 128) darkCount++
        return darkCount >= 5
    }

    private fun bounds(left: Int, right: Int, top: Int, bottom: Int): Rect {
        var start = right
        var end = left
        for (y in top until bottom) {
            for (x in left until right) {
                if (ink(x, y)) {
                    if (x < start) start = x
                    if (x + 1 > end) end = x + 1
                }
            }
        }
        return Rect(start, top, end, bottom)
    }

    private fun padded(r: Rect, src: Bitmap): Rect {
        val dy = maxOf(4, r.height() / 3)
        val dx = maxOf(5, r.height() / 3)
        val scale = cropWidth.toFloat() / W
        return Rect(
            maxOf(0, cropLeft + ((r.left - dx) * scale).roundToInt()),
            maxOf(0, ((r.top - dy) * scale).roundToInt()),
            minOf(src.width, cropLeft + ((r.right + dx) * scale).roundToInt()),
            minOf(src.height, ((r.bottom + dy) * scale).roundToInt()),
        )
    }

    private fun inspect(src: Bitmap) {
        dark = detectDarkBackground()
        var gMinX = W
        var gMaxX = -1
        var gMinY = height
        var gMaxY = -1
        var centerGreen = 0
        var marginGreen = 0
        val scanTop = minOf(height - 1, 30)
        val scanBottom = minOf(height - 1, 290)
        for (y in scanTop until scanBottom) {
            for (x in 10 until W - 10) {
                if (!isWeChatGreen(x, y)) continue
                if (x < 50 || x > W - 50) marginGreen++
                else {
                    centerGreen++
                    if (x < gMinX) gMinX = x
                    if (x > gMaxX) gMaxX = x
                    if (y < gMinY) gMinY = y
                    if (y > gMaxY) gMaxY = y
                }
            }
        }
        if (marginGreen > 36 || centerGreen < 25) return
        val gw = gMaxX - gMinX + 1
        val gh = gMaxY - gMinY + 1
        val gCenter = (gMinX + gMaxX) / 2
        if (gw > 230 || gh < 6 || gh > 130 || abs(gCenter - W / 2) > 52) return

        val rows = mutableListOf<Rect>()
        var first = -1
        var last = -1
        val startY = maxOf(30, gMinY - 4)
        val endY = minOf(height - 20, maxOf(520, gMaxY + 360))
        for (y in startY until endY) {
            var count = 0
            for (x in 14 until W - 14) if (ink(x, y)) count++
            if (count in 4..309) {
                if (first < 0) first = y
                last = y
            } else if (first >= 0 && y - last >= 3) {
                if (last - first >= 4) rows.add(bounds(14, W - 14, first, last + 1))
                first = -1
            }
        }
        loading = rows.size < 2
        if (loading) return

        var bestHero = -1
        var bestH = -1
        for (i in rows.indices) {
            val r = rows[i]
            if (r.top < gMinY + 8 || r.top > 490) continue
            if (r.height() in 14..60 && r.width() in 28..300 &&
                abs(r.centerX() - W / 2) <= 40 && r.height() > bestH) {
                bestH = r.height()
                bestHero = i
            }
        }
        if (bestHero < 0) return

        val heroRect = rows[bestHero]
        header = padded(Rect(maxOf(14, gMinX - 8), gMinY, minOf(W - 14, gMaxX + 8), gMaxY + 1), src)
        amount = padded(heroRect, src)
        regions.add(header!!)
        for (i in 0 until bestHero) {
            val r = rows[i]
            if (r.bottom <= gMaxY + 4 && r.top >= gMinY - 4) continue
            if (abs(r.centerX() - W / 2) <= 50 && r.height() <= 34) {
                val m = padded(r, src)
                merchant = m
                regions.add(m)
            }
        }
        regions.add(amount!!)
        var extra = 0
        for (j in bestHero + 1 until rows.size) {
            if (extra >= 4) break
            val r = rows[j]
            if (r.top - heroRect.bottom > 180) break
            regions.add(padded(r, src))
            extra++
        }
        matched = true
    }

    companion object {
        private const val W = 360

        fun locate(source: Bitmap): WechatPaySuccessLayout {
            val layout = WechatPaySuccessLayout()
            val sw = source.width
            val sh = source.height
            if (sw < W || sh * 2 < sw || sh > sw * 3) return layout
            val working: Bitmap
            var ownWorking = false
            if (sw > (sh * 0.70f).roundToInt()) {
                layout.cropWidth = minOf(sw, maxOf(W, (sh * 0.56f).roundToInt()))
                layout.cropLeft = (sw - layout.cropWidth) / 2
                working = Bitmap.createBitmap(source, layout.cropLeft, 0, layout.cropWidth, sh)
                ownWorking = true
            } else {
                layout.cropLeft = 0
                layout.cropWidth = sw
                working = source
            }
            layout.height = (sh * W.toFloat() / layout.cropWidth).roundToInt()
            val small = Bitmap.createScaledBitmap(working, W, layout.height, false)
            try {
                val px = IntArray(W * layout.height)
                small.getPixels(px, 0, W, 0, 0, W, layout.height)
                layout.pixels = px
                layout.inspect(source)
            } finally {
                layout.pixels = null
                if (small !== working) small.recycle()
                if (ownWorking) working.recycle()
            }
            return layout
        }
    }
}
