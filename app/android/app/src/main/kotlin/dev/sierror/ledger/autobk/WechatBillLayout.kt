package dev.sierror.ledger.autobk

import android.graphics.Bitmap
import android.graphics.Rect
import kotlin.math.abs
import kotlin.math.roundToInt

/** Locate the centered amount and two-column receipt on a low-resolution copy. */
internal class WechatBillLayout private constructor() {
    val regions = mutableListOf<Rect>()
    val labels = mutableListOf<Rect>()
    val pairValues = mutableListOf<Rect>()
    var amount: Rect? = null
    var list = false
    var loading = false
    var receiptHint = false
    private var height = 0
    private var cropLeft = 0
    private var cropWidth = 0
    private var pixels: IntArray? = null
    private var dark = false

    private fun luma(x: Int, y: Int): Int {
        val c = pixels!![y * W + x]
        return ((c shr 16 and 255) + 2 * (c shr 8 and 255) + (c and 255)) ushr 2
    }

    private fun ink(x: Int, y: Int): Boolean {
        val l = luma(x, y)
        return if (dark) l > 98 else l < 185
    }

    private fun detectDarkBackground(): Boolean {
        val xs = intArrayOf(10, W - 11, W / 2)
        val ys = intArrayOf(minOf(height - 1, height / 4), height / 2, minOf(height - 1, height * 3 / 4))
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
        val dy = maxOf(3, r.height() / 4)
        val dx = maxOf(4, r.height() / 3)
        val scale = cropWidth.toFloat() / W
        return Rect(
            maxOf(0, cropLeft + ((r.left - dx) * scale).roundToInt()),
            maxOf(0, ((r.top - dy) * scale).roundToInt()),
            minOf(src.width, cropLeft + ((r.right + dx) * scale).roundToInt()),
            minOf(src.height, ((r.bottom + dy) * scale).roundToInt()),
        )
    }

    private fun findColumnSplit(rows: List<Rect>, startIdx: Int): Int {
        val colInk = IntArray(W)
        var scanned = 0
        var prevBottom = -1
        var j = startIdx
        while (j < rows.size && scanned < 10) {
            val row = rows[j++]
            if (row.top > height - 50) break
            if (prevBottom >= 0 && scanned >= 3 && row.top - prevBottom >= 34) break
            prevBottom = row.bottom
            scanned++
            for (y in row.top until row.bottom) {
                for (x in 68..156) if (ink(x, y)) colInk[x]++
            }
        }
        if (scanned < 2) return 96
        var bestRunStart = -1
        var bestRunLen = 0
        var curStart = -1
        for (x in 72..152) {
            if (colInk[x] == 0) {
                if (curStart < 0) curStart = x
                val len = x - curStart + 1
                if (len > bestRunLen) { bestRunLen = len; bestRunStart = curStart }
            } else curStart = -1
        }
        if (bestRunLen >= 6) return bestRunStart + bestRunLen / 2
        var bestX = 96
        var bestVal = Int.MAX_VALUE
        for (x in 76..146) if (colInk[x] < bestVal) { bestVal = colInk[x]; bestX = x }
        return bestX
    }

    private fun hasLeftIconBlock(row: Rect): Boolean {
        val x1 = minOf(58, row.right)
        val x0 = maxOf(8, row.left)
        if (x1 - x0 < 16 || row.height() < 26) return false
        val total = (x1 - x0) * row.height()
        var inkCount = 0
        for (y in row.top until row.bottom) for (x in x0 until x1) if (ink(x, y)) inkCount++
        return inkCount * 100 >= total * 24
    }

    private fun findRows(src: Bitmap) {
        dark = detectDarkBackground()
        val rows = mutableListOf<Rect>()
        var first = -1
        var last = -1
        for (y in 64 until height - 16) {
            var count = 0
            for (x in 12 until W - 12) if (ink(x, y)) count++
            if (count in 4..311) {
                if (first < 0) first = y
                last = y
            } else if (first >= 0 && y - last >= 3) {
                if (last - first >= 5) rows.add(bounds(12, W - 12, first, last + 1))
                first = -1
            }
        }
        loading = rows.size < 4
        if (loading) return

        var bestHeroIdx = -1
        var bestHeroHeight = -1
        val maxHeroScan = minOf(rows.size, 8)
        for (i in 1 until maxHeroScan) {
            val hero = rows[i]
            val name = rows[i - 1]
            if (isHeroCandidate(hero, name) && hero.height() > bestHeroHeight) {
                bestHeroHeight = hero.height()
                bestHeroIdx = i
            }
        }
        if (bestHeroIdx > 0) {
            val i = bestHeroIdx
            val hero = rows[i]
            val name = rows[i - 1]
            receiptHint = true
            val splitX = findColumnSplit(rows, i + 1)
            var pairs = 0
            val body = mutableListOf<Rect>()
            val foundLabels = mutableListOf<Rect>()
            val foundValues = mutableListOf<Rect>()
            var prevBottom = hero.bottom
            for (j in i + 1 until rows.size) {
                val row = rows[j]
                if (row.top > height - 50) break
                if (pairs >= 4 && row.top - prevBottom >= 34) break
                if (pairs >= 10 || body.size > 24) break
                val left = bounds(12, splitX, row.top, row.bottom)
                val right = bounds(splitX, W - 12, row.top, row.bottom)
                if (left.left in 12..55 && left.width() > 10 && right.width() > 5 && right.left - left.right >= 6) {
                    pairs++
                    val label = padded(left, src)
                    val value = padded(right, src)
                    foundLabels.add(label)
                    foundValues.add(value)
                    body.add(label)
                    body.add(value)
                } else if (pairs > 0 && row.left >= splitX - 8 && row.width() > 5) {
                    body.add(padded(row, src))
                } else if (pairs < 3) {
                    body.add(padded(row, src))
                }
                prevBottom = row.bottom
            }
            if (pairs >= 3) {
                val heroBox = padded(hero, src)
                amount = heroBox
                if (i >= 2) {
                    val prevName = rows[i - 2]
                    if (name.top - prevName.bottom <= 22 && prevName.height() <= 32 &&
                        abs(prevName.centerX() - W / 2) <= 36) {
                        regions.add(padded(prevName, src))
                    }
                }
                regions.add(padded(name, src))
                regions.add(heroBox)
                regions.addAll(body)
                labels.addAll(foundLabels)
                pairValues.addAll(foundValues)
                return
            }
        }

        if (bestHeroIdx <= 0) {
            var entries = 0
            for (row in rows) {
                if (row.left < 30 && row.right > 328 && row.height() in 28..84 &&
                    hasLeftIconBlock(row) && ++entries >= 3) {
                    list = true
                    return
                }
            }
        }
    }

    companion object {
        private const val W = 360

        fun locate(source: Bitmap): WechatBillLayout {
            val layout = WechatBillLayout()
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
                layout.findRows(source)
            } finally {
                layout.pixels = null
                if (small !== working) small.recycle()
                if (ownWorking) working.recycle()
            }
            return layout
        }

        private fun isHeroCandidate(hero: Rect, name: Rect): Boolean =
            hero.top in 115..345 &&
                hero.height() in 18..48 &&
                hero.width() in 32..270 &&
                abs(hero.centerX() - W / 2) <= 20 &&
                abs(name.centerX() - W / 2) <= 36 &&
                name.height() <= 32 &&
                hero.top - name.bottom <= 68 &&
                hero.height() >= name.height() + 4
    }
}
