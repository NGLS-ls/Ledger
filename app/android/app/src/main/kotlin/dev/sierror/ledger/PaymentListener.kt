package dev.sierror.ledger

import android.app.Notification
import android.app.NotificationManager
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.content.pm.ApplicationInfo
import android.os.Build
import android.os.Process
import android.provider.Settings
import android.service.notification.NotificationListenerService
import android.service.notification.StatusBarNotification
import dev.sierror.ledger.autobk.AutobkConfig
import dev.sierror.ledger.autobk.AutobkStore
import dev.sierror.ledger.autobk.ConfirmOverlayManager
import dev.sierror.ledger.autobk.RuleEngine
import org.json.JSONArray
import org.json.JSONObject
import java.nio.charset.StandardCharsets
import java.security.MessageDigest

class PaymentListener : NotificationListenerService() {
    companion object {
        @Volatile var isConnected = false
            private set
        private val seenTokens = LinkedHashSet<String>()
        private val hasDigit = Regex("\\d")
    }

    override fun onListenerConnected() {
        super.onListenerConnected()
        isConnected = true
        AutobkStore(this).log("NOTIFY")
    }

    override fun onListenerDisconnected() {
        super.onListenerDisconnected()
        isConnected = false
    }

    override fun onDestroy() {
        isConnected = false
        super.onDestroy()
    }

    override fun onNotificationPosted(sbn: StatusBarNotification) {
        val pkg = sbn.packageName
        if (pkg != PaymentParser.WX && pkg != PaymentParser.ALI) return
        val n = sbn.notification
        if (n.flags and (Notification.FLAG_GROUP_SUMMARY or Notification.FLAG_ONGOING_EVENT) != 0) return

        // Route to enhanced auto-bookkeeping engine when enabled and trusted for this source;
        // otherwise fall through cleanly to Ledger's built-in PaymentBuffer pipeline.
        val autobkCfg = AutobkConfig(this)
        if (autobkCfg.isEnabled && autobkCfg.isNotifyCaptureEnabled &&
            pkg in autobkCfg.getWhitelistPackages() && autobkCfg.trusted(pkg)) {
            if (handleAutobkNotification(sbn, pkg, n, autobkCfg)) return
        }

        if (!PaymentBuffer.enabled(this, pkg)) return
        runCatching {
            val title = n.extras.getCharSequence(Notification.EXTRA_TITLE)?.toString() ?: return
            val body = (n.extras.getCharSequence(Notification.EXTRA_BIG_TEXT)
                ?: n.extras.getCharSequence(Notification.EXTRA_TEXT))?.toString() ?: return
            // Contacts can share the display name of a payment service.
            // Never automatically post a conversation or message notification.
            val message = n.category == Notification.CATEGORY_MESSAGE ||
                n.extras.containsKey(Notification.EXTRA_MESSAGES) ||
                (Build.VERSION.SDK_INT >= 26 && n.shortcutId != null)
            val row = PaymentParser.parse(pkg, title, body, message) ?: return
            if (sbn.postTime <= 0 || sbn.postTime > System.currentTimeMillis() + 60_000L) return
            PaymentBuffer.offer(this, PaymentParser.id(sbn.key, sbn.postTime, row), sbn.postTime, row)
        }
    }

    private fun handleAutobkNotification(
        sbn: StatusBarNotification,
        pkg: String,
        n: Notification,
        cfg: AutobkConfig,
    ): Boolean {
        if (Process.myUserHandle() != sbn.user) return false
        if (Build.VERSION.SDK_INT >= 29 && !isTrustedOpPkg(pkg, sbn.opPkg)) return false
        val expectedUid = runCatching { packageManager.getPackageUid(pkg, 0) }.getOrNull() ?: return false
        if (Build.VERSION.SDK_INT >= 29 && expectedUid != sbn.uid) return false
        val extras = n.extras ?: return true
        val title = extras.getCharSequence(Notification.EXTRA_TITLE)?.toString()?.trim().orEmpty()
        val big = extras.getCharSequence(Notification.EXTRA_BIG_TEXT)
        val text = extras.getCharSequence(Notification.EXTRA_TEXT)
        val body = (if (!big.isNullOrEmpty()) big else text)?.toString()?.trim().orEmpty()
        val token = sha256("${sbn.key}|${sbn.postTime}")
        synchronized(seenTokens) {
            if (token in seenTokens) return true
        }
        val record = RuleEngine(cfg.getMerchantMemory(pkg))
            .parseNotification(pkg, title, body, System.currentTimeMillis(), cfg.getWhitelistPackages())
        val store = AutobkStore(this)
        if (record == null) {
            if (cfg.isDebugLogEnabled && (title.contains("支付") || title.contains("收款") ||
                    title.contains("交易") || title.contains("退款") ||
                    title.contains("支付宝") || title.contains("服务通知") ||
                    body.contains("动账") || body.contains("支出") || body.contains("退款") ||
                    body.contains("花呗") || body.contains("余额宝"))) {
                store.log(if (hasDigit.containsMatchIn(title + body)) "NOTIFY_MISS" else "NOTIFY_NO_AMOUNT")
            }
            return true
        }
        synchronized(seenTokens) {
            seenTokens.add(token)
            while (seenTokens.size > 256) seenTokens.remove(seenTokens.first())
        }
        ConfirmOverlayManager.dispatchCandidate(this, record, cfg, store)
        return true
    }

    private fun isTrustedOpPkg(pkg: String, opPkg: String?): Boolean {
        if (pkg == opPkg || opPkg == "android") return true
        if (opPkg.isNullOrEmpty()) return false
        return try {
            val ai = packageManager.getApplicationInfo(opPkg, 0)
            val sysMask = ApplicationInfo.FLAG_SYSTEM or ApplicationInfo.FLAG_UPDATED_SYSTEM_APP
            (ai.flags and sysMask) != 0
        } catch (_: Exception) {
            false
        }
    }

    private fun sha256(input: String): String = try {
        MessageDigest.getInstance("SHA-256").digest(input.toByteArray(StandardCharsets.UTF_8))
            .joinToString("") { "%02x".format(it) }
    } catch (_: Exception) {
        input.hashCode().toString()
    }
}

/** Private, bounded receipt queue. No raw notifications, payer IDs or chat content. */
internal object PaymentBuffer {
    var changed: (() -> Unit)? = null
    private fun prefs(c: Context) = c.getSharedPreferences("payment-buffer",Context.MODE_PRIVATE)
    fun enabled(c: Context,pkg: String) = prefs(c).getBoolean(if(pkg==PaymentParser.WX)"wx" else "ali",false)
    private fun component(c: Context) = ComponentName(c,PaymentListener::class.java)
    private fun granted(c: Context): Boolean {
        if (Build.VERSION.SDK_INT >= 27)
            return c.getSystemService(NotificationManager::class.java).isNotificationListenerAccessGranted(component(c))
        return Settings.Secure.getString(c.contentResolver,"enabled_notification_listeners")
            ?.split(':')?.any { ComponentName.unflattenFromString(it)==component(c) } == true
    }
    fun settings(c: Context): Boolean {
        if(Build.VERSION.SDK_INT >= 30 && runCatching {
            c.startActivity(Intent(Settings.ACTION_NOTIFICATION_LISTENER_DETAIL_SETTINGS)
                .putExtra(Settings.EXTRA_NOTIFICATION_LISTENER_COMPONENT_NAME,component(c).flattenToString()))
        }.isSuccess) return true
        return runCatching { c.startActivity(Intent(Settings.ACTION_NOTIFICATION_LISTENER_SETTINGS)) }.isSuccess
    }
    fun configure(c: Context, args: Map<*,*>) {
        val p = prefs(c)
        val scope = args["scope"] as String
        require(scope.matches(Regex("[0-9a-f]{32}")))
        val edit=p.edit()
        if(p.getString("scope","")!=scope) edit.clear()
        edit.putString("scope",scope).putBoolean("wx",args["wx"]==true)
            .putBoolean("ali",args["ali"]==true).putString("grant",args["grant"] as String).apply()
    }
    private fun queue(c: Context) = JSONArray(prefs(c).getString("rows","[]") ?: "[]")
    fun offer(c: Context,id: String, posted: Long, row: ParsedPayment) {
        val p=prefs(c)
        val list=queue(c)
        for (i in 0 until list.length()) if (list.getJSONObject(i).getString("id")==id) return
        if (list.length()>=200) {
            p.edit().putBoolean("full",true).apply()
            changed?.invoke()
            return
        }
        list.put(JSONObject().put("id",id).put("time",posted).put("source",row.source)
            .put("name",row.merchant).put("fen",row.fen).put("strict",row.confident)
            .put("grant",p.getString("grant","")))
        p.edit().putString("rows",list.toString()).apply()
        changed?.invoke()
    }
    fun read(c: Context, scope: String): Map<String,Any> {
        val p=prefs(c)
        val same=scope.isNotEmpty() && scope==p.getString("scope","")
        return mapOf("granted" to granted(c), "configured" to same,
            "full" to (same && p.getBoolean("full",false)),
            "rows" to (if(same) p.getString("rows","[]").orEmpty() else "[]"))
    }
    fun consume(c: Context,args: Map<*,*>) {
        val p=prefs(c)
        if(args["scope"]!=p.getString("scope",""))return
        val ids=(args["ids"] as List<*>).toSet()
        val list=queue(c)
        for(i in list.length()-1 downTo 0)if(list.getJSONObject(i).getString("id") in ids)list.remove(i)
        p.edit().putString("rows",list.toString()).putBoolean("full",false).apply()
    }
}
