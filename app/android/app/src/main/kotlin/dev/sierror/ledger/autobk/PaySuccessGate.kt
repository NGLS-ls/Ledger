package dev.sierror.ledger.autobk

import java.util.Locale

/**
 * Pure-JVM state machine and text evidence gate for front-loaded payment completion screens
 * (WeChat UIPageFragmentActivity / WalletOrderInfoNewUI / WalletOfflineCoinPurseUI and
 * Alipay MspContainerActivity / FlyBirdWindowActivity / XRiverActivity).
 */
class PaySuccessGate {
    data class CheckoutDraft(
        val pkg: String,
        val amountFen: Long,
        val merchant: String,
        val uptimeMs: Long,
    ) {
        fun isValid(targetPkg: String, nowUptime: Long): Boolean =
            amountFen > 0L && pkg == targetPkg && nowUptime >= uptimeMs && (nowUptime - uptimeMs) <= TTL_MS

        companion object {
            const val TTL_MS = 60_000L
        }
    }

    /**
     * 5-step deterministic state machine for Alibaba-ecosystem embedded Alipay MSP
     * fingerprint payments where the post-payment overlay is an animated icon/short flash with no amount.
     */
    class BiometricChain {
        private var biometricPaused = false
        private var processingStartMs = 0L
        private var processingLastMs = 0L
        private var dialogStartMs = 0L
        private var vetoed = false

        fun reset() {
            biometricPaused = false
            processingStartMs = 0L
            processingLastMs = 0L
            dialogStartMs = 0L
            vetoed = false
        }

        fun onBiometricPause(@Suppress("UNUSED_PARAMETER") nowMs: Long) {
            reset()
            biometricPaused = true
        }

        fun onPostBiometricProcessing(nowMs: Long) {
            if (!biometricPaused || vetoed) return
            if (processingStartMs == 0L) processingStartMs = nowMs
            processingLastMs = nowMs
        }

        fun onCompletionDialogOpen(nowMs: Long) {
            if (!biometricPaused || vetoed) return
            if (dialogStartMs == 0L) dialogStartMs = nowMs
        }

        fun veto() {
            vetoed = true
        }

        fun isCompleteOnExit(draft: CheckoutDraft?, logicalPkg: String, nowMs: Long): Boolean {
            if (!biometricPaused || vetoed || draft == null || !draft.isValid(logicalPkg, nowMs)) return false
            if (processingStartMs <= 0L || dialogStartMs <= 0L) return false
            val procDur = maxOf(processingLastMs, dialogStartMs) - processingStartMs
            val dlgDur = nowMs - dialogStartMs
            val totalAge = nowMs - processingStartMs
            return procDur >= MIN_PROCESSING_MS &&
                dlgDur >= MIN_COMPLETION_DIALOG_MS &&
                totalAge <= MAX_CHAIN_AGE_MS
        }

        companion object {
            const val MIN_PROCESSING_MS = 300L
            const val MIN_COMPLETION_DIALOG_MS = 400L
            const val MAX_CHAIN_AGE_MS = 25_000L
        }
    }

    private var armedUntilUptime = 0L
    private var lastSensitiveUptime = 0L
    private var sensitiveNow = false

    fun reset() {
        armedUntilUptime = 0L
        lastSensitiveUptime = 0L
        sensitiveNow = false
    }

    fun arm(nowUptime: Long) {
        if (nowUptime > 0L) armedUntilUptime = nowUptime + ARMED_TTL_MS
    }

    fun markSensitive(nowUptime: Long) {
        sensitiveNow = true
        lastSensitiveUptime = nowUptime
        arm(nowUptime)
    }

    fun clearSensitive() {
        sensitiveNow = false
    }

    fun clearSensitiveImmediate() {
        sensitiveNow = false
        lastSensitiveUptime = 0L
    }

    fun isArmed(nowUptime: Long): Boolean = armedUntilUptime > 0L && nowUptime <= armedUntilUptime

    fun isSensitiveActive(nowUptime: Long): Boolean =
        sensitiveNow || (lastSensitiveUptime > 0L && nowUptime >= lastSensitiveUptime &&
            nowUptime - lastSensitiveUptime < SENSITIVE_COOLDOWN_MS)

    fun readyForGuardedOcr(nowUptime: Long): Boolean = isArmed(nowUptime) && !isSensitiveActive(nowUptime)

    companion object {
        const val ARMED_TTL_MS = 90_000L
        const val SENSITIVE_COOLDOWN_MS = 350L
        const val MAX_PAY_ATTEMPTS = 10

        private val HARD_CHECKOUT_OR_SENSITIVE = Regex(
            "输入支付密码|验证密码|支付密码|使用密码|请验证指纹|验证指纹|请按指纹|刷脸验证|面容验证|" +
                "验证码|确认付款|立即付款|立即支付|确认支付|确认转账|请确认支付|请确认转账|" +
                "待付款|待支付|支付中|付款中|付款码|向商家付钱|塞钱进红包|选择付款方式|更换付款方式"
        )
        private val SOFT_CHECKOUT_OR_SENSITIVE = Regex("密码|指纹|面容|刷脸|免密开通|开通免密|开通刷脸")
        private val DRAFT_AMOUNT = Regex(
            "(?:[¥￥]|CNY|RMB|人民币)\\s*(\\d{1,3}(?:,\\d{3}){0,2}(?:\\.\\d{1,2})?|\\d{1,8}(?:\\.\\d{1,2})?)(?!\\d)"
        )
        private val DRAFT_YUAN_AMOUNT = Regex(
            "(?<![\\d.,])(\\d{1,3}(?:,\\d{3}){0,2}(?:\\.\\d{1,2})?|\\d{1,8}(?:\\.\\d{1,2})?)\\s*元(?!/)"
        )
        private val DRAFT_NOISE_LINE = Regex(
            "(?:余额(?!宝)|可用额度|剩余可用|信用额度|应还|立减|优惠|原价|满\\d|减\\d|手续费|总计|合计|已省|抵扣|信贷|提供服务|分期|每期|免息|利率|%|折|券)"
        )
        private val DRAFT_NON_MERCHANT = Regex(
            "^(?:[×xX✕✓✔]|使用密码|请验证指纹|验证指纹|指纹支付|付款|立即付款|确认付款|立即支付|账号|账户|花呗|余额宝|账户余额|零钱|零钱通|支付宝|微信支付|完成|返回|取消|信用卡|储蓄卡|信贷.*)$"
        )
        private val DRAFT_DECIMAL_ONLY = Regex("^(\\d{1,3}(?:,\\d{3}){0,2}\\.\\d{1,2}|\\d{1,8}\\.\\d{1,2})$")
        private val NON_PAY_WALLET_PAGE = Regex(
            "我的零钱|零钱余额|零钱通|支付分|银行卡管理|添加银行卡|亲属卡|客服中心|支付设置|" +
                "身份信息|筛选交易|查找交易|收支统计|账单列表|蚂蚁森林|花呗额度|借呗额度|" +
                "充值|提现到银行卡|账单提醒|待还款|本月账单"
        )
        private val FAILED_OR_PENDING = Regex(
            "支付失败|付款失败|交易失败|交易关闭|已取消|已关闭|订单已关闭|支付超时|余额不足|退款中|未支付"
        )
        private val WECHAT_SUCCESS = Regex("支付成功|付款成功|收款成功|已收钱|转账成功|已支付|已付款")
        private val ALIPAY_SUCCESS = Regex(
            "支付成功|付款成功|交易成功|消费成功|收款成功|扣款成功|已付款|已支付|支付完成|付款完成"
        )
        private val HAS_AMOUNT = Regex(
            "(?:[¥￥]|CNY|RMB|人民币)\\s*[+−－-]?\\s*\\d{1,8}(?:,\\d{3})*(?:\\.\\d{1,2})?" +
                "|(?<![\\d.])\\d{1,8}(?:,\\d{3})*\\.\\d{2}(?:\\s*元)?(?!\\d)" +
                "|(?:支出|收入|付款|支付|实付)[:：]?\\s*\\d{1,8}(?:\\.\\d{1,2})?\\s*元"
        )

        fun isWeChatPayProvenance(fromExternalApp: Boolean, pkg: String?, cls: String?): Boolean {
            if (fromExternalApp) {
                if (pkg.isNullOrEmpty()) return false
                val p = pkg.lowercase(Locale.ROOT)
                if (p.contains("launcher") || p == "com.android.systemui" ||
                    p == "com.android.settings" || p.startsWith("dev.sierror.ledger")) return false
                return true
            }
            if (pkg != ParsedRecord.PKG_WECHAT || cls == null) return false
            val name = cls.substringAfterLast('.').lowercase(Locale.ROOT)
            return name.contains("scan") ||
                name.startsWith("appbrand") ||
                name.contains("offlinecoinpurse") ||
                name.contains("walletpay") ||
                name.contains("walletorder") ||
                name.contains("remittance") ||
                name.contains("orderhandler") ||
                name.contains("wxpayentry")
        }

        fun isPayExitActivity(cls: String?): Boolean {
            if (cls.isNullOrEmpty()) return false
            val name = cls.substringAfterLast('.').lowercase(Locale.ROOT)
            return name.contains("launcher") ||
                name.contains("chatting") ||
                name.contains("mallindex") ||
                name.contains("mmwebview") ||
                name.contains("walletbalance") ||
                name.contains("walletlqt") ||
                name.contains("snstimeline") ||
                name.contains("finder") ||
                name.contains("contact") ||
                name.contains("setting")
        }

        fun isTransientPayOverlay(cls: String?): Boolean {
            if (cls.isNullOrEmpty() || isPayExitActivity(cls)) return false
            val lower = cls.lowercase(Locale.ROOT)
            val name = lower.substringAfterLast('.')
            return name.contains("dialog") ||
                name.contains("popup") ||
                name.contains("sheet") ||
                name.contains("progress") ||
                name.contains("loading") ||
                name.contains("pwd") ||
                name.contains("password") ||
                name.contains("biometric") ||
                name.contains("fingerprint") ||
                name.contains("face") ||
                name.contains("keyboard") ||
                name.contains("toast") ||
                name.contains("kinda") ||
                name.contains("flutter") ||
                lower.startsWith("android.app.") ||
                lower.startsWith("android.widget.") ||
                lower.startsWith("android.view.") ||
                lower.startsWith("androidx.") ||
                lower.startsWith("io.flutter.") ||
                lower.startsWith("com.tencent.kinda.") ||
                lower.startsWith("com.tencent.mm.ui.base.") ||
                lower.startsWith("com.tencent.mm.ui.widget.") ||
                lower.startsWith("com.tencent.mm.plugin.lite.") ||
                lower.startsWith("com.tencent.mm.plugin.wallet") ||
                lower.startsWith("com.alipay.mobile.antui.") ||
                lower.startsWith("com.alipay.android.msp.") ||
                lower.startsWith("com.alipay.android.app.flybird.") ||
                lower.startsWith("com.alipay.mobile.verifyidentity.") ||
                lower.startsWith("com.alipay.security.mobile.") ||
                lower.startsWith("com.alipay.zoloz.")
        }

        fun payRetryDelayMs(attempts: Int, loading: Boolean): Long {
            if (attempts >= MAX_PAY_ATTEMPTS) return -1L
            return if (loading) {
                when (attempts) {
                    1 -> 380L
                    2 -> 520L
                    3 -> 680L
                    4 -> 850L
                    else -> 1050L
                }
            } else {
                when (attempts) {
                    1 -> 420L
                    2 -> 650L
                    3 -> 850L
                    4 -> 1050L
                    else -> 1200L
                }
            }
        }

        fun isCheckoutOrSensitive(compact: String?): Boolean {
            if (compact.isNullOrEmpty()) return false
            if (HARD_CHECKOUT_OR_SENSITIVE.containsMatchIn(compact)) return true
            if (!SOFT_CHECKOUT_OR_SENSITIVE.containsMatchIn(compact)) return false
            return !WECHAT_SUCCESS.containsMatchIn(compact) && !ALIPAY_SUCCESS.containsMatchIn(compact)
        }

        fun isNonPayPage(compact: String?): Boolean =
            !compact.isNullOrEmpty() &&
                (NON_PAY_WALLET_PAGE.containsMatchIn(compact) || FAILED_OR_PENDING.containsMatchIn(compact))

        fun isCompletionCueOnly(pkg: String?, compact: String?): Boolean {
            if (compact.isNullOrEmpty()) return false
            if (isCheckoutOrSensitive(compact) || isNonPayPage(compact)) return false
            if (compact.contains("账单详情") || compact.contains("交易详情") || compact.contains("当前状态") ||
                BillTrigger.evidence(pkg ?: "", compact)) return false
            return when (pkg) {
                ParsedRecord.PKG_WECHAT -> WECHAT_SUCCESS.containsMatchIn(compact)
                ParsedRecord.PKG_ALIPAY -> ALIPAY_SUCCESS.containsMatchIn(compact)
                else -> false
            }
        }

        fun extractCheckoutDraft(
            pkg: String?,
            lines: List<String>?,
            nowUptime: Long,
            previous: CheckoutDraft?,
        ): CheckoutDraft? {
            if (pkg == null || lines.isNullOrEmpty()) return null
            val compact = BillTrigger.compact(lines)
            if (isNonPayPage(compact)) return null
            if (compact.contains("输入支付密码") || compact.contains("验证密码")) return null
            var symFen = -1L
            var symConflict = false
            var fallbackFen = -1L
            var fallbackConflict = false
            for (i in lines.indices) {
                val line = lines[i].replace('\u00A0', ' ').trim()
                if (line.isEmpty() || DRAFT_NOISE_LINE.containsMatchIn(line)) continue
                var matchedSym = false
                for (m in DRAFT_AMOUNT.findAll(line)) {
                    val fen = RuleEngine.parseYuanToFen(m.groupValues[1])
                    if (fen <= 0L || fen > 99_999_999_99L) continue
                    if (symFen > 0L && symFen != fen) symConflict = true else symFen = fen
                    matchedSym = true
                }
                if (matchedSym) continue
                if (line == "¥" || line == "￥") {
                    val next = lines.getOrNull(i + 1)?.trim() ?: ""
                    val next2 = lines.getOrNull(i + 2)?.trim() ?: ""
                    val combined = if (next.matches(Regex("^\\d{1,8}$")) && next2.matches(Regex("^\\.\\d{1,2}$"))) {
                        next + next2
                    } else next
                    val fen = RuleEngine.parseYuanToFen(combined)
                    if (fen > 0L && fen <= 99_999_999_99L) {
                        if (symFen > 0L && symFen != fen) symConflict = true else symFen = fen
                    }
                    continue
                }
                for (ym in DRAFT_YUAN_AMOUNT.findAll(line)) {
                    val fen = RuleEngine.parseYuanToFen(ym.groupValues[1])
                    if (fen <= 0L || fen > 99_999_999_99L) continue
                    if (fallbackFen > 0L && fallbackFen != fen) fallbackConflict = true else fallbackFen = fen
                }
                if (DRAFT_DECIMAL_ONLY.matches(line)) {
                    val fen = RuleEngine.parseYuanToFen(line)
                    if (fen > 0L && fen <= 99_999_999_99L) {
                        if (fallbackFen > 0L && fallbackFen != fen) fallbackConflict = true else fallbackFen = fen
                    }
                } else if (line.matches(Regex("^\\d{1,8}$")) &&
                    (lines.getOrNull(i + 1)?.trim()?.matches(Regex("^\\.\\d{1,2}$")) == true)) {
                    val fen = RuleEngine.parseYuanToFen(line + lines[i + 1].trim())
                    if (fen > 0L && fen <= 99_999_999_99L) {
                        if (fallbackFen > 0L && fallbackFen != fen) fallbackConflict = true else fallbackFen = fen
                    }
                }
            }
            val foundFen = when {
                !symConflict && symFen > 0L -> symFen
                !fallbackConflict && fallbackFen > 0L -> fallbackFen
                else -> -1L
            }
            if (foundFen <= 0L) return null
            var merchant = ""
            for (raw in lines) {
                val s = raw.trim()
                if (s.length !in 2..28) continue
                if (DRAFT_NON_MERCHANT.matches(s) || DRAFT_NOISE_LINE.containsMatchIn(s)) continue
                if (s.contains("¥") || s.contains("￥") || s.contains("*") || s.contains("密码") ||
                    s.contains("指纹") || s.contains("付款") || s.contains("支付") || s.contains("提供服务")) continue
                if (s.matches(Regex(".*\\d{5,}.*")) || s.matches(Regex("^[+\\-−－\\d.,\\s元]+$"))) continue
                merchant = s
                break
            }
            if (merchant.isEmpty() && previous != null && previous.isValid(pkg, nowUptime) &&
                previous.amountFen == foundFen && previous.merchant.isNotEmpty()) {
                merchant = previous.merchant
            }
            return CheckoutDraft(pkg, foundFen, merchant, nowUptime)
        }

        fun isPostBiometricFlashSuccess(pkg: String?, compact: String?): Boolean {
            if (compact.isNullOrEmpty()) return false
            if (FAILED_OR_PENDING.containsMatchIn(compact)) return false
            if (compact.contains("输入支付密码") || compact.contains("验证密码") || compact.contains("支付密码") ||
                compact.contains("请验证指纹") || compact.contains("验证指纹") || compact.contains("使用密码")) {
                return false
            }
            return when (pkg) {
                ParsedRecord.PKG_WECHAT -> WECHAT_SUCCESS.containsMatchIn(compact)
                ParsedRecord.PKG_ALIPAY -> ALIPAY_SUCCESS.containsMatchIn(compact)
                else -> false
            }
        }

        fun looksLikeActivePaySheet(pkg: String?, compact: String?): Boolean {
            if (compact.isNullOrEmpty()) return false
            if (isCompletionCueOnly(pkg, compact)) return true
            if (compact.contains("请验证指纹") || compact.contains("验证指纹")) return false
            return compact.contains("付款中") || compact.contains("支付中") || compact.contains("正在付款") ||
                compact.contains("正在支付") || compact.contains("处理中") ||
                compact.contains("付款方式") || compact.contains("花呗") ||
                compact.contains("使用密码") || compact.contains("确认付款") ||
                (HAS_AMOUNT.containsMatchIn(compact) && (compact.contains("付款") || compact.contains("完成")))
        }

        fun isPaySuccessEvidence(pkg: String?, compact: String?): Boolean =
            isCompletionCueOnly(pkg, compact) && HAS_AMOUNT.containsMatchIn(compact ?: "")

        fun matchesPaySuccess(record: ParsedRecord?, lines: List<String>?): Boolean {
            if (record == null || lines.isNullOrEmpty() || record.amountFen <= 0L) return false
            val compact = BillTrigger.compact(lines)
            if (!isPaySuccessEvidence(record.sourcePkg, compact)) return false
            return record.type == ParsedRecord.TYPE_EXPENSE || record.type == ParsedRecord.TYPE_INCOME
        }
    }
}
