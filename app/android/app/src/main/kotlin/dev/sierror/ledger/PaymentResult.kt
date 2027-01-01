package dev.sierror.ledger

/** Only the payer's immediate result is eligible. History, requests and chat
 * bubbles are not receipts. Never persist page text or an actual order number. */
internal data class PaymentResult(val row: ParsedPayment, val orderId: String = "")

internal object PaymentResults {
    private val success = setOf("支付成功", "付款成功", "支付完成", "付款完成")
    private val completed = setOf("完成", "返回商家", "返回商户", "返回商家应用", "返回应用", "返回商家服务")
    private val excluded = Regex("支付失败|付款失败|待付款|待支付|支付中|处理中|交易关闭|取消支付|退款|退回|收款成功|已收款|到账|转账|还款|充值|代付|账单详情|交易详情|聊天记录|密码|验证码|指纹|人脸|外币|美元|港币|日元|韩元|汇率|[€$]|USD|JPY|HKD")
    private val label = Regex("""^(实付金额|实际支付|实际付款|实付款|实付|支付金额|付款金额)[：:]?(.*)$""")
    private val money = Regex("""^(?:人民币)?([¥￥]?)(\d{1,7}(?:\.\d{1,2})?)(元?)$""")
    private val recipient = Regex("""^(?:收款方|商家名称|商户名称|商户|商家|付款给)[：:]?(.*)$""")
    private val order = Regex("""^(?:微信支付订单号|支付宝交易号|交易单号)[：:]?([0-9]{16,36})$""")
    private val invalidShop = Regex("""[¥￥<>@:/\\]|[0-9]{6,}|\p{C}|支付|收款|付款|消费|红包|优惠|折扣|返现|积分|账户|方式|完成|返回|账单|详情|余额|订单|广告|银行卡|会员|交易|金额""")
    private val ad = Regex("""^(支付有礼|支付有福利|支付有优惠|支付后优惠|领优惠|为你推荐|推荐服务|广告)""")
    private val spaces = Regex("""\s+""")

    fun supports(pkg: String, activity: String): Boolean {
        val page = activity.substringAfterLast('.')
        // Do not inspect chat, web browsers, account history or number pads.
        return when (pkg) {
            PaymentParser.WX -> page.startsWith("WalletOrderInfo") ||
                page.startsWith("WalletMixOrderInfo") || page == "WalletPayUI" ||
                page == "WalletPayDeductUI" || page == "WalletPayFinishUI"
            PaymentParser.ALI -> page.contains("PayResult") || page.contains("PaymentResult") ||
                page == "FlyBirdWindowActivity" || page == "TransProcessPayActivity" ||
                page == "MspContainerActivity" || page == "MspUniRenderActivity"
            else -> false
        }
    }

    fun fields(nodes: List<String>): List<String>? {
        if (nodes.size !in 2..96) return null
        val lines = nodes.flatMap { it.lines() }.map { it.trim().replace(spaces,"") }
            .filter { it.isNotEmpty() }
        if (lines.size > 112 || lines.any { it.length > 160 || excluded.containsMatchIn(it) }) return null
        if (lines.count { it in success } != 1 || lines.none { it in completed }) return null
        return lines
    }

    fun parse(pkg: String, nodes: List<String>): PaymentResult? {
        val source = when(pkg) { PaymentParser.WX -> "wx"; PaymentParser.ALI -> "ali"; else -> return null }
        val lines = fields(nodes)?.takeWhile { !ad.containsMatchIn(it) } ?: return null
        val amounts = mutableSetOf<Long>()
        val names = mutableSetOf<String>()
        val orders = mutableSetOf<String>()
        var labeled = false
        for ((i, line) in lines.withIndex()) {
            val next = lines.getOrNull(i + 1).orEmpty()
            val nextMoney = if (next in setOf("¥", "￥")) next + lines.getOrNull(i + 2).orEmpty() else next
            val detail = label.matchEntire(line)
            val candidate = when {
                detail != null -> detail.groupValues[2].ifEmpty { nextMoney }
                line in success -> nextMoney
                else -> ""
            }
            val match = money.matchEntire(candidate)
            if (match != null && (detail != null || match.groupValues[1].isNotEmpty() || match.groupValues[3].isNotEmpty())) {
                val fen = match.groupValues[2].toBigDecimal().movePointRight(2).longValueExact()
                if (fen <= 0) return null
                amounts.add(fen)
                if (detail != null) labeled = true
            } else if (detail != null) return null
            recipient.matchEntire(line)?.let { shop ->
                val name = shop.groupValues[1].ifEmpty { next }
                if (name.length in 2..40 && !invalidShop.containsMatchIn(name)) names.add(name)
            }
            order.matchEntire(line)?.let { orders.add(it.groupValues[1]) }
        }
        val fen = amounts.singleOrNull() ?: return null
        if (orders.size > 1 || names.size > 1) return null
        val merchant = names.singleOrNull().orEmpty()
        val confident = merchant.isNotEmpty() && (labeled || source == "wx")
        val row = ParsedPayment(source,merchant,fen,confident)
        val orderId = orders.singleOrNull()?.let { PaymentParser.digest("$source|$it") }.orEmpty()
        return PaymentResult(row, orderId)
    }
}
