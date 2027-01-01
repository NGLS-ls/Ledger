package dev.sierror.ledger.autobk

import android.content.Context
import android.content.res.ColorStateList
import android.content.res.Configuration
import android.graphics.Canvas
import android.graphics.DashPathEffect
import android.graphics.Paint
import android.graphics.Typeface
import android.graphics.drawable.GradientDrawable
import android.graphics.drawable.InsetDrawable
import android.graphics.drawable.RippleDrawable
import android.text.InputType
import android.text.SpannableString
import android.text.style.ForegroundColorSpan
import android.text.style.RelativeSizeSpan
import android.util.TypedValue
import android.view.Gravity
import android.view.View
import android.view.ViewGroup.LayoutParams.MATCH_PARENT
import android.view.ViewGroup.LayoutParams.WRAP_CONTENT
import android.view.inputmethod.InputMethodManager
import android.widget.Button
import android.widget.EditText
import android.widget.HorizontalScrollView
import android.widget.ImageView
import android.widget.LinearLayout
import android.widget.ScrollView
import android.widget.TextView
import dev.sierror.ledger.R
import java.text.SimpleDateFormat
import java.util.Date
import java.util.Locale
import kotlin.math.roundToInt

/** Ledger-styled receipt confirmation card shared by accessibility overlay and pending dialog. */
internal class ConfirmUiBuilder private constructor(
    private val ctx: Context,
    private val record: ParsedRecord,
    private val listener: Listener,
) {
    interface Listener {
        fun onConfirm(edited: ParsedRecord, onFailure: Runnable)
        fun onIgnore(record: ParsedRecord)
        fun onDefer(record: ParsedRecord)
    }

    private val dark = (ctx.resources.configuration.uiMode and Configuration.UI_MODE_NIGHT_MASK) ==
        Configuration.UI_MODE_NIGHT_YES
    private val ink = if (dark) 0xfff7f7f9.toInt() else 0xff1b1b1f.toInt()
    private val muted = if (dark) 0xffbcbcc4.toInt() else 0xff696970.toInt()
    private val paper = if (dark) 0xff1c1c1e.toInt() else 0xfffffefa.toInt()
    private val fieldBg = if (dark) 0xff2c2c30.toInt() else 0xfff2f2f6.toInt()
    private val accent = if (dark) 0xffff8873.toInt() else 0xffdd4632.toInt()
    private val green = if (dark) 0xff68d995.toInt() else 0xff107944.toInt()
    private val blue = if (dark) 0xff6aa9ff.toInt() else 0xff0064df.toInt()
    private val dashColor = if (dark) 0xff3a3a40.toInt() else 0xffd7d3ce.toInt()
    private val warnBg = if (dark) 0xff382c1e.toInt() else 0xfffff2dc.toInt()
    private val warnText = if (dark) 0xffffce85.toInt() else 0xff78420b.toInt()
    private val primaryFg = if (dark) 0xff0c0c0e.toInt() else 0xffffffff.toInt()

    private val cfg = AutobkConfig(ctx)
    private val accounts = cfg.accounts()
    private var type = record.type
    private var category = record.category
    private var accountId = resolveInitialAccountId(record, accounts, cfg.defaultAccountFor(record.sourcePkg))
    private var toAccountId = record.toAccountId
    private var submitted = false

    val card: LinearLayout
    private val editor: LinearLayout
    private val selectors: LinearLayout
    private val scroll: ScrollView
    private val amount: EditText
    private val title: EditText
    private val note: EditText
    private val sign: TextView
    private val summary: TextView
    private val error: TextView
    private val edit: Button
    private val ignore: Button
    private val later: Button
    private val confirm: Button

    init {
        card = column().apply {
            background = bgDrawable(paper, 24)
            elevation = px(8).toFloat()
            setPadding(px(16), px(10), px(16), px(16))
            isFocusableInTouchMode = true
            isClickable = true
        }

        val header = row()
        val icon = ImageView(ctx).apply { setImageResource(R.drawable.ledger) }
        header.addView(icon, LinearLayout.LayoutParams(px(28), px(28)))
        val source = column().apply { setPadding(px(10), 0, 0, 0) }
        source.addView(label("Ledger", 14f, ink, bold = true))
        val timeText = SimpleDateFormat("MM/dd HH:mm", Locale.CHINA)
            .format(Date(if (record.timestampMs > 0L) record.timestampMs else System.currentTimeMillis()))
        source.addView(label("${record.sourceName} · ${ParsedRecord.channelLabel(record.channel)} · $timeText", 12f, muted, false))
        header.addView(source, weight(1f))
        edit = button("编辑", 0x00000000, blue).apply {
            setOnClickListener { expand(editorHidden()) }
        }
        header.addView(edit)
        card.addView(header, full(2))

        scroll = ScrollView(ctx).apply { overScrollMode = View.OVER_SCROLL_NEVER }
        val body = column()
        scroll.addView(body)
        card.addView(scroll, LinearLayout.LayoutParams(MATCH_PARENT, WRAP_CONTENT, 1f))

        val value = row()
        sign = label("", 23f, ink, true)
        value.addView(sign)
        amount = input("金额", record.amountYuanString()).apply {
            inputType = InputType.TYPE_CLASS_NUMBER or InputType.TYPE_NUMBER_FLAG_DECIMAL
            textSize = 32f
            typeface = Typeface.DEFAULT_BOLD
            setSelectAllOnFocus(true)
            setPadding(px(4), 0, 0, 0)
            background = null
        }
        value.addView(amount, weight(1f))
        body.addView(value, full(4))

        summary = label("", 15f, ink, true).apply {
            setOnClickListener { expand(true) }
            minHeight = px(48)
            gravity = Gravity.CENTER_VERTICAL
            background = touch(0x00000000, 10)
        }
        body.addView(summary, full(0))

        editor = column()
        title = input("名称", record.title)
        note = input("添加备注（选填）", if (record.note == record.title) "" else record.note)
        editor.addView(field("名称", title), full(4))
        selectors = column()
        editor.addView(selectors, full(4))
        editor.addView(field("备注", note), full(4))
        body.addView(editor, full(0))

        val warning = label("疑似重复 · 近期有同金额记录，请核对后再入账", 13f, warnText, true).apply {
            background = bgDrawable(warnBg, 12)
            setPadding(px(12), px(10), px(12), px(10))
            visibility = if (record.possibleDuplicate) View.VISIBLE else View.GONE
        }
        card.addView(warning, full(6))

        error = label("", 13f, accent, true).apply {
            accessibilityLiveRegion = View.ACCESSIBILITY_LIVE_REGION_POLITE
            visibility = View.GONE
        }
        card.addView(error, full(6))

        val dash = Paint(Paint.ANTI_ALIAS_FLAG).apply {
            color = dashColor
            strokeWidth = px(1).toFloat()
            pathEffect = DashPathEffect(floatArrayOf(px(4).toFloat(), px(4).toFloat()), 0f)
        }
        card.addView(object : View(ctx) {
            override fun onDraw(c: Canvas) {
                c.drawLine(0f, height / 2f, width.toFloat(), height / 2f, dash)
            }
        }, LinearLayout.LayoutParams(MATCH_PARENT, px(22)))

        val actions = row()
        ignore = button("忽略", fieldBg, muted).apply { setOnClickListener { if (lock()) listener.onIgnore(record) } }
        later = button("稍后", fieldBg, ink).apply { setOnClickListener { if (lock()) listener.onDefer(record) } }
        confirm = button(
            if (record.possibleDuplicate) "仍要入账" else "确认入账",
            if (record.possibleDuplicate) accent else ink,
            if (record.possibleDuplicate) 0xffffffff.toInt() else primaryFg,
        ).apply { setOnClickListener { submit() } }
        for (b in arrayOf(ignore, later, confirm)) {
            val lp = weight(if (b === confirm) 1.8f else 1f)
            if (b !== confirm) lp.rightMargin = px(8)
            actions.addView(b, lp)
        }
        card.addView(actions, full(0))

        val editing = needsAccount() || (type == ParsedRecord.TYPE_TRANSFER && needsToAccount())
        render(editing)
        expand(editing)
    }

    private fun needsAccount(): Boolean = type == ParsedRecord.TYPE_TRANSFER && accounts.isNotEmpty() && accountId.isEmpty()
    private fun needsToAccount(): Boolean =
        type == ParsedRecord.TYPE_TRANSFER && (toAccountId.isEmpty() || toAccountId == accountId)
    private fun editorHidden(): Boolean = editor.visibility != View.VISIBLE

    private fun expand(open: Boolean) {
        if (open && selectors.childCount == 0) render(true)
        editor.visibility = if (open) View.VISIBLE else View.GONE
        summary.visibility = if (open) View.GONE else View.VISIBLE
        edit.text = if (open) "收起" else "编辑"
        if (!open) {
            card.requestFocus()
            if (card.isAttachedToWindow) {
                ctx.getSystemService(InputMethodManager::class.java)
                    ?.hideSoftInputFromWindow(card.windowToken, 0)
            }
            renderSummary()
        }
        scroll.scrollTo(0, 0)
    }

    private fun categories(): List<AutobkConfig.CategoryOption> = cfg.categories(type)

    private fun renderSummary() {
        val accountName = accounts.firstOrNull { it.id == accountId }?.name ?: "未绑定账户"
        val catName = categories().firstOrNull { it.id == category }?.name ?: ParsedRecord.categoryLabel(category)
        val name = title.text.toString().trim().ifEmpty { record.sourceName }
        val first = "$name  ·  ${ParsedRecord.typeLabel(type)}  ·  $catName"
        val second = if (type == ParsedRecord.TYPE_TRANSFER) {
            val toName = accounts.firstOrNull { it.id == toAccountId }?.name ?: "待选转入账户"
            "$accountName  →  $toName"
        } else "个人账本  /  $accountName"
        val info = SpannableString("$first\n$second").apply {
            setSpan(ForegroundColorSpan(muted), first.length, length, 0)
            setSpan(RelativeSizeSpan(0.88f), first.length, length, 0)
        }
        summary.text = info
        summary.setLineSpacing(px(3).toFloat(), 1f)
    }

    private fun render(buildSelectors: Boolean = true) {
        val isIncome = type == ParsedRecord.TYPE_INCOME
        val isTransfer = type == ParsedRecord.TYPE_TRANSFER
        sign.text = (if (isIncome) "+" else if (isTransfer) "⇄ " else "−") +
            if (record.currency == "CNY") "¥" else record.currency
        val tone = when {
            isIncome -> green
            isTransfer -> blue
            else -> accent
        }
        amount.setTextColor(tone)
        sign.setTextColor(tone)
        val choices = categories()
        if (choices.none { it.id == category } && choices.isNotEmpty()) {
            category = choices.first().id
        }
        if (!buildSelectors) return
        selectors.removeAllViews()

        val types = row()
        for (t in arrayOf(ParsedRecord.TYPE_EXPENSE, ParsedRecord.TYPE_INCOME, ParsedRecord.TYPE_TRANSFER)) {
            val option = choice(ParsedRecord.typeLabel(t), type == t, tone)
            option.setOnClickListener {
                if (type == t) return@setOnClickListener
                type = t
                if (record.type == t) category = record.category
                render(true)
            }
            types.addView(option, weight(1f))
        }
        selectors.addView(types, full(0))

        if (!isTransfer) {
            val cats = options("分类")
            for (c in choices) {
                val option = choice(c.name, c.id == category, ink)
                option.setOnClickListener { category = c.id; render(true) }
                cats.addView(option)
            }
        }

        if (accounts.isNotEmpty()) {
            val acctRow = options(if (isTransfer) "转出" else "账户")
            if (!isTransfer) {
                val none = choice("未绑定", accountId.isEmpty(), ink)
                none.setOnClickListener { accountId = ""; render(true) }
                acctRow.addView(none)
            }
            for (a in accounts) {
                val option = choice(a.name, accountId == a.id, ink)
                option.setOnClickListener { accountId = a.id; render(true) }
                acctRow.addView(option)
            }
            if (isTransfer) {
                val toRow = options("转入")
                for (a in accounts) {
                    val option = choice(a.name, toAccountId == a.id, blue)
                    option.setOnClickListener { toAccountId = a.id; render(true) }
                    toRow.addView(option)
                }
            }
        }

        showError(
            when {
                isTransfer && accounts.size < 2 -> "个人账本需至少有两个人民币账户才能记转账"
                isTransfer && (accountId.isEmpty() || toAccountId.isEmpty() || accountId == toAccountId) ->
                    "请选择不同的转出和转入账户"
                else -> ""
            }
        )
    }

    private fun submit() {
        if (submitted) return
        if (type == ParsedRecord.TYPE_TRANSFER &&
            (accountId.isEmpty() || toAccountId.isEmpty() || accountId == toAccountId)) {
            expand(true)
            render(true)
            return
        }
        val fen = RuleEngine.parseYuanToFen(amount.text.toString().trim())
        if (fen <= 0L) {
            showError("请输入大于 0 的金额，最多保留两位小数")
            amount.requestFocus()
            return
        }
        if (!lock()) return
        val edited = record.withEdits(
            type = type,
            amountFen = fen,
            category = category,
            title = title.text.toString().trim(),
            note = note.text.toString().trim(),
            status = ParsedRecord.STATUS_PENDING,
            accountId = accountId,
            toAccountId = if (type == ParsedRecord.TYPE_TRANSFER) toAccountId else "",
        )
        listener.onConfirm(edited) { setSubmitted(false) }
    }

    private fun showError(message: String) {
        error.text = message
        error.visibility = if (message.isEmpty()) View.GONE else View.VISIBLE
    }

    private fun lock(): Boolean {
        if (submitted) return false
        setSubmitted(true)
        return true
    }

    private fun setSubmitted(value: Boolean) {
        submitted = value
        for (b in arrayOf(confirm, later, ignore)) {
            b.isEnabled = !value
            b.alpha = if (value) 0.55f else 1f
        }
    }

    private fun px(value: Int): Int = dp(ctx, value)
    private fun full(top: Int) = LinearLayout.LayoutParams(MATCH_PARENT, WRAP_CONTENT).apply { topMargin = px(top) }
    private fun weight(w: Float) = LinearLayout.LayoutParams(0, WRAP_CONTENT, w)
    private fun row() = LinearLayout(ctx).apply { gravity = Gravity.CENTER_VERTICAL }
    private fun column() = LinearLayout(ctx).apply { orientation = LinearLayout.VERTICAL }
    private fun bgDrawable(color: Int, radius: Int) = GradientDrawable().apply {
        setColor(color)
        cornerRadius = px(radius).toFloat()
    }
    private fun touch(fill: Int, radius: Int) = RippleDrawable(
        ColorStateList.valueOf(if (fill == ink || fill == accent) 0x40ffffff else 0x22000000),
        bgDrawable(fill, radius),
        bgDrawable(0xffffffff.toInt(), radius),
    )
    private fun label(text: String, size: Float, color: Int, bold: Boolean) = TextView(ctx).apply {
        this.text = text
        textSize = size
        setTextColor(color)
        if (bold) typeface = Typeface.DEFAULT_BOLD
    }
    private fun input(hint: String, text: String) = EditText(ctx).apply {
        this.hint = hint
        contentDescription = hint
        setText(text)
        textSize = 15f
        setTextColor(ink)
        setHintTextColor(muted)
        isSingleLine = true
        minHeight = px(48)
        setPadding(px(10), 0, px(10), 0)
        background = bgDrawable(fieldBg, 12)
    }
    private fun field(name: String, control: View): LinearLayout = row().apply {
        addView(label(name, 13f, muted, false).apply { minWidth = px(46) })
        addView(control, weight(1f))
    }
    private fun options(name: String): LinearLayout {
        val viewport = HorizontalScrollView(ctx).apply { isHorizontalScrollBarEnabled = false }
        val opts = row()
        viewport.addView(opts)
        selectors.addView(field(name, viewport), full(0))
        return opts
    }
    private fun button(text: String, fill: Int, color: Int) = Button(ctx).apply {
        isAllCaps = false
        this.text = text
        textSize = 14f
        setTextColor(color)
        typeface = Typeface.DEFAULT_BOLD
        stateListAnimator = null
        background = touch(fill, 15)
        minimumWidth = px(48)
        minWidth = px(48)
        minHeight = px(48)
        setPadding(px(6), px(4), px(6), px(4))
    }
    private fun choice(text: String, active: Boolean, tone: Int): Button {
        val activeFg = if (tone == ink) primaryFg else 0xffffffff.toInt()
        return button(text, if (active) tone else 0x00000000, if (active) activeFg else muted).apply {
            background = InsetDrawable(background, px(2), px(5), px(2), px(5))
            isSelected = active
            setPadding(px(12), px(4), px(12), px(4))
            textSize = 13f
            minimumWidth = px(56)
            typeface = if (active) Typeface.DEFAULT_BOLD else Typeface.DEFAULT
        }
    }

    companion object {
        fun dp(ctx: Context, value: Int): Int =
            TypedValue.applyDimension(TypedValue.COMPLEX_UNIT_DIP, value.toFloat(), ctx.resources.displayMetrics).roundToInt()

        fun buildCard(ctx: Context, record: ParsedRecord, listener: Listener): View =
            ConfirmUiBuilder(ctx, record, listener).card

        fun resolveInitialAccountId(
            record: ParsedRecord,
            accounts: List<AutobkConfig.AccountOption>,
            configuredDefault: String,
        ): String {
            if (accounts.isEmpty()) return record.accountId.ifEmpty { configuredDefault }
            if (record.accountId.isNotEmpty() && accounts.any { it.id == record.accountId }) return record.accountId
            if (configuredDefault.isNotEmpty() && accounts.any { it.id == configuredDefault }) return configuredDefault
            val wantName = when (record.sourcePkg) {
                ParsedRecord.PKG_WECHAT -> "微信"
                ParsedRecord.PKG_ALIPAY -> "支付宝"
                else -> ""
            }
            if (wantName.isNotEmpty()) {
                accounts.firstOrNull { it.name.contains(wantName) }?.let { return it.id }
            }
            return ""
        }
    }
}
