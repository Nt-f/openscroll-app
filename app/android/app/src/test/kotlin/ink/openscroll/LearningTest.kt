package ink.openscroll

import android.app.Application
import android.appwidget.AppWidgetManager
import android.appwidget.AppWidgetProvider
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.graphics.Bitmap
import android.graphics.Canvas
import android.net.Uri
import android.view.View
import android.widget.TextView
import java.io.File
import java.time.LocalDate
import org.json.JSONArray
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.RuntimeEnvironment
import org.robolectric.Shadows.shadowOf
import org.robolectric.annotation.Config
import org.robolectric.annotation.GraphicsMode

/** The widgets and links against Android itself (a stand-in application: no Flutter engine). */
@RunWith(RobolectricTestRunner::class)
@Config(sdk = [34], application = Application::class)
@GraphicsMode(GraphicsMode.Mode.NATIVE)
class LearningTest {
    private val context: Context get() = RuntimeEnvironment.getApplication()
    private val today = LocalDate.now().toString()

    private fun item(cal: String, name: String, ref: String, done: Boolean = false) = JSONObject()
        .put("cal", cal).put("name", name).put("ref", ref).put("done", done).put("link", "openscroll://learn?cal=$cal&day=$today")

    private fun day(): JSONObject {
        val items = listOf(item("dafyomi", "Daf Yomi", "Menachos 22"), item("mishna", "Mishnah Yomis", "Avos 3:1-2"))
        return JSONObject().put("hebrew", "י״ב טבת תשפ״ז").put("civil", "TUESDAY · 22 DECEMBER").put("done", 0).put("total", 2)
            .put("count", "0 of 2 learned").put("counts", JSONArray(listOf("0 of 2 learned", "1 of 2 learned", "2 of 2 learned")))
            .put("next", items[0]).put("status", "").put("items", JSONArray(items)).put("reviews", "Chazarah · 3")
    }

    @Before
    fun save() {
        val payload = JSONObject().put("v", 1).put("rtl", false).put("allDone", "All learned today").put("markLearned", "Mark as learned")
            .put("continueWord", "Continue").put("openApp", "Open OpenScroll")
            .put("continue", JSONObject().put("title", "Berachos 20b").put("book", "Berachos").put("link", "openscroll://read/TBE1"))
            .put("days", JSONObject().put(today, day()))
        Learning.prefs(context).edit().clear().putString("openscroll.today", payload.toString()).commit()
    }

    private fun now() = Learning.today(Learning.payload(Learning.prefs(context)))!!
    private fun ticks() = JSONArray(Learning.prefs(context).getString("openscroll.ticks", "[]"))

    @Test
    fun `a tick is shown at once and written down for the app`() {
        assertTrue(Learning.mark(context, "dafyomi", today, true))
        assertEquals("1 of 2 learned", now().getString("count"))
        assertEquals("mishna", now().getJSONObject("next").getString("cal"))
        assertFalse("already so", Learning.mark(context, "dafyomi", today, true))
        assertFalse("no such learning", Learning.mark(context, "nothing", today, true))
        assertTrue(Learning.mark(context, "mishna", today, true))
        assertTrue(now().isNull("next"))
        assertEquals("All learned today", now().getString("status"))
        assertTrue(Learning.mark(context, "dafyomi", today, false))
        assertEquals("", now().getString("status"))

        val ids = (0 until ticks().length()).map { ticks().getJSONObject(it).getLong("id") }
        assertEquals(3, ids.size)
        assertEquals("in order, none alike", ids.sorted().distinct(), ids)
        // Taken in by the app: let go of at the next tick, the rest kept.
        Learning.prefs(context).edit().putString("openscroll.ticks.taken", "${ids[1]}").commit()
        Learning.mark(context, "mishna", today, false)
        assertEquals(ids[2], ticks().getJSONObject(0).getLong("id"))
        assertEquals(2, ticks().length())
    }

    private fun draw(provider: Class<out AppWidgetProvider>, layout: Int, w: Int, h: Int, name: String): View {
        val manager = shadowOf(AppWidgetManager.getInstance(context))
        val id = manager.createWidget(provider, layout)
        val view = manager.getViewFor(id)
        val d = context.resources.displayMetrics.density
        view.measure(View.MeasureSpec.makeMeasureSpec((w * d).toInt(), View.MeasureSpec.EXACTLY), View.MeasureSpec.makeMeasureSpec((h * d).toInt(), View.MeasureSpec.EXACTLY))
        view.layout(0, 0, view.measuredWidth, view.measuredHeight)
        System.getenv("WIDGET_SHOTS")?.let { dir ->
            val shot = Bitmap.createBitmap(view.width, view.height, Bitmap.Config.ARGB_8888)
            view.draw(Canvas(shot))
            File(dir, "$name.png").outputStream().use { shot.compress(Bitmap.CompressFormat.PNG, 100, it) }
        }
        return view
    }

    private fun View.text(id: Int) = findViewById<TextView>(id).text.toString()

    @Test
    @Config(qualifiers = "xhdpi")
    fun `the mark on a row ticks it, and the row opens it`() {
        val view = draw(TodayWidgetMedium::class.java, R.layout.today_widget_medium, 320, 220, "today")
        assertEquals("Menachos 22", view.text(R.id.ref_0))
        assertEquals("○", view.text(R.id.mark_0))
        assertEquals("Mark as learned: Daf Yomi", view.findViewById<View>(R.id.mark_0).contentDescription)
        view.findViewById<View>(R.id.mark_0).performClick()
        val sent = shadowOf(context as Application).broadcastIntents.last()
        assertEquals(MarkLearnedReceiver::class.java.name, sent.component?.className)
        MarkLearnedReceiver().onReceive(context, sent)
        assertTrue(now().getJSONArray("items").getJSONObject(0).getBoolean("done"))
        assertEquals("✓", draw(TodayWidgetMedium::class.java, R.layout.today_widget_medium, 320, 220, "today-ticked").text(R.id.mark_0))
        view.findViewById<View>(R.id.row_1).performClick()
        assertEquals("openscroll://learn?cal=mishna&day=$today", shadowOf(context as Application).nextStartedActivity.dataString)
    }

    @Test
    @Config(qualifiers = "xhdpi")
    fun `the place last read, and before there is one`() {
        val view = draw(ContinueWidget::class.java, R.layout.continue_widget, 170, 80, "continue")
        assertEquals("Berachos 20b", view.text(R.id.continue_title))
        assertEquals("the title says the book already", View.GONE, view.findViewById<View>(R.id.continue_book).visibility)
        Learning.prefs(context).edit().clear().commit()
        assertEquals("OpenScroll", draw(ContinueWidget::class.java, R.layout.continue_widget, 170, 80, "continue-none").text(R.id.continue_title))
        draw(TodayWidgetSmall::class.java, R.layout.today_widget_small, 160, 160, "small-none")
    }

    private fun opens(link: String) = context.packageManager
        .queryIntentActivities(Intent(Intent.ACTION_VIEW, Uri.parse(link)).addCategory(Intent.CATEGORY_BROWSABLE), PackageManager.MATCH_DEFAULT_ONLY)
        .any { it.activityInfo.name == MainActivity::class.java.name }

    @Test
    fun `OpenScroll's own links come here, and no one else's`() {
        for (link in listOf("openscroll://daf/yoma/2a", "https://openscroll.ink/app", "https://openscroll.ink/app/#/read/TBE1?file=a.xml")) assertTrue(link, opens(link))
        for (link in listOf("https://openscroll.ink/", "https://openscroll.ink/privacy.html", "https://openscroll.ink/apparel", "https://app.artscroll.com/page/x", "artscroll://artscroll/page/x")) assertFalse(link, opens(link))
        val receiver = context.packageManager.getReceiverInfo(android.content.ComponentName(context, MarkLearnedReceiver::class.java), 0)
        assertFalse("ticks come only from our own widgets", receiver.exported)
        assertNull(context.packageManager.resolveActivity(Intent(Intent.ACTION_VIEW, Uri.parse("openscrolls://x")), 0))
        assertNotNull(context.resources.getXml(R.xml.shortcuts))
    }
}
