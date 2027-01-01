package dev.sierror.ledger.autobk

import android.accessibilityservice.AccessibilityService
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.graphics.PixelFormat
import android.net.Uri
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.os.SystemClock
import android.provider.Settings
import android.view.Gravity
import android.view.View
import android.view.WindowManager
import android.widget.FrameLayout
import android.widget.Toast
import dev.sierror.ledger.AppGate

/**
 * Presents the Ledger-styled confirmation card over payment apps when permitted,
 * gracefully degrading to an interactive notification otherwise, while respecting AppGate lock policy.
 */
internal object ConfirmOverlayManager {
    private const val CHANNEL_ID = "ledger_autobk_confirm"
    private val MAIN = Handler(Looper.getMainLooper())
    @Volatile private var currentView: View? = null
    @Volatile private var currentWm: WindowManager? = null
    @Volatile private var lastUiInteractionMs = 0L
    @Volatile private var lastDispatchedUptimeMs = 0L
    @Volatile private var lastDispatchedPkg = ""

    fun interface OverlayBlockedCallback {
        fun onOverlayBlocked(candidate: ParsedRecord)
    }

    fun isShowing(): Boolean = currentView != null

    fun wasDispatchedRecently(pkg: String?, withinMs: Long): Boolean {
        if (pkg == null || pkg != lastDispatchedPkg || lastDispatchedUptimeMs <= 0L) return false
        val delta = SystemClock.uptimeMillis() - lastDispatchedUptimeMs
        return delta in 0L..withinMs
    }

    fun markUiInteraction() {
        lastUiInteractionMs = SystemClock.elapsedRealtime()
    }

    fun dispatchCandidate(
        context: Context,
        record: ParsedRecord?,
        cfg: AutobkConfig,
        store: AutobkStore,
        detailEventUptime: Long = 0L,
        bill: Boolean = false,
        onBlocked: OverlayBlockedCallback? = null,
    ) {
        if (record == null || record.sourcePkg !in cfg.getWhitelistPackages() || !cfg.trusted(record.sourcePkg)) return
        if ((record.channel == ParsedRecord.CH_OCR && !cfg.isOcrCaptureEnabled) ||
            (record.channel == ParsedRecord.CH_NOTIFICATION && !cfg.isNotifyCaptureEnabled) ||
            (record.channel == ParsedRecord.CH_ACCESSIBILITY && !cfg.isNodeCaptureEnabled)) return

        val windowMs = cfg.dedupWindowSeconds * 1000L
        val decision = SharedDedup.INSTANCE.evaluateAt(
            record, windowMs, cfg.isDupConfirmEnabled, isShowing(), SystemClock.elapsedRealtime()
        )
        if (decision == DedupCache.Decision.SKIP_TRADE_NO ||
            decision == DedupCache.Decision.SKIP_BURST ||
            decision == DedupCache.Decision.SKIP_WINDOW) {
            store.log("DEDUP")
            return
        }

        if (bill && record.tradeNo.isNotEmpty() && store.reconcileBookedBill(record)) {
            SharedDedup.INSTANCE.recordTradeNo(record, SystemClock.elapsedRealtime())
            store.log("PAY_RECONCILED")
            return
        }

        val resolvedAccount = record.accountId.ifEmpty { cfg.defaultAccountFor(record.sourcePkg) }
        val possibleDup = (decision == DedupCache.Decision.POSSIBLE_DUPLICATE) ||
            store.hasSimilar(record, windowMs)
        val candidate = record.withAccountId(resolvedAccount).withPossibleDuplicate(possibleDup)
        lastDispatchedPkg = candidate.sourcePkg
        lastDispatchedUptimeMs = SystemClock.uptimeMillis()
        store.log(if (possibleDup) "HIT_DUP" else "HIT")

        if (cfg.isPopupConfirmMode || possibleDup || !CapturePolicy.mayAutoCommit(candidate)) {
            showConfirm(context, candidate, detailEventUptime, bill, onBlocked)
        } else {
            if (!store.upsert(candidate)) {
                SharedDedup.INSTANCE.clear()
                MAIN.post { Toast.makeText(context, "记录保存失败，请手工核对", Toast.LENGTH_LONG).show() }
                return
            }
            val res = store.approveRecord(candidate, learn = false)
            if (res.success) {
                SharedDedup.INSTANCE.markSettled(candidate)
            } else {
                postConfirmNotification(context.applicationContext, candidate.withStatus(ParsedRecord.STATUS_FAILED))
            }
        }
    }

    fun showConfirm(
        context: Context,
        record: ParsedRecord,
        detailEventUptime: Long = 0L,
        bill: Boolean = false,
        onBlocked: OverlayBlockedCallback? = null,
    ) {
        val isA11y = context is AccessibilityService
        val overlayCtx = if (isA11y) context else context.applicationContext
        val appCtx = context.applicationContext
        val store = AutobkStore(appCtx)
        if (!store.upsert(record)) {
            SharedDedup.INSTANCE.clear()
            MAIN.post { Toast.makeText(appCtx, "待确认记录保存失败，请手动核对", Toast.LENGTH_LONG).show() }
            return
        }
        AutobkStore.notifyBridge()

        // When Ledger's AppGate lock is enabled, avoid flashing sensitive overlay amounts outside Ledger;
        // instead post a private-content notification or wait until user reviews inside unlocked Ledger.
        if (AppGate.enabled(appCtx)) {
            postConfirmNotification(appCtx, record)
            return
        }

        if (isA11y || canDrawOverlays(appCtx)) {
            MAIN.post {
                if (isShowing() || !showOverlayCard(overlayCtx, record, isA11y, detailEventUptime, bill)) {
                    postConfirmNotification(appCtx, record)
                    onBlocked?.onOverlayBlocked(record)
                }
            }
        } else {
            postConfirmNotification(appCtx, record)
            onBlocked?.onOverlayBlocked(record)
        }
    }

    fun canDrawOverlays(context: Context): Boolean = Settings.canDrawOverlays(context)

    fun dismissOverlay() {
        if (Looper.myLooper() == Looper.getMainLooper()) dismissOverlayNow()
        else MAIN.post { dismissOverlayNow() }
    }

    private fun dismissOverlayNow() {
        val view = currentView
        val wm = currentWm
        if (view != null && wm != null) {
            runCatching { wm.removeView(view) }
        }
        currentView = null
        currentWm = null
        markUiInteraction()
    }

    private fun showOverlayCard(
        ctx: Context,
        record: ParsedRecord,
        useA11yOverlay: Boolean,
        detailEventUptime: Long,
        bill: Boolean,
    ): Boolean {
        return try {
            dismissOverlayNow()
            val wm = ctx.getSystemService(Context.WINDOW_SERVICE) as? WindowManager ?: return false
            val store = AutobkStore(ctx)
            val card = ConfirmUiBuilder.buildCard(ctx, record, object : ConfirmUiBuilder.Listener {
                override fun onConfirm(edited: ParsedRecord, onFailure: Runnable) {
                    val res = store.approveRecord(edited, learn = true)
                    if (res.success) {
                        SharedDedup.INSTANCE.markSettled(edited)
                        dismissOverlay()
                        Toast.makeText(ctx, res.message(edited), Toast.LENGTH_SHORT).show()
                    } else {
                        onFailure.run()
                        Toast.makeText(ctx, "记账失败：${res.error}", Toast.LENGTH_LONG).show()
                    }
                }

                override fun onIgnore(r: ParsedRecord) {
                    dismissOverlay()
                    if (store.transitionPendingStatus(r.id, ParsedRecord.STATUS_IGNORED)) {
                        SharedDedup.INSTANCE.markSettled(r)
                        store.log("UI")
                    }
                }

                override fun onDefer(r: ParsedRecord) {
                    dismissOverlay()
                    if (store.transitionPendingStatus(r.id, ParsedRecord.STATUS_PENDING)) {
                        postConfirmNotification(ctx, r)
                    }
                }
            })

            val wrapper = FrameLayout(ctx).apply {
                val pad = ConfirmUiBuilder.dp(ctx, 14)
                clipToPadding = false
                setPadding(pad, pad, pad, pad)
                addView(card, FrameLayout.LayoutParams(FrameLayout.LayoutParams.MATCH_PARENT, FrameLayout.LayoutParams.WRAP_CONTENT))
            }

            val width = if (Build.VERSION.SDK_INT >= 30) {
                minOf(wm.currentWindowMetrics.bounds.width(), ConfirmUiBuilder.dp(ctx, 500))
            } else {
                minOf(ctx.resources.displayMetrics.widthPixels, ConfirmUiBuilder.dp(ctx, 500))
            }
            val type = if (useA11yOverlay) WindowManager.LayoutParams.TYPE_ACCESSIBILITY_OVERLAY
            else WindowManager.LayoutParams.TYPE_APPLICATION_OVERLAY

            val lp = WindowManager.LayoutParams(
                width,
                WindowManager.LayoutParams.WRAP_CONTENT,
                type,
                WindowManager.LayoutParams.FLAG_NOT_TOUCH_MODAL,
                PixelFormat.TRANSLUCENT,
            ).apply {
                gravity = Gravity.BOTTOM or Gravity.CENTER_HORIZONTAL
                softInputMode = WindowManager.LayoutParams.SOFT_INPUT_ADJUST_RESIZE
            }

            val measure = detailEventUptime > 0L && (bill || record.isPacket()) && AutobkConfig(ctx).isDebugLogEnabled
            if (measure) lp.flags = lp.flags or WindowManager.LayoutParams.FLAG_HARDWARE_ACCELERATED
            wm.addView(wrapper, lp)
            if (measure && Build.VERSION.SDK_INT >= 29) {
                wrapper.viewTreeObserver.registerFrameCommitCallback {
                    store.logDetailFrame(bill, SystemClock.uptimeMillis() - detailEventUptime)
                }
            }
            currentView = wrapper
            currentWm = wm
            store.log("UI")
            true
        } catch (_: Throwable) {
            AutobkStore(ctx).log("UI_ERR")
            false
        }
    }

    @Suppress("DEPRECATION")
    fun postConfirmNotification(ctx: Context, record: ParsedRecord) {
        val nm = ctx.getSystemService(Context.NOTIFICATION_SERVICE) as? NotificationManager ?: return
        if (!nm.areNotificationsEnabled()) return
        ensureChannel(nm)

        val rawHash = record.id.hashCode() and 0x7FFFFFFF
        val notifyId = if (rawHash == 0) 1 else rawHash
        val flags = PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        val encodedId = Uri.encode(record.id)

        val openIntent = Intent(ctx, ConfirmDialogActivity::class.java).apply {
            data = Uri.parse("ledger://confirm/$encodedId/open")
            putExtra(ConfirmDialogActivity.EXTRA_RECORD_ID, record.id)
            addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TOP)
        }
        val contentPi = PendingIntent.getActivity(ctx, notifyId, openIntent, flags)

        val ignoreIntent = Intent(ctx, ConfirmActionReceiver::class.java).apply {
            action = ConfirmActionReceiver.ACTION_IGNORE
            data = Uri.parse("ledger://confirm/$encodedId/ignore")
            putExtra(ConfirmActionReceiver.EXTRA_RECORD_ID, record.id)
            putExtra(ConfirmActionReceiver.EXTRA_NOTIFY_ID, notifyId)
        }
        val ignorePi = PendingIntent.getBroadcast(ctx, notifyId, ignoreIntent, flags)

        val masked = AppGate.enabled(ctx) || AutobkConfig(ctx).isAmountHidden()
        val title = if (masked) {
            "Ledger · 有待确认的自动记账"
        } else {
            (if (record.possibleDuplicate) "疑似重复 · " else "") +
                "${record.sourceName} ${ParsedRecord.typeLabel(record.type)} ¥${record.amountYuanString()}"
        }
        val text = if (masked) {
            "点按打开 Ledger 核对并入账"
        } else {
            (if (record.title.isEmpty()) "" else "${record.title} · ") +
                "${ParsedRecord.categoryLabel(record.category)} · ${ParsedRecord.channelLabel(record.channel)}" +
                if (record.possibleDuplicate) "（近期有同金额记录，请确认）" else "（点击编辑或确认）"
        }

        val nb = if (Build.VERSION.SDK_INT >= 26) Notification.Builder(ctx, CHANNEL_ID)
        else Notification.Builder(ctx)
        nb.setSmallIcon(dev.sierror.ledger.R.drawable.ic_bill_reminder)
            .setContentTitle(title)
            .setContentText(text)
            .setAutoCancel(true)
            .setContentIntent(contentPi)
            .setCategory(Notification.CATEGORY_MESSAGE)
            .setVisibility(Notification.VISIBILITY_PRIVATE)
        if (!masked) {
            nb.addAction(0, "核对入账", contentPi)
            nb.addAction(0, "忽略", ignorePi)
        }
        runCatching { nm.notify(notifyId, nb.build()) }
    }

    private fun ensureChannel(nm: NotificationManager) {
        if (Build.VERSION.SDK_INT < 26) return
        val ch = NotificationChannel(CHANNEL_ID, "Ledger 自动记账确认", NotificationManager.IMPORTANCE_HIGH).apply {
            description = "检测到微信/支付宝交易后弹出确认通知"
            enableVibration(true)
        }
        nm.createNotificationChannel(ch)
    }
}
