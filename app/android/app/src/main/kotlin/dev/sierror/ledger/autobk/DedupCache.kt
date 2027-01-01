package dev.sierror.ledger.autobk

/**
 * Thread-safe sliding-window deduplicator for repeated accessibility/OCR/notification events.
 */
class DedupCache {
    enum class Decision {
        ACCEPT,
        SKIP_TRADE_NO,
        SKIP_BURST,
        SKIP_WINDOW,
        POSSIBLE_DUPLICATE,
    }

    private class Entry(var timestampMs: Long, val tradeNo: String) {
        var settled: Boolean = false
    }

    private val tradeNos = LinkedHashMap<String, Long>()
    private val keys = LinkedHashMap<String, Entry>()
    private val amountKeys = LinkedHashMap<String, Entry>()

    @Synchronized
    fun isDuplicateAndRecord(record: ParsedRecord?, windowMs: Long): Boolean =
        evaluateAndRecord(record, windowMs, dupConfirmEnabled = false, uiShowing = false) != Decision.ACCEPT

    @Synchronized
    fun evaluateAndRecord(
        record: ParsedRecord?,
        windowMs: Long,
        dupConfirmEnabled: Boolean,
        uiShowing: Boolean,
    ): Decision {
        if (record == null) return Decision.SKIP_WINDOW
        return evaluateAt(record, windowMs, dupConfirmEnabled, uiShowing, record.capturedAtMs)
    }

    @Synchronized
    fun evaluateAt(
        record: ParsedRecord,
        windowMs: Long,
        dupConfirmEnabled: Boolean,
        uiShowing: Boolean,
        now: Long,
    ): Decision {
        prune(now, maxOf(windowMs, FUZZY_AMOUNT_TTL_MS))

        val tKey = record.tradeNo.takeIf { it.isNotEmpty() }?.let { record.dedupKey() }
        if (tKey != null) {
            val prev = tradeNos[tKey]
            if (prev != null && kotlin.math.abs(now - prev) <= TRADE_NO_TTL_MS) {
                return Decision.SKIP_TRADE_NO
            }
        }

        val exactKey = exactKeyOf(record)
        val amtKey = amountKeyOf(record)
        val prevExact = keys[exactKey]
        val prevAmt = amountKeys[amtKey]

        var inExactWindow = prevExact != null && kotlin.math.abs(now - prevExact.timestampMs) <= windowMs
        var inFuzzyWindow = prevAmt != null && kotlin.math.abs(now - prevAmt.timestampMs) <= FUZZY_AMOUNT_TTL_MS

        if (tKey != null) {
            if (prevExact != null && prevExact.tradeNo.isNotEmpty()) inExactWindow = false
            if (prevAmt != null && prevAmt.tradeNo.isNotEmpty()) inFuzzyWindow = false
        }

        if (inExactWindow || inFuzzyWindow) {
            if (!dupConfirmEnabled) return Decision.SKIP_WINDOW
            if (uiShowing) return Decision.SKIP_BURST
            val latest = if (prevExact != null && (prevAmt == null || prevExact.timestampMs >= prevAmt.timestampMs)) {
                prevExact
            } else prevAmt
            if (latest != null && !latest.settled && kotlin.math.abs(now - latest.timestampMs) <= BURST_TTL_MS) {
                return Decision.SKIP_BURST
            }
            recordEntry(tKey, exactKey, amtKey, now, record.tradeNo)
            return Decision.POSSIBLE_DUPLICATE
        }

        recordEntry(tKey, exactKey, amtKey, now, record.tradeNo)
        return Decision.ACCEPT
    }

    private fun recordEntry(tKey: String?, exactKey: String, amtKey: String, now: Long, tradeNo: String) {
        if (tKey != null) {
            tradeNos.remove(tKey)
            tradeNos[tKey] = now
        }
        keys.remove(exactKey)
        keys[exactKey] = Entry(now, tradeNo)
        amountKeys.remove(amtKey)
        amountKeys[amtKey] = Entry(now, tradeNo)
    }

    @Synchronized
    fun markSettled(record: ParsedRecord?) {
        if (record == null) return
        keys[exactKeyOf(record)]?.settled = true
        amountKeys[amountKeyOf(record)]?.settled = true
    }

    @Synchronized
    fun recordTradeNo(record: ParsedRecord?, now: Long) {
        if (record == null || record.tradeNo.isEmpty()) return
        val tKey = record.dedupKey()
        tradeNos.remove(tKey)
        tradeNos[tKey] = now
    }

    @Synchronized
    fun clear() {
        tradeNos.clear()
        keys.clear()
        amountKeys.clear()
    }

    private fun prune(now: Long, maxKeyWindow: Long) {
        val tIt = tradeNos.entries.iterator()
        while (tIt.hasNext()) {
            val e = tIt.next()
            if (now - e.value > TRADE_NO_TTL_MS || tradeNos.size > MAX_ENTRIES) tIt.remove()
        }
        val kIt = keys.entries.iterator()
        while (kIt.hasNext()) {
            val e = kIt.next()
            if (now - e.value.timestampMs > maxKeyWindow || keys.size > MAX_ENTRIES) kIt.remove()
        }
        val aIt = amountKeys.entries.iterator()
        while (aIt.hasNext()) {
            val e = aIt.next()
            if (now - e.value.timestampMs > FUZZY_AMOUNT_TTL_MS || amountKeys.size > MAX_ENTRIES) aIt.remove()
        }
    }

    companion object {
        private const val TRADE_NO_TTL_MS = 24L * 60L * 60L * 1000L
        private const val FUZZY_AMOUNT_TTL_MS = 3_000L
        private const val BURST_TTL_MS = 2_000L
        private const val MAX_ENTRIES = 512

        private fun exactKeyOf(r: ParsedRecord): String =
            "${r.sourcePkg}|${r.eventKind()}|${r.currency}|${r.amountFen}|${r.normalizedMerchantKey()}"

        private fun amountKeyOf(r: ParsedRecord): String =
            "${r.sourcePkg}|${r.eventKind()}|${r.currency}|${r.amountFen}"
    }
}

object SharedDedup {
    val INSTANCE = DedupCache()
}
