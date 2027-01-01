package com.jasonpraful.oakenkey.engine

import android.annotation.SuppressLint
import android.content.Context
import android.media.AudioFormat
import android.media.AudioRecord
import android.media.MediaRecorder
import android.os.Build
import com.jasonpraful.oakenkey.model.LanguagePack
import com.jasonpraful.oakenkey.model.ModelStore
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.isActive
import kotlinx.coroutines.launch
import org.json.JSONArray
import java.io.File
import java.nio.ByteBuffer

object TinyASRNative {
    init {
        System.loadLibrary("tinyasr_jni")
    }

    external fun isAvailable(): Boolean
    external fun loadModel(modelBuf: ByteBuffer, vadBuf: ByteBuffer, paraBuf: ByteBuffer?): Long
    external fun freeModel(handle: Long)
    external fun loadLid(modelBuf: ByteBuffer, vadBuf: ByteBuffer): Boolean
    external fun detectLanguage(pcm: FloatArray, candidates: String): String?
    external fun sessionNew(modelHandle: Long, lang: String): Long
    external fun sessionSetContext(sessionHandle: Long, context: String)
    external fun sessionPush(sessionHandle: Long, pcm: FloatArray): ByteArray?
    external fun sessionFinish(sessionHandle: Long): ByteArray?
}

/**
 * On-demand single-model TinyASR controller for Android IME.
 * Keeps at most 1 .tzf language pack loaded in RAM (~100-120 MiB), evicting the prior pack
 * automatically when switching languages.
 */
class TinyASREngine(
    private val context: Context,
    private val store: ModelStore,
) {
    private var loadedPackID: String? = null
    private var modelHandle: Long = 0L
    private var sessionHandle: Long = 0L
    private var recordJob: Job? = null
    private var lidReady = false

    private fun readAssetDirect(name: String): ByteBuffer {
        val bytes = sequenceOf(name, "assets/$name").mapNotNull { path ->
            runCatching { context.assets.open(path).use { it.readBytes() } }.getOrNull()
        }.firstOrNull() ?: error("Missing asset $name")
        return ByteBuffer.allocateDirect(bytes.size).apply {
            put(bytes)
            rewind()
        }
    }

    private fun readFileDirect(file: File): ByteBuffer {
        val bytes = file.readBytes()
        return ByteBuffer.allocateDirect(bytes.size).apply {
            put(bytes)
            rewind()
        }
    }

    @Synchronized
    private fun ensureModelLoaded(pack: LanguagePack): Boolean {
        if (!TinyASRNative.isAvailable()) return false
        if (loadedPackID == pack.id && modelHandle != 0L) return true
        if (modelHandle != 0L) {
            TinyASRNative.freeModel(modelHandle)
            modelHandle = 0L
            loadedPackID = null
        }
        val file = store.fileFor(pack)
        if (!file.exists()) return false
        val handle = TinyASRNative.loadModel(
            readFileDirect(file),
            readAssetDirect("silero_vad.onnx"),
            runCatching { readAssetDirect("tinypar.tpar") }.getOrNull(),
        )
        if (handle == 0L) return false
        modelHandle = handle
        loadedPackID = pack.id
        if (!lidReady) {
            lidReady = TinyASRNative.loadLid(
                readAssetDirect("tinylid.bin"),
                readAssetDirect("silero_vad.onnx"),
            )
        }
        return true
    }

    private fun detectedLanguage(pcm: FloatArray): Pair<String, Float>? {
        if (!lidReady || pcm.isEmpty()) return null
        val candidates = store.downloadedLanguageCodes.joinToString(",")
        if (candidates.isEmpty()) return null
        val raw = TinyASRNative.detectLanguage(pcm, candidates) ?: return null
        val parts = raw.split("|")
        if (parts.size != 2) return null
        val p = parts[1].toFloatOrNull() ?: return null
        return parts[0] to p
    }

    private data class DecodeResult(
        val text: String,
        val words: List<SpokenPunctuation.TimedWord>,
        val eou: Double?,
    )

    private fun decodeAll(
        lang: String,
        chunks: List<FloatArray>,
        context: String,
        onPartial: (String) -> Unit,
    ): DecodeResult {
        val session = TinyASRNative.sessionNew(modelHandle, lang)
        if (session == 0L) return DecodeResult("", emptyList(), null)
        if (context.isNotBlank()) TinyASRNative.sessionSetContext(session, context)
        var committed = ""
        var replaced: String? = null
        var words = mutableListOf<SpokenPunctuation.TimedWord>()
        var eou: Double? = null
        for (chunk in chunks) {
            parseEvents(
                TinyASRNative.sessionPush(session, chunk),
                onPartial = onPartial,
                onCommit = { text, eventWords ->
                    committed = if (committed.isEmpty()) text else "$committed $text"
                    words.addAll(eventWords)
                },
                onReplace = { text, eventWords ->
                    replaced = text
                    words = eventWords.toMutableList()
                },
                onEou = { eou = it },
            )
        }
        parseEvents(
            TinyASRNative.sessionFinish(session),
            onPartial = onPartial,
            onCommit = { text, eventWords ->
                committed = if (committed.isEmpty()) text else "$committed $text"
                words.addAll(eventWords)
            },
            onReplace = { text, eventWords ->
                replaced = text
                words = eventWords.toMutableList()
            },
            onEou = { eou = it },
        )
        return DecodeResult((replaced ?: committed).trim(), words, eou)
    }

    @SuppressLint("MissingPermission")
    fun start(
        scope: CoroutineScope,
        onPartial: (String) -> Unit,
        onCommit: (String) -> Unit,
        onError: (String) -> Unit,
        context: String = "",
    ) {
        val active = store.resolveActivePack()
        if (active == null) {
            onError("Download a language pack in the Oakenkey app first.")
            return
        }
        if (!TinyASRNative.isAvailable()) {
            onError("Run scripts/prepare-android-tinyasr.sh to bundle libtinyasr.a.")
            return
        }

        recordJob?.cancel()
        recordJob = scope.launch(Dispatchers.Default) {
            val (pack, lang) = active
            if (!ensureModelLoaded(pack)) {
                onError("Failed to load ${pack.name}.")
                return@launch
            }
            val session = TinyASRNative.sessionNew(modelHandle, lang)
            if (session == 0L) {
                onError("Could not start session for $lang.")
                return@launch
            }
            if (context.isNotBlank()) TinyASRNative.sessionSetContext(session, context.takeLast(400))
            sessionHandle = session

            val sampleRate = 16_000
            val minBuf = AudioRecord.getMinBufferSize(
                sampleRate,
                AudioFormat.CHANNEL_IN_MONO,
                AudioFormat.ENCODING_PCM_16BIT,
            ).coerceAtLeast(3200)

            val source = if (Build.VERSION.SDK_INT >= 24) {
                MediaRecorder.AudioSource.UNPROCESSED
            } else {
                MediaRecorder.AudioSource.VOICE_RECOGNITION
            }
            val recorder = AudioRecord(
                source,
                sampleRate,
                AudioFormat.CHANNEL_IN_MONO,
                AudioFormat.ENCODING_PCM_16BIT,
                // Decoding runs between reads. Ten seconds of room keeps a slow decode
                // from overwriting speech that has not been read yet.
                maxOf(minBuf * 2, sampleRate * 2 * 10),
            )

            val shortBuf = ShortArray(1600)
            val floatBuf = FloatArray(1600)
            var committed = ""
            var replaced: String? = null
            var words = mutableListOf<SpokenPunctuation.TimedWord>()
            var eou: Double? = null
            val recorded = mutableListOf<FloatArray>()
            var activeLang = lang
            var activeSession = session
            var recordedSamples = 0
            var liveLidChecked = false
            val auto = store.selectedLanguage == "auto" && store.downloadedLanguageCodes.size > 1

            fun mergedRecording(): FloatArray {
                val merged = FloatArray(recorded.sumOf { it.size })
                var offset = 0
                for (chunk in recorded) {
                    chunk.copyInto(merged, offset)
                    offset += chunk.size
                }
                return merged
            }

            fun commitResult(result: DecodeResult) {
                onCommit(
                    DictationPostProcessor.apply(
                        result.text, result.words, result.eou, store.cleanupTranscripts, store.formatLists,
                    )
                )
            }

            try {
                recorder.startRecording()
                while (isActive) {
                    val read = recorder.read(shortBuf, 0, shortBuf.size)
                    if (read > 0) {
                        for (i in 0 until read) floatBuf[i] = shortBuf[i] / 32768f
                        val chunk = if (read == floatBuf.size) floatBuf.copyOf() else floatBuf.copyOf(read)
                        recorded.add(chunk)
                        recordedSamples += chunk.size
                        val bytes = TinyASRNative.sessionPush(activeSession, chunk)
                        parseEvents(
                            bytes,
                            onPartial = { onPartial(DictationPostProcessor.apply(it, cleanup = store.cleanupTranscripts)) },
                            onCommit = { text, eventWords ->
                                committed = if (committed.isEmpty()) text else "$committed $text"
                                words.addAll(eventWords)
                            },
                            onReplace = { text, eventWords ->
                                replaced = text
                                words = eventWords.toMutableList()
                            },
                            onEou = { eou = it },
                        )
                        if (auto && !liveLidChecked && recordedSamples >= 32_000) {
                            liveLidChecked = true
                            val verdict = detectedLanguage(mergedRecording())
                            if (verdict != null && verdict.second >= 0.75f && verdict.first != activeLang) {
                                val pack = store.allPacks.firstOrNull { candidate ->
                                    candidate.langs.any { it.equals(verdict.first, true) } && store.fileFor(candidate).exists()
                                }
                                if (pack != null && ensureModelLoaded(pack)) {
                                    TinyASRNative.sessionFinish(activeSession)
                                    activeLang = verdict.first
                                    store.lastDetectedLanguage = activeLang
                                    committed = ""
                                    replaced = null
                                    words = mutableListOf()
                                    eou = null
                                    activeSession = TinyASRNative.sessionNew(modelHandle, activeLang)
                                    if (activeSession != 0L && context.isNotBlank()) {
                                        TinyASRNative.sessionSetContext(activeSession, context.takeLast(400))
                                    }
                                    sessionHandle = activeSession
                                    if (activeSession != 0L) {
                                        for (chunkReplay in recorded) {
                                            parseEvents(
                                                TinyASRNative.sessionPush(activeSession, chunkReplay),
                                                onPartial = { onPartial(DictationPostProcessor.apply(it, cleanup = store.cleanupTranscripts)) },
                                                onCommit = { text, eventWords ->
                                                    committed = if (committed.isEmpty()) text else "$committed $text"
                                                    words.addAll(eventWords)
                                                },
                                                onReplace = { text, eventWords ->
                                                    replaced = text
                                                    words = eventWords.toMutableList()
                                                },
                                                onEou = { eou = it },
                                            )
                                        }
                                    }
                                }
                            } else if (verdict != null && verdict.second >= 0.55f) {
                                store.lastDetectedLanguage = verdict.first
                            }
                        }
                    }
                }
            } finally {
                runCatching { recorder.stop() }
                recorder.release()
                if (auto && recorded.isNotEmpty()) {
                    val verdict = detectedLanguage(mergedRecording())
                    if (verdict != null && verdict.second >= 0.4f && verdict.first != activeLang) {
                        val pack = store.allPacks.firstOrNull { candidate ->
                            candidate.langs.any { it.equals(verdict.first, true) } && store.fileFor(candidate).exists()
                        }
                        if (pack != null && ensureModelLoaded(pack)) {
                            if (activeSession != 0L) TinyASRNative.sessionFinish(activeSession)
                            sessionHandle = 0L
                            activeLang = verdict.first
                            store.lastDetectedLanguage = activeLang
                            commitResult(decodeAll(activeLang, recorded, context.takeLast(400), onPartial))
                            return@launch
                        }
                    } else if (verdict != null && verdict.second >= 0.55f) {
                        store.lastDetectedLanguage = verdict.first
                    }
                }
                val finalBytes = if (activeSession != 0L) TinyASRNative.sessionFinish(activeSession) else null
                sessionHandle = 0L
                parseEvents(
                    finalBytes,
                    onPartial = { onPartial(DictationPostProcessor.apply(it, cleanup = store.cleanupTranscripts)) },
                    onCommit = { text, eventWords ->
                        committed = if (committed.isEmpty()) text else "$committed $text"
                        words.addAll(eventWords)
                    },
                    onReplace = { text, eventWords ->
                        replaced = text
                        words = eventWords.toMutableList()
                    },
                    onEou = { eou = it },
                )
                commitResult(DecodeResult((replaced ?: committed).trim(), words, eou))
            }
        }
    }

    fun stop() {
        recordJob?.cancel()
        recordJob = null
    }

    fun release() {
        stop()
        if (modelHandle != 0L) {
            TinyASRNative.freeModel(modelHandle)
            modelHandle = 0L
            loadedPackID = null
        }
    }

    private fun joinWords(arr: JSONArray?): String {
        if (arr == null) return ""
        val sb = StringBuilder()
        for (i in 0 until arr.length()) {
            val w = arr.optJSONObject(i) ?: continue
            val text = w.optString("text")
            if (text == "\n" || text == "\n\n") {
                sb.append(text)
            } else {
                if (i > 0 && !w.optBoolean("join", false)) sb.append(' ')
                sb.append(text)
            }
        }
        return sb.toString().trim()
    }

    private fun parseEvents(
        bytes: ByteArray?,
        onPartial: (String) -> Unit,
        onCommit: (String, List<SpokenPunctuation.TimedWord>) -> Unit,
        onReplace: (String, List<SpokenPunctuation.TimedWord>) -> Unit,
        onEou: (Double) -> Unit = {},
    ) {
        if (bytes == null || bytes.isEmpty()) return
        val arr = runCatching { JSONArray(String(bytes, Charsets.UTF_8)) }.getOrNull() ?: return
        for (i in 0 until arr.length()) {
            val obj = arr.optJSONObject(i) ?: continue
            when (obj.optString("type")) {
                "partial" -> {
                    val open = joinWords(obj.optJSONArray("open"))
                    val tail = joinWords(obj.optJSONArray("tail"))
                    val combined = listOf(open, tail).filter { it.isNotEmpty() }.joinToString(" ")
                    onPartial(combined)
                }
                "commit" -> {
                    val eventWords = SpokenPunctuation.wordsFrom(obj.optJSONArray("words"))
                    val text = joinWords(obj.optJSONArray("words"))
                    if (text.isNotEmpty()) onCommit(text, eventWords)
                }
                "replace" -> {
                    val eventWords = SpokenPunctuation.wordsFrom(obj.optJSONArray("words"))
                    val text = joinWords(obj.optJSONArray("words"))
                    if (text.isNotEmpty()) onReplace(text, eventWords)
                }
                "eou" -> onEou(obj.optDouble("p", 0.0))
            }
        }
    }
}
