package dev.sierror.ledger.autobk

import android.content.Context
import org.json.JSONArray
import org.json.JSONObject
import java.io.File
import java.text.SimpleDateFormat
import java.util.Date
import java.util.Locale

/**
 * Local-only atomic persistence for auto-bookkeeping queue, history, and sanitized diagnostic tags.
 * Never mutates Ledger's personal.json directly; approved items are flushed safely by Dart's Library.
 */
class AutobkStore(context: Context) {
    data class CommitOutcome(val success: Boolean, val duplicate: Boolean = false, val error: String = "") {
        fun message(r: ParsedRecord): String = when {
            duplicate -> "已存在相同流水，跳过重复记账"
            else -> "已记账：${ParsedRecord.typeLabel(r.type)} ¥${r.amountYuanString()}"
        }
    }

    private val app: Context = context.applicationContext
    private val config = AutobkConfig(app)
    private val dir = File(app.noBackupFilesDir, "autobk").apply { if (!exists()) mkdirs() }
    private val recordsFile = File(dir, "records.json")
    private val diagFile = File(dir, "diag.log")

    fun loadAll(): List<ParsedRecord> = synchronized(LOCK) {
        try {
            loadAllStrictLocked()
        } catch (_: Exception) {
            emptyList()
        }
    }

    fun loadPending(): List<ParsedRecord> = loadAll().filter {
        it.status == ParsedRecord.STATUS_PENDING || it.status == ParsedRecord.STATUS_FAILED
    }

    fun loadApproved(): List<ParsedRecord> = loadAll().filter {
        it.status == ParsedRecord.STATUS_APPROVED
    }

    fun findById(id: String?): ParsedRecord? {
        if (id.isNullOrEmpty()) return null
        return loadAll().firstOrNull { it.id == id }
    }

    fun upsert(record: ParsedRecord?): Boolean {
        if (record == null) return false
        synchronized(LOCK) {
            val list = try {
                loadAllStrictLocked().toMutableList()
            } catch (_: Exception) {
                return false
            }
            val idx = list.indexOfFirst { it.id == record.id }
            if (idx >= 0) list[idx] = record else list.add(0, record)
            var closed = 0
            val it = list.iterator()
            while (it.hasNext()) {
                val state = it.next().status
                if ((state == ParsedRecord.STATUS_SAVED || state == ParsedRecord.STATUS_IGNORED) && ++closed > MAX_RECORDS) {
                    it.remove()
                }
            }
            return saveAllLocked(list)
        }
    }

    fun transitionPendingStatus(id: String?, targetStatus: String): Boolean {
        if (id.isNullOrEmpty()) return false
        synchronized(LOCK) {
            val list = try {
                loadAllStrictLocked().toMutableList()
            } catch (_: Exception) {
                return false
            }
            val idx = list.indexOfFirst { it.id == id }
            if (idx < 0) return false
            val cur = list[idx]
            if (cur.status != ParsedRecord.STATUS_PENDING && cur.status != ParsedRecord.STATUS_FAILED) return false
            list[idx] = cur.withStatus(targetStatus)
            val saved = saveAllLocked(list)
            if (saved) notifyBridge()
            return saved
        }
    }

    /**
     * Atomically approves a record for persistence by Dart's Library (never writing personal.json from Kotlin).
     */
    fun approveRecord(record: ParsedRecord, learn: Boolean): CommitOutcome {
        val outcome: CommitOutcome
        synchronized(LOCK) {
            val list = try {
                loadAllStrictLocked().toMutableList()
            } catch (_: Exception) {
                return CommitOutcome(false, error = "本地记录读取失败")
            }
            val idx = list.indexOfFirst { it.id == record.id }
            if (idx < 0) return CommitOutcome(false, error = "记录已失效，请重新核对")
            val existing = list[idx]
            if (existing.status == ParsedRecord.STATUS_SAVED || existing.status == ParsedRecord.STATUS_APPROVED) {
                return CommitOutcome(true, duplicate = true)
            }
            if (existing.status == ParsedRecord.STATUS_IGNORED) {
                return CommitOutcome(false, error = "该笔记录已被忽略")
            }
            if (!learn && (!config.trusted(record.sourcePkg) ||
                    record.sourcePkg !in config.getWhitelistPackages() ||
                    !config.isNodeCaptureEnabled || config.isPopupConfirmMode ||
                    !CapturePolicy.mayAutoCommit(record))) {
                return CommitOutcome(false, error = "自动入账条件已变化")
            }
            if (record.amountFen <= 0L) {
                return CommitOutcome(false, error = "请输入有效金额")
            }
            if (record.type == ParsedRecord.TYPE_TRANSFER &&
                (record.accountId.isEmpty() || record.toAccountId.isEmpty() || record.accountId == record.toAccountId)) {
                return CommitOutcome(false, error = "请选择不同的转出和转入账户")
            }
            if (record.tradeNo.isNotEmpty() && !record.possibleDuplicate) {
                val dup = list.any { prior ->
                    prior.id != record.id &&
                        prior.dedupKey() == record.dedupKey() &&
                        (prior.status == ParsedRecord.STATUS_SAVED || prior.status == ParsedRecord.STATUS_APPROVED)
                }
                if (dup) {
                    list[idx] = record.withStatus(ParsedRecord.STATUS_IGNORED)
                    saveAllLocked(list)
                    return CommitOutcome(true, duplicate = true)
                }
            }
            val approved = record.withStatus(ParsedRecord.STATUS_APPROVED)
            list[idx] = approved
            if (!saveAllLocked(list)) {
                return CommitOutcome(false, error = "写入待入账队列失败")
            }
            if (learn && record.merchant.isNotEmpty()) {
                config.rememberMerchantRule(
                    record.sourcePkg,
                    record.eventKind(),
                    record.merchant,
                    record.category,
                    record.accountId,
                    record.title,
                )
            }
            log("LEDGER")
            outcome = CommitOutcome(true)
        }
        if (outcome.success) notifyBridge()
        return outcome
    }

    /** Called by Dart Library after a record has been atomically written to personal.json. */
    fun acknowledge(savedIds: List<String>, failedIds: List<String>) {
        if (savedIds.isEmpty() && failedIds.isEmpty()) return
        val savedSet = savedIds.toSet()
        val failedSet = failedIds.toSet()
        synchronized(LOCK) {
            val list = try {
                loadAllStrictLocked().toMutableList()
            } catch (_: Exception) {
                return
            }
            var changed = false
            for (i in list.indices) {
                val cur = list[i]
                if (cur.id in savedSet && cur.status == ParsedRecord.STATUS_APPROVED) {
                    list[i] = cur.withStatus(ParsedRecord.STATUS_SAVED)
                    changed = true
                } else if (cur.id in failedSet && cur.status == ParsedRecord.STATUS_APPROVED) {
                    list[i] = cur.withStatus(ParsedRecord.STATUS_FAILED)
                    changed = true
                }
            }
            if (changed) saveAllLocked(list)
        }
    }

    /** Checks if a dated bill detail matches an already-booked tradeNo or recent pay-success entry. */
    fun reconcileBookedBill(candidate: ParsedRecord): Boolean {
        if (candidate.tradeNo.isEmpty()) return false
        synchronized(LOCK) {
            val list = try {
                loadAllStrictLocked().toMutableList()
            } catch (_: Exception) {
                return false
            }
            for (i in list.indices) {
                val prior = list[i]
                if (prior.status != ParsedRecord.STATUS_SAVED && prior.status != ParsedRecord.STATUS_APPROVED) continue
                if (prior.tradeNo == candidate.tradeNo && prior.sourcePkg == candidate.sourcePkg) return true
                if (prior.tradeNo.isEmpty() && prior.sourcePkg == candidate.sourcePkg &&
                    prior.type == candidate.type && prior.amountFen == candidate.amountFen &&
                    kotlin.math.abs(prior.timestampMs - candidate.timestampMs) <= 180_000L) {
                    list[i] = prior.copy(tradeNo = candidate.tradeNo)
                    saveAllLocked(list)
                    return true
                }
            }
        }
        return config.recentEntries().any { it.tradeNo == candidate.tradeNo }
    }

    /** Checks for similar entries in native history AND recent personal book snapshot synced from Dart. */
    fun hasSimilar(candidate: ParsedRecord, windowMs: Long): Boolean {
        val checkWindow = maxOf(windowMs, 120_000L)
        for (prior in loadAll()) {
            if (prior.id == candidate.id) continue
            if (prior.status != ParsedRecord.STATUS_SAVED && prior.status != ParsedRecord.STATUS_APPROVED) continue
            if (candidate.tradeNo.isNotEmpty() && prior.tradeNo == candidate.tradeNo) return true
            if (prior.type == candidate.type && prior.amountFen == candidate.amountFen &&
                kotlin.math.abs(prior.timestampMs - candidate.timestampMs) <= checkWindow) {
                return true
            }
        }
        for (recent in config.recentEntries()) {
            if (candidate.tradeNo.isNotEmpty() && recent.tradeNo == candidate.tradeNo) return true
            if (recent.type == candidate.type && recent.fen == candidate.amountFen &&
                kotlin.math.abs(recent.timeMs - candidate.timestampMs) <= checkWindow) {
                return true
            }
        }
        return false
    }

    fun clearAllRecords() {
        synchronized(LOCK) {
            saveAllLocked(emptyList())
        }
    }

    fun log(tag: String) {
        if (!config.isDebugLogEnabled || !tag.matches(Regex("[A-Z_]{1,32}"))) return
        appendLog(tag)
    }

    fun logDetailFrame(bill: Boolean, elapsedMs: Long) {
        if (!config.isDebugLogEnabled || elapsedMs < 0L) return
        appendLog((if (bill) "BILL_FRAME_MS " else "PACKET_FRAME_MS ") + minOf(99999L, elapsedMs))
    }

    fun logBillTiming(wait: Long, read: Long) {
        if (!config.isDebugLogEnabled || wait < 0L || read < 0L) return
        appendLog("BILL_TIMING_MS ${minOf(99999L, wait)} ${minOf(99999L, read)}")
    }

    fun logBillSample(age: Long, capture: Long, recognition: Long) {
        if (!config.isDebugLogEnabled || age < 0L || capture < 0L || recognition < 0L) return
        appendLog("BILL_SAMPLE_MS ${minOf(99999L, age)} ${minOf(99999L, capture)} ${minOf(99999L, recognition)}")
    }

    fun logWalletHit(wait: Long, read: Long, fast: Boolean) {
        if (!config.isDebugLogEnabled || wait < 0L || read < 0L) return
        val timing = "BILL_TIMING_MS ${minOf(99999L, wait)} ${minOf(99999L, read)}"
        if (fast) appendLog(timing, "WX_WALLET_FAST", "WX_WALLET_HIT")
        else appendLog(timing, "WX_WALLET_HIT")
    }

    private fun appendLog(vararg tags: String) {
        synchronized(LOG_LOCK) {
            try {
                val stamp = SimpleDateFormat("HH:mm:ss", Locale.US).format(Date())
                val lines = readDiagLinesLocked().toMutableList()
                for (tag in tags) lines.add(0, "$stamp [$tag]")
                while (lines.size > MAX_LOG_LINES) lines.removeAt(lines.size - 1)
                writeAtomic(diagFile, lines.joinToString("\n"))
            } catch (_: Exception) {
            }
        }
    }

    fun readLogs(): List<String> = synchronized(LOG_LOCK) { readDiagLinesLocked() }

    fun clearLogs() {
        synchronized(LOG_LOCK) {
            try { writeAtomic(diagFile, "") } catch (_: Exception) {}
        }
    }

    private fun readDiagLinesLocked(): List<String> {
        if (!diagFile.exists()) return emptyList()
        return try {
            diagFile.readText(Charsets.UTF_8).split('\n').filter { DIAG_LINE.matches(it) }
        } catch (_: Exception) {
            emptyList()
        }
    }

    private fun loadAllStrictLocked(): List<ParsedRecord> {
        if (!recordsFile.exists()) return emptyList()
        val raw = recordsFile.readText(Charsets.UTF_8).trim()
        if (raw.isEmpty()) return emptyList()
        val arr = JSONArray(raw)
        val out = ArrayList<ParsedRecord>(arr.length())
        for (i in 0 until arr.length()) {
            val obj = arr.optJSONObject(i) ?: continue
            val map = LinkedHashMap<String, Any?>()
            val keys = obj.keys()
            while (keys.hasNext()) {
                val k = keys.next()
                map[k] = obj.opt(k)
            }
            out.add(ParsedRecord.fromMap(map))
        }
        return out
    }

    private fun saveAllLocked(list: List<ParsedRecord>): Boolean = try {
        val arr = JSONArray()
        for (r in list) {
            val obj = JSONObject()
            for ((k, v) in r.toMap()) obj.put(k, v)
            arr.put(obj)
        }
        writeAtomic(recordsFile, arr.toString())
        true
    } catch (_: Exception) {
        false
    }

    private fun writeAtomic(target: File, text: String) {
        val tmp = File(target.parentFile, "${target.name}.next")
        tmp.writeBytes(text.toByteArray(Charsets.UTF_8))
        if (!tmp.renameTo(target)) {
            target.writeBytes(text.toByteArray(Charsets.UTF_8))
            tmp.delete()
        }
    }

    companion object {
        private val LOCK = Any()
        private val LOG_LOCK = Any()
        private val DIAG_LINE = Regex(
            "\\d\\d:\\d\\d:\\d\\d \\[(?:[A-Z_]+|(?:PACKET|BILL)_FRAME_MS \\d{1,5}" +
                "|BILL_TIMING_MS \\d{1,5} \\d{1,5}|BILL_SAMPLE_MS(?: \\d{1,5}){3})\\]"
        )
        private const val MAX_RECORDS = 200
        private const val MAX_LOG_LINES = 120

        @Volatile var onChanged: (() -> Unit)? = null

        fun notifyBridge() {
            try { onChanged?.invoke() } catch (_: Throwable) {}
        }
    }
}
