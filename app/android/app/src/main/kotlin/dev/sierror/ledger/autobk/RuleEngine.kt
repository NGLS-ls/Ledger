package dev.sierror.ledger.autobk

import java.math.BigDecimal
import java.text.Normalizer
import java.util.Calendar
import java.util.Collections
import java.util.Locale
import java.util.UUID
import java.util.regex.Matcher
import java.util.regex.Pattern

/**
 * Pure-JVM rule engine for WeChat (com.tencent.mm) and Alipay (com.eg.android.AlipayGphone).
 * Categories map directly to Ledger's starter categories (food, coffee, train, market, daily,
 * cloud, phone, home, doctor, music, learning, fitness, gift, trip, misc, pay, bonus, refund,
 * interest, cash, transfer, repay) and support custom remembered category IDs.
 */
class RuleEngine(
    private val merchantMemory: MerchantMemory? = null,
) {
    data class MerchantRule(
        val category: String = "",
        val accountId: String = "",
        val titleAlias: String = "",
    ) {
        fun isEmpty(): Boolean = category.isEmpty() && accountId.isEmpty() && titleAlias.isEmpty()
    }

    fun interface MerchantMemory {
        fun lookupRule(merchantKey: String, kind: String): MerchantRule?
    }

    fun parseNotification(
        packageName: String,
        title: String?,
        body: String?,
        timestampMs: Long,
        whitelist: Set<String>?,
    ): ParsedRecord? {
        if (whitelist == null || packageName !in whitelist) return null
        val cleanTitle = normalizeOne(title)
        val cleanBody = normalizeOne(body)
        if (cleanTitle.isEmpty() && cleanBody.isEmpty()) return null

        if (packageName == ParsedRecord.PKG_WECHAT) {
            if (!isWeChatPaymentNotification(cleanTitle, cleanBody)) return null
        } else if (packageName == ParsedRecord.PKG_ALIPAY) {
            val combined = "$cleanTitle\n$cleanBody"
            if (ALIPAY_NOTIF_NOISE.matcher(combined).find()) return null
            if (!ALIPAY_NOTIF_COMPLETION.matcher(combined).find()) return null
        }

        val lines = mutableListOf<String>()
        if (cleanTitle.isNotEmpty()) lines.add(cleanTitle)
        if (cleanBody.isNotEmpty()) {
            for (part in cleanBody.split(Regex("\\r?\\n"))) {
                val p = part.trim()
                if (p.isNotEmpty()) lines.add(p)
            }
        }
        val finalLines = if (packageName == ParsedRecord.PKG_ALIPAY) {
            lines.map { l ->
                val c = NOTIF_PROMO_CLAUSE.matcher(l).replaceAll("").trim()
                c.ifEmpty { l }
            }
        } else lines

        return parse(
            CaptureEvent(packageName, "notification", finalLines, ParsedRecord.CH_NOTIFICATION, timestampMs),
            whitelist,
        )
    }

    fun parse(event: CaptureEvent?, whitelist: Set<String>?): ParsedRecord? {
        if (event == null || whitelist == null || event.packageName !in whitelist) return null
        if (event.texts.isEmpty()) return null

        val isOcr = event.channel == ParsedRecord.CH_OCR
        val lines = normalizeLines(event.texts, isOcr).toMutableList()
        if (lines.isEmpty()) return null

        if (event.channel == ParsedRecord.CH_ACCESSIBILITY &&
            event.packageName == ParsedRecord.PKG_ALIPAY &&
            CapturePolicy.billDetail(event.packageName, event.className)) {
            BillTrigger.normalizeAlipayNodes(lines)
        }
        if (isOcr && event.packageName == ParsedRecord.PKG_WECHAT && CapturePolicy.packetDetail(event.className)) {
            for (i in lines.indices) {
                val compact = lines[i].replace(Regex("\\s+"), "")
                if (compact.matches(Regex("^[|丨]?已存入雯钱,?可用于发[红紅]包[>〉]?$"))) {
                    lines[i] = "已存入零钱,可用于发红包"
                }
                val receipt = OCR_PACKET_WAITING.matcher(compact)
                if (receipt.matches()) {
                    lines[i] = "红包金额${receipt.group(1)!!.replace(',', '.')}元,等待对方领取"
                }
            }
        }
        if (isOcr) {
            var i = 0
            while (i < lines.size) {
                var line = lines[i].replace(Regex("\\s+"), "")
                if (line.matches(Regex("^[|丨]?(交易单号|交易号|流水号|退款单号)[:：]?\\d*$"))) {
                    if (i + 1 < lines.size && lines[i + 1].trim().matches(Regex("[0-9 ]+"))) {
                        line += lines.removeAt(i + 1).replace(" ", "")
                    }
                    lines[i] = line
                }
                i++
            }
        }

        val joined = lines.joinToString("\n")
        if (SELF_POLLUTION.matcher(joined).find()) return null
        if (isOcr && NON_PAYMENT_APP_NOISE.matcher(joined).find()) return null
        if (isOcr && event.packageName == ParsedRecord.PKG_WECHAT &&
            (joined.contains("服务号") || joined.contains("公众号")) &&
            !containsAny(joined, "当前状态", "账单详情", "交易单号", "商户单号")) {
            return null
        }

        val shared = CapturePolicy.sharedBillContainer(event.packageName, event.className)
        val payContainer = CapturePolicy.payResultContainer(event.packageName, event.className)
        var paySuccessMode = false
        if (shared) {
            val text = BillTrigger.compact(lines)
            val billEvidence = BillTrigger.evidence(event.packageName, text)
            val isBill = (event.channel == ParsedRecord.CH_ACCESSIBILITY || event.channel == ParsedRecord.CH_OCR) &&
                billEvidence && BillTrigger.settled(text) &&
                extractTransactionTimeMs(lines, event.timestampMs, true) > 0L
            if (!isBill) {
                if (!billEvidence && payContainer &&
                    (event.channel == ParsedRecord.CH_ACCESSIBILITY || event.channel == ParsedRecord.CH_OCR) &&
                    PaySuccessGate.isPaySuccessEvidence(event.packageName, text)) {
                    paySuccessMode = true
                } else {
                    return null
                }
            }
        } else if (event.channel != ParsedRecord.CH_NOTIFICATION) {
            if (!payContainer && CapturePolicy.excluded(event.className)) return null
            if (CapturePolicy.billDetail(event.packageName, event.className) &&
                !BillTrigger.settled(BillTrigger.compact(lines))) return null
            if (payContainer && !CapturePolicy.allowedScene(event.packageName, event.className)) {
                val text = BillTrigger.compact(lines)
                if (!PaySuccessGate.isPaySuccessEvidence(event.packageName, text)) return null
                paySuccessMode = true
            }
        }

        if (FOREIGN.matcher(joined).find() || HARD_NEGATIVE_STATES.matcher(joined).find() ||
            containsAny(
                joined, "立即支付", "请确认支付", "待收款", "待对方确认收款", "转账已发起",
                "等待收款", "待领取转账", "付款中", "交易失败", "交易取消", "交易已关闭", "退款中",
                "收款中", "尚未付款", "未付款", "尚未到账", "未到账", "支付密码", "还款提醒"
            )) {
            return null
        }

        val result = when (event.packageName) {
            ParsedRecord.PKG_WECHAT -> parseWeChat(event, lines, joined, isOcr)
            ParsedRecord.PKG_ALIPAY -> parseAlipay(event, lines, joined, isOcr, paySuccessMode)
            else -> return null
        }
        if (paySuccessMode) return if (PaySuccessGate.matchesPaySuccess(result, lines)) result else null
        return if (shared && !BillTrigger.matches(result, lines)) null else result
    }

    fun fromCheckoutDraft(
        draft: PaySuccessGate.CheckoutDraft?,
        capturedMs: Long,
        biometricChain: Boolean = false,
    ): ParsedRecord? {
        if (draft == null || draft.amountFen <= 0L) return null
        val merchant = cleanMerchant(draft.merchant)
        val source = when (draft.pkg) {
            ParsedRecord.PKG_WECHAT -> "微信"
            ParsedRecord.PKG_ALIPAY -> "支付宝"
            else -> return null
        }
        val memRule = lookupMerchantRule(merchant, ParsedRecord.TYPE_EXPENSE)
        val category = resolveCategory(merchant, merchant, ParsedRecord.TYPE_EXPENSE, null, memRule)
        val title = memRule?.titleAlias?.takeIf { it.isNotEmpty() }
            ?: buildTitle(merchant, ParsedRecord.TYPE_EXPENSE, category, merchant, false, false, false)
        val accountId = memRule?.accountId ?: ""
        val note = if (biometricChain) "自动记账(指纹付款待确认)"
        else buildDefaultNote(ParsedRecord.CH_ACCESSIBILITY, false, false, false, "")
        return ParsedRecord(
            id = "ab-${UUID.randomUUID().toString().substring(0, 12)}",
            sourcePkg = draft.pkg,
            sourceName = source,
            type = ParsedRecord.TYPE_EXPENSE,
            amountFen = draft.amountFen,
            currency = "CNY",
            merchant = merchant,
            title = title,
            category = category,
            note = note,
            tradeNo = "",
            channel = ParsedRecord.CH_ACCESSIBILITY,
            timestampMs = capturedMs,
            confidence = if (biometricChain) 72 else 80,
            status = ParsedRecord.STATUS_PENDING,
            accountId = accountId,
            capturedAtMs = capturedMs,
            verifiedPayment = false,
        )
    }

    private fun parseWeChat(event: CaptureEvent, lines: List<String>, joined: String, isOcr: Boolean): ParsedRecord? {
        val isNotif = event.channel == ParsedRecord.CH_NOTIFICATION
        val isBillDetail = containsAny(joined, "当前状态", "账单详情", "交易详情")
        val isReceipt = containsAny(
            joined, "收款成功", "已收款", "已收钱", "已存入零钱", "收款到账", "收到转账", "向你转账", "收款金额"
        )
        val isRefund = containsAny(joined, "退款成功", "已退款", "退款到账", "已全额退款", "全额退款", "部分退款")
        val isRepay = containsAny(joined, "信用卡还款", "还信用卡", "微粒贷还款", "还款成功")
        val isNeutralTransfer = containsAny(
            joined, "零钱通转入", "零钱通转出", "转入零钱通", "转出到零钱", "零钱充值", "充值成功", "零钱提现", "提现成功", "已发起提现"
        )
        if (CapturePolicy.billDetail(event.packageName, event.className) &&
            joined.contains("退款状态") && joined.contains("微信红包")) {
            return parsePacketRefund(event, lines, joined)
        }
        val detail = CapturePolicy.packetDetail(event.className)
        if ((CapturePolicy.allowedScene(event.packageName, event.className) ||
                CapturePolicy.sharedBillContainer(event.packageName, event.className)) &&
            isBillDetail && containsAny(joined, "微信红包", "红包详情")) {
            return parsePacketBill(event, lines, joined, isOcr)
        }
        if (isNotif && !isWeChatPaymentNotification(lines[0], joined)) return null

        val packet = detail || containsAny(
            joined, "你发的红包", "我发的红包", "微信红包", "发出的红包", "收到的红包", "个红包共", "群红包", "拼手气红包"
        )
        var isRedPacketIn = packet && containsAny(
            joined, "已存入零钱", "已存入你的零钱", "已存入我的零钱", "你领取了", "你已领取", "我领取了", "已收入零钱", "已存入钱包"
        )
        if (detail && isOcr && !isRedPacketIn) {
            for (line in lines) {
                if (line.replace(" ", "").matches(Regex("^已存入零线(,?(可直接使用|可用于发[红紅]+包)[>〉]?)?$"))) {
                    isRedPacketIn = true
                    break
                }
            }
        }
        val isRedPacketOut = packet && containsAny(
            joined, "已存入对方零钱", "对方已领取", "等待对方领取", "发出的红包", "红包已发出", "你发的红包", "我发的红包"
        )
        if (detail && isRefund) return null
        if (packet && !isRefund) {
            if (containsAny(joined, "已过期", "已退还", "已退回", "已撤回")) return null
            if (!isRedPacketIn && !isRedPacketOut && detail && isOcr) {
                return claimedSinglePacket(event, lines, joined)
            }
            if (isRedPacketIn == isRedPacketOut) return null
            return parsePacket(event, lines, joined, isRedPacketIn, isOcr)
        }

        val isWeChatNotifPay = isNotif && containsAny(
            joined, "付款金额", "消费金额", "扣费金额", "收款金额", "微信支付凭证", "收款通知", "动账提醒", "扣款凭证", "支付凭证"
        )
        if (!isBillDetail && !isWeChatNotifPay && !containsAny(
                joined, "支付成功", "付款成功", "成功支付", "成功付款", "交易成功",
                "消费成功", "成功扣款", "扣款成功", "已支付", "已付款", "支付完成", "已扣费", "收款成功",
                "已收款", "收款到账", "已存入零钱", "已收钱", "已到账", "还款成功", "转入成功", "转出成功",
                "退款成功", "已退款", "退款到账", "已全额退款", "充值成功", "提现成功", "支付支出", "消费支出"
            )) return null

        if (MARKETING_NOISE.matcher(joined).find() && !isBillDetail && !isReceipt && !isRefund &&
            !joined.contains("支付成功")) return null

        var type = ParsedRecord.TYPE_EXPENSE
        var forcedCategory: String? = null
        when {
            isRepay -> { type = ParsedRecord.TYPE_TRANSFER; forcedCategory = "repay" }
            isNeutralTransfer -> { type = ParsedRecord.TYPE_TRANSFER; forcedCategory = "transfer" }
            isRefund -> { type = ParsedRecord.TYPE_INCOME; forcedCategory = "refund" }
            isReceipt -> {
                type = ParsedRecord.TYPE_INCOME
                if (joined.contains("红包")) forcedCategory = "cash"
            }
        }

        val anchorLine = findAnchorLine(lines, isBillDetail)
        val amountHit = extractAmount(transactionAmounts(lines, isRefund), isOcr, isBillDetail, isNotif, anchorLine)
        if (amountHit == null || amountHit.amountFen <= 0L) return null
        if (isBillDetail && amountHit.explicitSign == '\u0000' && !isRefund && !isReceipt &&
            !containsAny(
                joined, "支付成功", "已支付", "已付款", "交易成功", "付款成功",
                "成功支付", "扣款成功", "还款成功", "转入成功", "转出成功", "已到账", "消费成功"
            )) return null
        if (isBillDetail && amountHit.explicitSign == '+' && !isNeutralTransfer && !isRepay) {
            type = ParsedRecord.TYPE_INCOME
        } else if (isBillDetail && amountHit.explicitSign == '-' && !isNeutralTransfer && !isRepay && !isRefund) {
            type = ParsedRecord.TYPE_EXPENSE
        }

        val merchant = extractMerchant(lines, anchorLine, joined)
        val tradeNo = if (isRefund) refundNo(joined) else extractTradeNo(joined)
        val recordTimeMs = extractTransactionTimeMs(lines, event.timestampMs)
        val memRule = lookupMerchantRule(merchant, if (isRefund) "refund" else type)
        val category = resolveCategory(merchant, joined, type, forcedCategory, memRule)
        val title = memRule?.titleAlias?.takeIf { it.isNotEmpty() }
            ?: buildTitle(merchant, type, category, joined, isRefund, isRepay, isNeutralTransfer)
        val accountId = memRule?.accountId ?: ""
        val confidence = computeConfidence(isOcr, isBillDetail, amountHit.highConfidence, merchant.isNotEmpty(), tradeNo.isNotEmpty())
        val note = buildDefaultNote(event.channel, isRepay, isNeutralTransfer, isRefund, tradeNo)

        return ParsedRecord(
            id = "ab-${UUID.randomUUID().toString().substring(0, 12)}",
            sourcePkg = event.packageName,
            sourceName = "微信",
            type = type,
            amountFen = amountHit.amountFen,
            currency = "CNY",
            merchant = merchant,
            title = title,
            category = category,
            note = note,
            tradeNo = tradeNo,
            channel = event.channel,
            timestampMs = recordTimeMs,
            confidence = confidence,
            status = ParsedRecord.STATUS_PENDING,
            accountId = accountId,
            capturedAtMs = event.timestampMs,
            verifiedPayment = verifiedPayment(event, lines, tradeNo, recordTimeMs),
        )
    }

    private fun parseAlipay(
        event: CaptureEvent,
        lines: List<String>,
        joined: String,
        isOcr: Boolean,
        paySuccessMode: Boolean,
    ): ParsedRecord? {
        val isNotif = event.channel == ParsedRecord.CH_NOTIFICATION
        if (isNotif && ALIPAY_NOTIF_NOISE.matcher(joined).find() && !ALIPAY_NOTIF_COMPLETION.matcher(joined).find()) {
            return null
        }
        val isBillDetail = !isNotif && containsAny(joined, "账单详情", "交易详情")
        val isStrongRefund = containsAny(joined, "退款成功", "退款到账", "已退款", "已全额退款") ||
            (isNotif && (containsAny(joined, "退款提醒", "元退款") || joined.matches(Regex("(?s).*收到一笔.*退款.*"))))
        val isRefund = isStrongRefund || containsAny(joined, "已退回", "原路退回成功", "退款已退回")
        val isRepay = containsAny(joined, "花呗还款", "信用卡还款", "借呗还款", "账单还款", "还款成功", "主动还款")
        val isNeutralTransfer = containsAny(
            joined, "余额宝转入", "余额宝转出", "转入余额宝", "余额宝充值", "提现到银行卡", "充值成功", "提现成功", "转入成功"
        )
        val isReceipt = containsAny(joined, "收款成功", "收钱到账", "已收款", "向你转账", "收钱码收款", "已到账")
        val isExpense = ALIPAY_EXPENSE_ACTIONS.matcher(joined).find()

        if (!isBillDetail && !ALIPAY_NOTIF_COMPLETION.matcher(joined).find() && !isRefund &&
            !containsAny(joined, "转出成功", "提现成功", "充值成功")) return null
        if (MARKETING_NOISE.matcher(joined).find() && !isBillDetail && !isReceipt && !isRefund &&
            !isNotif && !joined.contains("支付成功") && !joined.contains("交易成功") && !joined.contains("付款成功")) {
            return null
        }

        var type = ParsedRecord.TYPE_EXPENSE
        var forcedCategory: String? = null
        when {
            isRepay -> { type = ParsedRecord.TYPE_TRANSFER; forcedCategory = "repay" }
            isNeutralTransfer -> { type = ParsedRecord.TYPE_TRANSFER; forcedCategory = "transfer" }
            isRefund -> { type = ParsedRecord.TYPE_INCOME; forcedCategory = "refund" }
            isReceipt && !isExpense -> type = ParsedRecord.TYPE_INCOME
        }

        var parseLines = lines
        val anchorLine = findAnchorLine(parseLines, isBillDetail)
        if (paySuccessMode && !isBillDetail && anchorLine >= 0) {
            parseLines = trimPaySuccessPromoFooter(lines, anchorLine)
        }
        val amountHit = if (paySuccessMode && !isBillDetail && !isRefund) {
            extractPaySuccessAmount(parseLines, isOcr, anchorLine)
        } else {
            extractAmount(transactionAmounts(parseLines, isRefund), isOcr, isBillDetail, isNotif, anchorLine)
        }
        if (amountHit == null || amountHit.amountFen <= 0L) return null
        if (isBillDetail && amountHit.explicitSign == '\u0000' && !isRefund && !isReceipt &&
            !containsAny(
                joined, "支付成功", "已支付", "已付款", "交易成功", "付款成功",
                "成功支付", "扣款成功", "还款成功", "转入成功", "转出成功", "已到账", "消费成功"
            )) return null
        if (isBillDetail && amountHit.explicitSign == '+' && !isNeutralTransfer && !isRepay) {
            type = ParsedRecord.TYPE_INCOME
        } else if (isBillDetail && amountHit.explicitSign == '-' && !isNeutralTransfer && !isRepay && !isStrongRefund) {
            type = ParsedRecord.TYPE_EXPENSE
            if (forcedCategory == "refund") forcedCategory = null
        }

        val parseJoined = if (parseLines === lines) joined else parseLines.joinToString("\n")
        val merchant = extractMerchant(parseLines, anchorLine, parseJoined)
        val tradeNo = if (isRefund) refundNo(joined) else extractTradeNo(joined)
        val recordTimeMs = extractTransactionTimeMs(parseLines, event.timestampMs)
        val memRule = lookupMerchantRule(merchant, if (isRefund) "refund" else type)
        val category = resolveCategory(merchant, parseJoined, type, forcedCategory, memRule)
        val title = memRule?.titleAlias?.takeIf { it.isNotEmpty() }
            ?: buildTitle(merchant, type, category, parseJoined, isRefund, isRepay, isNeutralTransfer)
        val accountId = memRule?.accountId ?: ""
        val confidence = computeConfidence(isOcr, isBillDetail, amountHit.highConfidence, merchant.isNotEmpty(), tradeNo.isNotEmpty())
        val note = buildDefaultNote(event.channel, isRepay, isNeutralTransfer, isRefund, tradeNo)

        return ParsedRecord(
            id = "ab-${UUID.randomUUID().toString().substring(0, 12)}",
            sourcePkg = event.packageName,
            sourceName = "支付宝",
            type = type,
            amountFen = amountHit.amountFen,
            currency = "CNY",
            merchant = merchant,
            title = title,
            category = category,
            note = note,
            tradeNo = tradeNo,
            channel = event.channel,
            timestampMs = recordTimeMs,
            confidence = confidence,
            status = ParsedRecord.STATUS_PENDING,
            accountId = accountId,
            capturedAtMs = event.timestampMs,
            verifiedPayment = verifiedPayment(event, lines, tradeNo, recordTimeMs),
        )
    }

    private fun claimedSinglePacket(event: CaptureEvent, lines: List<String>, text: String): ParsedRecord? {
        if (containsAny(
                text, "群红包", "拼手气", "已抢完", "手气最佳", "领取记录", "退款", "退回",
                "待领取", "未领取", "零钱", "零线", "收到", "收入", "回复表情", "可用于", "交易单号"
            )) return null
        var header = false
        for (i in lines.indices) {
            val line = lines[i].replace(Regex("\\s+"), "")
            val total = CLAIMED_TOTAL.matcher(line.replace(',', '.'))
            if (total.matches()) {
                if (!header || i + 3 != lines.size) return null
                val row = CLAIMED_ROW.matcher(lines[i + 1].replace(Regex("\\s+"), ""))
                if (!row.matches() || row.group(1) != total.group(1) ||
                    !CLAIMED_TIME.matcher(lines[i + 2].trim()).matches()) return null
                val fen = parseYuanToFen(total.group(1))
                if (fen <= 0L) return null
                val r = packetRecord(event, lines, text, false, true, fen)
                return r.withEdits(title = "单人红包（请核对收支）", note = "")
            }
            if (line.endsWith("的红包") || line.endsWith("的紅包")) header = true
            else if (line.matches(Regex(".*(?:\\d[.,]\\d|\\d元|个红包|[¥￥]).*"))) return null
        }
        return null
    }

    private fun parsePacketRefund(event: CaptureEvent, lines: List<String>, text: String): ParsedRecord? {
        if (!BillTrigger.packetRefund(BillTrigger.compact(lines))) return null
        val number = refundNo(text)
        val time = extractTransactionTimeMs(lines, event.timestampMs, true)
        if (time <= 0L || number.isEmpty()) return null
        var fen = 0L
        for (line in lines) {
            val value = line.replace(Regex("\\s+"), "")
            if (value.contains("退款状态")) break
            val amount = BILL_CREDIT.matcher(value)
            if (!amount.matches()) continue
            if (fen != 0L || !amount.group(1)!!.matches(Regex("\\d{1,8}\\.\\d{2}"))) return null
            fen = parseYuanToFen(amount.group(1))
        }
        if (fen <= 0L) return null
        val refund = ParsedRecord(
            id = "ab-${UUID.randomUUID().toString().substring(0, 12)}",
            sourcePkg = event.packageName,
            sourceName = "微信",
            type = ParsedRecord.TYPE_INCOME,
            amountFen = fen,
            currency = "CNY",
            merchant = "微信红包",
            title = "微信红包退款",
            category = "refund",
            note = "微信红包退款",
            tradeNo = number,
            channel = event.channel,
            timestampMs = time,
            confidence = 75,
            status = ParsedRecord.STATUS_PENDING,
            capturedAtMs = event.timestampMs,
            verifiedPayment = false,
        )
        return if (BillTrigger.matches(refund, lines)) refund else null
    }

    private fun parsePacketBill(event: CaptureEvent, lines: List<String>, text: String, ocr: Boolean): ParsedRecord? {
        val compact = text.replace(Regex("\\s+"), "")
        val paymentMethod = compact.contains("支付方式") || (ocr && compact.contains("支付万式"))
        val credit = compact.contains("当前状态已存入零钱") &&
            containsAny(compact, "收款时间", "领取时间") && !compact.contains("支付成功")
        val debit = compact.contains("当前状态支付成功") && compact.contains("支付时间") &&
            paymentMethod && !compact.contains("已存入零钱")
        val detailLabel = compact.contains("红包详情") || (ocr && compact.contains("红包详信"))
        if (credit == debit || !detailLabel || !compact.contains("交易单号") ||
            containsAny(compact, "已退款", "退款成功", "退款到账", "已退回", "已退还", "已撤回", "已过期", "部分退款")) {
            return null
        }
        var fen = 0L
        var header = false
        for (line in lines) {
            val value = line.replace(Regex("\\s+"), "")
            if (value.contains("当前状态")) break
            val title = BILL_HEADER.matcher(value)
            if (title.matches()) {
                if (header || (!ocr && title.group(1)!!.isEmpty()) || credit != (title.group(2) == "来自")) return null
                header = true
                continue
            }
            if (!header) {
                if (value.contains("微信红包") || BILL_DEBIT.matcher(value).matches() ||
                    BILL_CREDIT.matcher(value).matches()) return null
                continue
            }
            val signed = (if (credit) BILL_CREDIT else BILL_DEBIT).matcher(value)
            if (!signed.matches() || fen != 0L) return null
            fen = parseYuanToFen(signed.group(1))
            if (fen <= 0L) return null
        }
        if (fen <= 0L) return null
        return packetRecord(event, lines, text, credit, ocr, fen)
    }

    private fun parsePacket(
        event: CaptureEvent,
        lines: List<String>,
        text: String,
        incoming: Boolean,
        ocr: Boolean,
    ): ParsedRecord? {
        var fen = 0L
        var listStarted = false
        val packetOcr = ocr && CapturePolicy.packetDetail(event.className)
        for (line in lines) {
            var compact = line.replace(Regex("\\s+"), "")
            if (!incoming) {
                val total = PACKET_TOTAL.matcher(compact)
                if (total.find()) {
                    if (packetOcr && !total.group(1)!!.matches(Regex("\\d{1,8}\\.\\d{2}"))) return null
                    val amount = parseYuanToFen(total.group(1))
                    if (amount <= 0L || (fen > 0L && fen != amount)) return null
                    fen = amount
                    listStarted = true
                    continue
                }
            }
            if (containsAny(compact, "领取记录", "手气最佳", "个红包", "共计", "红包总额", "已抢完") ||
                compact.startsWith("已领取") || compact.startsWith("共")) {
                listStarted = true
            }
            if (listStarted) continue
            if (incoming && packetOcr && containsAny(text, "已存入零钱", "已存入零线")) {
                val gold = RECEIVED_OCR_AMOUNT.matcher(compact)
                if (gold.matches()) compact = gold.group(1)!!
                else if (containsAny(text, "可用于发红包", "可用于发紅包")) {
                    val unit = GOLD_OCR_UNIT.matcher(compact)
                    if (unit.matches()) compact = unit.group(1)!!
                }
            }
            val mine = PERSONAL_AMOUNT.matcher(compact)
            if (!mine.matches() || !containsAny(compact, ".", "¥", "￥", "元")) continue
            if (packetOcr && !mine.group(1)!!.matches(Regex("\\d{1,8}\\.\\d{2}"))) return null
            val amount = parseYuanToFen(mine.group(1))
            if (amount <= 0L || (fen > 0L && fen != amount)) return null
            fen = amount
        }
        if (fen <= 0L) return null
        return packetRecord(event, lines, text, incoming, ocr, fen)
    }

    private fun packetRecord(
        event: CaptureEvent,
        lines: List<String>,
        text: String,
        incoming: Boolean,
        ocr: Boolean,
        fen: Long,
    ): ParsedRecord {
        val no = extractTradeNo(text)
        val type = if (incoming) ParsedRecord.TYPE_INCOME else ParsedRecord.TYPE_EXPENSE
        val merchant = "微信红包"
        val account = lookupMerchantRule(merchant, type)?.accountId ?: ""
        var occurred = extractTransactionTimeMs(lines, event.timestampMs)
        val time = Pattern.compile(
            (if (incoming) "(?:领取时间|收款时间)" else "(?:发出时间|支付时间)") + "\\s*[:：]?\\s*([^\\n]+)"
        ).matcher(text)
        val confirmedTime = if (time.find()) {
            parseFullDateTimeOnly(time.group(1), event.timestampMs - 120_000L, event.timestampMs + 5_000L)
        } else -1L
        val verified = CapturePolicy.packetDetail(event.className) && confirmedTime > 0L &&
            no.isNotEmpty() && text.replace(Regex("[\\s:：]"), "").contains("交易单号$no")
        if (confirmedTime > 0L) occurred = confirmedTime
        val title = if (incoming) "收到微信红包" else "发出微信红包"
        return ParsedRecord(
            id = "ab-${UUID.randomUUID().toString().substring(0, 12)}",
            sourcePkg = event.packageName,
            sourceName = "微信",
            type = type,
            amountFen = fen,
            currency = "CNY",
            merchant = merchant,
            title = title,
            category = if (incoming) "cash" else "gift",
            note = title,
            tradeNo = no,
            channel = event.channel,
            timestampMs = occurred,
            confidence = if (ocr) 75 else 85,
            status = ParsedRecord.STATUS_PENDING,
            accountId = account,
            capturedAtMs = event.timestampMs,
            verifiedPayment = verified,
        )
    }

    private fun lookupMerchantRule(merchant: String?, kind: String): MerchantRule? {
        if (merchant.isNullOrEmpty() || merchantMemory == null) return null
        val key = normalizeMerchantKey(merchant)
        return if (key.isEmpty()) null else merchantMemory.lookupRule(key, kind)
    }

    private fun resolveCategory(
        merchant: String?,
        joined: String,
        type: String,
        forcedCategory: String?,
        memRule: MerchantRule?,
    ): String {
        if (!forcedCategory.isNullOrEmpty()) return forcedCategory
        if (memRule != null && memRule.category.isNotEmpty()) {
            val cat = memRule.category
            val wrongBuiltin = when (type) {
                ParsedRecord.TYPE_EXPENSE ->
                    cat in ParsedRecord.INCOME_CATEGORIES || cat in ParsedRecord.TRANSFER_CATEGORIES
                ParsedRecord.TYPE_INCOME ->
                    cat in ParsedRecord.EXPENSE_CATEGORIES || cat in ParsedRecord.TRANSFER_CATEGORIES
                ParsedRecord.TYPE_TRANSFER ->
                    cat in ParsedRecord.EXPENSE_CATEGORIES || cat in ParsedRecord.INCOME_CATEGORIES
                else -> false
            }
            if (!wrongBuiltin) return cat
        }
        val text = "${merchant.orEmpty()} $joined".lowercase(Locale.ROOT)
        if (type == ParsedRecord.TYPE_TRANSFER) {
            return if (containsAny(text, "还款", "花呗", "信用卡", "借呗", "微粒贷")) "repay" else "transfer"
        }
        if (type == ParsedRecord.TYPE_INCOME) {
            return when {
                containsAny(text, "退款", "退回") -> "refund"
                containsAny(text, "工资", "薪资", "发薪") -> "pay"
                containsAny(text, "奖金", "补贴", "津贴") -> "bonus"
                containsAny(text, "理财", "收益", "分红", "利息") -> "interest"
                containsAny(text, "兼职", "稿费") -> "freelance"
                else -> "cash"
            }
        }
        return when {
            containsAny(text, "咖啡", "瑞幸", "luckin", "星巴克", "starbucks", "喜茶", "霸王茶姬", "奶茶", "蜜雪", "茶百道", "奈雪", "库迪") -> "coffee"
            containsAny(text, "美团", "饿了么", "餐饮", "饭店", "面馆", "小吃", "麦当劳", "肯德基", "kfc", "汉堡", "火锅", "海底捞", "食堂", "早餐", "午餐", "晚餐", "烘焙", "面包", "饺子", "烧烤", "煎饼", "沙县", "餐厅", "外卖", "烤肉", "拉面") -> "food"
            containsAny(text, "地铁", "公交", "滴滴", "打车", "出租", "高德打车", "哈啰", "青桔", "美团单车", "铁路", "12306", "高铁", "火车", "加油", "中石化", "中石油", "停车", "高速", "etc", "顺风车") -> "train"
            containsAny(text, "移动", "联通", "电信", "广电", "话费", "流量", "宽带") -> "phone"
            containsAny(text, "超市", "便利店", "罗森", "全家", "7-eleven", "711", "永辉", "盒马", "山姆", "大润发", "菜市场", "生活", "日用", "快递", "丰巢", "菜鸟") -> "daily"
            containsAny(text, "淘宝", "天猫", "京东", "拼多多", "唯品会", "得物", "服饰", "鞋", "商城", "百货", "旗舰店") -> "market"
            containsAny(text, "苹果", "apple", "icloud", "chatgpt", "openai", "claude", "github", "阿里云", "腾讯云", "会员", "订阅", "网盘") -> "cloud"
            containsAny(text, "房租", "租金", "燃气", "电费", "水费", "供暖", "物业", "自如", "链家") -> "home"
            containsAny(text, "医院", "药店", "诊所", "药房", "挂号", "体检", "牙科", "医疗") -> "doctor"
            containsAny(text, "steam", "游戏", "王者", "原神", "任天堂", "playstation") -> "game"
            containsAny(text, "电影", "猫眼", "淘票票", "bilibili", "爱奇艺", "腾讯视频", "优酷", "网易云", "qq音乐", "spotify", "ktv", "门票") -> "music"
            containsAny(text, "书店", "得到", "课程", "学费", "培训", "教育", "考试") -> "learning"
            containsAny(text, "健身", "keep", "游泳", "球馆", "运动") -> "fitness"
            containsAny(text, "红包", "礼金", "请客", "聚餐") -> "gift"
            containsAny(text, "携程", "去哪儿", "飞猪", "酒店", "民宿", "机票", "航空", "景区") -> "trip"
            else -> "misc"
        }
    }

    private data class AmountHit(val amountFen: Long, val explicitSign: Char, val highConfidence: Boolean)

    companion object {
        private const val NUMBER = "(?:\\d{1,3}(?:,\\d{3}){1,2}|\\d{1,8})(?:\\.\\d{1,2})?(?!\\d|[.,]\\d)"
        private const val SIGN = "[+−－\\-]"
        private val CURRENCY_AMOUNT = Pattern.compile("($SIGN?)\\s*(?:[¥￥]|CNY|RMB|人民币)\\s*($SIGN?$NUMBER)")
        private val OCR_CURRENCY_AMOUNT = Pattern.compile("(?<![A-Za-z])(?:Y|羊|夫)\\s*($SIGN?$NUMBER)")
        private val FOREIGN = Pattern.compile("(?:[$€£]|USD|EUR|HKD|JPY|GBP|港币|美元|日元|欧元)\\s*[+\\-]?\\s*\\d", Pattern.CASE_INSENSITIVE)
        private val OCR_COMMA_DECIMAL = Pattern.compile("(?<![\\d,])(\\d{1,6}),(\\d{2})(?!\\d)")
        private val OCR_LOOKALIKE_NUM = Pattern.compile("([¥￥])\\s*([+−－\\-]?[0-9OoIlS,.]{2,12})")
        private val YUAN_UNIT_AMOUNT = Pattern.compile("(?<![\\d.,])($SIGN?$NUMBER)\\s*元")
        private val STANDALONE_AMOUNT = Pattern.compile("^($SIGN?$NUMBER)$")
        private val INLINE_SIGNED_AMOUNT = Pattern.compile("(?<![\\d.,])($SIGN)\\s*[¥￥]?\\s*($NUMBER)")
        private val PRIMARY_FIELD = Pattern.compile("实付(?:金额)?|实际支付|实际付款|支付金额|付款金额|交易金额|到账金额|收款金额")
        private val REFUND_FIELD = Pattern.compile("退款金额|已退款|退款成功|退款到账|已退回")
        private val OTHER_FIELD = Pattern.compile("原价|优惠|立减|可用额度|余额|手续费|总计|合计|已省|抵扣|订单金额")
        private val STATUS_BAR = Pattern.compile("(?i)^(?:[0-9.: ]+)?(?:KB/s|MB/s|B/s|5GA?|4G|Wi-?Fi)(?:\\s.*)?$")
        private val TRADE_NO_PATTERN = Pattern.compile("(?:交易单号|交易号|流水号)\\s*[:：]?\\s*([A-Za-z0-9\\-]{10,48})(?![A-Za-z0-9\\-])")
        private val ORDER_NO_PATTERN = Pattern.compile("(?<!商家)(?<!商户)订单号\\s*[:：]?\\s*([A-Za-z0-9\\-]{10,48})(?![A-Za-z0-9\\-])")
        private val MERCHANT_LABEL = Pattern.compile("(?:商户名称|商家名称|商户全称|交易商户|交易对方|对方账户|收款方全称|收款方|商品说明|商品|商户|商家)\\s*[:：]\\s*([^，,。；;\\r\\n|【】]{1,40})")
        private val MERCHANT_TO_SHOP = Pattern.compile("(?:向|在|付款给)\\s*([^，,。；;\\r\\n]{2,32}?)(?:支付成功|付款成功|成功支付|成功付款|消费人民币|支付了|付款了|$)")
        private val OCR_DECIMAL_SPACES = Pattern.compile("(\\d)\\s*([.,])\\s*(\\d{2})(?!\\d)")
        private val AMOUNT_NOISE_LINE = Pattern.compile("(?:余额(?!宝)|可用额度|剩余可用|信用额度|累计收益|昨日收益|总资产|总金额|积分抵扣|积分|立减|优惠|已省|红包抵扣|手续费|原价|合计|总计|累计|本月|月支出|月收入|满\\d|减\\d|限\\d|已记账)", Pattern.CASE_INSENSITIVE)
        private val TIME_LABEL_PREFIX = Pattern.compile("(?:支付时间|交易时间|创建时间|转账时间|收款时间|付款时间|退款时间|扣款时间|完成时间|下单时间|发出时间|领取时间)\\s*[:：]?\\s*(.*)$")
        private val FULL_DATE_TIME = Pattern.compile("(20\\d{2})\\s*[-/年.]\\s*(\\d{1,2})\\s*[-/月.]\\s*(\\d{1,2})\\s*(?:日\\s*|\\s+)(\\d{1,2})\\s*[:：]\\s*(\\d{2})(?:\\s*[:：]\\s*(\\d{2}))?")
        private val SHORT_DATE_TIME = Pattern.compile("(?<!\\d)(\\d{1,2})\\s*月\\s*(\\d{1,2})\\s*日\\s+(\\d{1,2})\\s*[:：]\\s*(\\d{2})(?:\\s*[:：]\\s*(\\d{2}))?")
        private val DATE_LIKE = Pattern.compile("\\d{4}[-/年]\\d{1,2}[-/月]\\d{1,2}|\\d{1,2}:\\d{2}")
        private val SELF_POLLUTION = Pattern.compile("(?:已记账\\s*(?:[:：]|[¥￥])|检测到一笔交易|确认入账|仍要入账|Ledger\\s*自动记账|记账失败[:：]|OCR\\s*端侧自检|已忽略该笔记录)")
        private val HARD_NEGATIVE_STATES = Pattern.compile("(?:支付请求|待付款|支付中|未成功|失败后|应付|请支付|请付款|待扣款|预扣|登录码|验证码|动态码|支付失败|付款失败|交易关闭|已取消|取消支付|未支付|待支付|订单已关闭|支付超时|退款失败|输入支付密码|验证密码|请确认转账|确认付款|立即付款|请输入金额|塞钱进红包|余额不足|预授权|提醒您|请勿|测试消息)")
        private val NON_PAYMENT_APP_NOISE = Pattern.compile("(?:Discord|Telegram|official公告|官方公告|自助认证台|SHEERID|https?://\\S{6,})", Pattern.CASE_INSENSITIVE)
        private val MARKETING_NOISE = Pattern.compile("(?:领取优惠|签到领|摇优惠|免费领|最高立减|最高可领|限时福利|广告|推广|点击领取|去使用|去看看|马上抢|优惠券)")
        private val MERCHANT_SENSITIVE = Pattern.compile("(?:\\d{7}|验证码|订单号|交易号|交易单号|卡号|余额|尾号|https?://|@|支付成功|付款成功|交易成功|人民币|[¥￥])")
        private val ALIPAY_EXPENSE_ACTIONS = Pattern.compile("(?:支付成功|付款成功|交易成功|消费成功|成功扣款|支付支出|成功支付|成功付款|已支付|已付款|消费支出|消费人民币|扣款成功|支出人民币|快捷支付支出|自动扣款|免密支付|付款给|元的支出|一笔\\s*[¥￥]?\\s*\\d+(?:\\.\\d{1,2})?\\s*元(?:的)?支出)")
        private val ALIPAY_NOTIF_NOISE = Pattern.compile("(?:账单提醒|还款提醒|本月账单|下月账单|待还款|应还|最后还款日|账单已出|信用额度|可用额度|支付红包|消费红包|立减红包|红包待领取|免息额度|借呗额度|花呗额度|瓜分红包)")
        private val ALIPAY_NOTIF_COMPLETION = Pattern.compile(
            "(?:支付成功|付款成功|交易成功|消费成功|扣款成功|成功支付|成功付款|成功扣款|已支付|已付款|已扣款|" +
                "动账提醒|交易提醒|支出提醒|收款提醒|退款提醒|花呗消费|余额宝支出|余额支出|快捷支付|" +
                "(?:支出|付款|扣款|消费|收钱|收款)\\s*[¥￥]?\\s*\\d|" +
                "一笔\\s*[¥￥]?\\s*\\d+(?:\\.\\d{1,2})?\\s*元(?:的)?(?:支出|退款|收入|收款)|" +
                "收款成功|收钱到账|已收款|收钱码收款|到账\\d|已到账|转账到账|转出成功|转入成功|" +
                "退款成功|退款到账|已退款|元退款|还款成功)"
        )
        private val NOTIF_PROMO_CLAUSE = Pattern.compile("[，,。；;]?\\s*(?:点击领取|点此领取|点此查看|点击查看|确认收货的订单请及时还款|立即领取)[^。；;!！]*")
        private val PAY_SUCCESS_PROMO_CUTOFF = Pattern.compile("(?:支金豆|体验金|一键领|免费领|去看看|蚂蚁保|满\\d+(?:\\.\\d+)?元可用|购.{1,16}券|优惠券|限时福利|签到领|摇一摇|立即领取)")
        private val PAY_SUCCESS_DISCOUNT_LINE = Pattern.compile("(?:立减|优惠|抵扣|已省|红包|满减|随机立减)")
        private val WECHAT_NOTIF_TITLE = Pattern.compile("^(?:微信支付|微信支付凭证|微信收款助手|微信收款商业版)(?:[\\s:：·\\-(\\[（【].*)?$")
        private val WECHAT_SERVICE_NOTIF_TITLE = Pattern.compile("^服务通知(?:[\\s:：·\\-(\\[（【].*)?$")
        private val WECHAT_SERVICE_NOTIF_BODY = Pattern.compile("(?:微信支付|微信支付凭证|微信收款|付款成功|支付成功|收款成功|收款到账|已存入零钱|付款金额|收款金额|扣费凭证|扣款凭证|支付凭证)")
        private val JOINED_DATE_TIME = Pattern.compile("^(20\\d{2}-\\d{2}-\\d{2})(\\d{2}:\\d{2}:\\d{2})$")

        private const val WAITING_PREFIX = "^[|丨]?红包[金全][额額颜]"
        private const val WAITING_AMOUNT = "[:：]?[¥￥]?(\\d{1,8}[.,]\\d{2})元[,，]?等[待侍传]对方[领領]取$"
        private val OCR_PACKET_WAITING = Pattern.compile(WAITING_PREFIX + WAITING_AMOUNT)
        val WAITING_ROW: Pattern = Pattern.compile("${WAITING_PREFIX}額?$WAITING_AMOUNT")
        private val PACKET_TOTAL = Pattern.compile("(?:个红包共|红包总额|红包金额|发出金额|共计|共)[:：]?\\s*(?:[¥￥]?\\s*$NUMBER\\s*/\\s*)?[¥￥]?\\s*($NUMBER)\\s*元?")
        private val PERSONAL_AMOUNT = Pattern.compile("^(?:你已领取|你领取了|我领取了|领取金额|收到金额|红包金额|已存入零钱)?[:：]?\\s*[¥￥]?\\s*($NUMBER)\\s*元?$")
        private val RECEIVED_OCR_AMOUNT = Pattern.compile("^([0-9]{1,8}\\.\\d{2})(?:[.,-]|\\.\\.)$")
        private val GOLD_OCR_UNIT = Pattern.compile("^(\\d{1,8}\\.\\d{2})[Aa:]$")
        private val CLAIMED_TOTAL = Pattern.compile("^[|丨]?1个红包共?(\\d{1,8}\\.\\d{2})元$")
        private val CLAIMED_ROW = Pattern.compile("^(?:[^\\d元¥￥]{0,32})(\\d{1,8}\\.\\d{2})(?:元{1,2}|テ元?)$")
        private val CLAIMED_TIME = Pattern.compile("^(?:[01]?\\d|2[0-3]):[0-5]\\d$")
        val MISSING_PACKET_POINT: Pattern = Pattern.compile("^[|丨]?1个红包共?(\\d{3,10})元$")
        private val BILL_DEBIT = Pattern.compile("^[|丨]?[-−－][¥￥]?($NUMBER)元?$")
        private val BILL_CREDIT = Pattern.compile("^[|丨]?\\+[¥￥]?($NUMBER)元?$")
        private val BILL_HEADER = Pattern.compile("^[|丨]?微信红包([-—−]?)(发给|来自).+$")

        private val CHROME_WORDS = setOf(
            "完成", "回首页", "返回商家", "返回", "确定", "知道了", "查看账单", "查看详情", "商家服务",
            "一键领", "免费领", "去看看", "支金豆", "体验金", "蚂蚁保", "支付宝随机立减", "随机立减",
            "使用密码", "请验证指纹", "付款", "账号", "账户", "信贷",
            "交易提醒", "动账提醒", "退款提醒", "支出提醒", "收款提醒",
            "支付方式", "付款方式", "优惠", "已优惠", "微信支付", "支付宝", "支付宝支付", "财付通",
            "支付成功", "付款成功", "交易成功", "消费成功", "收款成功", "转账成功", "充值成功",
            "提现成功", "退款成功", "退款到账", "已退款", "已支付", "已付款", "已收款", "已收钱",
            "已存入零钱", "已转入余额", "收钱到账", "微信支付凭证", "微信收款助手", "服务通知",
            "账单详情", "交易详情", "当前状态", "支付时间", "转账时间", "收款时间", "交易时间",
            "创建时间", "交易单号", "商户单号", "订单号", "商品", "收款方", "备注", "转账说明",
            "更多服务", "联系商家", "对订单有疑惑", "常见问题", "电子回单", "开发票", "收款方备注",
            "付款方留言", "继续转账", "再记一笔", "消费", "支出", "收入", "全部账单", "去记账",
            "商家优惠", "平台优惠", "立减金", "查看商家", "我的账单", "支付凭证", "服务消息",
            "商户消费", "商家", "商户", "银行卡", "个人收款码", "扫码支付", "其他", "未知", "未分类",
            "查看交易详情", "申请电子凭证", "转入成功", "转出成功", "还款成功", "已还款",
            "支付成功!", "付款成功!", "交易成功!", "支付成功！", "付款成功！", "交易成功！",
            "账单", "服务号", "公众号", "微信", "通讯录", "发现", "我",
        )
        private val PAYMENT_METHODS_NOISE = setOf(
            "零钱", "零钱通", "余额", "余额宝", "花呗", "信用卡", "储蓄卡", "亲属卡", "找人代付",
            "微信零钱", "支付宝余额", "账户余额",
        )

        fun normalizeMerchantKey(merchant: String?): String =
            if (merchant == null) ""
            else merchant.lowercase(Locale.ROOT).replace(Regex("[\\s·•*()（）\\[\\]【】_\\-]+"), "")

        fun verifyWaiting(base: List<String>, raw: String, readings: List<String>): List<String> {
            val pos = base.indexOf(raw)
            val first = WAITING_ROW.matcher(raw.replace(Regex("\\s+"), ""))
            if (pos < 0 || pos != base.lastIndexOf(raw) || !first.matches() || readings.size > 4) return emptyList()
            val original = first.group(1)!!.replace(',', '.')
            val votes = HashMap<String, Int>()
            for (line in readings) {
                val read = OCR_PACKET_WAITING.matcher(line.replace(Regex("\\s+"), ""))
                if (read.matches()) {
                    val key = read.group(1)!!.replace(',', '.')
                    votes[key] = (votes[key] ?: 0) + 1
                }
            }
            if (votes.isEmpty()) return emptyList()
            val best = votes.maxBy { it.value }
            val accepted = best.key
            if (accepted == original) {
                if (best.value < 2 || Collections.frequency(votes.values, best.value) > 1) return emptyList()
            } else if (best.value < 3 || accepted.length != original.length + 1 || !accepted.endsWith(original)) {
                return emptyList()
            }
            val result = base.toMutableList()
            result[pos] = "红包金额${accepted}元,等待对方领取"
            return result
        }

        fun restorePacketPoint(base: List<String>, raw: String, reread: List<String>): List<String> {
            val pos = base.indexOf(raw)
            if (pos < 0 || pos + 3 != base.size || pos != base.lastIndexOf(raw) || reread.size != 1) return base
            val before = MISSING_PACKET_POINT.matcher(raw.replace(Regex("\\s+"), ""))
            val after = CLAIMED_TOTAL.matcher(reread[0].replace(Regex("\\s+"), ""))
            val row = CLAIMED_ROW.matcher(base[pos + 1].replace(Regex("\\s+"), ""))
            if (!before.matches() || !after.matches() || !row.matches() ||
                before.group(1) != after.group(1)!!.replace(".", "") ||
                row.group(1) != after.group(1)) return base
            val repaired = base.toMutableList()
            repaired[pos] = reread[0]
            return repaired
        }

        private fun isWeChatPaymentNotification(title: String?, body: String?): Boolean {
            if (title.isNullOrEmpty()) return false
            if (WECHAT_NOTIF_TITLE.matcher(title).matches()) return true
            return WECHAT_SERVICE_NOTIF_TITLE.matcher(title).matches() &&
                body != null && WECHAT_SERVICE_NOTIF_BODY.matcher(body).find()
        }

        private fun refundNo(joined: String): String {
            val m = Pattern.compile("(?:退款单号|退款流水号)\\s*[:：]?\\s*([A-Za-z0-9-]{10,48})(?![A-Za-z0-9-])").matcher(joined)
            return if (m.find()) m.group(1)!! else ""
        }

        private fun transactionAmounts(lines: List<String>, refund: Boolean): List<String> {
            val field = if (refund) REFUND_FIELD else PRIMARY_FIELD
            val selected = MutableList(lines.size) { "" }
            var found = false
            var priority = 0
            for (i in lines.indices) {
                val m = field.matcher(lines[i])
                while (m.find()) {
                    var tail = lines[i].substring(m.end()).replaceFirst(Regex("^[\\s:：]+"), "")
                    if (tail.isEmpty() && i + 1 < lines.size) tail = lines[i + 1]
                    for (bound in arrayOf(OTHER_FIELD, PRIMARY_FIELD, REFUND_FIELD)) {
                        val next = bound.matcher(tail)
                        if (next.find()) tail = tail.substring(0, next.start())
                    }
                    if (!CURRENCY_AMOUNT.matcher(tail).find() &&
                        !YUAN_UNIT_AMOUNT.matcher(tail).find() &&
                        !STANDALONE_AMOUNT.matcher(tail.trim()).matches()) continue
                    val rank = if (m.group().contains("实")) 2 else 1
                    if (rank > priority) {
                        Collections.fill(selected, "")
                        priority = rank
                    }
                    if (rank == priority) {
                        selected[i] = "${m.group()}: $tail"
                        found = true
                    }
                }
            }
            return if (found) selected else lines
        }

        private fun trimPaySuccessPromoFooter(lines: List<String>, anchorLine: Int): List<String> {
            var cut = lines.size
            for (i in anchorLine + 1 until lines.size) {
                if (PAY_SUCCESS_PROMO_CUTOFF.matcher(lines[i]).find()) {
                    cut = i
                    break
                }
            }
            return if (cut == lines.size) lines else lines.subList(0, cut)
        }

        private fun extractPaySuccessAmount(lines: List<String>, isOcr: Boolean, anchorLine: Int): AmountHit? {
            if (anchorLine >= 0) {
                val heroEnd = minOf(lines.size - 1, anchorLine + 2)
                var hero: AmountHit? = null
                var heroIdx = -1
                for (i in anchorLine..heroEnd) {
                    val line = lines[i]
                    if (line.contains("付款方式") || line.contains("支付方式")) break
                    if (PAY_SUCCESS_DISCOUNT_LINE.matcher(line).find()) continue
                    val m = CURRENCY_AMOUNT.matcher(line)
                    if (m.find()) {
                        if (m.find()) return null
                        m.reset()
                        m.find()
                        val sign = leadingSign(m.group(1)!! + m.group(2)!!)
                        val fen = parseYuanToFen(m.group(2))
                        if (sign == '-' || fen <= 0L || fen > 99_999_999_99L) continue
                        val stripped = line.replace(m.group(0)!!, "").replace(Regex("[\\s·•支付成功付款交易]+"), "")
                        if (stripped.isEmpty()) {
                            if (hero != null && hero.amountFen != fen) return null
                            hero = AmountHit(fen, sign, true)
                            heroIdx = i
                            break
                        }
                    } else if (i > anchorLine && (lines[i - 1] == "¥" || lines[i - 1] == "￥")) {
                        val sm = STANDALONE_AMOUNT.matcher(line)
                        if (sm.matches() && line.contains(".")) {
                            val fen = parseYuanToFen(sm.group(1))
                            if (fen > 0L && fen <= 99_999_999_99L) {
                                hero = AmountHit(fen, '\u0000', true)
                                heroIdx = i
                                break
                            }
                        }
                    }
                }
                if (hero != null) {
                    var hasDiscount = false
                    var hasUnexpectedConflict = false
                    for (i in heroIdx + 1 until lines.size) {
                        val line = lines[i]
                        if (PAY_SUCCESS_DISCOUNT_LINE.matcher(line).find()) {
                            hasDiscount = true
                            continue
                        }
                        val m = CURRENCY_AMOUNT.matcher(line)
                        while (m.find()) {
                            val sign = leadingSign(m.group(1)!! + m.group(2)!!)
                            val fen = parseYuanToFen(m.group(2))
                            if (sign == '-') hasDiscount = true
                            else if (fen > 0L && fen != hero.amountFen && fen < hero.amountFen) {
                                hasUnexpectedConflict = true
                            }
                        }
                    }
                    if (!hasUnexpectedConflict && (hasDiscount || heroIdx <= anchorLine + 2)) return hero
                }
            }
            return extractAmount(transactionAmounts(lines, false), isOcr, false, false, anchorLine)
        }

        private fun normalizeOne(raw: String?): String =
            if (raw == null) ""
            else Normalizer.normalize(raw, Normalizer.Form.NFKC)
                .replace('\u00A0', ' ')
                .replace('，', ',')
                .replace('．', '.')
                .replace('。', '.')
                .trim()

        fun normalizeLines(raw: List<String>, isOcr: Boolean): List<String> {
            val out = ArrayList<String>(raw.size)
            for (line in raw) {
                var s = normalizeOne(line)
                if (isOcr) s = fixOcrAmountArtifacts(s)
                if (s.isNotEmpty() && s.length <= 240) out.add(s)
            }
            return out
        }

        private fun fixOcrAmountArtifacts(s: String): String {
            if (s.isEmpty()) return ""
            var fixed = OCR_DECIMAL_SPACES.matcher(s).replaceAll("$1$2$3")
            val lm = OCR_LOOKALIKE_NUM.matcher(fixed)
            val sb = StringBuffer()
            while (lm.find()) {
                val sym = lm.group(1)!!
                val num = lm.group(2)!!
                    .replace('O', '0').replace('o', '0')
                    .replace('I', '1').replace('l', '1')
                    .replace('S', '5')
                lm.appendReplacement(sb, Matcher.quoteReplacement(sym + num))
            }
            lm.appendTail(sb)
            fixed = sb.toString()
            if ((fixed.contains("¥") || fixed.contains("￥") || fixed.matches(Regex("^[+−－\\-]?\\d{1,6},\\d{2}$"))) &&
                !fixed.matches(Regex(".*\\d,\\d{3}.*"))) {
                fixed = OCR_COMMA_DECIMAL.matcher(fixed).replaceAll("$1.$2")
            }
            return fixed
        }

        fun extractTransactionTimeMs(
            lines: List<String>?,
            fallbackMs: Long,
            requireBillTime: Boolean = false,
        ): Long {
            if (lines.isNullOrEmpty()) return fallbackMs
            val refMs = if (fallbackMs > 0L) fallbackMs else System.currentTimeMillis()
            val minValid = refMs - 5L * 366L * 24L * 60L * 60L * 1000L
            val maxValid = refMs + 15L * 60L * 1000L

            val refund = REFUND_FIELD.matcher(lines.joinToString("\n")).find()
            var best = -1L
            var priority = -1
            for (i in lines.indices) {
                val lm = TIME_LABEL_PREFIX.matcher(lines[i])
                if (!lm.find()) continue
                val label = lm.group()
                if (requireBillTime && (label.startsWith("创建时间") || label.startsWith("下单时间"))) continue
                val rank = when {
                    label.startsWith("退款时间") -> if (refund) 4 else 0
                    label.startsWith("创建时间") || label.startsWith("下单时间") -> 0
                    label.startsWith("交易时间") -> 1
                    else -> 2
                }
                var ts = parseDateTimeCandidate(lm.group(1), refMs, minValid, maxValid)
                if (ts <= 0L && lm.group(1)!!.trim().isEmpty() && i + 1 < lines.size) {
                    ts = parseDateTimeCandidate(lines[i + 1], refMs, minValid, maxValid)
                }
                if (ts > 0L && rank > priority) {
                    priority = rank
                    best = ts
                }
            }
            if (best > 0L) return best
            if (requireBillTime) return -1L

            for (line in lines) {
                val ts = parseFullDateTimeOnly(line, minValid, maxValid)
                if (ts > 0L) return ts
            }
            return fallbackMs
        }

        private fun parseDateTimeCandidate(text: String?, refMs: Long, minValid: Long, maxValid: Long): Long {
            if (text.isNullOrEmpty()) return -1L
            val normalized = JOINED_DATE_TIME.matcher(text.trim()).replaceFirst("$1 $2")
            val full = parseFullDateTimeOnly(normalized, minValid, maxValid)
            if (full > 0L) return full
            val sm = SHORT_DATE_TIME.matcher(normalized)
            if (sm.find()) {
                val refCal = Calendar.getInstance().apply { timeInMillis = refMs }
                val year = refCal.get(Calendar.YEAR)
                val month = sm.group(1)!!.toInt()
                val day = sm.group(2)!!.toInt()
                val hour = sm.group(3)!!.toInt()
                val minute = sm.group(4)!!.toInt()
                val sec = sm.group(5)?.toInt() ?: 0
                var ts = buildValidMillis(year, month, day, hour, minute, sec)
                if (ts > maxValid) ts = buildValidMillis(year - 1, month, day, hour, minute, sec)
                if (ts in minValid..maxValid) return ts
            }
            return -1L
        }

        private fun parseFullDateTimeOnly(text: String?, minValid: Long, maxValid: Long): Long {
            if (text.isNullOrEmpty()) return -1L
            val fm = FULL_DATE_TIME.matcher(text)
            if (fm.find()) {
                val ts = buildValidMillis(
                    fm.group(1)!!.toInt(),
                    fm.group(2)!!.toInt(),
                    fm.group(3)!!.toInt(),
                    fm.group(4)!!.toInt(),
                    fm.group(5)!!.toInt(),
                    fm.group(6)?.toInt() ?: 0,
                )
                if (ts in minValid..maxValid) return ts
            }
            return -1L
        }

        private fun buildValidMillis(year: Int, month: Int, day: Int, hour: Int, minute: Int, sec: Int): Long {
            if (month !in 1..12 || day !in 1..31 || hour !in 0..23 || minute !in 0..59 || sec !in 0..59) return -1L
            return try {
                Calendar.getInstance().apply {
                    isLenient = false
                    set(year, month - 1, day, hour, minute, sec)
                    set(Calendar.MILLISECOND, 0)
                }.timeInMillis
            } catch (_: IllegalArgumentException) {
                -1L
            }
        }

        private fun findAnchorLine(lines: List<String>, isBillDetail: Boolean): Int {
            for (i in lines.indices) {
                if (containsAny(
                        lines[i], "支付成功", "付款成功", "交易成功", "消费成功", "扣款成功",
                        "收款成功", "转账成功", "退款成功", "退款到账", "已全额退款", "已退款",
                        "还款成功", "转入成功", "已支付", "已付款", "已收款", "已存入零钱",
                        "已存入对方零钱", "等待对方领取", "对方已领取", "发出的红包", "红包已发出",
                        "1个红包共", "个红包共", "微信红包",
                        "微信支付凭证", "账单详情", "交易详情", "当前状态"
                    )) return i
            }
            return if (isBillDetail) 0 else -1
        }

        private fun extractAmount(
            lines: List<String>,
            isOcr: Boolean,
            isBillDetail: Boolean,
            isNotif: Boolean,
            anchorLine: Int,
        ): AmountHit? {
            var best: AmountHit? = null
            var bestScore = -1
            for (i in lines.indices) {
                val line = lines[i]
                val isNoiseLine = AMOUNT_NOISE_LINE.matcher(line).find() &&
                    !line.contains("实付") && !line.contains("交易金额") &&
                    !line.contains("支付金额") && !line.contains("付款金额")
                if (isNoiseLine || STATUS_BAR.matcher(line).matches()) continue
                val currencies = CURRENCY_AMOUNT.matcher(line)
                if (currencies.find() && currencies.find()) return null
                if (DATE_LIKE.matcher(line).find() && !line.contains("¥") && !line.contains("￥") && !line.contains("元")) {
                    continue
                }
                val dist = if (anchorLine >= 0) kotlin.math.abs(i - anchorLine) else 99
                if (isOcr && !isBillDetail && anchorLine >= 0 && dist > 4) continue
                val proxBonus = if (dist <= 3) 20 else 0

                val m = CURRENCY_AMOUNT.matcher(line)
                while (m.find()) {
                    val token = m.group(2)!!
                    if (m.group(1)!!.isNotEmpty() && leadingSign(token) != '\u0000') return null
                    val sign = leadingSign(m.group(1)!! + token)
                    val fen = parseYuanToFen(token)
                    if (fen in 1L..99_999_999_99L) {
                        var score = 100 + proxBonus
                        if (containsAny(line, "实付", "支付", "付款", "收款", "退款", "扣款")) score += 18
                        if (token.indexOf('.') >= 0) score += 10
                        if (best != null && fen != best.amountFen) return null
                        if (score > bestScore) { bestScore = score; best = AmountHit(fen, sign, true) }
                    }
                }
                if (isOcr) {
                    val om = OCR_CURRENCY_AMOUNT.matcher(line)
                    while (om.find()) {
                        val token = om.group(1)!!
                        val fen = parseYuanToFen(token)
                        if (fen in 1L..99_999_999_99L) {
                            val score = 92 + proxBonus
                            if (best != null && fen != best.amountFen) return null
                            if (score > bestScore) { bestScore = score; best = AmountHit(fen, leadingSign(token), true) }
                        }
                    }
                }
                val ym = YUAN_UNIT_AMOUNT.matcher(line)
                while (ym.find()) {
                    val token = ym.group(1)!!
                    val fen = parseYuanToFen(token)
                    if (fen in 1L..99_999_999_99L) {
                        var score = 88 + proxBonus
                        if (isNotif || containsAny(line, "支付", "付款", "收款", "退款", "到账", "转账")) score += 18
                        if (best != null && fen != best.amountFen) return null
                        if (score > bestScore) { bestScore = score; best = AmountHit(fen, leadingSign(token), true) }
                    }
                }
                if (isBillDetail) {
                    val im = INLINE_SIGNED_AMOUNT.matcher(line)
                    while (im.find()) {
                        val sign = normalizeSign(im.group(1)!![0])
                        val fen = parseYuanToFen(im.group(2))
                        if (fen in 1L..99_999_999_99L) {
                            val score = 95 + proxBonus
                            if (best != null && fen != best.amountFen) return null
                            if (score > bestScore) { bestScore = score; best = AmountHit(fen, sign, true) }
                        }
                    }
                }
                val sm = STANDALONE_AMOUNT.matcher(line)
                if (sm.matches() && line.contains(".")) {
                    val token = sm.group(1)!!
                    val sign = leadingSign(token)
                    val fen = parseYuanToFen(token)
                    if (fen in 1L..99_999_999_99L) {
                        var score = (if (isBillDetail) 86 else 70) + proxBonus
                        if (sign == '-' || sign == '+') score += 12
                        if (i > 0 && (lines[i - 1] == "¥" || lines[i - 1] == "￥")) score += 35
                        if (best != null && fen != best.amountFen) return null
                        if (score > bestScore) { bestScore = score; best = AmountHit(fen, sign, score >= 85) }
                    }
                }
            }
            return best
        }

        private fun normalizeSign(c: Char): Char = when (c) {
            '+' -> '+'
            '-', '−', '－' -> '-'
            else -> '\u0000'
        }

        private fun leadingSign(token: String?): Char =
            if (token.isNullOrEmpty()) '\u0000' else normalizeSign(token[0])

        fun parseYuanToFen(raw: String?): Long {
            if (raw == null) return -1L
            var s = normalizeOne(raw)
            if (!s.matches(Regex("$SIGN?$NUMBER"))) return -1L
            s = s.replace(",", "")
            if (s.startsWith("+") || s.startsWith("-") || s.startsWith("−") || s.startsWith("－")) {
                s = s.substring(1).trim()
            }
            if (!s.matches(Regex("\\d{1,8}(?:\\.\\d{1,2})?"))) return -1L
            return try {
                BigDecimal(s).movePointRight(2).longValueExact()
            } catch (_: Exception) {
                -1L
            }
        }

        private fun extractTradeNo(joined: String): String {
            val m = TRADE_NO_PATTERN.matcher(joined)
            if (m.find()) return m.group(1)!!
            val order = ORDER_NO_PATTERN.matcher(joined)
            return if (order.find()) order.group(1)!! else ""
        }

        private fun extractMerchant(lines: List<String>, anchorIdx: Int, joined: String): String {
            if (joined.contains("账单详情") && joined.contains("付款方式") && joined.contains("交易成功")) {
                val header = cleanMerchant(BillTrigger.merchantAboveAmount(lines))
                if (header.isNotEmpty()) return header
            }
            for (line in lines) {
                val m = MERCHANT_LABEL.matcher(line)
                if (m.find()) {
                    val raw = m.group(1)!!.trim().split(Regex("\\s+(?:金额|时间|商品|支付方式|订单号|交易时间|付款方式)[:：]"))[0]
                    val cand = cleanMerchant(raw)
                    if (cand.isNotEmpty()) return cand
                }
            }
            val ts = MERCHANT_TO_SHOP.matcher(joined)
            while (ts.find()) {
                val cand = cleanMerchant(ts.group(1))
                if (cand.isNotEmpty()) return cand
            }
            for (i in 0 until lines.size - 1) {
                val key = lines[i].replace(":", "").trim()
                if (key in setOf("收款方", "商户全称", "商户名称", "商家名称", "付款给", "交易对象", "交易对方", "对方账户", "商品", "商品说明", "收款方全称")) {
                    val cand = cleanMerchant(lines[i + 1])
                    if (cand.isNotEmpty()) return cand
                }
            }
            val startIdx = if (anchorIdx >= 0) anchorIdx + 1 else 0
            for (pass in 0..1) {
                val from = if (pass == 0) startIdx else 0
                val to = if (pass == 0) lines.size else maxOf(0, startIdx)
                for (i in from until to) {
                    val cand = cleanMerchant(lines[i])
                    if (cand.length !in 2..28) continue
                    if (cand.matches(Regex(".*\\d{4}[-/年]\\d{1,2}.*"))) continue
                    if (cand.matches(Regex("[+\\-−－¥￥\\d.,\\s元]+"))) continue
                    if (cand.matches(Regex("^[a-z0-9_\\-.\\s]+$"))) continue
                    if (containsAny(cand, "单号", "方式", "时间", "状态", "成功", "凭证", "优惠", "立减")) continue
                    if (cand in setOf("4G", "5G", "LTE", "WIFI")) continue
                    return cand
                }
            }
            return ""
        }

        private fun cleanMerchant(s: String?): String {
            if (s == null) return ""
            val c = normalizeOne(s)
                .replace(Regex("^(?:付款给|向|在|收款方全称|收款方|商户全称|商户名称|商家名称|交易对方|商品说明|商品)[:：]?\\s*"), "")
                .replace(Regex("\\s*(?:付款成功|支付成功|交易成功|消费成功|已完成|已收款|成功支付).*$"), "")
                .replace(Regex("\\s*(?:[¥￥]|CNY|RMB|人民币)\\s*[\\d,.]+.*$"), "")
                .replace(Regex("\\s*\\d+(?:\\.\\d{1,2})?\\s*元.*$"), "")
                .trim()
            if (c.length !in 2..40) return ""
            if (c in CHROME_WORDS || c in PAYMENT_METHODS_NOISE) return ""
            if (MERCHANT_SENSITIVE.matcher(c).find()) return ""
            if (c.matches(Regex("^[\\d.,+\\-−－¥￥\\s/:：]+$"))) return ""
            if (DATE_LIKE.matcher(c).find() && c.length < 22) return ""
            return c
        }

        private fun buildTitle(
            merchant: String,
            @Suppress("UNUSED_PARAMETER") type: String,
            category: String,
            joined: String,
            isRefund: Boolean,
            isRepay: Boolean,
            isNeutralTransfer: Boolean,
        ): String {
            if (merchant.isNotEmpty()) return merchant
            if (isRefund) return "退款"
            if (isRepay) return "还款"
            if (isNeutralTransfer) {
                return when {
                    joined.contains("提现") -> "提现"
                    joined.contains("充值") -> "充值"
                    else -> "内部转账"
                }
            }
            if (joined.contains("红包")) return "红包"
            if (joined.contains("转账")) return "转账"
            return ParsedRecord.categoryLabel(category)
        }

        private fun buildDefaultNote(
            channel: String,
            isRepay: Boolean,
            isNeutralTransfer: Boolean,
            isRefund: Boolean,
            tradeNo: String,
        ): String = buildString {
            append("自动记账(").append(ParsedRecord.channelLabel(channel)).append(")")
            when {
                isRepay -> append("·还款")
                isNeutralTransfer -> append("·转账")
                isRefund -> append("·退款")
            }
            if (tradeNo.isNotEmpty()) append(" 单号:").append(tradeNo)
        }

        private fun verifiedPayment(event: CaptureEvent, lines: List<String>, tradeNo: String, occurred: Long): Boolean {
            if (event.channel != ParsedRecord.CH_ACCESSIBILITY ||
                !CapturePolicy.allowedScene(event.packageName, event.className) ||
                !event.className.matches(Regex(".*(?:WalletPayUI|WalletOrderInfoUI|PaySuccessActivity|PayResultActivity)$")) ||
                tradeNo.isEmpty() || "支付成功" !in lines) return false
            val joined = lines.joinToString("\n")
            if (containsAny(joined, "账单详情", "交易详情", "红包", "退款", "还款", "转账", "优惠", "原价")) return false
            if (!joined.replace(Regex("[\\s:：]"), "").contains("交易单号$tradeNo")) return false
            val time = Pattern.compile("支付时间\\s*[:：]?\\s*([^\\n]+)").matcher(joined)
            if (!time.find() || parseFullDateTimeOnly(
                    time.group(1),
                    event.timestampMs - 120_000L,
                    event.timestampMs + 5_000L
                ) != occurred) return false
            val amount = CURRENCY_AMOUNT.matcher(joined)
            return amount.find() && !amount.find()
        }

        private fun computeConfidence(
            isOcr: Boolean,
            isBillDetail: Boolean,
            highAmount: Boolean,
            hasMerchant: Boolean,
            hasTradeNo: Boolean,
        ): Int {
            var score = if (isOcr) 65 else 75
            if (isBillDetail) score += 10
            if (highAmount) score += 10
            if (hasMerchant) score += 5
            if (hasTradeNo) score += 5
            return minOf(99, score)
        }

        private fun containsAny(haystack: String, vararg needles: String): Boolean =
            needles.any { haystack.contains(it) }
    }
}
