package ink.openscroll

import android.app.PendingIntent
import android.content.Intent
import android.net.Uri
import androidx.annotation.RequiresApi
import androidx.appfunctions.AppFunctionElementNotFoundException
import androidx.appfunctions.AppFunctionInvalidArgumentException
import androidx.appfunctions.AppFunctionSerializable
import androidx.appfunctions.AppFunctionService
import androidx.appfunctions.AppFunctionServiceEntryPoint
import androidx.appfunctions.AppFunctionDeclaration
import java.time.LocalDate
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext

// What an assistant on the phone (Gemini, on Android 16 and up) can do with
// OpenScroll without opening it, or have it open: Android's counterpart of
// the iPhone's App Intents (ios/Runner/AppIntents.swift), over the same data
// as the widgets (Learning.kt). LearningFunctionService is generated from
// this class; only the system can bind it.

/** One of the reader's daily learning programmes, and today's portion of it. */
@AppFunctionSerializable(isDescribedByKDoc = true)
data class Reading(
    /** Identifies the programme, for markLearned. */
    val id: String,
    /** The programme's name, such as Daf Yomi. */
    val programme: String,
    /** What is learned today, such as Berachos 2. */
    val portion: String,
    /** Whether today's portion is marked as learned. */
    val learned: Boolean,
)

/** Which programme to mark, and how. */
@AppFunctionSerializable(isDescribedByKDoc = true)
data class MarkLearnedParams(
    /** The programme's id, from getTodaysLearning. */
    val id: String,
    /** True to mark today's portion as learned, false to take the mark off. */
    val learned: Boolean,
)

/** A daf of the Talmud Bavli. */
@AppFunctionSerializable(isDescribedByKDoc = true)
data class DafParams(
    /** The tractate's name in Ashkenazi transliteration, such as Berachos or Bava Kamma. */
    val tractate: String,
    /** The daf and its side, such as 2a or 27b. */
    val daf: String,
)

@RequiresApi(36)
@AppFunctionServiceEntryPoint(serviceName = "LearningFunctionService", appFunctionXmlFileName = "learning_functions")
abstract class BaseLearningFunctionService : AppFunctionService() {

    /**
     * Lists the reader's daily learning for today, such as Daf Yomi, and what of it is marked as learned.
     *
     * @return Today's portion of each programme the reader follows. Empty when nothing is scheduled, or the app has not been opened for some days.
     */
    @AppFunctionDeclaration(isDescribedByKDoc = true)
    suspend fun getTodaysLearning(): List<Reading> = withContext(Dispatchers.IO) { readings() }

    /**
     * Marks today's portion of a daily learning programme as learned, or takes the mark off.
     *
     * @param params The programme, and whether it is learned.
     * @return Today's learning as it now stands.
     */
    @AppFunctionDeclaration(isDescribedByKDoc = true)
    suspend fun markLearned(params: MarkLearnedParams): List<Reading> = withContext(Dispatchers.IO) {
        if (readings().none { it.id == params.id }) throw AppFunctionElementNotFoundException("No such programme today: ${params.id}")
        Learning.mark(this@BaseLearningFunctionService, params.id, LocalDate.now().toString(), params.learned)
        readings()
    }

    /**
     * Opens a daf of the Talmud Bavli for reading, in the edition the reader uses.
     *
     * @param params The tractate and daf.
     * @return Opens the daf in OpenScroll.
     */
    @AppFunctionDeclaration(isDescribedByKDoc = true)
    suspend fun openDaf(params: DafParams): PendingIntent {
        if (params.tractate.isBlank() || !Regex("^\\s*\\d{1,3}\\s*[ab]?\\s*$").matches(params.daf.lowercase())) {
            throw AppFunctionInvalidArgumentException("A daf is a tractate and a page, such as Berachos 2a")
        }
        return open(
            Uri.Builder().scheme("openscroll").authority("daf")
                .appendQueryParameter("tractate", params.tractate).appendQueryParameter("daf", params.daf.trim()).build(),
        )
    }

    /**
     * Opens the place the reader last read.
     *
     * @return Opens that place in OpenScroll.
     */
    @AppFunctionDeclaration(isDescribedByKDoc = true)
    suspend fun continueReading(): PendingIntent = open(Uri.parse(Learning.CONTINUE_LINK))

    private fun readings(): List<Reading> = Learning.items(Learning.today(Learning.payload(Learning.prefs(this))))
        .filter { it.has("cal") }
        .map { Reading(it.optString("cal"), it.optString("name"), it.optString("ref"), it.optBoolean("done")) }

    private fun open(link: Uri): PendingIntent = PendingIntent.getActivity(
        this,
        link.hashCode(),
        Intent(Intent.ACTION_VIEW, link, this, MainActivity::class.java).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK),
        PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
    )
}
