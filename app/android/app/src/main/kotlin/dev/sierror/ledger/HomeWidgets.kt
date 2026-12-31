package dev.sierror.ledger

import android.app.Activity
import android.app.PendingIntent
import android.appwidget.AppWidgetManager
import android.appwidget.AppWidgetProvider
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.content.res.Configuration
import android.graphics.Bitmap
import android.graphics.Canvas
import android.widget.FrameLayout
import android.os.Build
import android.os.Bundle
import android.util.SizeF
import android.view.View
import android.widget.RemoteViews
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import org.json.JSONObject
import java.io.ByteArrayOutputStream
import java.text.SimpleDateFormat
import java.util.Date
import java.util.Locale
import java.util.concurrent.Executors
import java.util.concurrent.atomic.AtomicLong
import kotlin.math.roundToInt

enum class WidgetKind(val id: String, val receiver: Class<*>, val preview: Int, val size: SizeF) {
    TODAY("today", TodayWidget::class.java, R.layout.ledger_widget_today_preview, SizeF(218f,112f)),
    MONTH("month", MonthWidget::class.java, R.layout.ledger_widget_month_preview, SizeF(300f,142f)),
    BUDGET("budget", BudgetWidget::class.java, R.layout.ledger_widget_budget_preview, SizeF(142f,68f)),
    QUICK("quick", QuickWidget::class.java, R.layout.ledger_widget_quick, SizeF(62f,62f));

    companion object {
        fun find(value: Any?) = entries.first { it.id == value }
    }
}

class TodayWidget : LedgerWidget(WidgetKind.TODAY)
class MonthWidget : LedgerWidget(WidgetKind.MONTH)
class BudgetWidget : LedgerWidget(WidgetKind.BUDGET)
class QuickWidget : LedgerWidget(WidgetKind.QUICK)

abstract class LedgerWidget(private val kind: WidgetKind) : AppWidgetProvider() {
    override fun onReceive(context: Context, intent: Intent) {
        when (intent.action) {
            AppWidgetManager.ACTION_APPWIDGET_UPDATE,
            AppWidgetManager.ACTION_APPWIDGET_ENABLED,
            AppWidgetManager.ACTION_APPWIDGET_OPTIONS_CHANGED,
            AppWidgetManager.ACTION_APPWIDGET_RESTORED,
            Intent.ACTION_DATE_CHANGED, Intent.ACTION_TIME_CHANGED,
            Intent.ACTION_TIMEZONE_CHANGED, Intent.ACTION_BOOT_COMPLETED,
            Intent.ACTION_MY_PACKAGE_REPLACED -> {
                val pending = goAsync()
            HomeWidgets.repaint(context.applicationContext, kind) { pending?.finish() }
            }
            else -> super.onReceive(context, intent)
        }
    }
}

/** All disk and bitmap work is serialised away from Flutter's platform thread. */
object HomeWidgets {
    private val worker = Executors.newSingleThreadExecutor()
    private val generation = AtomicLong()
    private const val PREFS = "ledger_widget_state"
    private const val DATA = "digest"
    private const val HIDDEN = "{\"masked\":true}"
    private var lastDrawn: String? = null

    private fun component(context: Context, kind: WidgetKind) = ComponentName(context, kind.receiver)

    private fun supportsPin(manager: AppWidgetManager): Boolean =
        Build.VERSION.SDK_INT >= 26 && manager.isRequestPinAppWidgetSupported

    fun handle(activity: Activity, call: MethodCall, reply: MethodChannel.Result) {
        val context = activity.applicationContext
        if (call.method == "pinWidget") {
            val accepted = runCatching {
                val manager = AppWidgetManager.getInstance(context)
                val kind = WidgetKind.find(call.arguments)
                if (Build.VERSION.SDK_INT >= 26 && !activity.isFinishing && supportsPin(manager)) {
                    val extras = Bundle().apply {
                        // The launcher's confirmation dialog never displays the user's amounts.
                        putParcelable(AppWidgetManager.EXTRA_APPWIDGET_PREVIEW, RemoteViews(context.packageName, kind.preview))
                    }
                    manager.requestPinAppWidget(component(context, kind), extras, null)
                } else false
            }.getOrDefault(false)
            reply.success(accepted)
            return
        }
        val sequence = if (call.method == "syncWidgets") generation.incrementAndGet() else 0L
        worker.execute {
            try {
                when (call.method) {
                    "widgetState" -> {
                        val manager = AppWidgetManager.getInstance(context)
                        reply.success(WidgetKind.entries.associate {
                            it.id to manager.getAppWidgetIds(component(context, it)).size
                        } + ("supported" to supportsPin(manager)))
                    }
                    "widgetPreview" -> {
                        val kind = WidgetKind.find(call.argument<String>("kind"))
                        val digest = call.argument<String>("snapshot") ?: HIDDEN
                        val data = TicketData.read(context, kind, digest)
                        val image = renderPreview(context, kind, data)
                        val output = ByteArrayOutputStream()
                        try {
                            image.compress(Bitmap.CompressFormat.PNG, 100, output)
                        } finally {
                            image.recycle()
                        }
                        reply.success(output.toByteArray())
                    }
                    "syncWidgets" -> {
                        if (sequence == generation.get()) {
                            val digest = (call.arguments as? String)?.takeIf { it.length < 32768 } ?: HIDDEN
                            store(context, digest, sequence)
                        }
                        reply.success(null)
                    }
                    else -> reply.notImplemented()
                }
            } catch (_: Exception) {
                reply.error("widgets", "暂时无法更新桌面组件", null)
            }
        }
    }

    fun mask(context: Context) {
        val sequence = generation.incrementAndGet()
        worker.execute { if (sequence == generation.get()) store(context, HIDDEN, sequence) }
    }

    private fun store(context: Context, incoming: String, sequence: Long) {
        val digest = if (AppGate.enabled(context)) HIDDEN else incoming
        val prefs = context.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
        // A full replacement removes previously shown aggregates when privacy is toggled.
        if (prefs.getString(DATA, null) != digest) {
            if (!prefs.edit().clear().putString(DATA, digest).commit()) {
                prefs.edit().clear().apply()
                lastDrawn = null
                for (kind in WidgetKind.entries) update(context, kind, HIDDEN, sequence)
                return
            }
        }
        val key = todayKey() + context.resources.configuration.uiMode + digest
        if (lastDrawn == key) return
        var complete = true
        for (kind in WidgetKind.entries) {
            if (!update(context, kind, digest, sequence)) complete = false
        }
        lastDrawn = if (complete && sequence == generation.get()) key else null
    }

    fun repaint(context: Context, kind: WidgetKind, finished: () -> Unit) {
        worker.execute {
            try {
                val value = if (AppGate.enabled(context)) HIDDEN else context.getSharedPreferences(PREFS, Context.MODE_PRIVATE).getString(DATA, HIDDEN)
                if (!update(context, kind, value ?: HIDDEN, generation.get())) lastDrawn = null
            } catch (_: Exception) {
                lastDrawn = null
            } finally {
                finished()
            }
        }
    }

    private fun update(context: Context, kind: WidgetKind, digest: String, sequence: Long): Boolean {
        val manager = AppWidgetManager.getInstance(context)
        val ids = manager.getAppWidgetIds(component(context, kind))
        if (ids.isEmpty()) return true
        val info = TicketData.read(context, kind, digest)
        var ok = true
        for (id in ids) {
            if (sequence != generation.get()) return false
            try {
                val options = manager.getAppWidgetOptions(id)
                val view = responsive(context, options, kind, info)
                if (sequence != generation.get()) return false
                manager.updateAppWidget(id, view)
            } catch (_: Exception) {
                // If a launcher rejects a large update, replace any previous amount immediately.
                ok = false
                val layout = kind.preview
                runCatching { manager.updateAppWidget(id, RemoteViews(context.packageName, layout)) }
            }
        }
        return ok
    }

    // Only the in-app gallery needs pixels. Launchers lay out real TextViews
    // at their own density, even when the user resizes a pinned widget.
    private fun renderPreview(ctx: Context, kind: WidgetKind, data: TicketData): Bitmap {
        val view = face(ctx, kind, data, kind.size).apply(ctx, FrameLayout(ctx))
        val density = ctx.resources.displayMetrics.density
        val w = (kind.size.width * density).roundToInt()
        val h = (kind.size.height * density).roundToInt()
        view.measure(View.MeasureSpec.makeMeasureSpec(w, View.MeasureSpec.EXACTLY),
            View.MeasureSpec.makeMeasureSpec(h, View.MeasureSpec.EXACTLY))
        view.layout(0, 0, w, h)
        return Bitmap.createBitmap(w, h, Bitmap.Config.ARGB_8888).also { view.draw(Canvas(it)) }
    }

    private fun face(ctx: Context, kind: WidgetKind, data: TicketData, size: SizeF): RemoteViews {
        if (kind == WidgetKind.QUICK) return RemoteViews(ctx.packageName, kind.preview).apply {
            setOnClickPendingIntent(R.id.ledger_widget_add, action(ctx, "ADD"))
        }
        val budget = kind == WidgetKind.BUDGET
        val short = size.height < 88
        val narrow = size.width < 170
        val add = kind == WidgetKind.TODAY && !narrow
        val label = if (data.english) when {
            data.stale -> "Open to refresh"
            data.masked -> "Amounts hidden"
            budget && data.percent == null -> if (data.weekly) "Weekly budget" else "Monthly budget"
            budget -> (if (data.weekly) "Week" else "Month") + (if (data.over) " · Over" else " · Left")
            data.month -> "Spent this month"
            else -> "Spent today"
        } else when {
            data.stale -> "打开更新"
            data.masked -> "金额已隐藏"
            budget && data.percent == null -> if (data.weekly) "每周预算" else "每月预算"
            budget -> (if (data.weekly) "本周" else "本月") + (if (data.over) "超出" else "剩余")
            data.month -> "本月支出"
            else -> "今日支出"
        }
        val title = if (data.demo) (if (data.english) "Demo · " else "示例 · ") + label else label
        val amount = when {
            data.masked || data.stale -> data.paid
            budget && data.percent == null -> if (data.english) "Not set" else "未设置"
            budget -> data.remaining
            else -> data.paid
        }
        val detail = when {
            data.stale || data.masked -> ""
            budget -> data.percent?.let { if (data.english) "$it% used" else "已用 $it%" }.orEmpty()
            data.english && data.month && !narrow -> "Income ${data.income}   ·   Net ${data.balance}"
            data.english -> "Income ${data.income}"
            data.month && !narrow -> "收入  ${data.income}   ·   结余  ${data.balance}"
            else -> "收入  ${data.income}"
        }
        val ink = if (data.dark) 0xfff7f8fb.toInt() else 0xff20232a.toInt()
        val soft = if (data.dark) 0xffbec3cd.toInt() else 0xff606671.toInt()
        val accent = if (data.over) 0xffdc513d.toInt() else if (data.dark) 0xff8ab4ff.toInt() else 0xff285bb4.toInt()
        val density = ctx.resources.displayMetrics.density
        val x = ((if (narrow) 12 else 18) * density).roundToInt()
        val y = ((if (short) 5 else 12) * density).roundToInt()
        return RemoteViews(ctx.packageName, R.layout.ledger_widget_face).apply {
            setInt(R.id.ledger_widget_summary, "setBackgroundResource",
                if (data.dark) R.drawable.ledger_widget_night else R.drawable.ledger_widget_paper)
            setViewPadding(R.id.ledger_widget_body, x, y, if (add) 0 else x, y)
            setTextViewText(R.id.ledger_widget_title, title)
            setTextViewText(R.id.ledger_widget_amount, amount)
            setTextViewText(R.id.ledger_widget_detail, detail)
            setTextColor(R.id.ledger_widget_title, soft)
            setTextColor(R.id.ledger_widget_amount, if (budget && data.percent != null) accent else ink)
            setTextColor(R.id.ledger_widget_detail, soft)
            if (Build.VERSION.SDK_INT < 26) {
                setTextViewTextSize(R.id.ledger_widget_amount, android.util.TypedValue.COMPLEX_UNIT_SP,
                    if (short || narrow || amount.length > 10) 16f else 24f)
            }
            setViewVisibility(R.id.ledger_widget_detail, if (!short && detail.isNotEmpty()) View.VISIBLE else View.GONE)
            setViewVisibility(R.id.ledger_widget_add, if (add) View.VISIBLE else View.GONE)
            val progress = !short && data.percent != null && budget
            setViewVisibility(R.id.ledger_widget_progress, if (progress) View.VISIBLE else View.GONE)
            if (progress) setProgressBar(R.id.ledger_widget_progress, 100, data.percent!!.coerceIn(0, 100).toInt(), false)
            setContentDescription(R.id.ledger_widget_summary, if (budget || data.english) "$title $amount $detail" else data.description)
            setOnClickPendingIntent(R.id.ledger_widget_summary, action(ctx, if (data.month || budget) "REPORT" else "HOME"))
            if (add) setOnClickPendingIntent(R.id.ledger_widget_add, action(ctx, "ADD"))
        }
    }

    private fun responsive(context: Context, options: Bundle, kind: WidgetKind, info: TicketData): RemoteViews {
        if (kind == WidgetKind.QUICK) return face(context, kind, info, kind.size)
        if (Build.VERSION.SDK_INT >= 31) {
            val layouts = listOf(SizeF(90f,40f), SizeF(170f,40f), SizeF(95f,88f), SizeF(170f,88f))
            return RemoteViews(layouts.associateWith { face(context, kind, info, it) })
        }
        fun dimension(key: String, fallback: Float) =
            options.getInt(key).takeIf { it in 36..1200 }?.toFloat() ?: fallback
        val w = dimension(AppWidgetManager.OPTION_APPWIDGET_MIN_WIDTH, kind.size.width)
        val h = dimension(AppWidgetManager.OPTION_APPWIDGET_MIN_HEIGHT, kind.size.height)
        val portrait = SizeF(w, dimension(AppWidgetManager.OPTION_APPWIDGET_MAX_HEIGHT, h))
        val landscape = SizeF(dimension(AppWidgetManager.OPTION_APPWIDGET_MAX_WIDTH, w), h)
        return if (portrait == landscape) face(context, kind, info, portrait)
            else RemoteViews(face(context, kind, info, landscape), face(context, kind, info, portrait))
    }

    private fun action(context: Context, verb: String): PendingIntent {
        val intent = Intent(context, MainActivity::class.java)
            .setAction("dev.sierror.ledger.$verb")
            .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TOP or Intent.FLAG_ACTIVITY_SINGLE_TOP)
        val code = when (verb) { "ADD" -> 9701; "REPORT" -> 9702; else -> 9700 }
        return PendingIntent.getActivity(context, code, intent, PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT)
    }
}

private fun todayKey(): String = SimpleDateFormat("yyyy-MM-dd", Locale.US).format(Date())

private data class TicketData(
    val month: Boolean,
    val dark: Boolean,
    val demo: Boolean,
    val date: String,
    val masked: Boolean,
    val stale: Boolean,
    val paid: String,
    val income: String,
    val balance: String,
    val remaining: String,
    val percent: Long?,
    val over: Boolean,
    val weekly: Boolean,
    val english: Boolean
) {
    val monthNumber get() = date.substring(5, 7).toIntOrNull() ?: 1
    val dayNumber get() = date.substring(8).toIntOrNull() ?: 1
    val period get() = if (month) "${monthNumber}月" else "${monthNumber}月${dayNumber}日"
    val description: String get() = buildString {
        if (demo) append("示例账本，")
        append(period)
        when {
            stale -> append("，请打开 Ledger 更新")
            masked -> append("，金额已隐藏")
            else -> {
                append("支出$paid，收入$income")
                if (month) append("，结余$balance")
                if (percent != null) append(if (over) "，预算超出$remaining" else "，预算剩余$remaining")
            }
        }
        append(if (month) "，查看报告" else "，查看概览")
    }

    companion object {
        fun read(context: Context, kind: WidgetKind, source: String): TicketData {
            val month = kind == WidgetKind.MONTH
            val budget = kind == WidgetKind.BUDGET
            val data = runCatching { JSONObject(source) }.getOrElse { JSONObject() }
            val demo = data.optBoolean("demo")
            val current = todayKey()
            val date = if (demo) data.optString("date").takeIf { it.length == 10 } ?: current else current
            val dark = when (data.optString("theme")) {
                "dark" -> true
                "light" -> false
                else -> (context.resources.configuration.uiMode and Configuration.UI_MODE_NIGHT_MASK) ==
                    Configuration.UI_MODE_NIGHT_YES
            }
            val masked = data.optBoolean("masked", true)
            val row = when {
                budget -> data.optJSONObject("budgets")?.optJSONObject(data.optJSONObject("budgetDates")?.optString(date).orEmpty())
                month -> data.optJSONObject("months")?.optJSONObject(date.substring(0, 7))
                else -> data.optJSONObject("days")?.optJSONObject(date)
            }
            val stale = !masked && (data.optBoolean("unavailable") ||
                date < data.optString("from") || date > data.optString("through") || ((month || budget) && row == null) ||
                (budget && row?.optBoolean("unavailable") == true))
            val visible = !stale && !masked
            fun money(key: String) = when {
                masked -> "••••"
                stale -> "—"
                else -> row?.optString(key)?.takeIf { it.isNotEmpty() } ?: data.optString("zero", "—")
            }
            return TicketData(
                month, dark, demo, date, masked, stale,
                money("paid"), money("income"), money("balance"), money("remaining"),
                if (visible && (month || budget) && row?.has("percent") == true) row.optLong("percent") else null,
                visible && row?.optBoolean("over") == true, data.optBoolean("weekly"), data.optBoolean("english")
            )
        }
    }
}
