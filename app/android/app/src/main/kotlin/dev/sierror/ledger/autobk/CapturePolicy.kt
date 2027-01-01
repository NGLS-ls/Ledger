package dev.sierror.ledger.autobk

import java.util.Locale

/** Classify the foreground activity before collecting any text. */
object CapturePolicy {
    /**
     * Curated Alibaba/Alipay ecosystem apps that embed Alipay's in-process MSP cashier
     * (MspContainerActivity / FlyBirdWindowActivity / FingerprintCheckActivity).
     * Non-MSP activities in these hosts are dropped in O(1) with 0 node reads and 0 screenshots.
     */
    val EMBEDDED_ALIPAY_HOSTS: Set<String> = setOf(
        "com.taobao.taobao",
        "com.tmall.wireless",
        "me.ele",
        "com.taobao.idlefish",
        "com.autonavi.minimap",
        "com.taobao.trip",
        "com.cainiao.wireless",
        "com.alibaba.wireless",
        "com.taobao.litetao",
        "com.alibaba.android.rimet",
        "com.antgroup.aijk.android",
        "com.aliyun.tongyi",
    )

    private val EXCLUDED = Regex(
        ".*(chatting|chatui|launcher|brandservice|contact|searchui|appbrand|" +
            "prepare|beforedetail|luckymoneynewreceive|walletpwd|password|settings|webview|" +
            "cashier|nebula|render|mallindex|walletbalance).*"
    )
    private val PACKET_DETAIL = Regex("luckymoney(?:new|group|receive|nothook)?detail(?:ui|activity)")
    private val WECHAT_BILL_DETAIL = Regex("(?:walletbill|wallettransaction|bill)detail(?:ui|activity)")
    private val ALIPAY_BILL_DETAIL = Regex("(?:bill|trade|transaction)detail(?:activity|ui)")
    private val WECHAT_ALLOWED = Regex(
        "(walletpay|walletorder|walletbill|wallettransaction|" +
            "remittance|collect|receipt|billdetail|paysuccess|offlinepay)[a-z0-9]*(ui|activity)"
    )
    private val ALIPAY_ALLOWED = Regex(
        "(paysuccess|payresult|paymentresult|billdetail|transactiondetail|receipt|" +
            "tradedetail|traderesult|collectresult|mspresult)[a-z0-9]*(activity|ui)"
    )

    fun isEmbeddedAlipayHost(pkg: String?): Boolean = pkg != null && EMBEDDED_ALIPAY_HOSTS.contains(pkg)

    fun isEmbeddedAlipayMspActivity(cls: String?): Boolean = cls in setOf(
        "com.alipay.android.msp.ui.views.MspContainerActivity",
        "com.alipay.android.msp.ui.views.MspUniRenderActivity",
        "com.alipay.android.msp.ui.views.MspWebActivity",
        "com.alipay.android.app.flybird.ui.window.FlyBirdWindowActivity",
    )

    fun isEmbeddedAlipayMspOverlay(cls: String?): Boolean {
        if (cls.isNullOrEmpty()) return false
        val lower = cls.lowercase(Locale.ROOT)
        return lower.startsWith("com.alipay.") ||
            lower.startsWith("com.taobao.tao.alipay.") ||
            lower.startsWith("android.app.") ||
            lower.startsWith("android.widget.") ||
            lower.startsWith("android.view.") ||
            lower.startsWith("androidx.")
    }

    private fun scene(cls: String?): String =
        cls?.substringAfterLast('.')?.lowercase(Locale.ROOT) ?: ""

    fun excluded(cls: String?): Boolean = EXCLUDED.matches(scene(cls))

    fun paneUpdate(cls: String?): Boolean =
        cls == "android.view.View" ||
            cls == "android.view.ViewGroup" ||
            (cls != null && cls.startsWith("android.widget.") && !cls.contains("Popup"))

    fun packetDetail(cls: String?): Boolean = PACKET_DETAIL.matches(scene(cls))

    fun wechatBillDetail(pkg: String?, cls: String?): Boolean =
        pkg == ParsedRecord.PKG_WECHAT && WECHAT_BILL_DETAIL.matches(scene(cls))

    fun sharedBillContainer(pkg: String?, cls: String?): Boolean =
        (pkg == ParsedRecord.PKG_WECHAT && cls == "com.tencent.mm.plugin.webview.ui.tools.MMWebViewUI") ||
            (pkg == ParsedRecord.PKG_ALIPAY && cls == "com.alipay.mobile.nebulax.xriver.activity.XRiverActivity")

    fun payResultContainer(pkg: String?, cls: String?): Boolean = when (pkg) {
        ParsedRecord.PKG_WECHAT -> cls in setOf(
            "com.tencent.mm.framework.app.UIPageFragmentActivity",
            "com.tencent.mm.plugin.lite.ui.WxaLiteAppTransparentLiteUI",
            "com.tencent.mm.plugin.lite.ui.WxaLiteAppLiteUI",
            "com.tencent.mm.plugin.offline.ui.WalletOfflineCoinPurseUI",
            "com.tencent.mm.plugin.wallet_core.ui.WalletOrderInfoNewUI",
            "com.tencent.mm.plugin.wallet_core.ui.WalletPaidOrderUI",
            "com.tencent.mm.plugin.wallet.pay.ui.WalletPayUI",
        )
        ParsedRecord.PKG_ALIPAY -> cls in setOf(
            "com.alipay.android.msp.ui.views.MspContainerActivity",
            "com.alipay.android.msp.ui.views.MspUniRenderActivity",
            "com.alipay.android.msp.ui.views.MspWebActivity",
            "com.alipay.android.app.flybird.ui.window.FlyBirdWindowActivity",
            "com.alipay.mobile.nebulax.xriver.activity.XRiverActivity",
            "com.alipay.mobile.nebulacore.ui.H5Activity",
            "com.alipay.mobile.nebulax.integration.mpaas.activity.NebulaActivity",
        )
        else -> false
    }

    fun billDetail(pkg: String?, cls: String?): Boolean =
        sharedBillContainer(pkg, cls) ||
            wechatBillDetail(pkg, cls) ||
            (pkg == ParsedRecord.PKG_ALIPAY && ALIPAY_BILL_DETAIL.matches(scene(cls)))

    fun allowedScene(pkg: String?, cls: String?): Boolean {
        if (excluded(cls)) return false
        val name = scene(cls)
        if (pkg == ParsedRecord.PKG_WECHAT) {
            return packetDetail(cls) || WECHAT_ALLOWED.matches(name) || name == "uipagefragmentactivity"
        }
        return pkg == ParsedRecord.PKG_ALIPAY && ALIPAY_ALLOWED.matches(name)
    }

    fun mayAutoCommit(r: ParsedRecord): Boolean =
        // Never post OCR, transfers, historical details or unbound accounts silently.
        r.channel == ParsedRecord.CH_ACCESSIBILITY &&
            (r.type == ParsedRecord.TYPE_EXPENSE || (r.isPacket() && r.type == ParsedRecord.TYPE_INCOME)) &&
            r.accountId.isNotEmpty() &&
            !r.possibleDuplicate &&
            r.tradeNo.isNotEmpty() &&
            r.merchant.isNotEmpty() &&
            r.currency == "CNY" &&
            kotlin.math.abs(r.capturedAtMs - r.timestampMs) <= 120_000L &&
            r.verifiedPayment

    fun allowScreenshot(pkg: String?, cls: String?): Boolean =
        allowedScene(pkg, cls) && scene(cls) != "uipagefragmentactivity"
}
