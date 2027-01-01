package dev.sierror.ledger

fun checkPaymentParser() {
    val wx = PaymentParser.WX
    val ali = PaymentParser.ALI
    fun parse(value: String) = PaymentParser.parse(wx,"微信支付",value)
    val a = checkNotNull(parse("你已向小满食堂支付12.80元"))
    check(a.merchant == "小满食堂" && a.fen == 1280L && a.source == "wx" && a.confident)
    check(PaymentParser.parse(wx,"微信支付","你已向小满食堂支付12.80元",message=true)?.confident == false)
    check(parse("向商户支付12元")?.confident == false)
    check(parse("你已向A支付12元支付12元")==null)
    val b = checkNotNull(PaymentParser.parse(ali,"支付宝","支付成功￥18.09，商家：面包店"))
    check(b.fen == 1809L && b.confident && b.merchant=="面包店")
    check(parse("支付成功：¥0.01")?.confident == false)
    check(PaymentParser.parse(ali,"支付成功","¥9.90\n收款方：地铁")?.fen==990L)
    check(PaymentParser.parse("other","微信支付","你已向A支付2元")==null)
    check(PaymentParser.parse(wx,"张三","你已向A支付2元")==null)
    for (text in listOf("退款12元","支付0元","消费成功-6元","待支付：12元","微信转账10元","支付1.001元",
        "支付成功123456","支付成功21元 余额100元","你已向对方付款10元，返现5元","支付成功:1,200.00元",
        "支付成功，请验证","你已向A支付12元，验证码123456","支付失败：12.00元","你已向A支付12港元",
        "您已向A支付1元，商户：B","支付成功10000000元","付款给 xx 10元","你已向123456789付款12.00元")) {
        check(parse(text)==null) { "Should reject $text" }
    }
    check(PaymentParser.id("a",10,a)==PaymentParser.id("a",10,a))
    check(PaymentParser.id("a",10,a)!=PaymentParser.id("b",10,a))
    check(PaymentResults.supports(wx,"com.tencent.mm.plugin.wallet.ui.WalletOrderInfoUI"))
    check(!PaymentResults.supports(wx,"com.tencent.mm.ui.chatting.ChattingUI"))
    check(!PaymentResults.supports(ali,"ChatActivity"))
    check(!PaymentResults.supports("other","WalletPayUI"))
    val page = listOf("支付成功","￥102.00","收款方","小满食堂","完成")
    val wxResult = checkNotNull(PaymentResults.parse(wx,page))
    check(wxResult.row == ParsedPayment("wx","小满食堂",10200L,true))
    val aliPage = listOf("完成","支付成功","¥10.90","面馆 ¥11.00","天天返活动红包 -¥0.10","支付有福利","¥200")
    val aliResult = checkNotNull(PaymentResults.parse(ali,aliPage))
    check(aliResult.row.fen == 1090L && !aliResult.row.confident)
    val id = "20270101000123456789123"
    val explicit = listOf("支付成功","实付金额","¥","12.80","商家：小满食堂","交易单号：$id","返回商家")
    val result = checkNotNull(PaymentResults.parse(ali,explicit))
    check(result.row.fen == 1280L && result.row.confident && result.orderId.length == 32)
    check(result.orderId != PaymentResults.parse(wx,explicit)?.orderId && id !in result.orderId)
    check(PaymentResults.parse(wx,page.dropLast(1)) == null)
    check(PaymentResults.parse(wx,page.drop(1)) == null)
    check(PaymentResults.parse(wx,listOf("支付成功","领券","¥1.50","完成")) == null)
    for (s in listOf("实付金额 20元","收款方：另一家","支付成功","支付失败","账单详情","待付款",
        "退款","输入密码","验证码","汇率","收款成功","还款","转账","交易关闭")) {
        check(PaymentResults.parse(wx,page+s)==null) { "Ambiguous page: $s" }
    }
    println("Payment notification and success page checks passed")
}
