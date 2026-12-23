package ink.openscroll

import android.content.Intent
import androidx.core.content.FileProvider
import android.os.Bundle
import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyProperties
import android.util.Base64
import java.io.File
import java.security.KeyStore
import java.security.SecureRandom
import javax.crypto.Cipher
import javax.crypto.KeyGenerator
import javax.crypto.SecretKey
import javax.crypto.spec.GCMParameterSpec
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

// Receives text shared from another app's share sheet (ACTION_SEND
// text/plain) and hands it to Dart (lib/state/share_inbox.dart), which opens
// it if it is an ArtScroll link. Sharing is the reader's choice, unlike a
// VIEW filter for artscroll:// or app.artscroll.com, which would compete
// with the official app for its own links.
//
// OpenScroll's own links arrive the same way, over a channel of their own
// (lib/state/launch_inbox.dart): from the widgets (TodayWidget.kt) as an
// OPEN_LEARNING intent; from the shortcuts, an assistant or anywhere else as
// VIEW, openscroll:// or https://openscroll.ink/app. What they may open is
// decided in Dart (lib/core/app_links.dart), as any app can send one.
class MainActivity : FlutterActivity() {
    companion object {
        private const val KEY_ALIAS = "openscroll_content"
    }

    private var channel: MethodChannel? = null

    // What launched the activity, held until Dart is ready to ask for it.
    private var pending: String? = null
    private var launch: MethodChannel? = null
    private var pendingLink: String? = null

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        // A recreated activity still carries the intent that first launched
        // it; reading it again would reopen the link.
        if (savedInstanceState == null) {
            pending = sharedText(intent)
            pendingLink = appLink(intent)
        }
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        channel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "openscroll/share").also {
            it.setMethodCallHandler { call, result ->
                if (call.method == "take") {
                    result.success(pending)
                    pending = null
                } else {
                    result.notImplemented()
                }
            }
        }
        // The key the downloaded books are encrypted with (lib/core/content_key.dart).
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "openscroll/keystore").setMethodCallHandler { call, result ->
            if (call.method != "contentKey") return@setMethodCallHandler result.notImplemented()
            try {
                result.success(contentKey())
            } catch (e: Exception) {
                result.error("keystore", e.message, null)
            }
        }
        // An APK from the site updating itself (lib/state/app_update.dart): the
        // new one goes to Android's installer, which asks. Only that build has
        // the provider and the permission (src/direct/AndroidManifest.xml).
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "openscroll/update").setMethodCallHandler { call, result ->
            if (call.method != "install") return@setMethodCallHandler result.notImplemented()
            try {
                val apk = FileProvider.getUriForFile(this, "$packageName.update", File(call.arguments as String))
                startActivity(
                    Intent(Intent.ACTION_VIEW)
                        .setDataAndType(apk, "application/vnd.android.package-archive")
                        .addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION),
                )
                result.success(null)
            } catch (e: Exception) {
                result.error("install", e.message, null)
            }
        }
        launch = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "openscroll/launch").also {
            it.setMethodCallHandler { call, result ->
                if (call.method == "take") {
                    result.success(pendingLink)
                    pendingLink = null
                } else {
                    result.notImplemented()
                }
            }
        }
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        appLink(intent)?.let { link ->
            val live = launch
            if (live != null) live.invokeMethod("open", link) else pendingLink = link
            return
        }
        val text = sharedText(intent) ?: return
        val live = channel
        if (live != null) live.invokeMethod("shared", text) else pending = text
    }

    /**
     * The books' key: 32 random bytes made once, kept in this app's
     * preferences wrapped (AES-GCM) by a key in the Android Keystore, which
     * never leaves it. Copied off the phone, neither the books nor the
     * wrapped key can be read.
     *
     * A backup restored onto another phone brings the wrapped key but not
     * the Keystore's: it cannot be unwrapped there, so a new key is made and
     * the books are fetched again. If the Keystore's key is here and still
     * fails, that is an error, never a new key: a new one would make every
     * stored book unreadable for good.
     */
    private fun contentKey(): String {
        val prefs = getSharedPreferences("openscroll_keystore", MODE_PRIVATE)
        val store = KeyStore.getInstance("AndroidKeyStore").apply { load(null) }
        val existing = store.getKey(KEY_ALIAS, null) as? SecretKey
        val wrapping = existing ?: KeyGenerator.getInstance(KeyProperties.KEY_ALGORITHM_AES, "AndroidKeyStore").run {
            init(
                KeyGenParameterSpec.Builder(KEY_ALIAS, KeyProperties.PURPOSE_ENCRYPT or KeyProperties.PURPOSE_DECRYPT)
                    .setBlockModes(KeyProperties.BLOCK_MODE_GCM)
                    .setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE)
                    .setKeySize(256)
                    .build(),
            )
            generateKey()
        }
        val wrapped = prefs.getString("wrapped", null)
        if (wrapped != null && existing != null) {
            val bytes = Base64.decode(wrapped, Base64.NO_WRAP)
            val cipher = Cipher.getInstance("AES/GCM/NoPadding")
            cipher.init(Cipher.DECRYPT_MODE, wrapping, GCMParameterSpec(128, bytes, 0, 12))
            return Base64.encodeToString(cipher.doFinal(bytes, 12, bytes.size - 12), Base64.NO_WRAP)
        }
        val key = ByteArray(32).also { SecureRandom().nextBytes(it) }
        val cipher = Cipher.getInstance("AES/GCM/NoPadding")
        cipher.init(Cipher.ENCRYPT_MODE, wrapping)
        val sealed = cipher.iv + cipher.doFinal(key)
        prefs.edit().putString("wrapped", Base64.encodeToString(sealed, Base64.NO_WRAP)).commit()
        return Base64.encodeToString(key, Base64.NO_WRAP)
    }

    private fun sharedText(intent: Intent?): String? {
        if (intent?.action != Intent.ACTION_SEND) return null
        // Reopened from Recents, the activity is handed its first intent
        // again; that link was already opened.
        if ((intent.flags and Intent.FLAG_ACTIVITY_LAUNCHED_FROM_HISTORY) != 0) return null
        if (intent.type?.startsWith("text/") != true) return null
        return intent.getStringExtra(Intent.EXTRA_TEXT)?.takeIf { it.isNotBlank() }
    }

    private fun appLink(intent: Intent?): String? {
        if (intent?.action != TodayWidget.ACTION_OPEN && intent?.action != Intent.ACTION_VIEW) return null
        // As for a share: Recents hands back the tap that first opened it.
        if ((intent.flags and Intent.FLAG_ACTIVITY_LAUNCHED_FROM_HISTORY) != 0) return null
        return intent.dataString?.takeIf { it.startsWith("openscroll://") || it.startsWith("https://openscroll.ink/") }
    }
}
