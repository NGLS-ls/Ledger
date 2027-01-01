package dev.sierror.ledger

// No Android services, real transactions or notification logs are needed.
fun checkPaymentChannels() {
    val wx = PaymentParser.WX
    val ali = PaymentParser.ALI
    val union = PaymentParser.UNION
    val jd = "com.jingdong.app.mall"
    val shops = mapOf(
        jd to "jd", "com.sankuai.meituan" to "meituan",
        "com.sankuai.meituan.takeoutnew" to "waimai", "com.xunmeng.pinduoduo" to "pdd",
        "com.taobao.taobao" to "taobao", "me.ele" to "eleme"
    )
    check(PaymentParser.SHOPS == shops && union == "com.unionpay")
    fun legacy(pkg: String) = PaymentParser.selected(pkg, emptySet()) { it == "ali" || it == "wx" }
    check(legacy(wx) && legacy(ali) && !legacy(union))
    check(PaymentParser.selected(union, emptySet()) { it == "union" })
    check(!PaymentParser.selected("$jd.fake", setOf("jd")) { true })
    check(!PaymentParser.selected("other", shops.values.toSet()) { true })
    for ((pkg, app) in shops) {
        check(!legacy(pkg))
        check(!PaymentParser.selected(pkg, emptySet()) { true })
        check(!PaymentParser.selected(pkg, setOf(app)) { it != "shop" })
        check(PaymentParser.selected(pkg, setOf(app)) { it == "shop" })
        check(!PaymentParser.selected(pkg, shops.values.toSet() - app) { true })
    }

    val penny = ParsedPayment("ali", "", 1L, false)
    for (tail in listOf("。","，点此查看详情。","，点击领取10个支付宝积分。","，点击领3元顺风车券。")) {
        val message = "你有一笔0.01元的支出$tail"
        check(PaymentParser.parse(ali, "交易提醒", message) == penny)
        check(PaymentParser.parse(ali, "交易提醒", message, message = true) == null)
        check(PaymentParser.parse(wx, "交易提醒", message) == null)
        check(PaymentParser.parse(ali, "联系人", message) == null)
    }
    for (bad in listOf("你收到一笔0.01元的退款。","你有一笔0.01元的收入。","你有一笔0.00元的支出。",
        "你有一笔0.001元的支出。","你有一笔0.01元的支出，余额9元。","你有一笔0.01元的支出，付款失败。",
        "你有一笔0.01元的支出，点击领3元顺风车券。另一笔2元","你有一笔0.01元的支出，https://example.org")) {
        check(PaymentParser.parse(ali, "交易提醒", bad) == null) { bad }
    }
    for (pkg in listOf(ali, wx)) {
        val row = checkNotNull(PaymentParser.parse(pkg, "转账成功", "收款人：示例甲，转账金额：0.01元"))
        check(row.outgoing && row.fen == 1L && !row.confident && row.merchant.isEmpty())
        check(PaymentParser.parse(pkg, "转账成功", "转账金额：0.01元") == null)
        check(PaymentParser.parse(pkg, "转账通知", "收款人：甲，转账金额：0.01元") == null)
        check(PaymentParser.parse(pkg, "转账成功", "甲向你转账0.01元") == null)
        check(PaymentParser.parse(pkg, "转账成功", "转账给甲，0.01元", message = true) == null)
        check(PaymentParser.event(pkg, "转账成功", "收款人：甲，0.01元，等待对方确认收款", false) === WaitingForCollection)
    }

    val number = "123456789012345678"
    val notice = checkNotNull(PaymentParser.event(union, "消费通知",
        "支付成功，商户：示例地铁，消费金额：￥6.00，交易单号：$number", false) as? PaymentResult)
    check(notice.row == ParsedPayment("union","示例地铁",600L,false))
    check(notice.orderId == PaymentParser.digest("union|$number"))
    check(PaymentParser.parse(union, "云闪付", "您已在示例地铁消费6元") == notice.row)
    for (bad in listOf("请支付6元","消费金额：6元","收款成功，6元","预授权成功，6元","退款成功，6元",
        "支付成功，1元，余额：6元","支付成功，1元，6元","转入6元","支付成功，商户：领取红包，6元",
        "支付成功，商户：示例地铁，6美元","支付成功，商户：示例地铁，6元，验证码123456")) {
        check(PaymentParser.parse(union, "消费通知", bad) == null) { bad }
    }

    val ids = mutableSetOf<String>()
    val orders = mutableSetOf<String>()
    val body = "您的订单已支付成功，实付金额：￥19.80，订单号：$number"
    for ((pkg, app) in shops) {
        val result = checkNotNull(PaymentParser.event(pkg, "支付成功", body, false) as? PaymentResult)
        check(result.row == ParsedPayment("shop", "", 1980L, false, app = app))
        check(PaymentParser.parse(pkg, "订单付款成功", "实付19.80元") == result.row)
        check(PaymentParser.parse(pkg, "支付成功", body, message = true) == null)
        check(result.orderId == PaymentParser.digest("shop|$app|$number") && number !in result.orderId)
        check(orders.add(result.orderId))
        val delivery = PaymentParser.id("test", 10, result.row, result.orderId)
        check(ids.add(delivery))
        check(delivery == PaymentParser.id("test", 10, result.row, result.orderId))
        check(delivery != PaymentParser.id("test", 10, result.row, PaymentParser.orderDigest(pkg, number + "1")))
        for (title in listOf("订单通知","待付款","订单已提交","订单已发货","优惠提醒","商家消息","退款成功")) {
            check(!PaymentParser.receiptTitle(pkg, title))
            check(PaymentParser.parse(pkg, title, body) == null)
        }
        for (bad in listOf("￥19.80","订单确认，实付19元","订单待支付，19元","订单支付成功，满19减5元",
            "订单支付成功，实付19元，进群领券","订单支付成功，实付19元，另付3元","订单支付成功，实付0元",
            "订单支付成功，实付19元，订单号：123","订单支付成功，商户：13600000000，19元",
            "订单支付成功，实付19.801元","订单支付成功，实付19元，地址：示例街1号","$body，已退款")) {
            check(PaymentParser.parse(pkg, "支付成功", bad) == null) { "$pkg $bad" }
        }
    }
    check(PaymentParser.parse(jd, "京东支付", "订单号：$number，实付19.8元") == null)
    check(PaymentParser.parse(jd, "美团支付", body) == null)
    check(PaymentParser.parse("$jd.fake", "支付成功", body) == null)
}
