package dev.sierror.ledger.autobk

/** Keep only the current wallet step and lifecycle cursor. Never retain usage events or package names. */
class WechatBillRoute(private val allowReturn: Boolean = false) {
    private var awaySince = 0L
    private var restored = 0L
    private var pausedAt = 0L
    private var step = 0
    private var entered = 0L
    private var lastResume = 0L
    private var resumed = false
    private var currentWeb = false
    private var inWechat = false
    private var cursor = 0L
    private var occurrence = 0

    fun cursor(): Long = cursor

    fun advance(time: Long, index: Int): Boolean {
        if (time < cursor || (time == cursor && index <= occurrence)) return false
        cursor = time
        occurrence = index
        return true
    }

    fun resume(wechat: Boolean, cls: String?, time: Long) {
        if (time < lastResume) { reset(); return }
        if (!wechat) { suspend(time); return }
        val returning = suspended(time) && cls == WEB
        if (awaySince != 0L && !returning) reset()
        when {
            cls == SERVICES -> { step = 1; entered = time }
            returning -> restored = time
            step >= 1 && walletNode(cls) -> {
                step = 2
                if (entered == 0L) entered = time
            }
            step >= 2 && cls == WEB && time > lastResume &&
                (!resumed || (currentWeb && time - lastResume >= 250L)) -> step++
            else -> reset()
        }
        awaySince = 0L
        pausedAt = 0L
        inWechat = true
        currentWeb = cls == WEB
        lastResume = time
        resumed = true
    }

    fun pause(time: Long = lastResume) {
        resumed = false
        if (time >= lastResume) pausedAt = time
    }

    fun paused(): Boolean = !resumed

    fun markOnList() {
        if (step >= 4 && currentWeb) step = 3
    }

    fun resumeFromUnlock(time: Long): Boolean {
        if (!suspended(time) || !currentWeb || time < lastResume) return false
        awaySince = 0L
        pausedAt = 0L
        restored = time
        inWechat = true
        resumed = true
        lastResume = time
        return true
    }

    fun reset() {
        step = 0
        resumed = false
        currentWeb = false
        inWechat = false
        entered = 0L
        lastResume = 0L
        awaySince = 0L
        restored = 0L
        pausedAt = 0L
    }

    fun suspend(time: Long) {
        if (!allowReturn || step < 3 || time < lastResume) { reset(); return }
        if (awaySince == 0L) awaySince = time
        resumed = false
        inWechat = false
    }

    fun suspended(now: Long): Boolean = awaySince > 0L && now >= awaySince && now - awaySince < RETURN_MS
    fun restoredVisit(time: Long): Boolean = time > 0L && time == restored
    fun reachedList(): Boolean = step >= 3

    fun returnCheckDelay(now: Long): Long {
        if (!suspended(now)) return 0L
        val age = now - awaySince
        return minOf(RETURN_MS - age, if (age < 10_000L) 320L else if (age < 60_000L) 1200L else 3000L)
    }

    fun idleDelay(now: Long): Long {
        if (step < 3) return 350L
        val idle = now - lastResume
        return if (idle < 15_000L) 220L else if (idle < 60_000L) 500L else 900L
    }

    fun inWechat(now: Long): Boolean = inWechat && now >= lastResume
    fun inWallet(now: Long, continuous: Boolean): Boolean =
        step != 0 && awaySince == 0L && now >= lastResume && (continuous || now - entered <= LIMIT_MS)

    fun webVisit(now: Long): Long = if (inWechat(now) && resumed && currentWeb) lastResume else 0L

    fun webVisitForTile(now: Long): Long {
        val active = webVisit(now)
        if (active != 0L) return active
        if (inWechat(now) && currentWeb && !resumed && pausedAt >= lastResume &&
            now >= pausedAt && now - pausedAt <= TILE_PAUSE_GRACE_MS) {
            return lastResume
        }
        return 0L
    }

    fun candidate(now: Long, continuous: Boolean): Long =
        if (inWallet(now, continuous) && step >= 4) webVisit(now) else 0L

    companion object {
        const val SERVICES = "com.tencent.mm.plugin.mall.ui.MallIndexUIv2"
        const val WALLET = "com.tencent.mm.framework.app.UIPageFragmentActivity"
        const val BALANCE = "com.tencent.mm.plugin.wallet.balance.ui.WalletBalanceManagerUI"
        const val LQT = "com.tencent.mm.plugin.wallet.balance.ui.lqt.WalletLqtDetailUI"
        const val WEB = "com.tencent.mm.plugin.webview.ui.tools.MMWebViewUI"
        const val LIMIT_MS = 60_000L
        const val BOOTSTRAP_LOOKBACK_MS = 5L * 60_000L
        const val RETURN_MS = 10L * 60_000L
        const val TILE_PAUSE_GRACE_MS = 5_000L
        const val TARGET_INVALID = -2
        const val TARGET_DISPLAY = -1

        fun walletNode(cls: String?): Boolean = cls == WALLET || cls == BALANCE || cls == LQT
        fun entry(cls: String?): Boolean = cls == SERVICES || walletNode(cls)

        fun shotTarget(captures: Int, restored: Boolean, blankStart: Boolean): Long = when (captures) {
            0 -> if (restored) 120L else 280L
            1 -> if (blankStart) 1020L else 680L
            2 -> if (blankStart) 1420L else 1080L
            3 -> if (blankStart) 1820L else 1480L
            else -> 2900L
        }

        fun selectCaptureTarget(
            appWindows: Int,
            appWindowId: Int,
            hasDisallowedWindow: Boolean,
            activeFullWeChat: Boolean,
            serviceBlocked: Boolean,
        ): Int {
            if (hasDisallowedWindow) return TARGET_INVALID
            if (appWindows == 0) return TARGET_DISPLAY
            if (appWindows == 1 && appWindowId >= 0 && activeFullWeChat && !serviceBlocked) return appWindowId
            return TARGET_INVALID
        }

        fun isIgnorableEdgeOverlay(
            focused: Boolean,
            active: Boolean,
            overlayW: Int,
            overlayH: Int,
            displayW: Int,
            displayH: Int,
        ): Boolean {
            if (focused || active || overlayW <= 0 || overlayH <= 0 || displayW <= 0 || displayH <= 0) return false
            val overlayArea = overlayW.toLong() * overlayH
            val displayArea = displayW.toLong() * displayH
            return overlayArea * 25L <= displayArea
        }
    }
}
