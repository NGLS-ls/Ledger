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
    println("Payment parser checks passed")
}
