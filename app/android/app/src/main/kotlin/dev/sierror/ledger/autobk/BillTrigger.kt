package dev.sierror.ledger.autobk

/** Pure checks for live bill details. Window identity, OCR permission and posting are separate. */
object BillTrigger {
    private val SPACE = Regex("\\s+")
    private val REJECT = Regex(
        "筛选交易|查找交易|收支统计|账单列表|按住说话|公众号|服务号|小程序首页|https?://|" +
            "输入密码|验证码|确认付款|立即付款|立即支付|待支付|待付款|处理中|支付中|" +
            "交易关闭|已关闭|已取消|已撤销|支付失败|交易失败|退款中|未支付|尚未到账"
    )
    private val TIME = Regex("(?:支付|交易|付款|收款|领取|退款)时间")
    private val METHOD = Regex("支付方式|支付万式|付款方式|收款方式")
    private val SETTLED = Regex(
        "支付成功|交易成功|付款成功|收款成功|已存入零钱|已到账|已收款|退款成功|退款到账|已退款|已全额退款|还款成功|转账成功"
    )
    private val SIGNED = Regex("^[|丨]?([+−－-])[¥￥]?((?:\\d{1,3}(?:,\\d{3})+|\\d{1,8})\\.\\d{2})元?$")
    private val SPOKEN_AMOUNT = Regex("^(支出|收入)[:：]?[¥￥]?((?:\\d{1,3}(?:,\\d{3})+|\\d{1,8})(?:\\.\\d{1,2})?)元$")
    private val PACKET_REFUND_OK = Regex(".*退款状态[:：]?已退款.*")
    private val PACKET_REFUND_REJECT = Regex(".*(?:部分退款|退款失败|待退款|支付成功|收款成功|当前状态|转账|支付时间|原支付金额).*")
    private val EXCLUDED_TXN_STATUS = Regex(
        "(?:当前状态|退款状态|交易状态)[:：]?.*(?:退款|退回|转账|还款|提现)" +
            "|^(?:已退款|已全额退款|部分退款|已部分退款|退款成功|退款到账|已退回|原路退回|转账成功|还款成功|提现成功|已发起提现|信用卡还款|花呗还款|零钱提现|微信转账)$" +
            "|(?:微信转账|转账给|来自转账|发起转账|信用卡还款|花呗还款|借呗还款|零钱提现|已全额退款|部分退款|退款成功|退款到账|退款单号)"
    )
    private val EXCLUDED_HEADER_KIND = Regex(
        "(?:微信转账|向.*转账|转账给|信用卡还款|花呗还款|借呗还款|零钱提现|提现到|零钱充值|零钱通转|余额宝转|退款$|-退款)"
    )

    const val ALIPAY_TITLE_ID = "com.alipay.multiplatform.phone.xriver_integration:id/textView_title"

    private fun stripSpaces(value: String): String = SPACE.replace(value, "")

    fun normalizeAlipayNodes(lines: MutableList<String>) {
        for (i in lines.indices) {
            val value = lines[i]
            if (!value.endsWith("元")) continue
            val m = SPOKEN_AMOUNT.matchEntire(stripSpaces(value)) ?: continue
            var yuan = m.groupValues[2]
            val dot = yuan.indexOf('.')
            yuan = when {
                dot < 0 -> "$yuan.00"
                dot == yuan.length - 2 -> "${yuan}0"
                else -> yuan
            }
            lines[i] = (if (m.groupValues[1] == "支出") "-" else "+") + yuan
        }
    }

    fun merchantAboveAmount(lines: List<String>): String {
        for (i in 1 until lines.size) {
            if (SIGNED.matches(stripSpaces(lines[i]))) {
                return lines[i - 1].replace(Regex("[>〉›》]+$"), "").trim()
            }
        }
        return ""
    }

    fun compact(lines: List<String>): String = stripSpaces(lines.joinToString(""))

    fun blocked(text: String): Boolean = REJECT.containsMatchIn(text)

    fun detailTitle(title: CharSequence?): Boolean {
        val s = title?.toString() ?: ""
        return s == "账单详情" || s == "交易详情"
    }

    fun evidence(pkg: String, text: String): Boolean {
        if (blocked(text) || !TIME.containsMatchIn(text)) return false
        val heading = text.contains("账单详情") || text.contains("交易详情")
        if (pkg == ParsedRecord.PKG_WECHAT) {
            return packetRefund(text) || (heading || text.contains("当前状态")) &&
                (text.contains("交易单号") || text.contains("账单服务") || METHOD.containsMatchIn(text))
        }
        return pkg == ParsedRecord.PKG_ALIPAY && heading &&
            (METHOD.containsMatchIn(text) || text.contains("账单分类") || text.contains("收款方全称"))
    }

    fun packetRefund(text: String): Boolean =
        text.contains("微信红包") &&
            PACKET_REFUND_OK.matches(text) &&
            text.contains("退款时间") &&
            text.contains("退款方式") &&
            text.contains("退款单号") &&
            !blocked(text) &&
            !PACKET_REFUND_REJECT.matches(text)

    fun settled(text: String): Boolean = !blocked(text) && SETTLED.containsMatchIn(text)

    fun mayCapture(pkg: String, text: String, titleWithWebContent: Boolean, manual: Boolean): Boolean =
        !blocked(text) && (manual || (pkg == ParsedRecord.PKG_ALIPAY && titleWithWebContent) || evidence(pkg, text))

    fun matches(record: ParsedRecord?, lines: List<String>): Boolean {
        if (record == null) return false
        val text = compact(lines)
        var sign = 0
        for (line in lines) {
            val match = SIGNED.matchEntire(stripSpaces(line)) ?: continue
            if (sign != 0 || RuleEngine.parseYuanToFen(match.groupValues[2]) != record.amountFen) return false
            sign = if (match.groupValues[1] == "+") 1 else -1
        }
        val credit = text.contains("收款成功") || text.contains("已存入零钱") ||
            text.contains("已收款") || text.contains("已到账")
        val debit = text.contains("支付成功") || text.contains("付款成功")
        if (record.sourcePkg == ParsedRecord.PKG_WECHAT && record.category == "refund") {
            return sign > 0 && record.type == ParsedRecord.TYPE_INCOME && packetRefund(text)
        }
        if (hasExcludedTransactionKind(lines)) return false
        return if (sign > 0) !debit && record.type == ParsedRecord.TYPE_INCOME
        else sign < 0 && !credit && record.type == ParsedRecord.TYPE_EXPENSE
    }

    private fun hasExcludedTransactionKind(lines: List<String>): Boolean {
        var beforeBody = true
        for (i in lines.indices) {
            val c = stripSpaces(lines[i])
            if (c.isEmpty()) continue
            if (c.startsWith("账单服务") || c.startsWith("更多服务")) break
            if (SIGNED.matches(c) || c.contains("当前状态")) beforeBody = false
            if (beforeBody && EXCLUDED_HEADER_KIND.containsMatchIn(c)) return true
            if (EXCLUDED_TXN_STATUS.containsMatchIn(c)) return true
            if ((c == "当前状态" || c == "退款状态") && i + 1 < lines.size) {
                val next = stripSpaces(lines[i + 1])
                if (next.contains("退款") || next.contains("退回") || next.contains("转账") ||
                    next.contains("还款") || next.contains("提现")) return true
            }
        }
        return false
    }

    fun visitKey(record: ParsedRecord): String {
        val key = record.dedupKey()
        return if (record.tradeNo.isEmpty() && record.timestampMs != record.capturedAtMs) {
            "$key|${record.timestampMs}"
        } else key
    }
}
