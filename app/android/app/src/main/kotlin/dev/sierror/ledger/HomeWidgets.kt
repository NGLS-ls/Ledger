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
import android.graphics.Color
import android.graphics.LinearGradient
import android.graphics.Paint
import android.graphics.Path
import android.graphics.RectF
import android.graphics.Shader
import android.graphics.Typeface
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
import java.util.Random
import java.util.concurrent.Executors
import java.util.concurrent.atomic.AtomicLong
import kotlin.math.max
import kotlin.math.min
import kotlin.math.roundToInt
import kotlin.math.sqrt

class TodayWidget : LedgerWidget(false)
class MonthWidget : LedgerWidget(true)

/** Only the owning app and system can reach these two manifest receivers. */
abstract class LedgerWidget(private val month: Boolean) : AppWidgetProvider() {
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
                HomeWidgets.repaint(context.applicationContext, month) { pending?.finish() }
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

    private fun component(context: Context, month: Boolean) =
        ComponentName(context, if (month) MonthWidget::class.java else TodayWidget::class.java)

    private fun supportsPin(manager: AppWidgetManager): Boolean =
        Build.VERSION.SDK_INT >= 26 && manager.isRequestPinAppWidgetSupported

    fun handle(activity: Activity, call: MethodCall, reply: MethodChannel.Result) {
        val context = activity.applicationContext
        if (call.method == "pinWidget") {
            val accepted = runCatching {
                val manager = AppWidgetManager.getInstance(context)
                val month = call.arguments == "month"
                val preview = if (month) R.layout.ledger_widget_month_preview else R.layout.ledger_widget_today_preview
                if (Build.VERSION.SDK_INT >= 26 && !activity.isFinishing && supportsPin(manager)) {
                    val extras = Bundle().apply {
                        // The launcher's confirmation dialog never displays the user's amounts.
                        putParcelable(AppWidgetManager.EXTRA_APPWIDGET_PREVIEW, RemoteViews(context.packageName, preview))
                    }
                    manager.requestPinAppWidget(component(context, month), extras, null)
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
                        reply.success(mapOf(
                            "supported" to supportsPin(manager),
                            "today" to manager.getAppWidgetIds(component(context, false)).size,
                            "month" to manager.getAppWidgetIds(component(context, true)).size
                        ))
                    }
                    "widgetPreview" -> {
                        val month = call.argument<String>("kind") == "month"
                        val digest = call.argument<String>("snapshot") ?: HIDDEN
                        val view = TicketData.read(context, month, digest)
                        val size = if (month) SizeF(316f, 158f) else SizeF(260f, 126f)
                        val image = WidgetArt(view).render(size, 3f)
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

    private fun store(context: Context, digest: String, sequence: Long) {
        val prefs = context.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
        // A full replacement removes previously shown aggregates when privacy is toggled.
        if (prefs.getString(DATA, null) != digest) {
            if (!prefs.edit().clear().putString(DATA, digest).commit()) {
                prefs.edit().clear().apply()
                lastDrawn = null
                for (month in listOf(false, true)) update(context, month, HIDDEN, sequence)
                return
            }
        }
        val key = todayKey() + context.resources.configuration.uiMode + digest
        if (lastDrawn == key) return
        var complete = true
        for (month in listOf(false, true)) {
            if (!update(context, month, digest, sequence)) complete = false
        }
        lastDrawn = if (complete && sequence == generation.get()) key else null
    }

    fun repaint(context: Context, month: Boolean, finished: () -> Unit) {
        worker.execute {
            try {
                val value = context.getSharedPreferences(PREFS, Context.MODE_PRIVATE).getString(DATA, HIDDEN)
                if (!update(context, month, value ?: HIDDEN, generation.get())) lastDrawn = null
            } catch (_: Exception) {
                lastDrawn = null
            } finally {
                finished()
            }
        }
    }

    private fun update(context: Context, month: Boolean, digest: String, sequence: Long): Boolean {
        val manager = AppWidgetManager.getInstance(context)
        val ids = manager.getAppWidgetIds(component(context, month))
        if (ids.isEmpty()) return true
        val info = TicketData.read(context, month, digest)
        var ok = true
        for (id in ids) {
            if (sequence != generation.get()) return false
            try {
                val options = manager.getAppWidgetOptions(id)
                val view = responsive(context, options, info)
                if (sequence != generation.get()) return false
                manager.updateAppWidget(id, view)
            } catch (_: Exception) {
                // If a launcher rejects a large update, replace any previous amount immediately.
                ok = false
                val layout = if (month) R.layout.ledger_widget_month_preview else R.layout.ledger_widget_today_preview
                runCatching { manager.updateAppWidget(id, RemoteViews(context.packageName, layout)) }
            }
        }
        return ok
    }

    @Suppress("DEPRECATION")
    private fun responsive(context: Context, options: Bundle, info: TicketData): RemoteViews {
        val metrics = context.resources.displayMetrics
        // The complete responsive RemoteViews shares one bitmap cap. Keep well
        // below the host limit even on small screens or dual-orientation layouts.
        val totalPixels = (metrics.widthPixels * metrics.heightPixels * 0.72f).coerceIn(72000f, 680000f)
        fun face(size: SizeF, variants: Int): RemoteViews {
            val scale = min(metrics.density.coerceIn(1.5f, 3.5f), sqrt(totalPixels / (size.width * size.height * variants)))
            val image = WidgetArt(info).render(size, scale)
            val layout = if (size.width < size.height * 1.32f) R.layout.ledger_widget_portrait else R.layout.ledger_widget_face
            return RemoteViews(context.packageName, layout).apply {
                setImageViewBitmap(R.id.ledger_widget_art, image)
                setContentDescription(R.id.ledger_widget_summary, info.description)
                setOnClickPendingIntent(R.id.ledger_widget_summary, action(context, if (info.month) "REPORT" else "HOME"))
                if (info.month) {
                    setViewVisibility(R.id.ledger_widget_add, View.GONE)
                } else {
                    setOnClickPendingIntent(R.id.ledger_widget_add, action(context, "ADD"))
                }
            }
        }
        if (Build.VERSION.SDK_INT >= 31) {
            val requested = if (Build.VERSION.SDK_INT >= 33) {
                options.getParcelableArrayList(AppWidgetManager.OPTION_APPWIDGET_SIZES, SizeF::class.java)
            } else {
                options.getParcelableArrayList<SizeF>(AppWidgetManager.OPTION_APPWIDGET_SIZES)
            }
            // Some launchers omit options, or report the grid before a pin has
            // settled. Include compact fallbacks so the host can choose a layout
            // from the space actually measured on the home screen.
            val sizes = (requested.orEmpty().filter { it.width in 90f..1000f && it.height in 48f..600f }
                .distinct().take(4) + listOf(
                    SizeF(115f, 64f), SizeF(108f, 119f), SizeF(136f, 189f),
                    SizeF(176f, 90f), SizeF(218f, 130f), SizeF(278f, 132f),
                    SizeF(292f, 204f)
                )).distinct()
            return RemoteViews(sizes.associateWith { face(it, sizes.size) })
        }
        fun dimension(name: String, fallback: Float): Float =
            options.getInt(name).takeIf { it in 52..1000 }?.toFloat() ?: fallback
        val smallW = dimension(AppWidgetManager.OPTION_APPWIDGET_MIN_WIDTH, if (info.month) 316f else 260f)
        val smallH = dimension(AppWidgetManager.OPTION_APPWIDGET_MIN_HEIGHT, 126f)
        val portrait = SizeF(smallW, dimension(AppWidgetManager.OPTION_APPWIDGET_MAX_HEIGHT, smallH))
        val landscape = SizeF(dimension(AppWidgetManager.OPTION_APPWIDGET_MAX_WIDTH, smallW), smallH)
        return if (portrait == landscape) face(portrait, 1) else RemoteViews(face(landscape, 2), face(portrait, 2))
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
    val over: Boolean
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
        fun read(context: Context, month: Boolean, source: String): TicketData {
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
            val row = if (month) data.optJSONObject("months")?.optJSONObject(date.substring(0, 7))
                else data.optJSONObject("days")?.optJSONObject(date)
            val stale = !masked && (data.optBoolean("unavailable") ||
                date < data.optString("from") || date > data.optString("through") || (month && row == null))
            val visible = !stale && !masked
            fun money(key: String) = when {
                masked -> "••••"
                stale -> "—"
                else -> row?.optString(key)?.takeIf { it.isNotEmpty() } ?: data.optString("zero", "—")
            }
            return TicketData(
                month, dark, demo, date, masked, stale,
                money("paid"), money("income"), money("balance"), money("remaining"),
                if (visible && month && row?.has("percent") == true) row.optLong("percent") else null,
                visible && row?.optBoolean("over") == true
            )
        }
    }
}

/** Identical renderer for the live RemoteViews and in-app preview. */
private class WidgetArt(private val info: TicketData) {
    private val ink = if (info.dark) 0xfffaf7f2.toInt() else 0xff29262c.toInt()
    private val soft = if (info.dark) 0xffc1bac0.toInt() else 0xff70696c.toInt()
    private val accent = if (info.dark) 0xffff8b76.toInt() else 0xffc43d2b.toInt()
    private val positive = if (info.dark) 0xff83e0c8.toInt() else 0xff006a57.toInt()
    private val bold = Typeface.create("sans-serif", Typeface.BOLD)
    private val normal = Typeface.create("sans-serif-medium", Typeface.NORMAL)
    private val pen = Paint(Paint.ANTI_ALIAS_FLAG or Paint.SUBPIXEL_TEXT_FLAG)
    private lateinit var canvas: Canvas

    fun render(size: SizeF, scale: Float): Bitmap {
        val bitmap = Bitmap.createBitmap(
            max(1, (size.width * scale).roundToInt()), max(1, (size.height * scale).roundToInt()),
            Bitmap.Config.ARGB_8888
        )
        // Keep text proportional through launcher density, rotation and resize.
        val vertical = size.width < size.height * 1.32f
        val factor = if (vertical) min(size.width / 142f, size.height / 181f).coerceAtMost(1.5f)
            else min(size.width / 200f, size.height / 113f).coerceAtMost(1.42f)
        val w = size.width / factor
        val h = size.height / factor
        canvas = Canvas(bitmap)
        canvas.scale(bitmap.width / w, bitmap.height / h)
        val seam = if (vertical) h * .68f else w * (if (info.month) .685f else .74f)
        if (vertical) {
            canvas.save()
            canvas.rotate(90f)
            canvas.translate(0f, -w)
            background(h, w, seam)
            canvas.restore()
            portrait(w, h, seam)
            return bitmap
        }
        background(w, h, seam)

        val inset = min(18f, seam * .101f)
        val room = seam - inset * 2
        val wide = room >= 131f
        val title = (if (info.demo) "示例 · " else "") + info.period + "支出"
        text(title, inset, h * .21f, if (wide) 13f else 12f, room, soft)
        if (info.stale) {
            text("打开更新", inset, h * .485f, 22f, room, ink, heavy = true)
        } else {
            number(info.paid, inset, h * .48f, room)
        }
        val income = "收入  ${info.income}"
        if (info.month) {
            text(income, inset, h * .727f, 13f, room, if (info.masked || info.stale) soft else positive)
            text("结余  ${info.balance}", inset, h * .87f, 12f, room, soft)
            monthStub(seam, w, h)
        } else {
            dash(inset, seam - inset, h * .677f)
            text(income, inset, h * .824f, 13f, room, if (info.masked || info.stale) soft else positive)
            todayStub(seam, w, h)
        }
        return bitmap
    }

    private fun portrait(w: Float, h: Float, seam: Float) {
        val inset = min(18f, w * .094f)
        val room = w - inset * 2
        val paid = (if (info.demo) "示例 · " else "") + info.period + "支出"
        text(paid, inset, seam * .19f, 13f, room, soft)
        if (info.stale) text("打开更新", inset, seam * .46f, 21f, room, ink, heavy = true)
        else number(info.paid, inset, seam * .46f, room)
        val green = if (info.masked || info.stale) soft else positive
        val income = "收入  ${info.income}"
        val cy = (seam + h) / 2
        if (!info.month) {
            dash(inset, w - inset, seam * .658f)
            text(income, inset, seam * .818f, 14f, room, green)
            addButton(w * .335f, cy, 16f)
            text("记一笔", w * .65f, cy, 14f, w * .45f, ink, heavy = true, centered = true)
            return
        }
        text(income, inset, seam * .703f, 13f, room, green)
        text("结余  ${info.balance}", inset, seam * .863f, 12f, room, soft)
        val color = if (info.over) accent else positive
        val r = min(24f, (h - seam) * .323f)
        budgetRing(inset + r, cy, r, color)
        val left = inset + r * 2 + 11f
        val tail = w - left - inset
        if (info.percent != null) {
            text(if (info.over) "预算超出" else "预算剩余", left, cy - 9f, 11.5f, tail, soft)
            text(info.remaining, left, cy + 9f, 13f, tail, color, heavy = true)
        } else {
            text("查看报告", left, cy, 13f, tail, ink, heavy = true)
        }
    }

    private fun background(w: Float, h: Float, split: Float) {
        val box = RectF(1f, 1f, w - 1f, h - 1f)
        val radius = min(21f, h * .16f)
        val outline = Path().apply {
            fillType = Path.FillType.EVEN_ODD
            addRoundRect(box, radius, radius, Path.Direction.CW)
            addCircle(split, box.top, 6f, Path.Direction.CW)
            addCircle(split, box.bottom, 6f, Path.Direction.CW)
        }
        val page = if (info.dark) intArrayOf(0xff38353a.toInt(), 0xff28262a.toInt(), 0xff242328.toInt())
            else intArrayOf(0xfffffefa.toInt(), 0xfffcfaf4.toInt(), 0xfff1ede7.toInt())
        canvas.save()
        canvas.clipRect(box)
        canvas.clipPath(outline)
        pen.style = Paint.Style.FILL
        pen.shader = LinearGradient(0f, 0f, w, h, page, null, Shader.TileMode.CLAMP)
        canvas.drawRect(box, pen)
        pen.shader = null
        pen.color = if (info.month) 0x122a9682 else 0x13d68b52
        canvas.drawRect(split, box.top, box.right, box.bottom, pen)
        // Fine paper fibres are deterministic so a repaint never flickers.
        val random = Random(2741)
        pen.strokeWidth = .62f
        pen.color = if (info.dark) 0x10ffffff else 0x10362b1e
        val n = (w * h / 7f).toInt().coerceAtMost(8400)
        val fibre = FloatArray(n * 2)
        for (i in 0 until n) {
            fibre[2 * i] = w * random.nextFloat()
            fibre[2 * i + 1] = h * random.nextFloat()
        }
        canvas.drawPoints(fibre, pen)
        pen.color = if (info.dark) 0x53f7f6ed else 0x493a3535
        pen.strokeWidth = .92f
        val cuts = max(3, ((h - 18) / 7).roundToInt())
        val stride = (h - 18) / cuts
        repeat(cuts) {
            val top = 9 + it * stride
            canvas.drawLine(split, top + 1, split, top + stride - 2, pen)
        }
        pen.style = Paint.Style.STROKE
        pen.color = if (info.dark) 0x25ffffff else 0x15000000
        pen.strokeWidth = 1.6f
        canvas.drawPath(outline, pen)
        pen.style = Paint.Style.FILL
        canvas.restore()
    }

    private fun dash(left: Float, right: Float, y: Float) {
        pen.color = if (info.dark) 0x33faf8f6 else 0x32282217
        pen.strokeWidth = .9f
        var x = left
        while (x < right - 2) {
            canvas.drawLine(x, y, min(x + 3.5f, right), y, pen)
            x += 6f
        }
    }

    private fun text(
        label: String, x: Float, y: Float, font: Float, room: Float, color: Int,
        heavy: Boolean = false, centered: Boolean = false
    ) {
        pen.style = Paint.Style.FILL
        pen.typeface = if (heavy) bold else normal
        pen.textAlign = if (centered) Paint.Align.CENTER else Paint.Align.LEFT
        pen.textSize = font
        pen.color = color
        val width = pen.measureText(label)
        if (width > room) pen.textSize = font * max(1f, room) / width
        val baseline = y - (pen.ascent() + pen.descent()) * .5f
        canvas.drawText(label, x, baseline, pen)
    }

    private fun number(amount: String, x: Float, y: Float, room: Float) {
        val point = amount.lastIndexOf('.')
        val fraction = if (point >= 0 && amount.length - point == 3) amount.substring(point) else ""
        val whole = amount.removeSuffix(fraction)
        val digits = whole.indexOfFirst { it.isDigit() }
        val prefix = if (digits > 0) whole.substring(0, digits) else ""
        val integer = whole.removePrefix(prefix)
        val pieces = listOf(prefix to 18f, integer to 31.5f, fraction to 19f)
        pen.textAlign = Paint.Align.LEFT
        pen.typeface = bold
        pen.color = ink
        var width = 0f
        for ((s, f) in pieces) {
            pen.textSize = f
            width += pen.measureText(s)
        }
        val factor = (room / max(1f, width)).coerceAtMost(1f)
        pen.textSize = 31.5f * factor
        val baseline = y - (pen.ascent() + pen.descent()) * .5f
        var left = x
        for ((s, f) in pieces) {
            pen.textSize = f * factor
            canvas.drawText(s, left, baseline, pen)
            left += pen.measureText(s)
        }
    }

    private fun todayStub(split: Float, w: Float, h: Float) {
        val cx = (w + split) / 2
        val cy = h * .49f
        val radius = min(19.3f, (w - split) * .335f)
        addButton(cx, cy, radius)
        text("记一笔", cx, cy + radius + 12f, 10.7f, w - split - 10, ink, centered = true)
    }

    private fun addButton(cx: Float, cy: Float, radius: Float) {
        pen.color = if (info.dark) 0xffe96550.toInt() else 0xffcf4432.toInt()
        canvas.drawCircle(cx, cy, radius, pen)
        pen.strokeWidth = 2.4f
        pen.strokeCap = Paint.Cap.ROUND
        pen.color = Color.WHITE
        val arm = radius * .43f
        canvas.drawLine(cx - arm, cy, cx + arm, cy, pen)
        canvas.drawLine(cx, cy - arm, cx, cy + arm, pen)
    }

    private fun monthStub(split: Float, w: Float, h: Float) {
        val cx = (w + split) / 2
        val cy = h * .385f
        val width = w - split
        val room = width - 13f
        val radius = min(26f, width * .312f)
        val color = if (info.over) accent else positive
        budgetRing(cx, cy, radius, color)
        if (info.percent != null) {
            text(if (info.over) "预算超出" else "预算剩余", cx, h * .73f, 11f, room, soft, centered = true)
            text(info.remaining, cx, h * .866f, 12f, room, color, heavy = true, centered = true)
        } else {
            text("查看报告", cx, h * .787f, 11f, room, ink, centered = true)
        }
    }

    private fun budgetRing(cx: Float, cy: Float, radius: Float, color: Int) {
        val rate = info.percent
        pen.style = Paint.Style.STROKE
        pen.strokeWidth = 4.8f
        pen.strokeCap = Paint.Cap.ROUND
        pen.color = if (info.dark) 0x29fefbf4 else 0x18262121
        canvas.drawCircle(cx, cy, radius, pen)
        if (rate != null) {
            pen.color = color
            canvas.drawArc(cx - radius, cy - radius, cx + radius, cy + radius, -90f, rate.coerceIn(0L, 100L) * 3.6f, false, pen)
            text(if (rate > 999) "999%+" else "$rate%", cx, cy, 13f, radius * 1.65f, ink, heavy = true, centered = true)
        } else {
            // No progress arc or amount-dependent visual when masking is enabled.
            val label = if (info.masked) "•••" else "${info.monthNumber}月"
            text(label, cx, cy, 14f, radius * 1.65f, ink, heavy = true, centered = true)
        }
    }
}
