package dev.sierror.ledger.autobk

import android.app.Activity
import android.app.NotificationManager
import android.content.ComponentName
import android.content.Intent
import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.Paint
import android.graphics.Typeface
import android.net.Uri
import android.os.Build
import android.os.PowerManager
import android.provider.Settings
import dev.sierror.ledger.PaymentListener
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import org.json.JSONArray
import org.json.JSONObject

/** MethodChannel adapter exposing the native auto-bookkeeping engine to Ledger's Flutter UI. */
internal class AutobkHost(
    private val activity: Activity,
    private val unlocked: () -> Boolean,
) {
    private val app = activity.applicationContext
    private val cfg = AutobkConfig(app)
    private val store = AutobkStore(app)
    @Volatile private var preview: ParsedRecord? = null

    fun handle(call: MethodCall, reply: MethodChannel.Result): Boolean {
        when (call.method) {
            "autobkState" -> reply.success(buildState())
            "autobkSet" -> {
                val key = call.argument<String>("key") ?: ""
                val enabled = call.argument<Boolean>("value") == true
                applyToggle(key, enabled)
                activity.runOnUiThread { AutobkAccessibilityService.refreshServiceConfig() }
                reply.success(buildState())
            }
            "autobkApproveSource" -> {
                val pkg = when (call.arguments as? String) {
                    "wx" -> ParsedRecord.PKG_WECHAT
                    "ali" -> ParsedRecord.PKG_ALIPAY
                    else -> ""
                }
                val ok = cfg.approveInstalled(pkg)
                if (ok) {
                    if (pkg == ParsedRecord.PKG_WECHAT) cfg.isWeChatAllowed = true
                    else if (pkg == ParsedRecord.PKG_ALIPAY) cfg.isAlipayAllowed = true
                    activity.runOnUiThread { AutobkAccessibilityService.refreshServiceConfig() }
                }
                reply.success(ok)
            }
            "autobkSetSeconds" -> {
                val n = (call.arguments as? Number)?.toInt() ?: 10
                cfg.dedupWindowSeconds = n
                reply.success(cfg.dedupWindowSeconds)
            }
            "autobkSetAccount" -> {
                val source = call.argument<String>("source") ?: ""
                val accountId = call.argument<String>("accountId") ?: ""
                cfg.setDefaultAccountFor(source, accountId)
                reply.success(null)
            }
            "autobkSyncCatalog" -> {
                val json = call.arguments as? String ?: ""
                cfg.syncCatalog(json)
                reply.success(null)
            }
            "autobkPermission" -> {
                openPermission(call.arguments as? String ?: "")
                reply.success(true)
            }
            "autobkHistory" -> {
                val arr = JSONArray()
                for (r in store.loadAll()) {
                    arr.put(JSONObject().apply {
                        put("id", r.id)
                        put("title", r.title)
                        put("merchant", r.merchant)
                        put("source", r.sourceName)
                        put("sourcePkg", r.sourcePkg)
                        put("type", r.type)
                        put("amountFen", r.amountFen)
                        put("time", r.timestampMs)
                        put("channel", ParsedRecord.channelLabel(r.channel))
                        put("status", r.status)
                        put("category", r.category)
                        put("categoryLabel", ParsedRecord.categoryLabel(r.category))
                        put("accountId", r.accountId)
                        put("toAccountId", r.toAccountId)
                        put("note", r.note)
                        put("tradeNo", r.tradeNo)
                        put("dup", r.possibleDuplicate)
                    })
                }
                reply.success(arr.toString())
            }
            "autobkDrainApproved" -> {
                if (!unlocked()) { reply.success("[]"); return true }
                val arr = JSONArray()
                for (r in store.loadApproved()) {
                    val obj = JSONObject()
                    for ((k, v) in r.toMap()) obj.put(k, v)
                    arr.put(obj)
                }
                reply.success(arr.toString())
            }
            "autobkAck" -> {
                val saved = (call.argument<List<*>>("saved") ?: emptyList<Any>()).mapNotNull { it as? String }
                val failed = (call.argument<List<*>>("failed") ?: emptyList<Any>()).mapNotNull { it as? String }
                store.acknowledge(saved, failed)
                reply.success(null)
            }
            "autobkReview" -> {
                val id = call.arguments as? String ?: ""
                val p = preview
                if (p != null && p.id == id) {
                    store.upsert(p)
                    preview = null
                }
                val found = store.findById(id)
                if (found != null && unlocked()) {
                    activity.runOnUiThread {
                        activity.startActivity(
                            Intent(activity, ConfirmDialogActivity::class.java)
                                .putExtra(ConfirmDialogActivity.EXTRA_RECORD_ID, id)
                        )
                    }
                    reply.success(true)
                } else {
                    reply.success(false)
                }
            }
            "autobkIgnore" -> {
                val id = call.arguments as? String ?: ""
                val ok = store.transitionPendingStatus(id, ParsedRecord.STATUS_IGNORED)
                if (ok) {
                    store.findById(id)?.let { SharedDedup.INSTANCE.markSettled(it) }
                }
                reply.success(ok)
            }
            "autobkRules" -> {
                val accountsById = cfg.accounts().associate { it.id to it.name }
                val catsById = (cfg.categories(ParsedRecord.TYPE_EXPENSE) + cfg.categories(ParsedRecord.TYPE_INCOME))
                    .associate { it.id to it.name }
                val arr = JSONArray()
                for ((key, r) in cfg.loadAllMerchantRules()) {
                    val parts = key.split("|", limit = 3)
                    val scope = if (parts.size == 3) ParsedRecord.sourceDisplayName(parts[0]) else "通用"
                    val name = if (parts.size == 3) parts[2] else key
                    arr.put(JSONObject().apply {
                        put("key", key)
                        put("title", r.titleAlias.ifEmpty { name })
                        put("category", catsById[r.category] ?: ParsedRecord.categoryLabel(r.category))
                        put("account", accountsById[r.accountId] ?: "")
                        put("scope", scope)
                    })
                }
                reply.success(arr.toString())
            }
            "autobkLogs" -> reply.success(store.readLogs())
            "autobkClear" -> {
                val kind = call.argument<String>("kind") ?: ""
                val key = call.argument<String>("key") ?: ""
                when (kind) {
                    "rules" -> cfg.clearMerchantRules()
                    "rule" -> cfg.deleteMerchantRule(key)
                    "logs" -> store.clearLogs()
                    "history" -> store.clearAllRecords()
                }
                reply.success(null)
            }
            "autobkTestText" -> {
                val text = call.argument<String>("text") ?: ""
                val alipay = call.argument<Boolean>("alipay") == true
                val pkg = if (alipay) ParsedRecord.PKG_ALIPAY else ParsedRecord.PKG_WECHAT
                val r = RuleEngine(cfg.getMerchantMemory(pkg)).parse(
                    CaptureEvent(pkg, "selftest", text.split(Regex("\\r?\\n")), ParsedRecord.CH_ACCESSIBILITY, System.currentTimeMillis()),
                    setOf(pkg),
                )
                preview = r
                reply.success(testResultMap(r, "文本识别"))
            }
            "autobkTestOcr" -> {
                val bmp = Bitmap.createBitmap(720, 420, Bitmap.Config.ARGB_8888)
                val c = Canvas(bmp)
                c.drawColor(Color.WHITE)
                val p = Paint(Paint.ANTI_ALIAS_FLAG)
                p.color = Color.rgb(7, 193, 96); p.textSize = 42f; p.typeface = Typeface.DEFAULT_BOLD
                c.drawText("支付成功", 270f, 95f, p)
                p.color = Color.DKGRAY; p.textSize = 36f; c.drawText("瑞幸咖啡", 285f, 175f, p)
                p.textSize = 64f; c.drawText("¥23.50", 240f, 270f, p)
                p.textSize = 26f; c.drawText("交易单号: 420000999920261224", 150f, 345f, p)
                AutobkOcrEngine.recognize(app, bmp, true) { lines, elapsed, error ->
                    if (error != null) {
                        reply.success(mapOf("info" to "离线 OCR", "label" to "OCR 自检失败：$error"))
                    } else {
                        val r = RuleEngine(cfg.getMerchantMemory(ParsedRecord.PKG_WECHAT)).parse(
                            CaptureEvent(ParsedRecord.PKG_WECHAT, "selftest", lines, ParsedRecord.CH_OCR, System.currentTimeMillis()),
                            setOf(ParsedRecord.PKG_WECHAT),
                        )
                        preview = r
                        reply.success(testResultMap(r, "离线 OCR · $elapsed ms\n${lines.joinToString("\n")}"))
                    }
                }
            }
            else -> return false
        }
        return true
    }

    private fun testResultMap(r: ParsedRecord?, info: String): Map<String, Any> = if (r != null) {
        mapOf(
            "id" to r.id,
            "info" to info,
            "label" to "${r.sourceName} · ${ParsedRecord.typeLabel(r.type)} ¥${r.amountYuanString()} · ${ParsedRecord.categoryLabel(r.category)} ${r.title}",
        )
    } else {
        mapOf("info" to info, "label" to "没有识别到完整的交易信息")
    }

    private fun applyToggle(key: String, enabled: Boolean) {
        when (key) {
            "enabled" -> cfg.isEnabled = enabled
            "wx" -> cfg.isWeChatAllowed = enabled
            "ali" -> cfg.isAlipayAllowed = enabled
            "nodes" -> cfg.isNodeCaptureEnabled = enabled
            "notify" -> cfg.isNotifyCaptureEnabled = enabled
            "ocr" -> cfg.isOcrCaptureEnabled = enabled
            "walletCompat" -> cfg.walletCompat = enabled
            "walletSession" -> cfg.walletSession = enabled
            "popup" -> cfg.isPopupConfirmMode = enabled
            "duplicate" -> cfg.isDupConfirmEnabled = enabled
            "log" -> cfg.isDebugLogEnabled = enabled
        }
    }

    private fun buildState(): Map<String, Any> {
        val nm = app.getSystemService(NotificationManager::class.java)
        val listenerGranted = if (Build.VERSION.SDK_INT >= 27) {
            nm?.isNotificationListenerAccessGranted(ComponentName(app, PaymentListener::class.java)) == true
        } else {
            Settings.Secure.getString(app.contentResolver, "enabled_notification_listeners")
                ?.split(':')?.any { ComponentName.unflattenFromString(it) == ComponentName(app, PaymentListener::class.java) } == true
        }
        val power = app.getSystemService(PowerManager::class.java)?.isIgnoringBatteryOptimizations(app.packageName) == true
        return mapOf(
            "enabled" to cfg.isEnabled,
            "wx" to cfg.isWeChatAllowed,
            "ali" to cfg.isAlipayAllowed,
            "wxVersion" to cfg.installedVersion(ParsedRecord.PKG_WECHAT),
            "aliVersion" to cfg.installedVersion(ParsedRecord.PKG_ALIPAY),
            "wxTrusted" to cfg.trusted(ParsedRecord.PKG_WECHAT),
            "aliTrusted" to cfg.trusted(ParsedRecord.PKG_ALIPAY),
            "wxAccount" to cfg.defaultAccountFor(ParsedRecord.PKG_WECHAT),
            "aliAccount" to cfg.defaultAccountFor(ParsedRecord.PKG_ALIPAY),
            "connected" to PaymentListener.isConnected,
            "nodes" to cfg.isNodeCaptureEnabled,
            "notify" to cfg.isNotifyCaptureEnabled,
            "ocr" to cfg.isOcrCaptureEnabled,
            "ocrSupported" to (Build.VERSION.SDK_INT >= 30),
            "walletCompat" to cfg.walletCompat,
            "walletSession" to cfg.walletSession,
            "usage" to cfg.usageAllowed(),
            "popup" to cfg.isPopupConfirmMode,
            "duplicate" to cfg.isDupConfirmEnabled,
            "seconds" to cfg.dedupWindowSeconds,
            "log" to cfg.isDebugLogEnabled,
            "a11y" to AutobkAccessibilityService.isConnected(),
            "overlay" to Settings.canDrawOverlays(app),
            "listener" to listenerGranted,
            "post" to (nm?.areNotificationsEnabled() == true),
            "power" to power,
            "rules" to cfg.loadAllMerchantRules().size,
            "pending" to store.loadPending().size,
            "approved" to store.loadApproved().size,
            "ready" to cfg.isPersonalReady(),
        )
    }

    private fun openPermission(key: String) {
        activity.runOnUiThread {
            val uri = Uri.parse("package:${activity.packageName}")
            val intent = when (key) {
                "a11y" -> Intent(Settings.ACTION_ACCESSIBILITY_SETTINGS)
                "usage" -> Intent(Settings.ACTION_USAGE_ACCESS_SETTINGS, uri).let { i ->
                    if (i.resolveActivity(activity.packageManager) == null) Intent(Settings.ACTION_USAGE_ACCESS_SETTINGS) else i
                }
                "listener" -> if (Build.VERSION.SDK_INT >= 30) {
                    Intent(Settings.ACTION_NOTIFICATION_LISTENER_DETAIL_SETTINGS)
                        .putExtra(Settings.EXTRA_NOTIFICATION_LISTENER_COMPONENT_NAME, ComponentName(activity, PaymentListener::class.java).flattenToString())
                } else Intent(Settings.ACTION_NOTIFICATION_LISTENER_SETTINGS)
                "overlay" -> Intent(Settings.ACTION_MANAGE_OVERLAY_PERMISSION, uri)
                "post" -> Intent(Settings.ACTION_APP_NOTIFICATION_SETTINGS).putExtra(Settings.EXTRA_APP_PACKAGE, activity.packageName)
                "power" -> Intent(Settings.ACTION_REQUEST_IGNORE_BATTERY_OPTIMIZATIONS, uri)
                else -> return@runOnUiThread
            }
            try {
                activity.startActivity(intent)
            } catch (_: Exception) {
                runCatching { activity.startActivity(Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS, uri)) }
            }
        }
    }
}
