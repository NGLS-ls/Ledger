package dev.sierror.ledger

import dev.sierror.ledger.autobk.BillTrigger
import dev.sierror.ledger.autobk.CaptureEvent
import dev.sierror.ledger.autobk.CapturePolicy
import dev.sierror.ledger.autobk.DedupCache
import dev.sierror.ledger.autobk.PacketTiming
import dev.sierror.ledger.autobk.ParsedRecord
import dev.sierror.ledger.autobk.PaySuccessGate
import dev.sierror.ledger.autobk.RuleEngine
import dev.sierror.ledger.autobk.WechatBillRoute

/**
 * Pure-JVM verification suite for the ported auto-bookkeeping engine.
 * Executed as part of `app/mobile.ps1 schedule` with no Android SDK required.
 */
fun main() {
    checkAutobk()
    println("Autobk JVM checks passed")
}

fun checkAutobk() {
    val wl = setOf(ParsedRecord.PKG_WECHAT, ParsedRecord.PKG_ALIPAY)
    val engine = RuleEngine { key, kind ->
        when {
            key == "测试记忆商户" && kind == ParsedRecord.TYPE_EXPENSE ->
                RuleEngine.MerchantRule("learning", "acc-card", "记忆简称")
            key == "非法分类商户" ->
                RuleEngine.MerchantRule("pay", "acc-wx", "固定别名")
            else -> null
        }
    }
    val t0 = 1766540000000L

    // 1. WeChat pay success (expense) -> Ledger coffee category
    val r1 = engine.parse(
        CaptureEvent(
            ParsedRecord.PKG_WECHAT, "WalletPayUI",
            listOf("支付成功", "瑞幸咖啡", "¥18.50", "完成", "交易单号：420000248820261224001"),
            ParsedRecord.CH_ACCESSIBILITY, t0,
        ),
        wl,
    )
    check(r1 != null)
    check(r1.type == ParsedRecord.TYPE_EXPENSE)
    check(r1.amountFen == 1850L)
    check(r1.category == "coffee")
    check(r1.merchant == "瑞幸咖啡")
    check(r1.tradeNo == "420000248820261224001")
    check(!r1.verifiedPayment)

    // 1b. Verified live pay-success (full class name + matching 支付时间 + single amount)
    val fmt = java.text.SimpleDateFormat("yyyy-MM-dd HH:mm:ss", java.util.Locale.US)
    val verifiedTime = fmt.format(java.util.Date(t0))
    val rVerified = engine.parse(
        CaptureEvent(
            ParsedRecord.PKG_WECHAT, "com.tencent.mm.plugin.wallet_core.ui.WalletPayUI",
            listOf("支付成功", "瑞幸咖啡", "¥18.50", "支付时间：$verifiedTime", "交易单号：420000248820261224009"),
            ParsedRecord.CH_ACCESSIBILITY, t0,
        ),
        wl,
    )
    check(rVerified != null && rVerified.verifiedPayment)
    check(!CapturePolicy.mayAutoCommit(rVerified))
    check(CapturePolicy.mayAutoCommit(rVerified.withAccountId("wx")))

    // 2. Thousands separator + shopping -> market
    val r2 = engine.parse(
        CaptureEvent(
            ParsedRecord.PKG_WECHAT, "WalletPayUI",
            listOf("支付成功", "京东商城", "¥1,234.56", "支付方式", "招商银行储蓄卡"),
            ParsedRecord.CH_ACCESSIBILITY, t0,
        ),
        wl,
    )
    check(r2 != null && r2.amountFen == 123456L && r2.category == "market")

    // 3. WeChat receipt (income) & red packet in
    val r3 = engine.parse(
        CaptureEvent(
            ParsedRecord.PKG_WECHAT, "ReceiptUI",
            listOf("收款成功", "已存入零钱", "¥88.00", "张三"),
            ParsedRecord.CH_ACCESSIBILITY, t0,
        ),
        wl,
    )
    check(r3 != null && r3.type == ParsedRecord.TYPE_INCOME && r3.amountFen == 8800L)

    val r4 = engine.parse(
        CaptureEvent(
            ParsedRecord.PKG_WECHAT, "LuckyMoneyNewDetailUI",
            listOf("微信红包", "恭喜发财，大吉大利", "¥18.80", "已存入零钱"),
            ParsedRecord.CH_OCR, t0,
        ),
        wl,
    )
    check(r4 != null && r4.type == ParsedRecord.TYPE_INCOME && r4.amountFen == 1880L && r4.category == "cash")

    val r4Out = engine.parse(
        CaptureEvent(
            ParsedRecord.PKG_WECHAT, "LuckyMoneyNewDetailUI",
            listOf("发出的红包", "恭喜发财，大吉大利", "1个红包共8.88元", "等待对方领取"),
            ParsedRecord.CH_OCR, t0,
        ),
        wl,
    )
    check(r4Out != null && r4Out.type == ParsedRecord.TYPE_EXPENSE && r4Out.amountFen == 888L && r4Out.category == "gift")

    // 4. Refund -> income + refund category
    val r5 = engine.parse(
        CaptureEvent(
            ParsedRecord.PKG_WECHAT, "BillDetailUI",
            listOf("账单详情", "当前状态", "已退款", "美团外卖", "+32.40", "商户单号: RF202612240001"),
            ParsedRecord.CH_ACCESSIBILITY, t0,
        ),
        wl,
    )
    check(r5 != null && r5.type == ParsedRecord.TYPE_INCOME && r5.category == "refund" && r5.amountFen == 3240L)

    // 5. Credit card repayment & Yu'ebao transfer -> neutral transfer
    val r6 = engine.parse(
        CaptureEvent(
            ParsedRecord.PKG_WECHAT, "PayUI",
            listOf("信用卡还款", "还款成功", "¥2,000.00"),
            ParsedRecord.CH_ACCESSIBILITY, t0,
        ),
        wl,
    )
    check(r6 != null && r6.type == ParsedRecord.TYPE_TRANSFER && r6.category == "repay" && r6.amountFen == 200000L)

    val r7 = engine.parse(
        CaptureEvent(
            ParsedRecord.PKG_ALIPAY, "FundActivity",
            listOf("余额宝转入", "转入成功", "¥1,000.00"),
            ParsedRecord.CH_ACCESSIBILITY, t0,
        ),
        wl,
    )
    check(r7 != null && r7.type == ParsedRecord.TYPE_TRANSFER && r7.category == "transfer" && r7.amountFen == 100000L)

    // 6. Alipay payment & notification + strict sender gate
    val r8 = engine.parse(
        CaptureEvent(
            ParsedRecord.PKG_ALIPAY, "PaySuccessActivity",
            listOf("支付成功", "付款给 麦当劳", "¥37.10", "优惠¥3.00", "订单号：2026122422001400123"),
            ParsedRecord.CH_ACCESSIBILITY, t0,
        ),
        wl,
    )
    check(r8 != null && r8.amountFen == 3710L && r8.category == "food" && r8.merchant == "麦当劳")

    val rnValid = engine.parseNotification(
        ParsedRecord.PKG_WECHAT, "微信支付",
        "已支付¥18.50，收款方：瑞幸咖啡", t0, wl,
    )
    check(rnValid != null && rnValid.amountFen == 1850L && rnValid.merchant == "瑞幸咖啡" && rnValid.category == "coffee")

    val rnFake = engine.parseNotification(
        ParsedRecord.PKG_WECHAT, "张三",
        "微信支付 支付成功 ¥18.50", t0, wl,
    )
    check(rnFake == null)

    // 7. OCR glitch tolerance & merchant memory validation
    val rOcr = engine.parse(
        CaptureEvent(
            ParsedRecord.PKG_WECHAT, "ocr",
            listOf("支付成功", "瑞幸咖啡", "Y 23 . 50", "交易单号: 420000999920261224"),
            ParsedRecord.CH_OCR, t0,
        ),
        wl,
    )
    check(rOcr != null && rOcr.amountFen == 2350L && rOcr.category == "coffee")

    val rMem = engine.parse(
        CaptureEvent(
            ParsedRecord.PKG_WECHAT, "WalletPayUI",
            listOf("支付成功", "测试记忆商户", "¥99.00"),
            ParsedRecord.CH_ACCESSIBILITY, t0,
        ),
        wl,
    )
    check(rMem != null && rMem.category == "learning" && rMem.accountId == "acc-card" && rMem.title == "记忆简称")

    val rInvalidMem = engine.parse(
        CaptureEvent(
            ParsedRecord.PKG_WECHAT, "WalletPayUI",
            listOf("支付成功", "非法分类商户", "¥50.00"),
            ParsedRecord.CH_ACCESSIBILITY, t0,
        ),
        wl,
    )
    // "pay" is an income category; expense record must fall back safely rather than storing an invalid category
    check(rInvalidMem != null && rInvalidMem.category != "pay" && rInvalidMem.accountId == "acc-wx")

    // 8. Negative rejections (zero false positives)
    check(engine.parse(CaptureEvent("com.example.other", "Pay", listOf("支付成功", "¥10.00"), ParsedRecord.CH_ACCESSIBILITY, t0), wl) == null)
    check(engine.parse(CaptureEvent(ParsedRecord.PKG_WECHAT, "Pay", listOf("支付成功", "¥10.00"), ParsedRecord.CH_ACCESSIBILITY, t0), emptySet()) == null)
    check(engine.parse(CaptureEvent(ParsedRecord.PKG_WECHAT, "ChatUI", listOf("张三", "昨晚吃饭花了128.50元", "下次AA"), ParsedRecord.CH_ACCESSIBILITY, t0), wl) == null)
    check(engine.parse(CaptureEvent(ParsedRecord.PKG_ALIPAY, "Promo", listOf("领取优惠", "最高立减88.00元", "立即领取"), ParsedRecord.CH_ACCESSIBILITY, t0), wl) == null)
    check(engine.parse(CaptureEvent(ParsedRecord.PKG_WECHAT, "WalletPayUI", listOf("支付失败", "余额不足", "¥50.00"), ParsedRecord.CH_ACCESSIBILITY, t0), wl) == null)
    check(engine.parse(CaptureEvent(ParsedRecord.PKG_WECHAT, "WalletPayUI", listOf("输入支付密码", "¥50.00", "立即付款"), ParsedRecord.CH_ACCESSIBILITY, t0), wl) == null)
    check(engine.parse(CaptureEvent(ParsedRecord.PKG_ALIPAY, "Bill", listOf("交易关闭", "¥120.00"), ParsedRecord.CH_ACCESSIBILITY, t0), wl) == null)
    check(engine.parse(CaptureEvent(ParsedRecord.PKG_WECHAT, "LuckyMoneyNewPrepareUI", listOf("发红包", "总金额", "¥0.01", "塞钱进红包"), ParsedRecord.CH_OCR, t0), wl) == null)
    check(engine.parse(CaptureEvent(ParsedRecord.PKG_WECHAT, "BrandServiceTimelineUI", listOf("微信", "服务号", "公众号", "微信支付", "退款 ¥2.60"), ParsedRecord.CH_OCR, t0), wl) == null)

    // 9. DedupCache & ParsedRecord serialization safety (rawSummary never persisted)
    val dedup = DedupCache()
    check(!dedup.isDuplicateAndRecord(r1, 10_000L))
    check(dedup.isDuplicateAndRecord(r1, 10_000L))
    val r1Later = r1.copy(id = "ab-2", tradeNo = "", timestampMs = t0 + 2_000L, capturedAtMs = t0 + 2_000L)
    check(dedup.isDuplicateAndRecord(r1Later, 10_000L))
    val r1After = r1.copy(id = "ab-3", tradeNo = "", timestampMs = t0 + 15_000L, capturedAtMs = t0 + 15_000L)
    check(!dedup.isDuplicateAndRecord(r1After, 10_000L))
    val serialized = r1.toMap()
    check(!serialized.containsKey("rawSummary"))
    check(!ParsedRecord.fromMap(serialized).verifiedPayment)

    // 10. CapturePolicy, BillTrigger, WechatBillRoute, PacketTiming, PaySuccessGate
    check(CapturePolicy.isEmbeddedAlipayHost("com.taobao.taobao"))
    check(!CapturePolicy.isEmbeddedAlipayHost("dev.sierror.ledger"))
    check(CapturePolicy.mayAutoCommit(rVerified.withAccountId("wx")))
    check(!CapturePolicy.mayAutoCommit(rVerified.withAccountId("wx").copy(verifiedPayment = false)))
    val billText = BillTrigger.compact(listOf("账单详情", "当前状态", "支付成功", "支付时间", "2026-12-29 12:30", "交易单号", "420000123456"))
    check(BillTrigger.evidence(ParsedRecord.PKG_WECHAT, billText))
    check(BillTrigger.blocked(BillTrigger.compact(listOf("当前状态", "待付款", "¥10.00"))))
    val draft = PaySuccessGate.extractCheckoutDraft(
        ParsedRecord.PKG_ALIPAY,
        listOf("付款给 麦当劳", "¥37.10", "确认付款"),
        10_000L,
        null,
    )
    check(draft != null && draft.amountFen == 3710L)
    val chain = PaySuccessGate.BiometricChain()
    chain.onBiometricPause(10_500L)
    chain.onPostBiometricProcessing(10_800L)
    chain.onPostBiometricProcessing(11_200L)
    chain.onCompletionDialogOpen(11_300L)
    check(chain.isCompleteOnExit(draft, ParsedRecord.PKG_ALIPAY, 11_900L))
    check(PacketTiming.first(0L, true, 5_000L, 1_000L) == 185L)
    check(PacketTiming.next(1, 100L, 0L, false, true) == 450L)
    val route = WechatBillRoute(allowReturn = true)
    route.resume(true, WechatBillRoute.SERVICES, 1_000L)
    route.pause(1_500L)
    route.resume(true, WechatBillRoute.WALLET, 2_000L)
    route.pause(2_500L)
    route.resume(true, WechatBillRoute.WEB, 3_000L)
    check(route.reachedList())
    check(WechatBillRoute.isIgnorableEdgeOverlay(false, false, 40, 200, 1080, 2400))
}
