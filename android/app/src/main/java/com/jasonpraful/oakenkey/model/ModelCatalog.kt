package com.jasonpraful.oakenkey.model

import android.content.Context
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.withContext
import kotlinx.serialization.Serializable
import kotlinx.serialization.json.Json
import java.io.File
import java.io.FileOutputStream
import java.net.HttpURLConnection
import java.net.URL
import java.util.Locale
import java.util.zip.GZIPInputStream

@Serializable
data class LanguagePack(
    val id: String,
    val file: String,
    val gzFile: String,
    val name: String,
    val langs: List<String>,
    val sizeMB: Double,
    val url: String,
    /**
     * The speech engine version this file needs. A higher one replaces an older pack for
     * the languages both have.
     */
    val version: Int,
)

@Serializable
data class CatalogFile(
    val version: Int,
    val source: String,
    val packs: List<LanguagePack>,
)

class ModelStore(private val context: Context) {
    private val json = Json { ignoreUnknownKeys = true }
    private val prefs = context.getSharedPreferences("tinyasr_prefs", Context.MODE_PRIVATE)

    val modelsDir: File = File(context.filesDir, "tinyasr_models").apply { mkdirs() }

    val allPacks: List<LanguagePack> by lazy {
        val text = context.assets.open("catalog.json").bufferedReader().use { it.readText() }
        json.decodeFromString<CatalogFile>(text).packs
    }

    private val _downloadedIDs = MutableStateFlow(scanDownloaded())
    val downloadedIDs: StateFlow<Set<String>> = _downloadedIDs

    private val _downloading = MutableStateFlow<Map<String, Float>>(emptyMap())
    val downloading: StateFlow<Map<String, Float>> = _downloading

    var selectedLanguage: String
        get() = prefs.getString("selected_lang", "auto") ?: "auto"
        set(value) = prefs.edit().putString("selected_lang", value).apply()

    var autoCopyToClipboard: Boolean
        get() = prefs.getBoolean("auto_copy", true)
        set(value) = prefs.edit().putBoolean("auto_copy", value).apply()

    var cleanupTranscripts: Boolean
        get() = prefs.getBoolean("cleanup_transcripts", false)
        set(value) = prefs.edit().putBoolean("cleanup_transcripts", value).apply()

    var formatLists: Boolean
        get() = prefs.getBoolean("format_lists", true)
        set(value) = prefs.edit().putBoolean("format_lists", value).apply()

    /** Suggestions from the user's autofill service, such as a password manager. */
    var autofillSuggestions: Boolean
        get() = prefs.getBoolean("autofill_suggestions", true)
        set(value) = prefs.edit().putBoolean("autofill_suggestions", value).apply()

    var clipboardHistoryEnabled: Boolean
        get() = prefs.getBoolean("clipboard_history", true)
        set(value) = prefs.edit().putBoolean("clipboard_history", value).apply()

    var clipboardLifetimeMs: Long
        get() = prefs.getLong("clipboard_lifetime_ms", ClipboardHistory.DEFAULT_LIFETIME_MS)
        set(value) = prefs.edit().putLong("clipboard_lifetime_ms", value).apply()

    /** In noBackupFilesDir so copied text is not uploaded with an Android backup. */
    val clipboardHistory = ClipboardHistory(
        File(context.noBackupFilesDir, "clipboard-history.json"),
        isEnabled = { clipboardHistoryEnabled },
        lifetimeMs = { clipboardLifetimeMs },
    )

    var lastDetectedLanguage: String?
        get() = prefs.getString("last_detected_lang", null)
        set(value) = prefs.edit().putString("last_detected_lang", value).apply()

    private val region: String get() = Locale.getDefault().country

    /** Every language that can be dictated now, with the pack it runs on. */
    private val languageChoices: List<LanguageChoice>
        get() {
            val dl = scanDownloaded()
            return LanguageChoices.of(allPacks.filter { it.id in dl })
        }

    fun detectableLanguages(current: String): List<LanguageChoice> =
        LanguageChoices.detectable(languageChoices, current, region)

    fun downloadedPackFor(code: String): LanguagePack? =
        LanguageChoices.find(code, languageChoices, region)?.pack

    fun fileFor(pack: LanguagePack): File = File(modelsDir, pack.file)

    fun refresh() {
        _downloadedIDs.value = scanDownloaded()
    }

    private fun scanDownloaded(): Set<String> {
        val existing = modelsDir.list()?.toSet().orEmpty()
        return allPacks.filter { it.file in existing }.map { it.id }.toSet()
    }

    fun resolveActivePack(): Pair<LanguagePack, String>? {
        val choices = languageChoices
        val wanted = selectedLanguage.takeIf { it != "auto" }
        val match = listOfNotNull(wanted, lastDetectedLanguage, "en")
            .firstNotNullOfOrNull { LanguageChoices.find(it, choices, region) }
            ?: choices.firstOrNull()
        return match?.let { it.pack to it.code }
    }

    suspend fun downloadPack(pack: LanguagePack) = withContext(Dispatchers.IO) {
        if (fileFor(pack).exists()) return@withContext
        _downloading.value = _downloading.value + (pack.id to 0.02f)
        val tmp = File(context.cacheDir, "${pack.id}.tzf.tmp")
        try {
            val conn = (URL(pack.url).openConnection() as HttpURLConnection).apply {
                connectTimeout = 15_000
                readTimeout = 30_000
                setRequestProperty("User-Agent", "Oakenkey-Android/1.0")
            }
            val total = conn.contentLengthLong.coerceAtLeast(1L)
            conn.inputStream.use { rawIn ->
                var readTotal = 0L
                val countingIn = object : java.io.FilterInputStream(rawIn) {
                    override fun read(b: ByteArray, off: Int, len: Int): Int {
                        val n = super.read(b, off, len)
                        if (n > 0) {
                            readTotal += n
                            _downloading.value = _downloading.value + (pack.id to (readTotal.toFloat() / total).coerceIn(0.02f, 0.98f))
                        }
                        return n
                    }
                }
                GZIPInputStream(countingIn).use { gz ->
                    FileOutputStream(tmp).use { out ->
                        gz.copyTo(out, bufferSize = 64 * 1024)
                    }
                }
            }
            val dest = fileFor(pack)
            if (dest.exists()) dest.delete()
            tmp.renameTo(dest)
            refresh()
        } finally {
            tmp.delete()
            _downloading.value = _downloading.value - pack.id
        }
    }

    fun deletePack(pack: LanguagePack) {
        fileFor(pack).delete()
        refresh()
    }
}
