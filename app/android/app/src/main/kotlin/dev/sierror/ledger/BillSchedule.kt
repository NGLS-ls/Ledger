package dev.sierror.ledger

import java.util.BitSet
import java.util.Calendar
import java.util.GregorianCalendar
import java.util.Locale
import java.util.TimeZone

internal const val NO_BILL_DAY = Int.MIN_VALUE

/** Civil dates only. A small recent set makes a second visit to the same
 * local date harmless, for example when crossing the international date line. */
internal data class BillHistory(
    val next: Int = NO_BILL_DAY,
    val missed: Int = NO_BILL_DAY,
    val sent: Set<Int> = emptySet()
)

/** Android-independent wall-clock calculation. The bitmap is little endian,
 * and each bit represents a calendar date, including a possible lead period.
 * This code deliberately never adds 24 hours to a previously scheduled time. */
internal class BillSchedule(
    private val minute: Int,
    private val anchor: Int,
    bitmap: ByteArray,
    private val zone: TimeZone = TimeZone.getDefault()
) {
    private val days = BitSet.valueOf(bitmap)

    init {
        require(minute in 0..1439 && anchor in -25567..84005)
        require(days.length() <= 84006 - anchor)
    }

    fun localDay(millis: Long): Int =
        Math.floorDiv(millis + zone.getOffset(millis), 86400000L).toInt()

    private fun civil(day: Int) = GregorianCalendar(TimeZone.getTimeZone("UTC"), Locale.US).apply {
        timeInMillis = day * 86400000L
    }

    private fun first(start: Int): Int {
        val bit = days.nextSetBit(maxOf(0, start - anchor))
        return if (bit < 0) NO_BILL_DAY else anchor + bit
    }

    fun trigger(day: Int): Long {
        val date = civil(day)
        val time = GregorianCalendar(zone, Locale.US).apply {
            clear()
            // The local calendar normalizes a missing spring time. A repeated
            // hour in autumn still has just one civil date in the sent set.
            set(date.get(Calendar.YEAR), date.get(Calendar.MONTH),
                date.get(Calendar.DAY_OF_MONTH), minute / 60, minute % 60, 0)
        }
        return time.timeInMillis
    }

    fun describe(day: Int): String {
        val clock = String.format(Locale.US, "%02d:%02d", minute / 60, minute % 60)
        if (day == NO_BILL_DAY) return "暂无待提醒的账单。提醒时间为 $clock。"
        val date = civil(day)
        val month = date.get(Calendar.MONTH) + 1
        return "下次提醒在 $month 月 ${date.get(Calendar.DAY_OF_MONTH)} 日 $clock，轻点查看账单。"
    }

    /** Returns one future wake-up at most. A resume can deliver an overdue,
     * previously armed reminder for today. It cannot send one for an older
     * day, a newly entered backdated bill, or a newly selected earlier time.
     * A failed delivery remains retryable today without blocking later days. */
    fun advance(
        now: Long,
        previous: BillSchedule,
        history: BillHistory,
        deliver: () -> Boolean
    ): BillHistory {
        val today = localDay(now)
        val recent = history.sent.filterTo(mutableSetOf()) { it in today - 7..today + 2 }
        if (days.isEmpty) return BillHistory(sent = recent)

        var missed = history.missed.takeIf {
            it in today - 7..today && it !in recent
        } ?: NO_BILL_DAY
        val armed = history.next
        if (armed in today - 7 until today && armed !in recent) {
            missed = maxOf(missed, armed)
        }

        var next = first(today)
        if (missed == today && (next != today || previous.minute != minute)) {
            missed = NO_BILL_DAY
        }
        if (next == today && now >= trigger(today)) {
            val wasDue = previous.minute == minute && previous.first(today) == today &&
                (armed != NO_BILL_DAY && armed <= today || missed == today)
            if (today !in recent && wasDue) {
                if (deliver()) {
                    recent.add(today)
                    if (missed == today) missed = NO_BILL_DAY
                } else {
                    missed = today
                }
            }
            next = first(today + 1)
        }
        while (next != NO_BILL_DAY && next in recent) next = first(next + 1)
        return BillHistory(next, missed, recent)
    }
}
