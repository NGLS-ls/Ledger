package dev.sierror.ledger.autobk

import java.util.Locale

/**
 * Immutable parsed bookkeeping candidate extracted from WeChat or Alipay.
 * Pure JVM (no Android dependencies).
 */
data class ParsedRecord(
    val id: String,
    val sourcePkg: String,
    val sourceName: String,
    val type: String,
    val amountFen: Long,
    val currency: String = "CNY",
    val merchant: String = "",
    val title: String = "",
    val category: String = defaultCategoryFor(type),
    val note: String = "",
    val tradeNo: String = "",
    val channel: String = CH_ACCESSIBILITY,
    val rawSummary: String = "",
    val timestampMs: Long = 0L,
    val confidence: Int = 80,
    val status: String = STATUS_PENDING,
    val accountId: String = "",
    val toAccountId: String = "",
    val possibleDuplicate: Boolean = false,
    val capturedAtMs: Long = timestampMs,
    // Only a live parser may authorize automatic posting. Never restored from disk.
    val verifiedPayment: Boolean = false,
) {
    fun withEdits(
        type: String = this.type,
        amountFen: Long = this.amountFen,
        category: String = this.category,
        title: String = this.title,
        note: String = this.note,
        status: String = this.status,
        accountId: String = this.accountId,
        toAccountId: String = this.toAccountId,
    ): ParsedRecord = copy(
        type = type,
        amountFen = amountFen,
        category = category.ifEmpty { defaultCategoryFor(type) },
        title = title,
        note = note,
        status = status,
        accountId = accountId,
        toAccountId = toAccountId,
    )

    fun withAccountId(newAccountId: String): ParsedRecord = copy(accountId = newAccountId)
    fun withToAccountId(newToAccountId: String): ParsedRecord = copy(toAccountId = newToAccountId)
    fun withPossibleDuplicate(flag: Boolean): ParsedRecord = copy(possibleDuplicate = flag)
    fun withStatus(newStatus: String): ParsedRecord = copy(status = newStatus)

    fun amountYuan(): Double = amountFen / 100.0

    fun amountYuanString(): String {
        val abs = kotlin.math.abs(amountFen)
        return String.format(Locale.US, "%d.%02d", abs / 100L, abs % 100L)
    }

    fun normalizedMerchantKey(): String =
        if (merchant.isEmpty()) ""
        else merchant.lowercase(Locale.ROOT).replace(Regex("[\\s·•*()（）\\[\\]【】_\\-]+"), "")

    fun isPacket(): Boolean = sourcePkg == PKG_WECHAT && merchant == "微信红包"

    fun eventKind(): String = if (category == "refund") "refund" else type

    fun dedupKey(): String =
        if (tradeNo.isNotEmpty()) "$sourcePkg|${eventKind()}|no:$tradeNo"
        else "$sourcePkg|$type|$amountFen|${normalizedMerchantKey()}"

    fun toMap(): Map<String, Any> {
        val m = LinkedHashMap<String, Any>()
        m["id"] = id
        m["sourcePkg"] = sourcePkg
        m["sourceName"] = sourceName
        m["type"] = type
        m["amountFen"] = amountFen
        m["currency"] = currency
        m["merchant"] = merchant
        m["title"] = title
        m["category"] = category
        m["note"] = note
        m["tradeNo"] = tradeNo
        m["channel"] = channel
        // Raw notification and OCR text are never stored in history.
        m["capturedAtMs"] = capturedAtMs
        m["timestampMs"] = timestampMs
        m["confidence"] = confidence
        m["status"] = status
        if (accountId.isNotEmpty()) m["accountId"] = accountId
        if (toAccountId.isNotEmpty()) m["toAccountId"] = toAccountId
        if (possibleDuplicate) m["possibleDuplicate"] = true
        return m
    }

    companion object {
        const val PKG_WECHAT = "com.tencent.mm"
        const val PKG_ALIPAY = "com.eg.android.AlipayGphone"

        const val TYPE_EXPENSE = "expense"
        const val TYPE_INCOME = "income"
        const val TYPE_TRANSFER = "transfer"

        const val CH_ACCESSIBILITY = "accessibility"
        const val CH_NOTIFICATION = "notification"
        const val CH_OCR = "ocr"

        const val STATUS_PENDING = "pending"
        const val STATUS_APPROVED = "approved"
        const val STATUS_SAVED = "saved"
        const val STATUS_IGNORED = "ignored"
        const val STATUS_FAILED = "failed"

        // Ledger built-in category IDs aligned with starterCategories() in app/lib/model.dart
        val EXPENSE_CATEGORIES = listOf(
            "food", "coffee", "train", "market", "daily",
            "cloud", "phone", "home", "doctor", "music",
            "learning", "fitness", "gift", "trip", "game", "misc"
        )

        val INCOME_CATEGORIES = listOf(
            "pay", "bonus", "refund", "interest", "freelance", "cash"
        )

        val TRANSFER_CATEGORIES = listOf("transfer", "repay")

        fun categoriesForType(type: String): List<String> = when (type) {
            TYPE_INCOME -> INCOME_CATEGORIES
            TYPE_TRANSFER -> TRANSFER_CATEGORIES
            else -> EXPENSE_CATEGORIES
        }

        fun isValidCategoryForType(type: String, category: String?): Boolean =
            !category.isNullOrEmpty() && categoriesForType(type).contains(category)

        fun defaultCategoryFor(type: String): String = when (type) {
            TYPE_INCOME -> "cash"
            TYPE_TRANSFER -> "transfer"
            else -> "daily"
        }

        fun sourceDisplayName(pkg: String?): String = when (pkg) {
            PKG_WECHAT -> "微信"
            PKG_ALIPAY -> "支付宝"
            else -> pkg ?: "未知"
        }

        fun typeLabel(type: String): String = when (type) {
            TYPE_INCOME -> "收入"
            TYPE_TRANSFER -> "转账"
            else -> "支出"
        }

        fun channelLabel(channel: String): String = when (channel) {
            CH_NOTIFICATION -> "通知栏"
            CH_OCR -> "端侧 OCR"
            else -> "页面识别"
        }

        fun categoryLabel(cat: String?): String = when (cat) {
            "food" -> "餐饮"
            "coffee" -> "咖啡"
            "train" -> "交通"
            "market" -> "购物"
            "daily" -> "日用"
            "cloud" -> "订阅"
            "phone" -> "通讯"
            "home" -> "居家"
            "doctor" -> "医疗"
            "music" -> "娱乐"
            "learning" -> "学习"
            "fitness" -> "运动"
            "gift" -> "人情"
            "trip" -> "旅行"
            "game" -> "游戏"
            "misc" -> "其他"
            "pay" -> "工资"
            "freelance" -> "兼职"
            "interest" -> "利息"
            "bonus" -> "奖金"
            "refund" -> "退款"
            "cash" -> "其他收入"
            "transfer" -> "转账"
            "repay" -> "还款"
            else -> cat?.takeIf { it.isNotEmpty() } ?: "其他"
        }

        fun fromMap(m: Map<String, Any?>): ParsedRecord {
            fun str(k: String, def: String = "") = m[k]?.toString() ?: def
            fun lng(k: String, def: Long = 0L): Long = when (val v = m[k]) {
                is Number -> v.toLong()
                is String -> v.toLongOrNull() ?: def
                else -> def
            }
            val type = str("type", TYPE_EXPENSE)
            val ts = lng("timestampMs", 0L)
            return ParsedRecord(
                id = str("id"),
                sourcePkg = str("sourcePkg"),
                sourceName = str("sourceName"),
                type = type,
                amountFen = lng("amountFen", 0L),
                currency = str("currency", "CNY").ifEmpty { "CNY" },
                merchant = str("merchant"),
                title = str("title"),
                category = str("category").ifEmpty { defaultCategoryFor(type) },
                note = str("note"),
                tradeNo = str("tradeNo"),
                channel = str("channel", CH_ACCESSIBILITY).ifEmpty { CH_ACCESSIBILITY },
                rawSummary = "",
                timestampMs = ts,
                confidence = lng("confidence", 80L).toInt(),
                status = str("status", STATUS_PENDING).ifEmpty { STATUS_PENDING },
                accountId = str("accountId"),
                toAccountId = str("toAccountId"),
                possibleDuplicate = m["possibleDuplicate"] == true,
                capturedAtMs = lng("capturedAtMs", ts),
                verifiedPayment = false,
            )
        }
    }
}
