package dev.sierror.ledger.autobk

import android.accessibilityservice.AccessibilityService
import android.app.KeyguardManager
import android.app.usage.UsageEvents
import android.app.usage.UsageStatsManager
import android.graphics.Bitmap
import android.graphics.Rect
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.os.PowerManager
import android.os.SystemClock
import android.view.Display
import android.view.accessibility.AccessibilityNodeInfo
import android.view.accessibility.AccessibilityWindowInfo
import android.widget.Toast
import java.util.concurrent.Executor

/** Opt-in compatibility path for a wallet that disappears from the accessibility window list. */
internal class WechatBillWatch(
    private val service: AccessibilityService,
    private val worker: Executor,
) {
    private val handler = Handler(Looper.getMainLooper())
    private val tick = Runnable { poll() }
    private val payTick = Runnable { pollPaySuccess() }
    private val cfg = AutobkConfig(service)

    private var route: WechatBillRoute? = null
    private var labels: WalletLabels? = null
    private var blankStart = false
    private var bootstrapUntil = 0L
    private var epoch = 0L
    private var visit = 0L
    private var start = 0L
    private var nextShot = 0L
    private var pausedSince = 0L
    private var captures = 0
    private var throttles = 0
    private var misses = 0
    private var automatic = false
    private var continuous = false
    private var waiting = false
    private var manual = false
    private var busy = false
    private var done = false
    private var lastRead = 0L
    private var lastReceipt: String? = null
    private var lastPixels: String? = null
    private var reconnectOnUnlock = false
    private var suspendedByScreenOff = false
    private var receiptHintSeen = false
    private var conservativeSpacing = Build.VERSION.SDK_INT == 30
    private var windowShotFallback = false
    private var targetWindowId = WechatBillRoute.TARGET_INVALID
    private var payWatchActive = false
    private var payWatchUntil = 0L
    private var payWatchShots = 0
    private var payWatchCls = ""

    fun stop() {
        if (automatic) log("WX_WALLET_END")
        epoch++
        handler.removeCallbacks(tick)
        stopPayWatch()
        route = null
        labels = null
        automatic = false
        continuous = false
        waiting = false
        manual = false
        busy = false
        lastReceipt = null
        lastPixels = null
        reconnectOnUnlock = false
        suspendedByScreenOff = false
        receiptHintSeen = false
        windowShotFallback = false
        targetWindowId = WechatBillRoute.TARGET_INVALID
        bootstrapUntil = 0L
        lastRead = 0L
        pausedSince = 0L
        visit = 0L
    }

    private fun enabled(): Boolean =
        Build.VERSION.SDK_INT >= 30 &&
            cfg.walletCompat && cfg.isEnabled && cfg.isWeChatAllowed &&
            cfg.isOcrCaptureEnabled && cfg.usageAllowed()

    fun onScene(cls: String) {
        if (!CapturePolicy.payResultContainer(ParsedRecord.PKG_WECHAT, cls)) stopPayWatch()
        if (manual) return
        if (automatic) {
            if (waiting || WechatBillRoute.entry(cls) || cls == WechatBillRoute.WEB) schedule(0L)
            return
        }
        if (WechatBillRoute.entry(cls)) startWatch(reconnect = false, fromWalletNode = WechatBillRoute.walletNode(cls))
    }

    fun onPaySuccessCandidate(cls: String) {
        if (!enabled() || !awake() || !cfg.trusted(ParsedRecord.PKG_WECHAT) ||
            !CapturePolicy.payResultContainer(ParsedRecord.PKG_WECHAT, cls)) return
        payWatchActive = true
        payWatchCls = cls
        payWatchShots = 0
        payWatchUntil = SystemClock.uptimeMillis() + 12_000L
        handler.removeCallbacks(payTick)
        handler.postDelayed(payTick, 360L)
    }

    private fun stopPayWatch() {
        payWatchActive = false
        payWatchUntil = 0L
        payWatchShots = 0
        payWatchCls = ""
        handler.removeCallbacks(payTick)
    }

    private fun isWeChatPayForegroundInUsage(): Boolean {
        return try {
            val mgr = service.getSystemService(UsageStatsManager::class.java) ?: return false
            val now = System.currentTimeMillis()
            val events = mgr.queryEvents(now - 60_000L, now + 1) ?: return false
            val e = UsageEvents.Event()
            var lastPkg = ""
            var lastCls = ""
            while (events.getNextEvent(e)) {
                if (e.eventType == UsageEvents.Event.ACTIVITY_RESUMED) {
                    lastPkg = e.packageName ?: ""
                    lastCls = e.className ?: ""
                }
            }
            lastPkg == ParsedRecord.PKG_WECHAT && CapturePolicy.payResultContainer(ParsedRecord.PKG_WECHAT, lastCls)
        } catch (_: RuntimeException) {
            false
        }
    }

    private fun pollPaySuccess() {
        if (Build.VERSION.SDK_INT < 30) { stopPayWatch(); return }
        if (!payWatchActive || !enabled() || !awake() || ConfirmOverlayManager.isShowing() ||
            SystemClock.uptimeMillis() > payWatchUntil || payWatchShots >= 3) {
            stopPayWatch()
            return
        }
        if (AutobkOcrEngine.isBusy()) {
            handler.postDelayed(payTick, 260L)
            return
        }
        val target = resolveSafeCaptureTarget()
        if (target == WechatBillRoute.TARGET_INVALID || !isWeChatPayForegroundInUsage()) {
            stopPayWatch()
            return
        }
        val cls = payWatchCls
        val shotTime = System.currentTimeMillis()
        payWatchShots++
        val cb = object : AccessibilityService.TakeScreenshotCallback {
            override fun onFailure(code: Int) {
                handler.post {
                    if (!payWatchActive) return@post
                    if (Build.VERSION.SDK_INT >= 34 && code == AccessibilityService.ERROR_TAKE_SCREENSHOT_SECURE_WINDOW) {
                        stopPayWatch()
                    } else if (payWatchShots < 3) {
                        handler.postDelayed(payTick, 950L)
                    } else {
                        stopPayWatch()
                    }
                }
            }

            override fun onSuccess(result: AccessibilityService.ScreenshotResult) {
                val img = AutobkAccessibilityService.copyFrame(result)
                handler.post {
                    if (!payWatchActive || img == null) {
                        img?.recycle()
                        return@post
                    }
                    AutobkOcrEngine.recognizePaySuccess(service, img, true) { lines, _, error ->
                        if (!payWatchActive) return@recognizePaySuccess
                        if (error == null && lines.isNotEmpty()) {
                            val compact = BillTrigger.compact(lines)
                            if (!AutobkAccessibilityService.sensitive(lines) &&
                                !PaySuccessGate.isCheckoutOrSensitive(compact) &&
                                !PaySuccessGate.isNonPayPage(compact)) {
                                val r = RuleEngine(cfg.getMerchantMemory(ParsedRecord.PKG_WECHAT)).parse(
                                    CaptureEvent(ParsedRecord.PKG_WECHAT, cls, lines, ParsedRecord.CH_OCR, shotTime),
                                    cfg.getWhitelistPackages(),
                                )
                                if (r != null && PaySuccessGate.matchesPaySuccess(r, lines)) {
                                    stopPayWatch()
                                    log("PAY_SUCCESS_OCR")
                                    ConfirmOverlayManager.dispatchCandidate(service, r, cfg, AutobkStore(service))
                                    return@recognizePaySuccess
                                }
                            }
                        }
                        if (payWatchShots < 3 && SystemClock.uptimeMillis() <= payWatchUntil) {
                            handler.postDelayed(payTick, 850L)
                        } else {
                            stopPayWatch()
                        }
                    }
                }
            }
        }
        try {
            if (Build.VERSION.SDK_INT >= 34 && target >= 0) {
                service.takeScreenshotOfWindow(target, worker, cb)
            } else {
                service.takeScreenshot(Display.DEFAULT_DISPLAY, worker, cb)
            }
        } catch (_: RuntimeException) {
            stopPayWatch()
        }
    }

    fun reconnect() {
        if (!cfg.walletSession || automatic || manual) return
        reconnectOnUnlock = !awake()
        if (!reconnectOnUnlock) startWatch(reconnect = true, fromWalletNode = false)
    }

    private fun startWatch(reconnect: Boolean, fromWalletNode: Boolean) {
        if (!enabled() || !awake() || !cfg.trusted(ParsedRecord.PKG_WECHAT)) return
        continuous = cfg.walletSession
        route = WechatBillRoute(continuous)
        if (reconnect) {
            if (!readEvents(WechatBillRoute.RETURN_MS) || route?.reachedList() != true) {
                stop()
                return
            }
        } else if (fromWalletNode) {
            readEvents(WechatBillRoute.BOOTSTRAP_LOOKBACK_MS)
        }
        automatic = true
        bootstrapUntil = if (reconnect) 0L else SystemClock.uptimeMillis() + 1000L
        log("WX_WALLET_WATCH")
        schedule(0L)
    }

    fun screenOff() {
        if (!automatic || !continuous || route?.reachedList() != true) { stop(); return }
        suspendedByScreenOff = true
        route?.suspend(System.currentTimeMillis())
        pauseVisit()
        handler.removeCallbacks(tick)
    }

    fun unlocked() {
        if (!awake()) return
        if (reconnectOnUnlock) reconnect()
        else if (automatic && waiting) {
            val r = route
            if (suspendedByScreenOff && r != null && refresh() && r.suspended(System.currentTimeMillis()) &&
                resolveSafeCaptureTarget() != WechatBillRoute.TARGET_INVALID) {
                r.resumeFromUnlock(System.currentTimeMillis())
            }
            suspendedByScreenOff = false
            schedule(0L)
        }
    }

    private fun pauseVisit() {
        if (!waiting) log("WX_WALLET_PAUSE")
        waiting = true
        labels = null
        manual = false
        pausedSince = 0L
        if (visit != 0L) begin(0L, 0L)
    }

    fun requestManual(): Boolean {
        if (!enabled() || !awake() || !cfg.trusted(ParsedRecord.PKG_WECHAT) || busy || manual) return false
        if (route == null) {
            route = WechatBillRoute()
            if (!readEvents(WechatBillRoute.LIMIT_MS) ||
                (route!!.cursor() == 0L && !readEvents(86_400_000L))) {
                stop()
                return false
            }
        }
        val current = if (refresh()) route!!.webVisitForTile(System.currentTimeMillis()) else 0L
        if (current == 0L) {
            if (!automatic) stop()
            return false
        }
        manual = true
        begin(current, SystemClock.uptimeMillis())
        log("BILL_MANUAL")
        schedule(320L)
        return true
    }

    private fun refresh(): Boolean = readEvents(WechatBillRoute.LIMIT_MS)

    private fun readEvents(initialSpan: Long): Boolean {
        val r = route ?: return false
        val now = System.currentTimeMillis()
        if (lastRead > now) return false
        val from = if (r.cursor() == 0L) now - initialSpan else maxOf(r.cursor(), lastRead - 2000L)
        if (from > now) return false
        return try {
            val mgr = service.getSystemService(UsageStatsManager::class.java) ?: return false
            val events = mgr.queryEvents(from, now + 1) ?: return false
            val e = UsageEvents.Event()
            var stamp = -1L
            var index = 0
            while (events.getNextEvent(e)) {
                if (stamp != e.timeStamp) { stamp = e.timeStamp; index = 0 }
                val type = e.eventType
                if (type != UsageEvents.Event.ACTIVITY_RESUMED && type != UsageEvents.Event.ACTIVITY_PAUSED &&
                    type != UsageEvents.Event.SCREEN_NON_INTERACTIVE && type != UsageEvents.Event.KEYGUARD_SHOWN) continue
                if (!r.advance(stamp, ++index)) continue
                when (type) {
                    UsageEvents.Event.ACTIVITY_RESUMED -> {
                        val wx = e.packageName == ParsedRecord.PKG_WECHAT
                        r.resume(wx, if (wx) e.className else null, stamp)
                    }
                    UsageEvents.Event.ACTIVITY_PAUSED -> r.pause(stamp)
                    else -> r.suspend(stamp)
                }
            }
            lastRead = now
            true
        } catch (_: RuntimeException) {
            false
        }
    }

    private fun awake(): Boolean {
        val pm = service.getSystemService(PowerManager::class.java)
        val km = service.getSystemService(KeyguardManager::class.java)
        return pm != null && pm.isInteractive && km != null && !km.isKeyguardLocked
    }

    private fun schedule(delay: Long) {
        handler.removeCallbacks(tick)
        handler.postDelayed(tick, delay)
    }

    private fun begin(current: Long, since: Long) {
        epoch++
        visit = current
        start = since
        captures = 0
        throttles = 0
        misses = 0
        blankStart = false
        receiptHintSeen = false
        windowShotFallback = false
        if (current != 0L) {
            val restored = !manual && route?.restoredVisit(current) == true
            if (!restored) lastPixels = null
            if (restored || labels == null || labels?.previous != null) {
                labels = WalletLabels(lastPixels)
            }
        }
        busy = false
        done = false
    }

    private fun poll() {
        val r = route
        if (!enabled() || r == null) { stop(); return }
        if (!awake()) { screenOff(); return }
        if (!refresh()) { stop(); return }
        val now = System.currentTimeMillis()
        val up = SystemClock.uptimeMillis()
        if (manual && (done || visit != r.webVisitForTile(now))) {
            manual = false
            if (!automatic) { stop(); return }
        }
        if (!manual) {
            if (r.paused() && r.inWallet(now, continuous)) {
                if (pausedSince == 0L) pausedSince = up
                if (up - pausedSince > 2000L) r.suspend(now)
            } else pausedSince = 0L
            if (r.suspended(now)) {
                pauseVisit()
                schedule(r.returnCheckDelay(now))
                return
            }
            if (!r.inWallet(now, continuous)) {
                if (up < bootstrapUntil) schedule(100L) else stop()
                return
            }
            if (waiting) {
                log("WX_WALLET_RESUME")
                waiting = false
            }
            bootstrapUntil = 0L
            val current = r.candidate(now, continuous)
            if (visit != current) begin(current, if (current == 0L) 0L else up - (now - current))
        }
        if (visit == 0L || done || busy) {
            schedule(if (manual && done) 0L else if (busy) 220L else r.idleDelay(now))
            return
        }
        val age = up - start
        val target = maxOf(nextShot - start, WechatBillRoute.shotTarget(captures, r.restoredVisit(visit), blankStart))
        if (age > 5500L) {
            if (captures == 0) log("WX_WALLET_WINDOW_SKIP")
            finish(false)
        } else if (age >= target && up >= nextShot && !AutobkOcrEngine.isBusy() && safe()) {
            busy = true
            capture(epoch, SystemClock.uptimeMillis())
        }
        schedule(if (age >= target) 120L else target - age)
    }

    private fun safe(): Boolean {
        val r = route ?: return false
        if (!enabled() || !awake() || ConfirmOverlayManager.isShowing() || !cfg.trusted(ParsedRecord.PKG_WECHAT)) return false
        val target = resolveSafeCaptureTarget()
        if (target == WechatBillRoute.TARGET_INVALID || !refresh()) return false
        val now = System.currentTimeMillis()
        val ok = visit > 0L && visit == (if (manual) r.webVisitForTile(now) else r.candidate(now, continuous))
        if (ok) targetWindowId = target
        return ok
    }

    private fun resolveSafeCaptureTarget(): Int {
        val windows = service.windows
        if (windows.isNullOrEmpty()) return WechatBillRoute.TARGET_INVALID
        val displayBounds = AutobkAccessibilityService.physicalDisplayBounds(service)
        val bounds = Rect()
        var disallowed = false
        var appWindows = 0
        var appWindowId = WechatBillRoute.TARGET_INVALID
        var activeFullWeChat = false
        for (w in windows) {
            if (w == null) { disallowed = true; continue }
            try {
                if (Build.VERSION.SDK_INT >= 30 && w.displayId != Display.DEFAULT_DISPLAY) {
                    disallowed = true
                    continue
                }
                when (w.type) {
                    AccessibilityWindowInfo.TYPE_SYSTEM -> {
                        if (w.isFocused || w.isActive) disallowed = true
                    }
                    AccessibilityWindowInfo.TYPE_ACCESSIBILITY_OVERLAY -> {
                        w.getBoundsInScreen(bounds)
                        if (!WechatBillRoute.isIgnorableEdgeOverlay(
                                w.isFocused, w.isActive, bounds.width(), bounds.height(),
                                displayBounds.width(), displayBounds.height()
                            )) disallowed = true
                    }
                    AccessibilityWindowInfo.TYPE_APPLICATION -> {
                        appWindows++
                        if (appWindows > 1) { disallowed = true; continue }
                        val pip = Build.VERSION.SDK_INT >= 33 && w.isInPictureInPictureMode
                        w.getBoundsInScreen(bounds)
                        val full = bounds.width() >= displayBounds.width() * 0.95f &&
                            bounds.height() >= displayBounds.height() * 0.85f
                        var wechatOwner = true
                        var root: AccessibilityNodeInfo? = null
                        try {
                            root = w.root
                            if (root != null) {
                                val pkg = root.packageName
                                wechatOwner = pkg != null && ParsedRecord.PKG_WECHAT.contentEquals(pkg)
                            }
                        } catch (_: RuntimeException) {
                            wechatOwner = false
                        } finally {
                            root?.recycle()
                        }
                        appWindowId = w.id
                        activeFullWeChat = w.isActive && !pip && full && wechatOwner
                    }
                    else -> disallowed = true
                }
            } finally {
                w.recycle()
            }
        }
        val serviceBlocked = appWindowId >= 0 &&
            service is AutobkAccessibilityService &&
            service.isWalletWindowBlocked(appWindowId)
        return WechatBillRoute.selectCaptureTarget(appWindows, appWindowId, disallowed, activeFullWeChat, serviceBlocked)
    }

    private fun finish(hit: Boolean) {
        done = true
        if (!hit && manual) Toast.makeText(service, "未识别到单笔账单，请尝试截图补记", Toast.LENGTH_SHORT).show()
    }

    private fun discardFrame() {
        busy = false
        log("WX_WALLET_DISCARD")
        if (!manual && route?.restoredVisit(visit) == true && captures < 5) schedule(0L)
        else finish(false)
    }

    private fun capture(token: Long, shot: Long) {
        if (Build.VERSION.SDK_INT < 30) { busy = false; finish(false); return }
        nextShot = shot + if (conservativeSpacing) 1050L else 380L
        val useWindowShot = Build.VERSION.SDK_INT >= 34 && targetWindowId >= 0 && !windowShotFallback
        val callback = object : AccessibilityService.TakeScreenshotCallback {
            override fun onFailure(code: Int) {
                handler.post {
                    if (token != epoch) return@post
                    busy = false
                    val secure = Build.VERSION.SDK_INT >= 34 && code == AccessibilityService.ERROR_TAKE_SCREENSHOT_SECURE_WINDOW
                    if (secure) {
                        log("WX_WALLET_BLOCKED")
                        finish(false)
                    } else if (code == AccessibilityService.ERROR_TAKE_SCREENSHOT_INTERVAL_TIME_SHORT && ++throttles <= 3) {
                        conservativeSpacing = true
                        nextShot = shot + 1050L
                    } else if (useWindowShot && ++throttles <= 2 &&
                        (code == AccessibilityService.ERROR_TAKE_SCREENSHOT_INVALID_WINDOW ||
                            code == AccessibilityService.ERROR_TAKE_SCREENSHOT_INTERNAL_ERROR)) {
                        windowShotFallback = true
                        nextShot = shot + 220L
                    } else {
                        log("WX_WALLET_BLOCKED")
                        finish(false)
                    }
                }
            }

            override fun onSuccess(result: AccessibilityService.ScreenshotResult) {
                val image = AutobkAccessibilityService.copyFrame(result)
                handler.post {
                    if (token != epoch) { image?.recycle(); return@post }
                    throttles = 0
                    captures++
                    if (image == null) {
                        busy = false
                        log("WX_WALLET_BLOCKED")
                        finish(false)
                        return@post
                    }
                    if (!safe()) {
                        image.recycle()
                        discardFrame()
                        return@post
                    }
                    val allowFallback = manual || (route?.restoredVisit(visit) != true && misses >= 2 && receiptHintSeen)
                    val fast = !allowFallback
                    val readStart = SystemClock.uptimeMillis()
                    AutobkOcrEngine.recognizeWallet(service, image, allowFallback, labels) { lines, duration, error ->
                        if (token != epoch) return@recognizeWallet
                        busy = false
                        if (!safe()) { discardFrame(); return@recognizeWallet }
                        if (cfg.isDebugLogEnabled) AutobkStore(service).logBillSample(shot - start, readStart - shot, duration)
                        handle(lines, error, shot, fast)
                    }
                }
            }
        }
        val captureTarget = targetWindowId
        try {
            if (useWindowShot) service.takeScreenshotOfWindow(captureTarget, worker, callback)
            else service.takeScreenshot(Display.DEFAULT_DISPLAY, worker, callback)
            log(if (captures == 0) "WX_WALLET_SHOT" else "WX_WALLET_RETRY")
        } catch (_: RuntimeException) {
            callback.onFailure(AccessibilityService.ERROR_TAKE_SCREENSHOT_INTERNAL_ERROR)
        }
    }

    private fun handle(lines: List<String>, error: String?, shot: Long, fast: Boolean) {
        val r = route
        if (error == AutobkOcrEngine.WALLET_UNCHANGED) { log("WX_WALLET_UNCHANGED"); finish(true); return }
        if (error == AutobkOcrEngine.WALLET_LIST && captures == 1 && !manual && shot - start < 700L) { schedule(0L); return }
        if (error == AutobkOcrEngine.WALLET_LIST) {
            if (!manual) r?.markOnList()
            log("WX_WALLET_SKIP")
            finish(false)
            return
        }
        if (AutobkAccessibilityService.sensitive(lines) || BillTrigger.blocked(BillTrigger.compact(lines))) {
            log("WX_WALLET_SKIP")
            finish(false)
            return
        }
        if (error != null) {
            when (error) {
                AutobkOcrEngine.WALLET_LOADING -> log("WX_WALLET_LOADING")
                AutobkOcrEngine.WALLET_HINT -> { receiptHintSeen = true; log("WX_WALLET_READY") }
                AutobkOcrEngine.WALLET_NOT_READY -> log("WX_WALLET_READY")
                AutobkOcrEngine.BUSY_ERROR -> {}
                else -> log("DETAIL_OCR_ERROR")
            }
        } else {
            receiptHintSeen = true
            val parsed = RuleEngine(cfg.getMerchantMemory(ParsedRecord.PKG_WECHAT)).parse(
                CaptureEvent(
                    ParsedRecord.PKG_WECHAT,
                    WechatBillRoute.WEB,
                    lines,
                    ParsedRecord.CH_OCR,
                    if (manual) System.currentTimeMillis() else visit,
                ),
                cfg.getWhitelistPackages(),
            )
            if (parsed != null) {
                finish(true)
                val key = BillTrigger.visitKey(parsed)
                lastPixels = if (!manual && fast && continuous && parsed.tradeNo.isNotEmpty()) labels?.current else null
                if (!manual && r?.restoredVisit(visit) == true && key == lastReceipt) {
                    log("DEDUP")
                    return
                }
                lastReceipt = if (parsed.tradeNo.isNotEmpty() || parsed.timestampMs != parsed.capturedAtMs) key else null
                val store = AutobkStore(service)
                store.logWalletHit(shot - start, SystemClock.uptimeMillis() - shot, fast && !manual)
                ConfirmOverlayManager.dispatchCandidate(service, parsed, cfg, store, start, true)
                return
            }
            val text = BillTrigger.compact(lines)
            log(
                when {
                    lines.isEmpty() -> "BILL_OCR_EMPTY"
                    !BillTrigger.evidence(ParsedRecord.PKG_WECHAT, text) -> "WX_WALLET_FIELDS"
                    !BillTrigger.settled(text) -> "WX_WALLET_STATUS"
                    else -> "WX_WALLET_MISS"
                }
            )
        }
        val loading = error == AutobkOcrEngine.WALLET_LOADING || error == AutobkOcrEngine.BUSY_ERROR
        if (captures == 1 && error == AutobkOcrEngine.WALLET_LOADING) blankStart = true
        val layoutNotReady = error == AutobkOcrEngine.WALLET_NOT_READY || error == AutobkOcrEngine.WALLET_HINT
        if (!loading && !(layoutNotReady && shot - start < 700L)) misses++
        if (misses >= 2 && error == AutobkOcrEngine.WALLET_NOT_READY && !receiptHintSeen) {
            log("WX_WALLET_SKIP"); finish(false); return
        }
        if (r?.restoredVisit(visit) == true && misses >= 2 && layoutNotReady) {
            log("WX_WALLET_SKIP"); finish(false); return
        }
        if ((!fast && !loading) || manual || captures >= 5) finish(false) else schedule(0L)
    }

    private fun log(tag: String) {
        if (cfg.isDebugLogEnabled) AutobkStore(service).log(tag)
    }
}
