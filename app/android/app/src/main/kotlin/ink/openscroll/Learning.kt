package ink.openscroll

import android.appwidget.AppWidgetManager
import android.content.BroadcastReceiver
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.content.SharedPreferences
import es.antonborri.home_widget.HomeWidgetPlugin
import org.json.JSONArray
import org.json.JSONObject
import java.time.LocalDate

// The day's learning as the app last sent it out (lib/core/widget_payload.dart),
// and the ticks made on it outside the app: by the widgets, the shortcuts and
// an assistant (LearningFunctions.kt). iOS has the same in LearningStore.swift.
object Learning {
    private const val PAYLOAD = "openscroll.today"

    // Written only here, never by the app, which keeps the last it has taken
    // in under TAKEN: neither side can lose what the other wrote.
    private const val TICKS = "openscroll.ticks"
    private const val TAKEN = "openscroll.ticks.taken"
    private const val VERSION = 1

    const val TODAY_LINK = "openscroll://today"
    const val CONTINUE_LINK = "openscroll://continue"

    fun prefs(context: Context): SharedPreferences = HomeWidgetPlugin.getData(context)

    /** The whole payload, or null if none is saved or it is of another version. */
    fun payload(prefs: SharedPreferences): JSONObject? = try {
        prefs.getString(PAYLOAD, null)?.let { JSONObject(it) }?.takeIf { it.optInt("v") == VERSION }
    } catch (e: Exception) {
        null
    }

    /** Today's entry, by the device's own date. */
    fun today(payload: JSONObject?): JSONObject? = payload?.optJSONObject("days")?.optJSONObject(LocalDate.now().toString())

    fun items(day: JSONObject?): List<JSONObject> {
        val items = day?.optJSONArray("items") ?: return emptyList()
        return (0 until items.length()).mapNotNull { items.optJSONObject(it) }
    }

    /**
     * Ticks [calendar]'s learning of [day] (or unticks it): noted for the app
     * to take in when it next runs, and shown on the widgets at once. False
     * when that day has no such learning, or it is so already.
     */
    @Synchronized
    fun mark(context: Context, calendar: String, day: String, done: Boolean): Boolean {
        val prefs = prefs(context)
        val payload = payload(prefs) ?: return false
        val entry = payload.optJSONObject("days")?.optJSONObject(day) ?: return false
        val item = items(entry).firstOrNull { it.optString("cal") == calendar } ?: return false
        if (item.optBoolean("done") == done) return false
        item.put("done", done)
        settle(payload, entry)

        val taken = prefs.getString(TAKEN, null)?.toLongOrNull() ?: 0
        val waiting = JSONArray()
        var last = taken
        val before = try { JSONArray(prefs.getString(TICKS, null) ?: "[]") } catch (e: Exception) { JSONArray() }
        for (i in 0 until before.length()) {
            val tick = before.optJSONObject(i) ?: continue
            if (tick.optLong("id") <= taken) continue
            waiting.put(tick)
            last = maxOf(last, tick.optLong("id"))
        }
        // The clock, but never backwards.
        val id = maxOf(System.currentTimeMillis(), last + 1)
        waiting.put(JSONObject().put("id", id).put("cal", calendar).put("day", day).put("done", done))
        // On the disk before the widget says so: this process may be ended at once.
        prefs.edit().putString(TICKS, waiting.toString()).putString(PAYLOAD, payload.toString()).commit()
        redraw(context)
        return true
    }

    /** The day's count, next reading and closing word, after a tick. */
    private fun settle(payload: JSONObject, entry: JSONObject) {
        val items = items(entry)
        val done = items.count { it.optBoolean("done") }
        entry.put("done", done)
        entry.optJSONArray("counts")?.optString(done)?.takeIf { it.isNotEmpty() }?.let { entry.put("count", it) }
        val next = items.firstOrNull { !it.optBoolean("done") }
        entry.put("next", next?.let { JSONObject(it.toString()) } ?: JSONObject.NULL)
        entry.put("status", if (next == null) payload.optString("allDone") else "")
    }

    private fun redraw(context: Context) {
        val manager = AppWidgetManager.getInstance(context) ?: return
        for (provider in listOf(TodayWidgetSmall::class.java, TodayWidgetMedium::class.java)) {
            val ids = manager.getAppWidgetIds(ComponentName(context, provider))
            if (ids.isEmpty()) continue
            context.sendBroadcast(
                Intent(context, provider).setAction(AppWidgetManager.ACTION_APPWIDGET_UPDATE).putExtra(AppWidgetManager.EXTRA_APPWIDGET_IDS, ids),
            )
        }
    }
}

/** A tick on the widget. Not exported: only this app's own PendingIntents reach it. */
class MarkLearnedReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        val calendar = intent.data?.getQueryParameter("cal") ?: return
        val day = intent.data?.getQueryParameter("day") ?: return
        Learning.mark(context, calendar, day, intent.data?.getQueryParameter("done") == "1")
    }
}
