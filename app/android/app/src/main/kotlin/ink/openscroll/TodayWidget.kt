package ink.openscroll

import android.app.PendingIntent
import android.appwidget.AppWidgetManager
import android.content.Context
import android.content.Intent
import android.content.SharedPreferences
import android.net.Uri
import android.view.View
import android.widget.RemoteViews
import es.antonborri.home_widget.HomeWidgetProvider
import org.json.JSONObject
import java.time.LocalDate

// The Today widget: the luach's date and the day's learning on the home
// screen. Dart builds everything it shows (lib/core/widget_payload.dart) and
// saves it through home_widget; this side only lays it out and picks today's
// entry, so the day turns at midnight even when the app last ran yesterday.
// Taps open MainActivity with an openscroll:// link (lib/state/launch_inbox.dart).
object TodayWidget {
    const val ACTION_OPEN = "ink.openscroll.OPEN_LEARNING"

    /**
     * Opens [link] in the app. Each link is its own PendingIntent (the data
     * URI differs, and so does [code]), so the rows do not collapse into one.
     */
    fun open(context: Context, link: String, code: Int): PendingIntent {
        val intent = Intent(context, MainActivity::class.java)
            .setAction(ACTION_OPEN)
            .setData(Uri.parse(link))
            .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_SINGLE_TOP)
        return PendingIntent.getActivity(context, code, intent, PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE)
    }

    /** Ticks [item]'s learning of today, or unticks it, without opening the app. */
    fun mark(context: Context, item: JSONObject, code: Int): PendingIntent {
        val link = Uri.Builder().scheme("openscroll").authority("mark")
            .appendQueryParameter("cal", item.optString("cal"))
            .appendQueryParameter("day", LocalDate.now().toString())
            .appendQueryParameter("done", if (item.optBoolean("done")) "0" else "1")
            .build()
        val intent = Intent(context, MarkLearnedReceiver::class.java).setData(link)
        return PendingIntent.getBroadcast(context, code, intent, PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE)
    }

    /** The masthead both sizes share; the whole widget opens Today. */
    fun masthead(context: Context, views: RemoteViews, payload: JSONObject?, day: JSONObject?, widgetId: Int) {
        // Both ways: the app's language, not the device's, sets the direction.
        val rtl = payload?.optBoolean("rtl") == true
        views.setInt(R.id.widget_root, "setLayoutDirection", if (rtl) View.LAYOUT_DIRECTION_RTL else View.LAYOUT_DIRECTION_LTR)
        views.setTextViewText(R.id.civil, day?.optString("civil").orEmpty())
        val hebrew = day?.optString("hebrew").orEmpty()
        views.setTextViewText(R.id.hebrew, hebrew.ifEmpty { context.getString(R.string.widget_loading) })
        views.setOnClickPendingIntent(R.id.widget_root, open(context, Learning.TODAY_LINK, widgetId * 16))
    }
}

/** Two cells by two: the date and the next reading to learn. */
class TodayWidgetSmall : HomeWidgetProvider() {
    override fun onUpdate(context: Context, appWidgetManager: AppWidgetManager, appWidgetIds: IntArray, widgetData: SharedPreferences) {
        val payload = Learning.payload(widgetData)
        val day = Learning.today(payload)
        for (id in appWidgetIds) {
            val views = RemoteViews(context.packageName, R.layout.today_widget_small)
            TodayWidget.masthead(context, views, payload, day, id)
            val next = day?.optJSONObject("next")
            // No entry for today: the app has not run for days; it says so,
            // and a tap (on the whole widget) opens it, which brings it up to date.
            val status = if (day == null) payload?.optString("openApp").orEmpty() else day.optString("status")
            if (next != null) {
                views.setTextViewText(R.id.next_name, next.optString("name"))
                views.setTextViewText(R.id.next_ref, next.optString("ref"))
                views.setViewVisibility(R.id.next_name, View.VISIBLE)
                views.setViewVisibility(R.id.next_ref, View.VISIBLE)
                views.setViewVisibility(R.id.status, View.GONE)
                views.setOnClickPendingIntent(R.id.next_ref, TodayWidget.open(context, next.optString("link", Learning.TODAY_LINK), id * 16 + 1))
            } else {
                views.setViewVisibility(R.id.next_name, View.GONE)
                views.setViewVisibility(R.id.next_ref, View.GONE)
                views.setTextViewText(R.id.status, status)
                views.setViewVisibility(R.id.status, if (status.isEmpty()) View.GONE else View.VISIBLE)
            }
            appWidgetManager.updateAppWidget(id, views)
        }
    }
}

/** Four cells by two or three: the masthead and the day's list. */
class TodayWidgetMedium : HomeWidgetProvider() {
    private val rows = intArrayOf(R.id.row_0, R.id.row_1, R.id.row_2, R.id.row_3, R.id.row_4)
    private val marks = intArrayOf(R.id.mark_0, R.id.mark_1, R.id.mark_2, R.id.mark_3, R.id.mark_4)
    private val names = intArrayOf(R.id.name_0, R.id.name_1, R.id.name_2, R.id.name_3, R.id.name_4)
    private val refs = intArrayOf(R.id.ref_0, R.id.ref_1, R.id.ref_2, R.id.ref_3, R.id.ref_4)

    override fun onUpdate(context: Context, appWidgetManager: AppWidgetManager, appWidgetIds: IntArray, widgetData: SharedPreferences) {
        val payload = Learning.payload(widgetData)
        val day = Learning.today(payload)
        val items = day?.optJSONArray("items")
        val shown = minOf(items?.length() ?: 0, rows.size)
        for (id in appWidgetIds) {
            val views = RemoteViews(context.packageName, R.layout.today_widget_medium)
            TodayWidget.masthead(context, views, payload, day, id)
            views.setTextViewText(R.id.count, day?.optString("count").orEmpty())
            for (i in rows.indices) {
                val item = if (i < shown) items?.optJSONObject(i) else null
                if (item == null) {
                    views.setViewVisibility(rows[i], View.GONE)
                    continue
                }
                // Ticked as the Today page ticks, an open circle otherwise.
                val done = item.optBoolean("done")
                views.setTextViewText(marks[i], if (done) "✓" else "○")
                val tick = payload?.optString("markLearned").orEmpty()
                views.setContentDescription(marks[i], if (tick.isEmpty()) null else "$tick: ${item.optString("name")}")
                // A payload from before ticks could be made here has no `cal`:
                // the mark then opens the reading, as the rest of the row does.
                views.setOnClickPendingIntent(
                    marks[i],
                    if (item.has("cal")) TodayWidget.mark(context, item, id * 16 + 8 + i)
                    else TodayWidget.open(context, item.optString("link", Learning.TODAY_LINK), id * 16 + 1 + i),
                )
                views.setTextViewText(names[i], item.optString("name"))
                views.setTextViewText(refs[i], item.optString("ref"))
                views.setViewVisibility(rows[i], View.VISIBLE)
                views.setOnClickPendingIntent(rows[i], TodayWidget.open(context, item.optString("link", Learning.TODAY_LINK), id * 16 + 1 + i))
            }
            // More than fit: "+2", and Today (the whole widget) has the rest.
            val extra = (items?.length() ?: 0) - shown
            views.setTextViewText(R.id.more, if (extra > 0) "+$extra" else "")
            views.setViewVisibility(R.id.more, if (extra > 0) View.VISIBLE else View.GONE)
            val status = if (day == null) payload?.optString("openApp").orEmpty() else day.optString("status")
            views.setTextViewText(R.id.status, status)
            views.setViewVisibility(R.id.status, if (status.isEmpty()) View.GONE else View.VISIBLE)
            val reviews = day?.optString("reviews").orEmpty()
            views.setTextViewText(R.id.reviews, reviews)
            views.setViewVisibility(R.id.reviews, if (reviews.isEmpty()) View.GONE else View.VISIBLE)
            appWidgetManager.updateAppWidget(id, views)
        }
    }
}

/** Two cells by one or two: the place last read. */
class ContinueWidget : HomeWidgetProvider() {
    override fun onUpdate(context: Context, appWidgetManager: AppWidgetManager, appWidgetIds: IntArray, widgetData: SharedPreferences) {
        val payload = Learning.payload(widgetData)
        val place = payload?.optJSONObject("continue")
        for (id in appWidgetIds) {
            val views = RemoteViews(context.packageName, R.layout.continue_widget)
            val rtl = payload?.optBoolean("rtl") == true
            views.setInt(R.id.widget_root, "setLayoutDirection", if (rtl) View.LAYOUT_DIRECTION_RTL else View.LAYOUT_DIRECTION_LTR)
            val word = payload?.optString("continueWord").orEmpty().ifEmpty { context.getString(R.string.shortcut_continue) }
            views.setTextViewText(R.id.continue_word, word)
            // Nothing read yet: it opens the library's front page.
            views.setTextViewText(R.id.continue_title, place?.optString("title").orEmpty().ifEmpty { context.getString(R.string.widget_loading) })
            // A section whose name is the book's says it once.
            val book = place?.optString("book").orEmpty().takeIf { !place?.optString("title").orEmpty().startsWith(it) }.orEmpty()
            views.setTextViewText(R.id.continue_book, book)
            views.setViewVisibility(R.id.continue_book, if (book.isEmpty()) View.GONE else View.VISIBLE)
            views.setOnClickPendingIntent(R.id.widget_root, TodayWidget.open(context, Learning.CONTINUE_LINK, id * 16))
            appWidgetManager.updateAppWidget(id, views)
        }
    }
}
