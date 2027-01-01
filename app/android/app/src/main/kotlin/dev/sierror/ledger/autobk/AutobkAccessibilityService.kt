package dev.sierror.ledger.autobk

import android.accessibilityservice.AccessibilityService
import android.accessibilityservice.AccessibilityServiceInfo
import android.app.KeyguardManager
import android.app.Notification
import android.app.usage.UsageEvents
import android.app.usage.UsageStatsManager
import android.content.BroadcastReceiver
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.graphics.Bitmap
import android.graphics.Rect
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.os.PowerManager
import android.os.SystemClock
import android.view.Display
import android.view.WindowManager
import android.view.accessibility.AccessibilityEvent
import android.view.accessibility.AccessibilityNodeInfo
import android.view.accessibility.AccessibilityWindowInfo
import android.widget.Button
import android.widget.EditText
import android.widget.Toast
import dev.sierror.ledger.PaymentListener
import java.util.Locale
import java.util.concurrent.Executors

/** Screen work is bound to a single trusted app, window, class and settings generation. */
class AutobkAccessibilityService : AccessibilityService() {
    @Volatile private var serviceActive = false
    private val ocrExecutor = Executors.newSingleThreadExecutor()
    private val mainHandler = Handler(Looper.getMainLooper())
    private val draftHandler = Handler(Looper.getMainLooper())
    private val suspendHandler = Handler(Looper.getMainLooper())
    private val payGate = PaySuccessGate()
    private val bioChain = PaySuccessGate.BiometricChain()

    @Volatile private var generation = 0L
    private var windowId = -1
    private var foreground = ""
    private var windowPkg = ""
    private var scene = ""
    private var lastTrackedPkg = ""
    private var lastTrackedCls = ""
    private var suspendedPayWindowId = -1
    private var suspendedPayPkg = ""
    private var suspendedPayWindowPkg = ""
    private var suspendedPayScene = ""
    private var suspendedPayUntilUptime = 0L
    private var lastTryResumeUptime = 0L
    private var suspendedFromBiometricOrLoading = false
    private var postBiometricUntilUptime = 0L
    private var postBiometricDialogBound = false
    private var checkoutDraft: PaySuccessGate.CheckoutDraft? = null
    private var pendingDraftConfirm: PaySuccessGate.CheckoutDraft? = null
    private var pendingDraftFromBioChain = false
    private var loggedDraftStashed = false
    private var deferredPayRecord: ParsedRecord? = null
    private var deferredPayUntilUptime = 0L
    private var lastNodeParseMs = 0L
    private var attempts = 0
    private var scheduled = false
    private var lastHit = ""
    private var detailRechecks = false
    private var blockedRetries = 0
    private var reportedWindowMiss = false
    private var detailStartedMs = 0L
    private var packetEventUptime = 0L
    private var billEventUptime = 0L
    private var billReadUptime = 0L
    private var billShotUptime = 0L
    private var manualBill = false
    private var waitingForBill = false
    private var rejectedContainer = false
    private var reportedTitle = false
    private var nativeTitle = false
    private var alipayWebContent = false
    private var inputPresent = false
    private var lastPacketEntryUptime = 0L
    private var requestMs = 0L
    private var conservativeSpacing = false
    private val trailingRead = Runnable { readDetail(generation) }
    private var walletWatch: WechatBillWatch? = null
    private var screenReceiverRegistered = false
    private val screenReceiver = object : BroadcastReceiver() {
        override fun onReceive(context: Context, intent: Intent) {
            if (!serviceActive || walletWatch == null) return
            when (intent.action) {
                Intent.ACTION_SCREEN_OFF -> walletWatch?.screenOff()
                Intent.ACTION_SCREEN_ON, Intent.ACTION_USER_PRESENT -> walletWatch?.unlocked()
            }
        }
    }

    override fun onServiceConnected() {
        super.onServiceConnected()
        serviceActive = true
        instance = this
        applyWhitelistConfig()
        if (!screenReceiverRegistered) {
            val filter = IntentFilter(Intent.ACTION_SCREEN_OFF).apply {
                addAction(Intent.ACTION_SCREEN_ON)
                addAction(Intent.ACTION_USER_PRESENT)
            }
            if (Build.VERSION.SDK_INT >= 33) registerReceiver(screenReceiver, filter, RECEIVER_NOT_EXPORTED)
            else registerReceiver(screenReceiver, filter)
            screenReceiverRegistered = true
        }
        val config = AutobkConfig(this)
        if (config.walletSession && config.isEnabled) {
            walletWatch = WechatBillWatch(this, ocrExecutor).also { it.reconnect() }
        }
        Looper.myQueue().addIdleHandler {
            if (serviceActive && AutobkConfig(this).getWhitelistPackages().isNotEmpty()) {
                EditText(this)
                Button(this)
            }
            false
        }
        AutobkStore(this).log("SERVICE_CONNECTED")
    }

    override fun onUnbind(intent: Intent?): Boolean {
        walletWatch?.stop()
        serviceActive = false
        instance = null
        clearSuspendedPay()
        clearCheckoutState()
        resetWindow()
        ConfirmOverlayManager.dismissOverlay()
        AutobkStore(this).log("SERVICE_DISCONNECTED")
        return super.onUnbind(intent)
    }

    override fun onDestroy() {
        if (screenReceiverRegistered) runCatching { unregisterReceiver(screenReceiver) }
        walletWatch?.stop()
        serviceActive = false
        instance = null
        clearSuspendedPay()
        clearCheckoutState()
        resetWindow()
        ConfirmOverlayManager.dismissOverlay()
        ocrExecutor.shutdownNow()
        super.onDestroy()
    }

    override fun onInterrupt() {
        walletWatch?.stop()
        clearSuspendedPay()
        clearCheckoutState()
        resetWindow()
    }

    private fun isDetail(): Boolean =
        CapturePolicy.packetDetail(scene) || CapturePolicy.billDetail(foreground, scene) || payContainer()

    private fun sharedBill(): Boolean = CapturePolicy.sharedBillContainer(foreground, scene)
    private fun payContainer(): Boolean = CapturePolicy.payResultContainer(foreground, scene)
    private fun allowPayScreenshot(): Boolean = payContainer() && payGate.readyForGuardedOcr(SystemClock.uptimeMillis())

    internal fun isWalletWindowBlocked(winId: Int): Boolean {
        if (winId < 0 || winId != windowId || foreground != ParsedRecord.PKG_WECHAT) return false
        return inputPresent || rejectedContainer || lastHit.isNotEmpty()
    }

    private fun resetWindow() {
        resetVisit()
        foreground = ""
        windowPkg = ""
        scene = ""
        windowId = -1
        postBiometricDialogBound = false
    }

    private fun resetVisit() {
        generation++
        mainHandler.removeCallbacksAndMessages(null)
        scheduled = false
        detailRechecks = false
        reportedWindowMiss = false
        detailStartedMs = 0L
        packetEventUptime = 0L
        billEventUptime = 0L
        billReadUptime = 0L
        rejectedContainer = false
        waitingForBill = false
        manualBill = false
        nativeTitle = false
        reportedTitle = false
        conservativeSpacing = false
        blockedRetries = 0
        attempts = 0
        lastNodeParseMs = 0L
        lastHit = ""
    }

    private fun pauseSensitiveWindow(blockOcr: Boolean) {
        manualBill = false
        generation++
        mainHandler.removeCallbacksAndMessages(null)
        scheduled = false
        detailRechecks = false
        attempts = if (blockOcr) 2 else 0
    }

    private fun pausePaySensitive(nowUptime: Long) {
        payGate.markSensitive(nowUptime)
        manualBill = false
        generation++
        mainHandler.removeCallbacksAndMessages(null)
        scheduled = false
        detailRechecks = false
        attempts = 0
        val ticket = generation
        for (delay in PAY_RECOVERY_RECHECK_MS) {
            mainHandler.postDelayed({ readDetail(ticket) }, delay)
        }
    }

    private fun updatePayProvenance(pkg: String, cls: String, cfg: AutobkConfig) {
        val now = SystemClock.uptimeMillis()
        if (pkg == ParsedRecord.PKG_WECHAT) {
            if (cls == WechatBillRoute.SERVICES || cls == WechatBillRoute.BALANCE || cls == WechatBillRoute.LQT) {
                payGate.reset()
                return
            }
            if (PaySuccessGate.isWeChatPayProvenance(false, pkg, cls)) {
                val wasArmed = payGate.isArmed(now)
                payGate.arm(now)
                if (!wasArmed && cfg.isDebugLogEnabled) trace("PAY_ARMED")
                return
            }
        }
        if (CapturePolicy.payResultContainer(pkg, cls)) armPayGateIfProvenance(pkg, cls, cfg)
    }

    private fun armPayGateIfProvenance(pkg: String, cls: String, cfg: AutobkConfig) {
        val now = SystemClock.uptimeMillis()
        val arm = when (pkg) {
            ParsedRecord.PKG_ALIPAY -> cls in setOf(
                "com.alipay.android.msp.ui.views.MspContainerActivity",
                "com.alipay.android.msp.ui.views.MspUniRenderActivity",
                "com.alipay.android.msp.ui.views.MspWebActivity",
                "com.alipay.android.app.flybird.ui.window.FlyBirdWindowActivity",
            )
            ParsedRecord.PKG_WECHAT -> when (cls) {
                "com.tencent.mm.plugin.offline.ui.WalletOfflineCoinPurseUI",
                "com.tencent.mm.plugin.wallet_core.ui.WalletOrderInfoNewUI",
                "com.tencent.mm.plugin.wallet_core.ui.WalletPaidOrderUI",
                "com.tencent.mm.plugin.wallet.pay.ui.WalletPayUI" -> true
                "com.tencent.mm.framework.app.UIPageFragmentActivity",
                "com.tencent.mm.plugin.lite.ui.WxaLiteAppTransparentLiteUI",
                "com.tencent.mm.plugin.lite.ui.WxaLiteAppLiteUI" -> {
                    val fromExternal = lastTrackedPkg.isNotEmpty() && lastTrackedPkg != ParsedRecord.PKG_WECHAT
                    PaySuccessGate.isWeChatPayProvenance(fromExternal, lastTrackedPkg, lastTrackedCls) ||
                        (lastTrackedCls.isEmpty() && lastTrackedPkg.isEmpty()) ||
                        hasRecentWeChatPayProvenanceInUsage(cfg)
                }
                else -> false
            }
            else -> false
        }
        if (arm) {
            val wasArmed = payGate.isArmed(now)
            payGate.arm(now)
            if (!wasArmed && cfg.isDebugLogEnabled) trace("PAY_ARMED")
        }
    }

    private fun hasRecentWeChatPayProvenanceInUsage(cfg: AutobkConfig): Boolean {
        if (!cfg.usageAllowed()) return false
        return try {
            val mgr = getSystemService(UsageStatsManager::class.java) ?: return false
            val now = System.currentTimeMillis()
            val events = mgr.queryEvents(now - 20_000L, now + 1) ?: return false
            val e = UsageEvents.Event()
            var sawProvenance = false
            while (events.getNextEvent(e)) {
                if (e.eventType != UsageEvents.Event.ACTIVITY_RESUMED) continue
                val p = e.packageName
                val c = e.className
                if (p == ParsedRecord.PKG_WECHAT) {
                    if (c == WechatBillRoute.SERVICES || c == WechatBillRoute.BALANCE || c == WechatBillRoute.LQT) {
                        sawProvenance = false
                    } else if (PaySuccessGate.isWeChatPayProvenance(false, p, c)) {
                        sawProvenance = true
                    }
                }
            }
            sawProvenance
        } catch (_: RuntimeException) {
            false
        }
    }

    private fun maybeFlushDeferredPayOverlay() {
        val pending = deferredPayRecord ?: return
        val now = SystemClock.uptimeMillis()
        if (now > deferredPayUntilUptime) {
            deferredPayRecord = null
            deferredPayUntilUptime = 0L
            return
        }
        if (ConfirmOverlayManager.isShowing() || locked()) return
        deferredPayRecord = null
        deferredPayUntilUptime = 0L
        mainHandler.postDelayed({
            if (!serviceActive || ConfirmOverlayManager.isShowing() || locked()) return@postDelayed
            val latest = AutobkStore(this).findById(pending.id)
            if (latest != null && latest.status == ParsedRecord.STATUS_PENDING) {
                ConfirmOverlayManager.showConfirm(this, latest)
            }
        }, 220L)
    }

    private fun clearSuspendedPay() {
        suspendHandler.removeCallbacksAndMessages(null)
        suspendedPayWindowId = -1
        suspendedPayPkg = ""
        suspendedPayWindowPkg = ""
        suspendedPayScene = ""
        suspendedPayUntilUptime = 0L
        lastTryResumeUptime = 0L
        suspendedFromBiometricOrLoading = false
    }

    private fun hasInstalledEmbeddedMsp(hostPkg: String): Boolean {
        if (hostPkg.isEmpty()) return false
        return try {
            val pm = packageManager
            val ai = pm.getApplicationInfo(hostPkg, 0)
            if (!ai.enabled) return false
            runCatching { pm.getActivityInfo(ComponentName(hostPkg, "com.alipay.android.msp.ui.views.MspContainerActivity"), 0) }.isSuccess ||
                runCatching { pm.getActivityInfo(ComponentName(hostPkg, "com.alipay.android.app.flybird.ui.window.FlyBirdWindowActivity"), 0) }.isSuccess
        } catch (_: Exception) {
            false
        }
    }

    private fun startSuspendedPayWatchdog() {
        suspendHandler.removeCallbacksAndMessages(null)
        suspendHandler.postDelayed({ pollSuspendedPayResume() }, SUSPENDED_WATCHDOG_MS)
    }

    private fun pollSuspendedPayResume() {
        if (!serviceActive || windowId >= 0 || suspendedPayWindowId < 0) {
            suspendHandler.removeCallbacksAndMessages(null)
            return
        }
        val now = SystemClock.uptimeMillis()
        if (now > suspendedPayUntilUptime || !payGate.isArmed(now)) {
            clearSuspendedPay()
            return
        }
        if (!locked() && !ConfirmOverlayManager.isShowing()) {
            if (tryResumeSuspendedPay(now, AutobkConfig(this))) return
        }
        suspendHandler.postDelayed({ pollSuspendedPayResume() }, SUSPENDED_WATCHDOG_MS)
    }

    private fun tryResumeSuspendedPay(eventTime: Long, cfg: AutobkConfig): Boolean {
        if (suspendedPayWindowId < 0 || suspendedPayPkg.isEmpty()) return false
        val now = SystemClock.uptimeMillis()
        if (lastTryResumeUptime > 0L && now >= lastTryResumeUptime && now - lastTryResumeUptime < TRY_RESUME_THROTTLE_MS) {
            return false
        }
        lastTryResumeUptime = now
        val targetWinPkg = suspendedPayWindowPkg.ifEmpty { suspendedPayPkg }
        if (isSuspendedPayWindowActive()) return resumeSuspendedPay(eventTime, cfg)
        var root: AccessibilityNodeInfo? = null
        try {
            root = rootInActiveWindow
            if (root != null && root.windowId >= 0 && root.packageName != null && targetWinPkg.contentEquals(root.packageName)) {
                val activeId = root.windowId
                val lines = mutableListOf<String>()
                collectText(root, lines, 0, intArrayOf(0), refresh = false, shared = false)
                val compact = BillTrigger.compact(lines)
                if (PaySuccessGate.isCompletionCueOnly(suspendedPayPkg, compact) ||
                    PaySuccessGate.looksLikeActivePaySheet(suspendedPayPkg, compact)) {
                    suspendedPayWindowId = activeId
                    return resumeSuspendedPay(eventTime, cfg)
                }
            }
        } catch (_: RuntimeException) {
        } finally {
            root?.recycle()
        }
        return false
    }

    private fun clearDraftConfirm() {
        draftHandler.removeCallbacksAndMessages(null)
        pendingDraftConfirm = null
        pendingDraftFromBioChain = false
    }

    private fun clearCheckoutState() {
        clearDraftConfirm()
        checkoutDraft = null
        loggedDraftStashed = false
        postBiometricUntilUptime = 0L
        bioChain.reset()
    }

    private fun maybeArmBiometricChainOnExit(nowUp: Long, cfg: AutobkConfig) {
        val draft = checkoutDraft ?: return
        if (pendingDraftConfirm != null) return
        if (!bioChain.isCompleteOnExit(draft, draft.pkg, nowUp)) return
        bioChain.reset()
        pendingDraftConfirm = draft
        pendingDraftFromBioChain = true
        val grace = if (cfg.isNotifyCaptureEnabled && PaymentListener.isConnected) BIO_CHAIN_NOTIFY_GRACE_MS
        else BIO_CHAIN_NO_NOTIFY_GRACE_MS
        draftHandler.removeCallbacksAndMessages(null)
        draftHandler.postDelayed({ flushPendingDraftConfirm() }, grace)
    }

    private fun stashCheckoutDraft(logicalPkg: String, lines: List<String>, nowUp: Long, cfg: AutobkConfig) {
        val draft = PaySuccessGate.extractCheckoutDraft(logicalPkg, lines, nowUp, checkoutDraft) ?: return
        val changed = checkoutDraft == null || checkoutDraft?.amountFen != draft.amountFen
        checkoutDraft = draft
        if ((changed || !loggedDraftStashed) && cfg.isDebugLogEnabled) {
            loggedDraftStashed = true
            trace("PAY_DRAFT_STASHED")
        }
    }

    private fun armDraftConfirm(draft: PaySuccessGate.CheckoutDraft?) {
        val now = SystemClock.uptimeMillis()
        if (draft == null || !draft.isValid(draft.pkg, now)) return
        if (pendingDraftConfirm?.amountFen == draft.amountFen && pendingDraftConfirm?.pkg == draft.pkg) return
        clearDraftConfirm()
        pendingDraftConfirm = draft
        draftHandler.postDelayed({ flushPendingDraftConfirm() }, DRAFT_CONFIRM_GRACE_MS)
    }

    private fun flushPendingDraftConfirmSoon() {
        if (pendingDraftConfirm == null || pendingDraftFromBioChain) return
        draftHandler.removeCallbacksAndMessages(null)
        draftHandler.postDelayed({ flushPendingDraftConfirm() }, 120L)
    }

    private fun flushPendingDraftConfirm() {
        val draft = pendingDraftConfirm
        val fromBioChain = pendingDraftFromBioChain
        clearCheckoutState()
        if (!serviceActive || draft == null || locked() || ConfirmOverlayManager.isShowing()) return
        if (fromBioChain && ConfirmOverlayManager.wasDispatchedRecently(draft.pkg, 5_000L)) return
        val cfg = AutobkConfig(this)
        if (!cfg.isNodeCaptureEnabled || draft.pkg !in cfg.getWhitelistPackages() || !cfg.trusted(draft.pkg)) return
        val r = RuleEngine(cfg.getMerchantMemory(draft.pkg)).fromCheckoutDraft(draft, System.currentTimeMillis(), fromBioChain) ?: return
        if (cfg.isDebugLogEnabled) trace(if (fromBioChain) "PAY_BIO_CHAIN_CONFIRMED" else "PAY_DRAFT_CONFIRMED")
        ConfirmOverlayManager.dispatchCandidate(this, r, cfg, AutobkStore(this))
    }

    private fun collectEventAndOverlayTexts(event: AccessibilityEvent?, pkg: String?): List<String> {
        val out = mutableListOf<String>()
        if (event?.text != null) {
            for (part in event.text) {
                if (part == null || part.length > 1024) continue
                for (line in part.toString().split('\n')) {
                    val s = line.trim()
                    if (s.isNotEmpty() && out.size < 48) out.add(s)
                }
            }
        }
        if (out.isEmpty() && event != null && event.windowId >= 0 && pkg != null) {
            var root: AccessibilityNodeInfo? = null
            try {
                root = rootInActiveWindow
                if (root != null && root.windowId == event.windowId && root.packageName != null && pkg.contentEquals(root.packageName)) {
                    collectText(root, out, 0, intArrayOf(0), refresh = false, shared = false)
                }
            } catch (_: RuntimeException) {
            } finally {
                root?.recycle()
            }
        }
        return out
    }

    private fun handleTransientOverlayCompletion(
        event: AccessibilityEvent,
        logicalPkg: String,
        hostPkg: String,
        cls: String,
        cfg: AutobkConfig,
    ): Boolean {
        val now = SystemClock.uptimeMillis()
        if (!payGate.isArmed(now) || !cfg.isNodeCaptureEnabled) return false
        val overlayLines = collectEventAndOverlayTexts(event, hostPkg)
        if (overlayLines.isEmpty()) return false
        val compact = BillTrigger.compact(overlayLines)
        if (PaySuccessGate.isCheckoutOrSensitive(compact)) {
            stashCheckoutDraft(logicalPkg, overlayLines, now, cfg)
            return false
        }
        if (PaySuccessGate.isPaySuccessEvidence(logicalPkg, compact)) {
            val prevScene = scene
            val prevFg = foreground
            val prevWinPkg = windowPkg
            val useCls = when {
                CapturePolicy.payResultContainer(logicalPkg, cls) -> cls
                CapturePolicy.payResultContainer(logicalPkg, prevScene) -> prevScene
                else -> cls
            }
            val r = RuleEngine(cfg.getMerchantMemory(logicalPkg)).parse(
                CaptureEvent(logicalPkg, useCls, overlayLines, ParsedRecord.CH_ACCESSIBILITY, System.currentTimeMillis()),
                cfg.getWhitelistPackages(),
            )
            if (r != null && PaySuccessGate.matchesPaySuccess(r, overlayLines)) {
                if (cfg.isDebugLogEnabled) trace("PAY_SUCCESS_NODE")
                if (foreground.isEmpty()) foreground = logicalPkg
                if (windowPkg.isEmpty()) windowPkg = hostPkg
                if (scene.isEmpty()) scene = useCls
                deliver(r, cfg)
                return true
            }
            foreground = prevFg
            windowPkg = prevWinPkg
            scene = prevScene
        }
        if (PaySuccessGate.isCompletionCueOnly(logicalPkg, compact) &&
            checkoutDraft?.isValid(logicalPkg, now) == true) {
            armDraftConfirm(checkoutDraft)
            return true
        }
        return false
    }

    private fun isWindowStillActive(targetWinId: Int, targetPkg: String): Boolean {
        if (targetWinId < 0 || targetPkg.isEmpty()) return false
        val wins = windows ?: return false
        var found = false
        var blocked = false
        for (w in wins) {
            if (w == null) continue
            try {
                when (w.type) {
                    AccessibilityWindowInfo.TYPE_INPUT_METHOD -> blocked = true
                    AccessibilityWindowInfo.TYPE_APPLICATION -> {
                        if (w.id == targetWinId && w.isActive) {
                            var root: AccessibilityNodeInfo? = null
                            try {
                                root = w.root
                                if (root == null || root.packageName == null || targetPkg.contentEquals(root.packageName)) {
                                    found = true
                                }
                            } catch (_: RuntimeException) {
                                found = true
                            } finally {
                                root?.recycle()
                            }
                        } else if (w.isActive || w.isFocused) {
                            blocked = true
                        }
                    }
                }
            } finally {
                runCatching { w.recycle() }
            }
        }
        return found && !blocked
    }

    private fun isSuspendedPayWindowActive(): Boolean =
        isWindowStillActive(suspendedPayWindowId, suspendedPayWindowPkg.ifEmpty { suspendedPayPkg })

    private fun resumeSuspendedPay(eventTime: Long, cfg: AutobkConfig): Boolean {
        if (suspendedPayWindowId < 0 || suspendedPayPkg.isEmpty() || suspendedPayScene.isEmpty()) return false
        val now = SystemClock.uptimeMillis()
        if (now > suspendedPayUntilUptime || !payGate.isArmed(now) ||
            suspendedPayPkg !in cfg.getWhitelistPackages() || !cfg.trusted(suspendedPayPkg)) {
            clearSuspendedPay()
            return false
        }
        val resumePkg = suspendedPayPkg
        val resumeWinPkg = suspendedPayWindowPkg.ifEmpty { suspendedPayPkg }
        val resumeScene = suspendedPayScene
        val resumeWinId = suspendedPayWindowId
        val fastOcr = suspendedFromBiometricOrLoading
        resetWindow()
        foreground = resumePkg
        windowPkg = resumeWinPkg
        scene = resumeScene
        windowId = resumeWinId
        clearSuspendedPay()
        if (fastOcr) {
            payGate.clearSensitiveImmediate()
            postBiometricUntilUptime = now + 8_000L
        } else {
            payGate.clearSensitive()
        }
        if (cfg.isDebugLogEnabled) trace("PAY_RESUMED")
        startDetail(if (eventTime > 0L) eventTime else now, cfg)
        inspectWindow(cfg, true, emptyList())
        val ticket = generation
        mainHandler.postDelayed({ readDetail(ticket) }, 120L)
        mainHandler.postDelayed({ readDetail(ticket) }, 260L)
        mainHandler.postDelayed({ readDetail(ticket) }, PaySuccessGate.SENSITIVE_COOLDOWN_MS)
        return true
    }

    private fun applyWhitelistConfig() {
        walletWatch?.stop()
        clearSuspendedPay()
        clearCheckoutState()
        resetWindow()
        val cfg = AutobkConfig(this)
        val apps = cfg.getWhitelistPackages().filter { cfg.trusted(it) }.toMutableSet()
        val info = serviceInfo ?: return
        info.eventTypes = 0
        if (apps.isNotEmpty()) {
            if (cfg.isNodeCaptureEnabled || cfg.isOcrCaptureEnabled) {
                info.eventTypes = info.eventTypes or
                    AccessibilityEvent.TYPE_WINDOW_STATE_CHANGED or
                    AccessibilityEvent.TYPE_WINDOWS_CHANGED or
                    AccessibilityEvent.TYPE_WINDOW_CONTENT_CHANGED
            }
            if (cfg.isNotifyCaptureEnabled) {
                info.eventTypes = info.eventTypes or AccessibilityEvent.TYPE_NOTIFICATION_STATE_CHANGED
            }
            val listenPkgs = apps.toMutableSet()
            if (ParsedRecord.PKG_ALIPAY in apps && (cfg.isNodeCaptureEnabled || cfg.isOcrCaptureEnabled)) {
                for (host in CapturePolicy.EMBEDDED_ALIPAY_HOSTS) {
                    if (hasInstalledEmbeddedMsp(host)) listenPkgs.add(host)
                }
            }
            info.packageNames = listenPkgs.toTypedArray()
        } else {
            info.packageNames = emptyArray()
        }
        serviceInfo = info
        if (apps.isNotEmpty() && !ocrExecutor.isShutdown) {
            ocrExecutor.execute {
                if (cfg.isNodeCaptureEnabled) RuleEngine()
                if (cfg.isOcrCaptureEnabled) AutobkOcrEngine.warmUp(applicationContext)
            }
        }
    }

    override fun onAccessibilityEvent(event: AccessibilityEvent?) {
        if (!serviceActive || event == null) return
        if (event.eventType == AccessibilityEvent.TYPE_WINDOWS_CHANGED) {
            if (postBiometricDialogBound && windowId >= 0 && !isWindowStillActive(windowId, windowPkg)) {
                maybeArmBiometricChainOnExit(SystemClock.uptimeMillis(), AutobkConfig(this))
            }
            pendingDraftConfirm?.let { pending ->
                val activeWinPkg = windowPkg.ifEmpty { pending.pkg }
                val suspWinPkg = suspendedPayWindowPkg.ifEmpty { pending.pkg }
                if (!isWindowStillActive(windowId, activeWinPkg) &&
                    (suspendedPayWindowId < 0 || !isWindowStillActive(suspendedPayWindowId, suspWinPkg))) {
                    flushPendingDraftConfirmSoon()
                }
            }
            if (windowId < 0 && suspendedPayWindowId >= 0) {
                val now = SystemClock.uptimeMillis()
                if (now > suspendedPayUntilUptime || !payGate.isArmed(now)) clearSuspendedPay()
                else if (!locked() && !ConfirmOverlayManager.isShowing()) {
                    tryResumeSuspendedPay(event.eventTime, AutobkConfig(this))
                }
                return
            }
            if (windowId < 0 || event.windowId != windowId || !CapturePolicy.billDetail(foreground, scene)) return
            if (Build.VERSION.SDK_INT >= 28) {
                if ((event.windowChanges and AccessibilityEvent.WINDOWS_CHANGE_REMOVED) != 0) resetWindow()
                else if ((event.windowChanges and AccessibilityEvent.WINDOWS_CHANGE_TITLE) != 0) {
                    resetVisit()
                    startDetail(event.eventTime, AutobkConfig(this))
                }
            }
            return
        }

        val eventPkg = event.packageName?.toString() ?: return
        val embeddedHost = CapturePolicy.isEmbeddedAlipayHost(eventPkg)
        val pkg = if (embeddedHost) ParsedRecord.PKG_ALIPAY else eventPkg
        val type = event.eventType
        if (embeddedHost && type == AccessibilityEvent.TYPE_NOTIFICATION_STATE_CHANGED) return
        if (type == AccessibilityEvent.TYPE_WINDOW_CONTENT_CHANGED && ConfirmOverlayManager.isShowing()) return

        if (type == AccessibilityEvent.TYPE_WINDOW_CONTENT_CHANGED) {
            if (windowId < 0 && suspendedPayWindowId >= 0 && suspendedPayWindowPkg == eventPkg) {
                val cfg = AutobkConfig(this)
                if (event.windowId == suspendedPayWindowId) {
                    if (!resumeSuspendedPay(event.eventTime, cfg)) return
                } else if (!tryResumeSuspendedPay(event.eventTime, cfg)) {
                    return
                }
            }
            if (windowId < 0 || windowId != event.windowId || windowPkg != eventPkg) return
            val interval = if ((sharedBill() || payContainer()) && !rejectedContainer && lastHit.isEmpty()) BILL_QUIET_MS
            else NODE_PARSE_COOLDOWN_MS
            val remaining = interval - (SystemClock.elapsedRealtime() - lastNodeParseMs)
            if (remaining > 0L && !((sharedBill() || payContainer()) && (event.isPassword ||
                    event.className?.toString() == "android.widget.EditText" ||
                    (event.text.size >= 4 && AutobkConfig(this).isNodeCaptureEnabled)))) {
                if ((lastHit.isEmpty() || sharedBill() || payContainer()) && isDetail() &&
                    !mainHandler.hasCallbacks(trailingRead)) {
                    mainHandler.postDelayed(trailingRead, remaining)
                }
                return
            }
        } else if (type != AccessibilityEvent.TYPE_WINDOW_STATE_CHANGED &&
            type != AccessibilityEvent.TYPE_NOTIFICATION_STATE_CHANGED) return

        if (embeddedHost && type == AccessibilityEvent.TYPE_WINDOW_STATE_CHANGED) {
            val preCls = event.className?.toString() ?: ""
            val isMspAct = CapturePolicy.isEmbeddedAlipayMspActivity(preCls)
            val inActiveMsp = (windowId >= 0 && windowPkg == eventPkg) ||
                (suspendedPayWindowId >= 0 && suspendedPayWindowPkg == eventPkg)
            if (!isMspAct && !inActiveMsp) return
        }

        val cfg = AutobkConfig(this)
        val whitelist = cfg.getWhitelistPackages()
        if (pkg !in whitelist || !cfg.trusted(pkg)) return

        if (type == AccessibilityEvent.TYPE_NOTIFICATION_STATE_CHANGED) {
            if (!cfg.isNotifyCaptureEnabled || PaymentListener.isConnected || event.parcelableData !is Notification) return
            val parts = event.text ?: return
            if (parts.size < 2) return
            val r = RuleEngine(cfg.getMerchantMemory(pkg)).parseNotification(
                pkg,
                parts[0]?.toString(),
                parts.subList(1, parts.size).joinToString("\n"),
                System.currentTimeMillis(),
                whitelist,
            )
            if (r != null) ConfirmOverlayManager.dispatchCandidate(this, r, cfg, AutobkStore(this))
            return
        }

        if (type == AccessibilityEvent.TYPE_WINDOW_STATE_CHANGED) {
            var cls = event.className?.toString() ?: ""
            if (embeddedHost) {
                val isMspAct = CapturePolicy.isEmbeddedAlipayMspActivity(cls)
                val inActiveMsp = (windowId >= 0 && windowPkg == eventPkg) ||
                    (suspendedPayWindowId >= 0 && suspendedPayWindowPkg == eventPkg)
                if (!isMspAct && (!inActiveMsp || !CapturePolicy.isEmbeddedAlipayMspOverlay(cls))) {
                    if (inActiveMsp) {
                        val nonMspNowActive = event.windowId >= 0 && isWindowStillActive(event.windowId, eventPkg)
                        if (!nonMspNowActive ||
                            (windowId >= 0 && isWindowStillActive(windowId, eventPkg)) ||
                            (suspendedPayWindowId >= 0 && isSuspendedPayWindowActive())) return
                    }
                    if (pendingDraftConfirm != null) flushPendingDraftConfirmSoon()
                    else if (inActiveMsp) maybeArmBiometricChainOnExit(SystemClock.uptimeMillis(), cfg)
                    if (inActiveMsp) {
                        clearSuspendedPay()
                        if (pendingDraftConfirm == null) { checkoutDraft = null; bioChain.reset() }
                        resetWindow()
                    }
                    return
                }
            }
            if (pkg == ParsedRecord.PKG_WECHAT && cfg.walletCompat && (WechatBillRoute.entry(cls) || walletWatch != null)) {
                if (walletWatch == null) walletWatch = WechatBillWatch(this, ocrExecutor)
                walletWatch?.onScene(cls)
            }
            if (windowId < 0 && suspendedPayWindowId >= 0 && event.windowId == suspendedPayWindowId &&
                suspendedPayWindowPkg == eventPkg && !PaySuccessGate.isPayExitActivity(cls)) {
                if (resumeSuspendedPay(event.eventTime, cfg)) cls = scene
            }
            if (windowId >= 0 && windowId == event.windowId && windowPkg == eventPkg &&
                (CapturePolicy.paneUpdate(cls) ||
                    (sharedBill() && cls == "android.webkit.WebView") ||
                    (payContainer() && !PaySuccessGate.isPayExitActivity(cls) &&
                        !CapturePolicy.allowedScene(pkg, cls) &&
                        !CapturePolicy.sharedBillContainer(pkg, cls) &&
                        !CapturePolicy.payResultContainer(pkg, cls)))) {
                if (!sharedBill() && !payContainer()) return
                cls = scene
            }
            val isPayScene = if (embeddedHost) CapturePolicy.isEmbeddedAlipayMspActivity(cls)
            else CapturePolicy.payResultContainer(pkg, cls)
            updatePayProvenance(pkg, cls, cfg)
            if (!isPayScene) maybeFlushDeferredPayOverlay()

            if ((!CapturePolicy.allowedScene(pkg, cls) && !CapturePolicy.sharedBillContainer(pkg, cls) && !isPayScene) ||
                event.windowId < 0) {
                val now = SystemClock.uptimeMillis()
                if (handleTransientOverlayCompletion(event, pkg, eventPkg, cls, cfg)) return
                if (payContainer() && windowId >= 0 && lastHit.isEmpty() && windowPkg == eventPkg &&
                    event.windowId >= 0 && cls == "android.app.Dialog" &&
                    postBiometricUntilUptime > now && payGate.isArmed(now)) {
                    val dlgLines = collectEventAndOverlayTexts(event, eventPkg)
                    val dlgCompact = BillTrigger.compact(dlgLines)
                    if (dlgLines.isEmpty() && !PaySuccessGate.isCheckoutOrSensitive(dlgCompact)) {
                        val keepFg = foreground
                        val keepWinPkg = windowPkg
                        val keepScene = scene
                        resetWindow()
                        foreground = keepFg
                        windowPkg = keepWinPkg
                        scene = keepScene
                        windowId = event.windowId
                        postBiometricDialogBound = true
                        bioChain.onCompletionDialogOpen(now)
                        payGate.clearSensitiveImmediate()
                        startDetail(event.eventTime, cfg)
                        inspectWindow(cfg, true, emptyList())
                        return
                    }
                }
                if (payContainer() && windowId >= 0 && windowPkg == eventPkg && isWindowStillActive(windowId, windowPkg)) {
                    if (lastHit.isEmpty() && !scheduled && attempts == 0 && payGate.readyForGuardedOcr(now)) {
                        readDetail(generation)
                    }
                    return
                }
                if (payContainer() && windowId >= 0 && lastHit.isEmpty() && windowPkg == eventPkg &&
                    !PaySuccessGate.isPayExitActivity(cls) &&
                    (PaySuccessGate.isTransientPayOverlay(cls) || event.windowId >= 0) &&
                    payGate.isArmed(now)) {
                    if (postBiometricDialogBound && cls.contains("CashDeskActivity")) maybeArmBiometricChainOnExit(now, cfg)
                    suspendedPayWindowId = windowId
                    suspendedPayPkg = foreground
                    suspendedPayWindowPkg = windowPkg
                    suspendedPayScene = scene
                    suspendedPayUntilUptime = now + SUSPENDED_TTL_MS
                    val clsLower = cls.lowercase(Locale.ROOT)
                    suspendedFromBiometricOrLoading = clsLower.contains("fingerprint") ||
                        clsLower.contains("biometric") || clsLower.contains("verifyidentity") || clsLower.contains("loading")
                    if (clsLower.contains("fingerprint") || clsLower.contains("biometric") || clsLower.contains("verifyidentity")) {
                        if (checkoutDraft != null) bioChain.onBiometricPause(now)
                    } else if (clsLower.contains("pwd") || clsLower.contains("password")) {
                        bioChain.veto()
                    }
                    payGate.markSensitive(now)
                    if (cfg.isDebugLogEnabled) trace("PAY_DIALOG_PAUSE")
                    resetWindow()
                    startSuspendedPayWatchdog()
                    return
                }
                if (PaySuccessGate.isPayExitActivity(cls) ||
                    (windowPkg.isNotEmpty() && windowPkg != eventPkg) ||
                    (suspendedPayWindowPkg.isNotEmpty() && suspendedPayWindowPkg != eventPkg)) {
                    clearSuspendedPay()
                    if (pendingDraftConfirm != null) flushPendingDraftConfirmSoon()
                    else if (PaySuccessGate.isPayExitActivity(cls)) checkoutDraft = null
                }
                if (isPayScene && event.windowId < 0 && pkg == ParsedRecord.PKG_WECHAT &&
                    payGate.isArmed(now) && cfg.walletCompat) {
                    if (walletWatch == null) walletWatch = WechatBillWatch(this, ocrExecutor)
                    walletWatch?.onPaySuccessCandidate(cls)
                }
                if (!embeddedHost && !CapturePolicy.paneUpdate(cls) && !PaySuccessGate.isTransientPayOverlay(cls)) {
                    lastTrackedPkg = pkg
                    lastTrackedCls = cls
                }
                if (pkg == ParsedRecord.PKG_WECHAT &&
                    (cls.endsWith(".LuckyMoneyNewReceiveUI") || cls.endsWith(".ChattingUI") || cls.endsWith(".LauncherUI"))) {
                    lastPacketEntryUptime = event.eventTime
                }
                if (cfg.isDebugLogEnabled && pkg == ParsedRecord.PKG_WECHAT) {
                    when {
                        CapturePolicy.sharedBillContainer(pkg, cls) -> AutobkStore(this).log("BILL_NO_WINDOW")
                        CapturePolicy.packetDetail(cls) -> AutobkStore(this).log("PACKET_NO_WINDOW")
                        cls.endsWith(".LuckyMoneyNewReceiveUI") -> AutobkStore(this).log("PACKET_PREVIEW")
                        detailRechecks && lastHit.isEmpty() -> AutobkStore(this).log("DETAIL_LEFT")
                    }
                }
                resetWindow()
                return
            }

            val retryDetail = detailRechecks && lastHit.isEmpty() && !scheduled &&
                SystemClock.elapsedRealtime() - detailStartedMs > DETAIL_REARM_MS &&
                (CapturePolicy.packetDetail(cls) || CapturePolicy.billDetail(pkg, cls) || isPayScene)
            if (retryDetail || windowId != event.windowId || windowPkg != eventPkg || scene != cls) {
                resetWindow()
                foreground = pkg
                windowPkg = eventPkg
                scene = cls
                windowId = event.windowId
                if (!embeddedHost && !CapturePolicy.paneUpdate(cls)) {
                    lastTrackedPkg = pkg
                    lastTrackedCls = cls
                }
            }
        }

        if (windowId < 0 || windowId != event.windowId || windowPkg != eventPkg || locked()) return
        if ((sharedBill() || payContainer()) &&
            (event.isPassword || event.className?.toString() == "android.widget.EditText")) {
            if (payContainer()) pausePaySensitive(SystemClock.uptimeMillis()) else pauseSensitiveWindow(true)
            return
        }
        if (manualBill) return
        startDetail(event.eventTime, cfg)
        val hints = mutableListOf<String>()
        if ((sharedBill() || payContainer()) && cfg.isNodeCaptureEnabled &&
            SystemClock.uptimeMillis() - event.eventTime <= 1000L) {
            for (part in event.text) {
                if (part == null || part.length > 2048) continue
                for (line in part.toString().split('\n')) {
                    if (hints.size == MAX_NODES) break
                    if (line.trim().isNotEmpty()) hints.add(line.trim())
                }
            }
        }
        inspectWindow(cfg, payContainer(), hints)
    }

    private fun startDetail(eventTime: Long, cfg: AutobkConfig) {
        val packet = CapturePolicy.packetDetail(scene)
        if (isDetail() && !rejectedContainer && !detailRechecks && lastHit.isEmpty()) {
            detailRechecks = true
            detailStartedMs = SystemClock.elapsedRealtime()
            if (packet) packetEventUptime = eventTime else billEventUptime = eventTime
            if (cfg.isDebugLogEnabled) {
                trace(
                    when {
                        packet -> "PACKET_OPEN"
                        sharedBill() -> "BILL_CONTAINER"
                        payContainer() && !CapturePolicy.billDetail(foreground, scene) -> "PAY_OPEN"
                        else -> "BILL_OPEN"
                    }
                )
            }
            val ticket = generation
            for (delay in if (packet) PACKET_RECHECK_MS else DETAIL_RECHECK_MS) {
                mainHandler.postDelayed({ readDetail(ticket) }, delay)
            }
        }
    }

    private fun readDetail(ticket: Long) {
        if (!serviceActive || ticket != generation || !isDetail() ||
            (lastHit.isNotEmpty() && !sharedBill()) || locked() || ConfirmOverlayManager.isShowing()) return
        if (sharedBill()) {
            val remaining = BILL_QUIET_MS - (SystemClock.elapsedRealtime() - lastNodeParseMs)
            if (remaining > 0L) {
                if (!mainHandler.hasCallbacks(trailingRead)) mainHandler.postDelayed(trailingRead, remaining)
                return
            }
        }
        val cfg = AutobkConfig(this)
        if (foreground !in cfg.getWhitelistPackages() || !cfg.trusted(foreground)) return
        if (!cfg.isNodeCaptureEnabled && (!cfg.isOcrCaptureEnabled || scheduled || attempts > 0)) return
        inspectWindow(cfg, true, emptyList())
    }

    private fun inspectWindow(cfg: AutobkConfig, refresh: Boolean, hints: List<String>) {
        mainHandler.removeCallbacks(trailingRead)
        val pkg = foreground
        lastNodeParseMs = SystemClock.elapsedRealtime()
        val lines = mutableListOf<String>()
        billReadUptime = SystemClock.uptimeMillis()
        if (!readWindow(if (cfg.isNodeCaptureEnabled) lines else null, refresh)) {
            if (payContainer() && cfg.isNodeCaptureEnabled && hints.isNotEmpty()) {
                val hc = BillTrigger.compact(hints)
                val nowUp = SystemClock.uptimeMillis()
                if (!PaySuccessGate.isCheckoutOrSensitive(hc)) {
                    if (PaySuccessGate.isPaySuccessEvidence(pkg, hc) && parseNodes(cfg, hints, true)) return
                    if (PaySuccessGate.isCompletionCueOnly(pkg, hc) && checkoutDraft?.isValid(pkg, nowUp) == true) {
                        armDraftConfirm(checkoutDraft)
                        return
                    }
                }
            }
            if (detailRechecks && !reportedWindowMiss && cfg.isDebugLogEnabled) {
                reportedWindowMiss = true
                AutobkStore(this).log("DETAIL_ROOT_UNAVAILABLE")
            }
            return
        }
        val shared = sharedBill()
        val pay = payContainer()
        val text = if (shared || pay) BillTrigger.compact(lines) else ""
        val hintCompact = if (shared || pay) BillTrigger.compact(hints) else ""
        val paySensitive = if (pay) {
            inputPresent || PaySuccessGate.isCheckoutOrSensitive(text) || PaySuccessGate.isCheckoutOrSensitive(hintCompact)
        } else {
            inputPresent || sensitive(lines) || sensitive(hints)
        }
        if (paySensitive) {
            if (pay) {
                val nowUp = SystemClock.uptimeMillis()
                if (cfg.isNodeCaptureEnabled && lines.isNotEmpty()) stashCheckoutDraft(pkg, lines, nowUp, cfg)
                if (postBiometricUntilUptime > nowUp) {
                    if (inputPresent || text.contains("输入支付密码") || text.contains("验证密码") ||
                        text.contains("支付失败") || text.contains("付款失败") || text.contains("余额不足")) {
                        bioChain.veto()
                    } else if (lines.isNotEmpty()) {
                        bioChain.onPostBiometricProcessing(nowUp)
                    }
                }
                pausePaySensitive(nowUp)
            } else {
                pauseSensitiveWindow(false)
            }
            return
        }
        if (pay) {
            if (cfg.isNodeCaptureEnabled && lines.isNotEmpty() && !PaySuccessGate.isCompletionCueOnly(pkg, text)) {
                stashCheckoutDraft(pkg, lines, SystemClock.uptimeMillis(), cfg)
            }
            payGate.clearSensitive()
            if (!shared && PaySuccessGate.isNonPayPage(text)) {
                bioChain.veto()
                return
            }
        }
        if (shared) lastNodeParseMs = SystemClock.elapsedRealtime()
        if (shared && (BillTrigger.blocked(text) || BillTrigger.blocked(hintCompact))) {
            if (!rejectedContainer) {
                resetVisit()
                rejectedContainer = true
                if (cfg.isDebugLogEnabled) trace("BILL_SKIP_PAGE")
            }
            lastNodeParseMs = SystemClock.elapsedRealtime()
            return
        }
        val proof = shared && BillTrigger.evidence(pkg, text)
        val payProof = pay && PaySuccessGate.isPaySuccessEvidence(pkg, text)
        if (rejectedContainer) {
            if (!proof && !payProof && !nativeTitle && !BillTrigger.evidence(pkg, hintCompact)) return
            rejectedContainer = false
            startDetail(billReadUptime, cfg)
        }
        if (nativeTitle && !reportedTitle && cfg.isDebugLogEnabled) {
            reportedTitle = true
            trace("BILL_TITLE_READY")
        }
        if (lines.isNotEmpty() && (!shared || proof || payProof) && parseNodes(cfg, lines, false)) return
        if (pay && lines.isNotEmpty() && cfg.isNodeCaptureEnabled &&
            PaySuccessGate.isCompletionCueOnly(pkg, text) &&
            checkoutDraft?.isValid(pkg, SystemClock.uptimeMillis()) == true) {
            armDraftConfirm(checkoutDraft)
            return
        }
        if (shared && !proof && hints.isNotEmpty() && (lines.isEmpty() || nativeTitle) &&
            BillTrigger.evidence(pkg, hintCompact) && parseNodes(cfg, hints, true)) return
        if (shared && !proof && !nativeTitle && !(pay && payGate.isArmed(SystemClock.uptimeMillis()))) {
            if (lastHit.isNotEmpty() || scheduled) resetVisit()
            if (!waitingForBill && cfg.isDebugLogEnabled) trace("BILL_WAIT_FIELDS")
            waitingForBill = true
            return
        }
        if (ConfirmOverlayManager.isShowing() || !cfg.isOcrCaptureEnabled || scheduled || attempts != 0 || Build.VERSION.SDK_INT < 30) return
        val elapsed = SystemClock.elapsedRealtime() - detailStartedMs
        when {
            CapturePolicy.packetDetail(scene) ->
                schedule(generation, PacketTiming.first(elapsed, Build.VERSION.SDK_INT < 34, packetEventUptime, lastPacketEntryUptime))
            CapturePolicy.billDetail(pkg, scene) && (!shared || proof || nativeTitle) ->
                schedule(generation, maxOf(0L, (if (shared && !proof) 240L else 120L) - elapsed))
            pay && payGate.isArmed(SystemClock.uptimeMillis()) -> {
                if (postBiometricDialogBound) return
                val nowUp = SystemClock.uptimeMillis()
                if (!payGate.readyForGuardedOcr(nowUp)) {
                    val ticket = generation
                    mainHandler.postDelayed({ readDetail(ticket) }, PaySuccessGate.SENSITIVE_COOLDOWN_MS)
                } else {
                    val ocrDelay = maxOf(0L, (if (pkg == ParsedRecord.PKG_ALIPAY) 60L else 180L) - elapsed)
                    schedule(generation, ocrDelay)
                }
            }
            CapturePolicy.allowScreenshot(pkg, scene) -> schedule(generation, 350L)
        }
    }

    private fun parseNodes(cfg: AutobkConfig, lines: List<String>, event: Boolean): Boolean {
        val r = RuleEngine(cfg.getMerchantMemory(foreground)).parse(
            CaptureEvent(foreground, scene, lines, ParsedRecord.CH_ACCESSIBILITY, System.currentTimeMillis()),
            cfg.getWhitelistPackages(),
        ) ?: return false
        if (sharedBill() && cfg.isDebugLogEnabled && lastHit != BillTrigger.visitKey(r)) {
            logBillTiming(billReadUptime, if (event) "BILL_EVENT_MATCH" else "BILL_NODE_MATCH")
        } else if (payContainer() && cfg.isDebugLogEnabled) {
            trace("PAY_SUCCESS_NODE")
        }
        deliver(r, cfg)
        return true
    }

    private fun trace(tag: String) {
        if (!ocrExecutor.isShutdown) ocrExecutor.execute { AutobkStore(this).log(tag) }
    }

    private fun logBillTiming(readStart: Long, tag: String) {
        val start = billEventUptime
        val end = SystemClock.uptimeMillis()
        if (!ocrExecutor.isShutdown) {
            ocrExecutor.execute {
                val store = AutobkStore(this)
                store.log(tag)
                if (start > 0L && readStart >= start) store.logBillTiming(readStart - start, end - readStart)
            }
        }
    }

    private fun locked(): Boolean {
        val km = getSystemService(KeyguardManager::class.java)
        val pm = getSystemService(PowerManager::class.java)
        return km == null || km.isKeyguardLocked || pm == null || !pm.isInteractive
    }

    private fun readWindow(lines: MutableList<String>?, refresh: Boolean): Boolean {
        var root: AccessibilityNodeInfo? = null
        return try {
            root = rootInActiveWindow
            val expectedPkg = windowPkg.ifEmpty { foreground }
            if (root == null || root.windowId != windowId || root.packageName == null ||
                !expectedPkg.contentEquals(root.packageName)) return false
            nativeTitle = false
            alipayWebContent = false
            inputPresent = false
            if (sharedBill() && foreground == ParsedRecord.PKG_ALIPAY && (lines != null || manualBill) && isAlipayList(root)) {
                if (lines != null) lines.add("账单列表") else inputPresent = true
                return true
            }
            if (lines != null || manualBill) collectText(root, lines, 0, intArrayOf(0), refresh, sharedBill())
            nativeTitle = nativeTitle && alipayWebContent
            true
        } catch (_: RuntimeException) {
            false
        } finally {
            root?.recycle()
        }
    }

    private fun isAlipayList(root: AccessibilityNodeInfo): Boolean {
        val titles = root.findAccessibilityNodeInfosByViewId(BillTrigger.ALIPAY_TITLE_ID) ?: return false
        var list = false
        for (title in titles) {
            try {
                if (title.isVisibleToUser && title.text?.toString() == "账单") list = true
            } finally {
                title.recycle()
            }
        }
        return list
    }

    private fun deliver(r: ParsedRecord, cfg: AutobkConfig) {
        val bill = CapturePolicy.billDetail(foreground, scene) &&
            (!payContainer() || r.timestampMs != r.capturedAtMs || r.tradeNo.isNotEmpty())
        val pay = payContainer() && !bill
        val key = if (bill) BillTrigger.visitKey(r) else r.dedupKey()
        if (lastHit == key) return
        if (bill && ConfirmOverlayManager.isShowing()) return
        clearSuspendedPay()
        clearCheckoutState()
        generation++
        mainHandler.removeCallbacksAndMessages(null)
        scheduled = false
        attempts = PaySuccessGate.MAX_PAY_ATTEMPTS
        manualBill = false
        if (bill && lastHit.isNotEmpty()) billEventUptime = SystemClock.uptimeMillis()
        lastHit = key
        val onBlocked = if (!pay) null else ConfirmOverlayManager.OverlayBlockedCallback { candidate ->
            deferredPayRecord = candidate
            deferredPayUntilUptime = SystemClock.uptimeMillis() + DEFERRED_PAY_TTL_MS
            if (cfg.isDebugLogEnabled) trace("PAY_DEFERRED")
        }
        ConfirmOverlayManager.dispatchCandidate(
            this, r, cfg, AutobkStore(this),
            if (bill) billEventUptime else packetEventUptime, bill, onBlocked,
        )
    }

    private fun valid(ticket: Long, beforeShot: Boolean = false): Boolean {
        val payGuard = allowPayScreenshot()
        if (!serviceActive || ticket != generation || locked() || ConfirmOverlayManager.isShowing() ||
            (!sharedBill() && !payGuard && !CapturePolicy.allowScreenshot(foreground, scene))) return false
        val cfg = AutobkConfig(this)
        val proof = if ((sharedBill() || payGuard) && cfg.isNodeCaptureEnabled) mutableListOf<String>() else null
        val readStart = SystemClock.uptimeMillis()
        if (!cfg.isOcrCaptureEnabled || foreground !in cfg.getWhitelistPackages() ||
            !cfg.trusted(foreground) || !readWindow(proof, false) || inputPresent) return false
        val text = proof?.let { BillTrigger.compact(it) } ?: ""
        if (payGuard) {
            if (PaySuccessGate.isCheckoutOrSensitive(text) || PaySuccessGate.isNonPayPage(text)) return false
            if (beforeShot && proof != null && PaySuccessGate.isPaySuccessEvidence(foreground, text)) {
                billReadUptime = readStart
                if (parseNodes(cfg, proof, false)) return false
            }
        }
        if (sharedBill()) {
            val billReady = !sensitive(proof) && BillTrigger.mayCapture(foreground, text, nativeTitle, manualBill)
            if (!billReady && !payGuard) return false
            if (beforeShot && !manualBill && proof != null && BillTrigger.evidence(foreground, text)) {
                billReadUptime = readStart
                if (parseNodes(cfg, proof, false)) return false
            }
        }
        if (Build.VERSION.SDK_INT < 34) {
            val bounds = Rect()
            val displayBounds = physicalDisplayBounds(this)
            var found = false
            var disallowed = false
            val wins = windows ?: return false
            for (w in wins) {
                if (w == null) continue
                try {
                    if (w.type == AccessibilityWindowInfo.TYPE_SYSTEM) {
                        if (w.isActive || w.isFocused) disallowed = true
                        continue
                    }
                    if (w.type == AccessibilityWindowInfo.TYPE_ACCESSIBILITY_OVERLAY) {
                        w.getBoundsInScreen(bounds)
                        if (!WechatBillRoute.isIgnorableEdgeOverlay(
                                w.isFocused, w.isActive, bounds.width(), bounds.height(),
                                displayBounds.width(), displayBounds.height()
                            )) disallowed = true
                        continue
                    }
                    if (disallowed) continue
                    val alipayHalfSheet = payGuard && foreground == ParsedRecord.PKG_ALIPAY
                    val wrongDisplay = Build.VERSION.SDK_INT >= 30 && w.displayId != Display.DEFAULT_DISPLAY
                    if (w.id != windowId || !w.isActive || wrongDisplay) {
                        if (!(alipayHalfSheet && w.type == AccessibilityWindowInfo.TYPE_APPLICATION && !w.isActive && !w.isFocused)) {
                            disallowed = true
                        }
                        continue
                    }
                    w.getBoundsInScreen(bounds)
                    val minW = if (alipayHalfSheet) 0.85f else 0.95f
                    val minH = if (alipayHalfSheet) 0.30f else 0.85f
                    found = bounds.width() >= displayBounds.width() * minW &&
                        bounds.height() >= displayBounds.height() * minH
                } finally {
                    runCatching { w.recycle() }
                }
            }
            return !disallowed && found
        }
        return true
    }

    private fun blocked(ticket: Long) {
        if (ticket != generation) return
        if (manualBill) { finishManual("窗口已变化，已取消截图识别"); return }
        scheduled = false
        if (!isDetail()) return
        AutobkStore(this).log("DETAIL_OCR_BLOCKED")
        if (CapturePolicy.packetDetail(scene)) {
            if (blockedRetries < PACKET_BLOCKED_MS.size && attempts < 4 && !locked() && !ConfirmOverlayManager.isShowing()) {
                schedule(ticket, PACKET_BLOCKED_MS[blockedRetries++])
            } else if (blockedRetries >= PACKET_BLOCKED_MS.size) {
                attempts = 4
            }
            return
        }
        if (blockedRetries < 2 && attempts < 2 && !locked() && !ConfirmOverlayManager.isShowing()) {
            blockedRetries++
            schedule(ticket, 650L * blockedRetries)
        } else if (blockedRetries >= 2) {
            attempts = 2
        }
    }

    private fun retryPacket(ticket: Long, packetText: Boolean) {
        val now = SystemClock.elapsedRealtime()
        val delay = PacketTiming.next(
            attempts, now - detailStartedMs, now - requestMs,
            Build.VERSION.SDK_INT == 30 || conservativeSpacing, packetText,
        )
        if (delay < 0L) return
        if (attempts < 3) { schedule(ticket, delay); return }
        mainHandler.postDelayed({
            if (ticket != generation || scheduled || lastHit.isNotEmpty() || attempts != 3) return@postDelayed
            if (!valid(ticket)) return@postDelayed
            AutobkStore(this).log("PACKET_LATE_READ")
            schedule(ticket, 0L)
        }, delay)
    }

    private fun handleOcr(
        ticket: Long,
        pkg: String,
        cls: String,
        captured: Long,
        lines: List<String>,
        elapsed: Long,
        error: String?,
        payOcr: Boolean,
    ) {
        val packet = CapturePolicy.packetDetail(cls)
        val sameVisit = ticket == generation
        if (sameVisit) scheduled = false
        if (!sameVisit) {
            if (payOcr && serviceActive && !locked() && error == null && lines.isNotEmpty()) {
                val compactLate = BillTrigger.compact(lines)
                val cfgLate = AutobkConfig(this)
                val flashOk = postBiometricUntilUptime > SystemClock.uptimeMillis() &&
                    PaySuccessGate.isPostBiometricFlashSuccess(pkg, compactLate)
                if (!PaySuccessGate.isCheckoutOrSensitive(compactLate) && !PaySuccessGate.isNonPayPage(compactLate)) {
                    val lateRec = RuleEngine(cfgLate.getMerchantMemory(pkg)).parse(
                        CaptureEvent(pkg, cls, lines, ParsedRecord.CH_OCR, captured),
                        cfgLate.getWhitelistPackages(),
                    )
                    if (lateRec != null && PaySuccessGate.matchesPaySuccess(lateRec, lines)) {
                        if (cfgLate.isDebugLogEnabled) trace("PAY_SUCCESS_OCR")
                        clearCheckoutState()
                        ConfirmOverlayManager.dispatchCandidate(this, lateRec, cfgLate, AutobkStore(this))
                        return
                    }
                }
                if ((flashOk || PaySuccessGate.isCompletionCueOnly(pkg, compactLate)) &&
                    checkoutDraft?.isValid(pkg, SystemClock.uptimeMillis()) == true) {
                    armDraftConfirm(checkoutDraft)
                    flushPendingDraftConfirmSoon()
                }
            }
            return
        }
        if (!valid(ticket)) {
            if (payOcr && serviceActive && !locked() && error == null && lines.isNotEmpty()) {
                val compactLate = BillTrigger.compact(lines)
                val cfgLate = AutobkConfig(this)
                val flashOk = (postBiometricDialogBound || postBiometricUntilUptime > SystemClock.uptimeMillis()) &&
                    PaySuccessGate.isPostBiometricFlashSuccess(pkg, compactLate)
                if (!PaySuccessGate.isCheckoutOrSensitive(compactLate) && !PaySuccessGate.isNonPayPage(compactLate)) {
                    val lateRec = RuleEngine(cfgLate.getMerchantMemory(pkg)).parse(
                        CaptureEvent(pkg, cls, lines, ParsedRecord.CH_OCR, captured),
                        cfgLate.getWhitelistPackages(),
                    )
                    if (lateRec != null && PaySuccessGate.matchesPaySuccess(lateRec, lines)) {
                        if (cfgLate.isDebugLogEnabled) trace("PAY_SUCCESS_OCR")
                        deliver(lateRec, cfgLate)
                        return
                    }
                }
                if ((flashOk || PaySuccessGate.isCompletionCueOnly(pkg, compactLate)) &&
                    checkoutDraft?.isValid(pkg, SystemClock.uptimeMillis()) == true) {
                    armDraftConfirm(checkoutDraft)
                    flushPendingDraftConfirmSoon()
                    return
                }
            }
            blocked(ticket)
            return
        }
        if (payOcr && (error == AutobkOcrEngine.PAY_LOADING || error == AutobkOcrEngine.PAY_NOT_READY)) {
            if (AutobkConfig(this).isDebugLogEnabled) trace("PAY_OCR_READY")
            val nextDelay = PaySuccessGate.payRetryDelayMs(attempts, error == AutobkOcrEngine.PAY_LOADING)
            if (nextDelay >= 0L && payGate.readyForGuardedOcr(SystemClock.uptimeMillis())) schedule(ticket, nextDelay)
            return
        }
        if (error != null) {
            if (isDetail()) AutobkStore(this).log("DETAIL_OCR_ERROR")
            if (manualBill) { finishManual("本次识别失败，请稍后重试"); return }
            if (packet) retryPacket(ticket, false)
            else if (attempts < 2 && isDetail() && error == AutobkOcrEngine.BUSY_ERROR) schedule(ticket, 1050L)
            return
        }
        val compact = BillTrigger.compact(lines)
        val flashSuccess = payOcr && postBiometricDialogBound && PaySuccessGate.isPostBiometricFlashSuccess(pkg, compact)
        if (flashSuccess && checkoutDraft?.isValid(pkg, SystemClock.uptimeMillis()) == true) {
            armDraftConfirm(checkoutDraft)
            return
        }
        if (if (payOcr) PaySuccessGate.isCheckoutOrSensitive(compact) else sensitive(lines)) {
            if (payOcr && (compact.contains("输入支付密码") || compact.contains("验证密码") || compact.contains("请验证指纹"))) {
                bioChain.veto()
            }
            if (payOcr) pausePaySensitive(SystemClock.uptimeMillis()) else pauseSensitiveWindow(true)
            return
        }
        if (payOcr && PaySuccessGate.isNonPayPage(compact)) {
            bioChain.veto()
            attempts = PaySuccessGate.MAX_PAY_ATTEMPTS
            return
        }
        val config = AutobkConfig(this)
        var record = RuleEngine(config.getMerchantMemory(pkg)).parse(
            CaptureEvent(pkg, cls, lines, ParsedRecord.CH_OCR, captured),
            config.getWhitelistPackages(),
        )
        if (payOcr && record != null && !PaySuccessGate.matchesPaySuccess(record, lines)) record = null
        if (payOcr && record == null && PaySuccessGate.isCompletionCueOnly(pkg, compact) &&
            checkoutDraft?.isValid(pkg, SystemClock.uptimeMillis()) == true) {
            armDraftConfirm(checkoutDraft)
            return
        }
        if (payOcr) {
            if (config.isDebugLogEnabled) trace(if (record != null) "PAY_SUCCESS_OCR" else "PAY_OCR_MISS")
        } else if (config.isDebugLogEnabled && !packet && isDetail() && record != null) {
            logBillTiming(billShotUptime, "BILL_OCR_MATCH")
        } else if (config.isDebugLogEnabled && isDetail()) {
            val prefix = if (packet) "PACKET_" else "BILL_"
            AutobkStore(this).log(prefix + if (record != null) "OCR_MATCH" else if (lines.isEmpty()) "OCR_EMPTY" else "OCR_MISS")
        }
        when {
            record != null -> deliver(record, config)
            manualBill -> finishManual("未匹配完整的账单详情，请核对页面")
            packet -> retryPacket(ticket, lines.joinToString("").replace(Regex("\\s+"), "").contains("红包"))
            payOcr -> {
                val nextDelay = if (postBiometricDialogBound && attempts < 3) 180L
                else PaySuccessGate.payRetryDelayMs(attempts, false)
                if (nextDelay >= 0L && payGate.readyForGuardedOcr(SystemClock.uptimeMillis())) schedule(ticket, nextDelay)
            }
            attempts < 2 -> {
                val loading = lines.joinToString(" ").matches(Regex(".*(加载中|请稍候|处理中).*"))
                if (isDetail()) schedule(ticket, 1050L)
                else if (loading && elapsed < 1800L) schedule(ticket, 750L)
            }
        }
    }

    private fun schedule(ticket: Long, delay: Long) {
        if (Build.VERSION.SDK_INT < 30) return
        scheduled = true
        mainHandler.postDelayed({
            if (ticket != generation) return@postDelayed
            if (!valid(ticket, true)) { blocked(ticket); return@postDelayed }
            attempts++
            requestMs = SystemClock.elapsedRealtime()
            if (CapturePolicy.billDetail(foreground, scene)) billShotUptime = SystemClock.uptimeMillis()
            val pkg = foreground
            val cls = scene
            val packet = CapturePolicy.packetDetail(cls)
            val payOcr = CapturePolicy.payResultContainer(pkg, cls) &&
                (!CapturePolicy.sharedBillContainer(pkg, cls) || (!nativeTitle && !manualBill))
            val captured = System.currentTimeMillis()
            val callback = object : TakeScreenshotCallback {
                override fun onSuccess(result: ScreenshotResult) {
                    if (!serviceActive || ticket != generation) {
                        runCatching { result.hardwareBuffer.close() }
                        return
                    }
                    val image = copyFrame(result)
                    if (image == null) { onFailure(ERROR_TAKE_SCREENSHOT_INTERNAL_ERROR); return }
                    mainHandler.post {
                        if (!valid(ticket)) { blocked(ticket); image.recycle(); return@post }
                        val parsed = AutobkOcrEngine.Callback { lines, elapsed, error ->
                            mainHandler.post { handleOcr(ticket, pkg, cls, captured, lines, elapsed, error, payOcr) }
                        }
                        when {
                            packet -> AutobkOcrEngine.recognizePacket(this@AutobkAccessibilityService, image, parsed)
                            payOcr -> AutobkOcrEngine.recognizePaySuccess(
                                this@AutobkAccessibilityService, image, pkg == ParsedRecord.PKG_WECHAT, parsed
                            )
                            else -> AutobkOcrEngine.recognize(this@AutobkAccessibilityService, image, true, parsed)
                        }
                    }
                }

                override fun onFailure(code: Int) {
                    mainHandler.post {
                        if (ticket != generation) return@post
                        scheduled = false
                        if (manualBill) { finishManual("当前画面无法截图，请分享账单截图补记"); return@post }
                        if (payOcr && Build.VERSION.SDK_INT >= 34 && code == ERROR_TAKE_SCREENSHOT_SECURE_WINDOW) {
                            payGate.markSensitive(SystemClock.uptimeMillis())
                            if (AutobkConfig(this@AutobkAccessibilityService).isDebugLogEnabled) trace("PAY_SECURE_WAIT")
                            if (SystemClock.elapsedRealtime() - detailStartedMs < 25_000L) {
                                attempts = maxOf(0, attempts - 1)
                                mainHandler.postDelayed({
                                    if (ticket != generation || scheduled || lastHit.isNotEmpty()) return@postDelayed
                                    payGate.clearSensitive()
                                    schedule(ticket, PaySuccessGate.SENSITIVE_COOLDOWN_MS)
                                }, 850L)
                            }
                            return@post
                        }
                        if (payOcr && (code == ERROR_TAKE_SCREENSHOT_INTERVAL_TIME_SHORT ||
                                code == ERROR_TAKE_SCREENSHOT_INVALID_WINDOW ||
                                code == ERROR_TAKE_SCREENSHOT_INTERNAL_ERROR) &&
                            attempts < PaySuccessGate.MAX_PAY_ATTEMPTS) {
                            schedule(ticket, 1050L)
                            return@post
                        }
                        if (packet && code == ERROR_TAKE_SCREENSHOT_INTERVAL_TIME_SHORT && !conservativeSpacing) {
                            conservativeSpacing = true
                            attempts--
                            schedule(ticket, 1050L)
                        } else if (packet && code == ERROR_TAKE_SCREENSHOT_INTERNAL_ERROR) {
                            retryPacket(ticket, false)
                        } else if (!packet && attempts < 2 && code == ERROR_TAKE_SCREENSHOT_INTERVAL_TIME_SHORT && isDetail()) {
                            schedule(ticket, 1050L)
                        }
                        AutobkStore(this@AutobkAccessibilityService).log("OCR_ERR")
                    }
                }
            }
            try {
                if (Build.VERSION.SDK_INT >= 34) takeScreenshotOfWindow(windowId, ocrExecutor, callback)
                else takeScreenshot(Display.DEFAULT_DISPLAY, ocrExecutor, callback)
            } catch (_: RuntimeException) {
                callback.onFailure(ERROR_TAKE_SCREENSHOT_INTERNAL_ERROR)
            }
        }, delay)
    }

    private fun collectText(
        node: AccessibilityNodeInfo?,
        out: MutableList<String>?,
        depth: Int,
        count: IntArray,
        refresh: Boolean,
        shared: Boolean,
    ) {
        if (node == null || depth > MAX_DEPTH || count[0] >= MAX_NODES) return
        val index = count[0]++
        val clsName = node.className?.toString() ?: ""
        val alipayWebView = shared && foreground == ParsedRecord.PKG_ALIPAY && clsName == "com.alipay.mywebview.sdk.WebView"
        if (refresh && (if (shared) index == 0 || alipayWebView || clsName == "android.webkit.WebView" else index < 32) && !node.refresh()) {
            return
        }
        if (alipayWebView && !refresh && out != null && node.childCount == 0 && !waitingForBill) {
            node.findAccessibilityNodeInfosByText("支付时间")?.forEach { it.recycle() }
        }
        if (node.isPassword || ((shared || manualBill) && node.isEditable)) {
            inputPresent = true
            return
        }
        if (shared && node.packageName != null && !foreground.contentEquals(node.packageName)) return
        val readable = out != null && (!shared || node.isVisibleToUser)
        val text = if (readable) node.text else null
        if (alipayWebView && readable) alipayWebContent = true
        if (shared && foreground == ParsedRecord.PKG_ALIPAY && node.isVisibleToUser &&
            clsName == "android.widget.TextView" &&
            node.viewIdResourceName == BillTrigger.ALIPAY_TITLE_ID &&
            BillTrigger.detailTitle(text)) nativeTitle = true
        if (!text.isNullOrEmpty()) {
            val s = text.toString().trim()
            if (s.isNotEmpty()) out?.add(s)
        } else if (readable) {
            val desc = node.contentDescription
            if (!desc.isNullOrEmpty()) {
                val s = desc.toString().trim()
                if (s.isNotEmpty()) out?.add(s)
            }
        }
        val children = node.childCount
        var i = 0
        while (i < children && count[0] < MAX_NODES) {
            val child = node.getChild(i++)
            if (child != null) {
                try { collectText(child, out, depth + 1, count, refresh, shared) }
                finally { runCatching { child.recycle() } }
            }
        }
    }

    private fun boundWindowListed(): Boolean {
        val wins = windows ?: return false
        var found = false
        for (w in wins) {
            if (w == null) continue
            try {
                if (w.id == windowId && w.type == AccessibilityWindowInfo.TYPE_APPLICATION) found = true
            } finally {
                w.recycle()
            }
        }
        return found
    }

    private fun awaitBillWindow(ticket: Long, attempt: Int) {
        if (ticket != generation || !manualBill) return
        if (valid(ticket)) {
            AutobkStore(this).log("BILL_MANUAL")
            schedule(ticket, 0L)
        } else if (attempt < 8 && !locked()) {
            mainHandler.postDelayed({ awaitBillWindow(ticket, attempt + 1) }, 200L)
        } else {
            finishManual("未能确认原账单窗口，请分享账单截图补记")
        }
    }

    private fun finishManual(message: String) {
        manualBill = false
        scheduled = false
        attempts = 2
        Toast.makeText(this, message, Toast.LENGTH_SHORT).show()
    }

    companion object {
        private const val MAX_NODES = 260
        private const val MAX_DEPTH = 22
        private const val NODE_PARSE_COOLDOWN_MS = 250L
        private val DETAIL_RECHECK_MS = longArrayOf(90, 210, 340, 480, 630, 800, 1020, 1320, 2100)
        private const val BILL_QUIET_MS = 45L
        private const val DETAIL_REARM_MS = 4000L
        private val PACKET_RECHECK_MS = longArrayOf(100, 350, 710, 1250, 2600)
        private val PACKET_BLOCKED_MS = longArrayOf(90, 170, 380, 850)
        private val PAY_RECOVERY_RECHECK_MS = longArrayOf(150, 320, 520, 760, 1050, 1450, 2000, 3000, 5000, 8000)
        private const val DEFERRED_PAY_TTL_MS = 30_000L
        private const val DRAFT_CONFIRM_GRACE_MS = 450L
        private const val BIO_CHAIN_NOTIFY_GRACE_MS = 1200L
        private const val BIO_CHAIN_NO_NOTIFY_GRACE_MS = 280L
        private const val SUSPENDED_WATCHDOG_MS = 250L
        private const val SUSPENDED_TTL_MS = 20_000L
        private const val TRY_RESUME_THROTTLE_MS = 120L
        private val SENSITIVE_PATTERN = Regex("密码|指纹|面容|验证码|立即支付|立即付款|确认付款|塞钱进红包")

        @Volatile private var instance: AutobkAccessibilityService? = null

        fun isConnected(): Boolean = instance != null

        fun refreshServiceConfig() {
            instance?.applyWhitelistConfig()
        }

        fun requestBillFromTile(): Boolean {
            val svc = instance ?: return false
            if (!svc.serviceActive || svc.locked() || ConfirmOverlayManager.isShowing()) return false
            if (!CapturePolicy.billDetail(svc.foreground, svc.scene) || !svc.boundWindowListed()) {
                if (svc.walletWatch == null) svc.walletWatch = WechatBillWatch(svc, svc.ocrExecutor)
                if (svc.walletWatch?.requestManual() != true) return false
                if (Build.VERSION.SDK_INT >= 31) svc.performGlobalAction(GLOBAL_ACTION_DISMISS_NOTIFICATION_SHADE)
                return true
            }
            val cfg = AutobkConfig(svc)
            if (!cfg.isOcrCaptureEnabled || svc.foreground !in cfg.getWhitelistPackages() || !cfg.trusted(svc.foreground)) {
                return false
            }
            svc.resetVisit()
            svc.manualBill = true
            svc.billEventUptime = SystemClock.uptimeMillis()
            svc.scheduled = true
            val ticket = svc.generation
            if (Build.VERSION.SDK_INT >= 31) svc.performGlobalAction(GLOBAL_ACTION_DISMISS_NOTIFICATION_SHADE)
            svc.mainHandler.postDelayed({ svc.awaitBillWindow(ticket, 0) }, 350L)
            return true
        }

        fun sensitive(lines: List<String>?): Boolean =
            lines?.any { SENSITIVE_PATTERN.containsMatchIn(it) } == true

        fun physicalDisplayBounds(ctx: Context): Rect {
            if (Build.VERSION.SDK_INT >= 30) {
                val wm = ctx.getSystemService(WindowManager::class.java)
                if (wm != null) {
                    val max = wm.maximumWindowMetrics.bounds
                    if (max.width() > 0 && max.height() > 0) return max
                }
            }
            val dm = ctx.resources.displayMetrics
            return Rect(0, 0, dm.widthPixels, dm.heightPixels)
        }

        fun copyFrame(result: ScreenshotResult): Bitmap? {
            if (Build.VERSION.SDK_INT < 30) return null
            return try {
                result.hardwareBuffer.use { hb ->
                    val hardware = runCatching { Bitmap.wrapHardwareBuffer(hb, result.colorSpace) }.getOrNull()
                        ?: runCatching { Bitmap.wrapHardwareBuffer(hb, null) }.getOrNull()
                        ?: return null
                    try {
                        hardware.copy(Bitmap.Config.ARGB_8888, false)
                    } finally {
                        hardware.recycle()
                    }
                }
            } catch (_: RuntimeException) {
                null
            }
        }
    }
}
