package dev.sierror.ledger.autobk

import android.app.AppOpsManager
import android.content.Context
import android.content.SharedPreferences
import android.content.pm.PackageManager
import android.os.Build
import android.os.Process
import android.util.Base64
import org.json.JSONArray
import org.json.JSONObject
import java.security.MessageDigest
import java.util.TreeSet

/**
 * Local SharedPreferences store for auto-bookkeeping configuration, trusted app signatures,
 * merchant memory, and a read-only personal-book catalog snapshot synced from Flutter.
 */
class AutobkConfig(context: Context) {
    data class AccountOption(val id: String, val name: String, val type: String = "")
    data class CategoryOption(val id: String, val name: String, val income: Boolean)
    data class RecentFingerprint(
        val type: String,
        val fen: Long,
        val title: String,
        val timeMs: Long,
        val tradeNo: String = "",
    )

    private val app: Context = context.applicationContext
    private val prefs: SharedPreferences = app.getSharedPreferences(PREFS, Context.MODE_PRIVATE)

    @Suppress("DEPRECATION")
    private fun identity(pkg: String): String {
        if (pkg != ParsedRecord.PKG_WECHAT && pkg != ParsedRecord.PKG_ALIPAY) return ""
        return try {
            val pm = app.packageManager
            val flags = if (Build.VERSION.SDK_INT >= 28) PackageManager.GET_SIGNING_CERTIFICATES
            else PackageManager.GET_SIGNATURES
            val info = pm.getPackageInfo(pkg, flags)
            if (info.applicationInfo == null || !info.applicationInfo!!.enabled) return ""
            val signers = if (Build.VERSION.SDK_INT >= 28) info.signingInfo?.apkContentsSigners else info.signatures
            val certs = TreeSet<String>()
            for (signer in signers.orEmpty()) {
                val digest = MessageDigest.getInstance("SHA-256").digest(signer.toByteArray())
                certs.add(Base64.encodeToString(digest, Base64.NO_WRAP))
            }
            val code = if (Build.VERSION.SDK_INT >= 28) info.longVersionCode else info.versionCode.toLong()
            if (certs.isEmpty()) "" else "$code|$certs"
        } catch (_: Exception) {
            ""
        }
    }

    fun installedVersion(pkg: String): String = try {
        app.packageManager.getPackageInfo(pkg, 0).versionName.orEmpty()
    } catch (_: Exception) {
        ""
    }

    fun trusted(pkg: String): Boolean {
        val expected = prefs.getString("approved_$pkg", "") ?: ""
        return expected.isNotEmpty() && expected == identity(pkg)
    }

    fun approveInstalled(pkg: String): Boolean {
        val installed = identity(pkg)
        if (installed.isEmpty()) return false
        prefs.edit().putString("approved_$pkg", installed).apply()
        return true
    }

    var isEnabled: Boolean
        get() = prefs.getBoolean(KEY_ENABLED, false)
        set(v) { prefs.edit().putBoolean(KEY_ENABLED, v).apply() }

    var isWeChatAllowed: Boolean
        get() = prefs.getBoolean(KEY_WL_WECHAT, true)
        set(v) { prefs.edit().putBoolean(KEY_WL_WECHAT, v).apply() }

    var isAlipayAllowed: Boolean
        get() = prefs.getBoolean(KEY_WL_ALIPAY, true)
        set(v) { prefs.edit().putBoolean(KEY_WL_ALIPAY, v).apply() }

    fun getWhitelistPackages(): Set<String> {
        if (!isEnabled) return emptySet()
        return buildSet {
            if (isWeChatAllowed) add(ParsedRecord.PKG_WECHAT)
            if (isAlipayAllowed) add(ParsedRecord.PKG_ALIPAY)
        }
    }

    var isNodeCaptureEnabled: Boolean
        get() = prefs.getBoolean(KEY_NODE_CAPTURE, true)
        set(v) { prefs.edit().putBoolean(KEY_NODE_CAPTURE, v).apply() }

    var isNotifyCaptureEnabled: Boolean
        get() = prefs.getBoolean(KEY_NOTIFY_CAPTURE, true)
        set(v) { prefs.edit().putBoolean(KEY_NOTIFY_CAPTURE, v).apply() }

    var isOcrCaptureEnabled: Boolean
        get() = prefs.getBoolean(KEY_OCR_CAPTURE, false)
        set(v) { prefs.edit().putBoolean(KEY_OCR_CAPTURE, v).apply() }

    var walletCompat: Boolean
        get() = prefs.getBoolean(KEY_WALLET_COMPAT, false)
        set(v) {
            val edit = prefs.edit().putBoolean(KEY_WALLET_COMPAT, v)
            if (!v) edit.remove(KEY_WALLET_SESSION)
            edit.apply()
        }

    var walletSession: Boolean
        get() = walletCompat && prefs.getBoolean(KEY_WALLET_SESSION, false)
        set(v) { prefs.edit().putBoolean(KEY_WALLET_SESSION, v && walletCompat).apply() }

    @Suppress("DEPRECATION")
    fun usageAllowed(): Boolean {
        val ops = app.getSystemService(AppOpsManager::class.java) ?: return false
        val mode = if (Build.VERSION.SDK_INT >= 29) {
            ops.unsafeCheckOpNoThrow(AppOpsManager.OPSTR_GET_USAGE_STATS, Process.myUid(), app.packageName)
        } else {
            ops.checkOpNoThrow(AppOpsManager.OPSTR_GET_USAGE_STATS, Process.myUid(), app.packageName)
        }
        return mode == AppOpsManager.MODE_ALLOWED
    }

    var isPopupConfirmMode: Boolean
        get() = prefs.getBoolean(KEY_POPUP_CONFIRM, true)
        set(v) { prefs.edit().putBoolean(KEY_POPUP_CONFIRM, v).apply() }

    var isDupConfirmEnabled: Boolean
        get() = prefs.getBoolean(KEY_DUP_CONFIRM, true)
        set(v) { prefs.edit().putBoolean(KEY_DUP_CONFIRM, v).apply() }

    var isDebugLogEnabled: Boolean
        get() = prefs.getBoolean(KEY_DEBUG_LOG, false)
        set(v) { prefs.edit().putBoolean(KEY_DEBUG_LOG, v).apply() }

    var dedupWindowSeconds: Int
        get() = prefs.getInt(KEY_DEDUP_SECONDS, 10).coerceIn(3, 60)
        set(v) { prefs.edit().putInt(KEY_DEDUP_SECONDS, v.coerceIn(3, 60)).apply() }

    fun defaultAccountFor(pkg: String): String = when (pkg) {
        ParsedRecord.PKG_WECHAT -> prefs.getString(KEY_WX_ACCOUNT, "") ?: ""
        ParsedRecord.PKG_ALIPAY -> prefs.getString(KEY_ALI_ACCOUNT, "") ?: ""
        else -> ""
    }

    fun setDefaultAccountFor(source: String, accountId: String) {
        val key = when (source) {
            "wx", ParsedRecord.PKG_WECHAT -> KEY_WX_ACCOUNT
            "ali", ParsedRecord.PKG_ALIPAY -> KEY_ALI_ACCOUNT
            else -> return
        }
        prefs.edit().putString(key, accountId.trim()).apply()
    }

    fun syncCatalog(json: String) {
        if (json.length > 256 * 1024) return
        prefs.edit().putString(KEY_CATALOG, json).apply()
    }

    fun isPersonalReady(): Boolean = readCatalog()?.optBoolean("personalReady", false) == true

    fun isAmountHidden(): Boolean = readCatalog()?.optBoolean("hidden", false) == true

    fun accounts(): List<AccountOption> {
        val arr = readCatalog()?.optJSONArray("accounts") ?: return emptyList()
        return buildList {
            for (i in 0 until arr.length()) {
                val o = arr.optJSONObject(i) ?: continue
                val id = o.optString("id")
                val name = o.optString("name")
                if (id.isNotEmpty() && name.isNotEmpty()) {
                    add(AccountOption(id, name, o.optString("type")))
                }
            }
        }
    }

    fun categories(type: String): List<CategoryOption> {
        if (type == ParsedRecord.TYPE_TRANSFER) {
            return listOf(
                CategoryOption("transfer", "转账", false),
                CategoryOption("repay", "还款", false),
            )
        }
        val wantIncome = type == ParsedRecord.TYPE_INCOME
        val arr = readCatalog()?.optJSONArray("categories")
        if (arr != null && arr.length() > 0) {
            val out = buildList {
                for (i in 0 until arr.length()) {
                    val o = arr.optJSONObject(i) ?: continue
                    val id = o.optString("id")
                    val name = o.optString("name")
                    if (id.isNotEmpty() && name.isNotEmpty() && o.optBoolean("income") == wantIncome) {
                        add(CategoryOption(id, name, wantIncome))
                    }
                }
            }
            if (out.isNotEmpty()) return out
        }
        return ParsedRecord.categoriesForType(type).map { id ->
            CategoryOption(id, ParsedRecord.categoryLabel(id), wantIncome)
        }
    }

    fun recentEntries(): List<RecentFingerprint> {
        val arr = readCatalog()?.optJSONArray("recent") ?: return emptyList()
        return buildList {
            for (i in 0 until arr.length()) {
                val o = arr.optJSONObject(i) ?: continue
                val fen = o.optLong("fen", 0L)
                if (fen > 0L) {
                    add(
                        RecentFingerprint(
                            type = o.optString("type", ParsedRecord.TYPE_EXPENSE),
                            fen = fen,
                            title = o.optString("title"),
                            timeMs = o.optLong("timeMs", 0L),
                            tradeNo = o.optString("tradeNo"),
                        )
                    )
                }
            }
        }
    }

    private fun readCatalog(): JSONObject? = try {
        prefs.getString(KEY_CATALOG, null)?.let(::JSONObject)
    } catch (_: Exception) {
        null
    }

    fun getMerchantMemory(pkg: String): RuleEngine.MerchantMemory {
        val map = loadAllMerchantRules()
        val prefix = "$pkg|"
        return RuleEngine.MerchantMemory { key, kind ->
            map["$prefix$kind|$key"] ?: map[key]?.let { RuleEngine.MerchantRule(it.category, "", "") }
        }
    }

    fun rememberMerchantRule(
        pkg: String,
        kind: String,
        merchant: String?,
        category: String?,
        accountId: String?,
        titleAlias: String?,
    ) {
        if (merchant.isNullOrBlank()) return
        val norm = RuleEngine.normalizeMerchantKey(merchant)
        if (norm.isEmpty()) return
        val key = "$pkg|$kind|$norm"
        var cat = category?.trim() ?: ""
        var acct = accountId?.trim() ?: ""
        var alias = titleAlias?.trim() ?: ""
        if (cat.isEmpty() && acct.isEmpty() && alias.isEmpty()) return

        val rules = loadAllMerchantRules().toMutableMap()
        val prev = rules.remove(key)
        if (prev != null) {
            if (cat.isEmpty()) cat = prev.category
            if (acct.isEmpty()) acct = prev.accountId
            if (alias.isEmpty()) alias = prev.titleAlias
        }
        rules[key] = RuleEngine.MerchantRule(cat, acct, alias)
        while (rules.size > 200) {
            rules.remove(rules.keys.first())
        }
        saveMerchantRules(rules)
    }

    fun loadAllMerchantRules(): LinkedHashMap<String, RuleEngine.MerchantRule> {
        val out = LinkedHashMap<String, RuleEngine.MerchantRule>()
        val raw = prefs.getString(KEY_MERCHANT_RULES, "{}") ?: "{}"
        try {
            val obj = JSONObject(raw)
            val keys = obj.keys()
            while (keys.hasNext()) {
                val k = keys.next()
                val m = obj.optJSONObject(k) ?: continue
                val rule = RuleEngine.MerchantRule(
                    category = m.optString("cat"),
                    accountId = m.optString("acct"),
                    titleAlias = m.optString("title"),
                )
                if (!rule.isEmpty()) out[k] = rule
            }
        } catch (_: Exception) {
        }
        return out
    }

    fun deleteMerchantRule(key: String) {
        if (key.isEmpty()) return
        val rules = loadAllMerchantRules()
        rules.remove(key)
        saveMerchantRules(rules)
    }

    fun clearMerchantRules() {
        prefs.edit().putString(KEY_MERCHANT_RULES, "{}").apply()
    }

    private fun saveMerchantRules(rules: Map<String, RuleEngine.MerchantRule>) {
        val root = JSONObject()
        for ((k, r) in rules) {
            val item = JSONObject()
            if (r.category.isNotEmpty()) item.put("cat", r.category)
            if (r.accountId.isNotEmpty()) item.put("acct", r.accountId)
            if (r.titleAlias.isNotEmpty()) item.put("title", r.titleAlias)
            if (item.length() > 0) root.put(k, item)
        }
        prefs.edit().putString(KEY_MERCHANT_RULES, root.toString()).apply()
    }

    companion object {
        private const val PREFS = "ledger_autobk"
        private const val KEY_ENABLED = "enabled"
        private const val KEY_WL_WECHAT = "wl_wechat"
        private const val KEY_WL_ALIPAY = "wl_alipay"
        private const val KEY_NODE_CAPTURE = "node_capture"
        private const val KEY_NOTIFY_CAPTURE = "notify_capture"
        private const val KEY_OCR_CAPTURE = "ocr_capture"
        private const val KEY_WALLET_COMPAT = "wx_wallet_compat"
        private const val KEY_WALLET_SESSION = "wx_wallet_session"
        private const val KEY_POPUP_CONFIRM = "popup_confirm"
        private const val KEY_DUP_CONFIRM = "dup_confirm"
        private const val KEY_DEBUG_LOG = "debug_log"
        private const val KEY_DEDUP_SECONDS = "dedup_seconds"
        private const val KEY_WX_ACCOUNT = "wx_account"
        private const val KEY_ALI_ACCOUNT = "ali_account"
        private const val KEY_MERCHANT_RULES = "merchant_rules_json"
        private const val KEY_CATALOG = "ledger_catalog_json"
    }
}
