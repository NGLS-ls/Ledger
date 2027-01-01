package dev.sierror.ledger.autobk

/** Times are relative to the first packet event. Never add an OCR run to a fixed sleep. */
object PacketTiming {
    fun first(age: Long, wholeDisplay: Boolean, event: Long, entry: Long): Long {
        val inApp = entry > 0 && event >= entry && event - entry <= 10_000L
        val target = if (!wholeDisplay) 160L else if (inApp) 185L else 350L
        return maxOf(0L, target - age)
    }

    /** Negative means stop. Keep a late check for pages drawn without a content event. */
    fun next(captures: Int, age: Long, sinceRequest: Long, conservative: Boolean, packetText: Boolean): Long {
        val target = when (captures) {
            1 -> 550L
            2 -> 1450L
            3 -> if (!packetText) return -1L else 5500L
            else -> return -1L
        }
        val spacing = if (conservative) 1050L else 380L
        return maxOf(0L, maxOf(target - age, spacing - sinceRequest))
    }
}
