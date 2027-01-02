package com.jasonpraful.oakenkey.ime

import android.app.KeyguardManager
import android.content.ClipData
import android.content.ClipboardManager
import android.inputmethodservice.InputMethodService
import android.os.Build
import android.os.Bundle
import android.os.PersistableBundle
import android.text.InputType
import android.view.MotionEvent
import android.view.View
import android.view.inputmethod.EditorInfo
import android.view.inputmethod.InlineSuggestionsRequest
import android.view.inputmethod.InlineSuggestionsResponse
import android.view.inputmethod.InputMethodManager
import android.widget.Button
import android.widget.ImageButton
import android.widget.LinearLayout
import android.widget.ScrollView
import android.widget.TextView
import androidx.annotation.RequiresApi
import androidx.core.content.getSystemService
import com.jasonpraful.oakenkey.engine.TinyASREngine
import com.jasonpraful.oakenkey.model.ModelStore
import com.jasonpraful.oakenkey.model.lifetimeText
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancel

/**
 * Ultra-minimal native Android voice IME:
 * - Long-press (or tap) the native Mic button to record & transcribe locally with TinyASR.
 * - Commits straight to currentInputConnection + optionally copies to Clipboard.
 * - Single tap on the Keyboard button calls switchToPreviousInputMethod() to return to Gboard/native.
 */
class TinyASRInputMethodService : InputMethodService() {
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.Main)
    private lateinit var store: ModelStore
    private lateinit var engine: TinyASREngine
    private var isListening = false
    private var isFinalizing = false
    private var pressDownTime = 0L
    private var lastInserted = ""
    private var lastInsertedIsPrivate = false

    /** The result arrives after the user may have moved on, so remember where dictation began. */
    private var dictationIsPrivate = false
    private var dictationField = 0
    private var currentField = 0
    private var currentFieldIdentity: List<Any?> = emptyList()
    private var statusView: TextView? = null
    private var micBtn: Button? = null
    private var voicePanel: View? = null
    private var historyPanel: LinearLayout? = null
    private var autofillStrip: AutofillStrip? = null
    private val onClipChanged = ClipboardManager.OnPrimaryClipChangedListener { rememberCopiedText() }

    override fun onCreate() {
        super.onCreate()
        store = ModelStore(this)
        engine = TinyASREngine(this, store)
        getSystemService<ClipboardManager>()?.addPrimaryClipChangedListener(onClipChanged)
    }

    override fun onCreateInputView(): View {
        val density = resources.displayMetrics.density
        fun dp(v: Int) = (v * density).toInt()

        val root = LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
            setPadding(dp(16), dp(12), dp(16), dp(16))
            minimumHeight = dp(236)
        }

        val statusView = TextView(this).apply {
            text = "Hold mic to speak"
            textAlignment = View.TEXT_ALIGNMENT_CENTER
            textSize = 14f
            maxLines = Int.MAX_VALUE
            ellipsize = null
        }
        this.statusView = statusView
        root.addView(statusView, LinearLayout.LayoutParams(
            LinearLayout.LayoutParams.MATCH_PARENT,
            LinearLayout.LayoutParams.WRAP_CONTENT,
        ))

        val micBtn = Button(this).apply {
            text = "Hold to Speak"
            isAllCaps = false
            setOnTouchListener { _, ev ->
                when (ev.action) {
                    MotionEvent.ACTION_DOWN -> {
                        if (isFinalizing) return@setOnTouchListener true
                        pressDownTime = System.currentTimeMillis()
                        if (isListening) {
                            stopDictation()
                        } else {
                            startDictation()
                        }
                        true
                    }
                    MotionEvent.ACTION_UP, MotionEvent.ACTION_CANCEL -> {
                        val held = System.currentTimeMillis() - pressDownTime
                        if (held > 250 && isListening) {
                            stopDictation()
                        }
                        true
                    }
                    else -> false
                }
            }
        }
        this.micBtn = micBtn
        root.addView(micBtn, LinearLayout.LayoutParams(
            LinearLayout.LayoutParams.MATCH_PARENT,
            dp(72),
        ).apply {
            topMargin = dp(16)
            bottomMargin = dp(16)
        })

        val bottomRow = LinearLayout(this).apply {
            orientation = LinearLayout.HORIZONTAL
        }

        val switchKeyboardBtn = ImageButton(this).apply {
            setImageResource(android.R.drawable.ic_menu_edit)
            contentDescription = "Switch back to native keyboard"
            setOnClickListener { switchBackToNativeKeyboard() }
        }

        val copyBtn = Button(this).apply {
            text = "Copy"
            isAllCaps = false
            setOnClickListener {
                if (lastInserted.isNotEmpty()) {
                    copyToClipboard(lastInserted, sensitive = lastInsertedIsPrivate)
                    statusView.text = "Copied to clipboard"
                }
            }
        }

        val hideBtn = Button(this).apply {
            text = "Hide"
            isAllCaps = false
            setOnClickListener { requestHideSelf(0) }
        }

        val backspaceBtn = Button(this).apply {
            text = "⌫"
            setOnClickListener {
                currentInputConnection?.deleteSurroundingText(1, 0)
            }
        }

        bottomRow.addView(switchKeyboardBtn, LinearLayout.LayoutParams(dp(56), dp(48)))
        bottomRow.addView(hideBtn, LinearLayout.LayoutParams(LinearLayout.LayoutParams.WRAP_CONTENT, dp(48)))
        bottomRow.addView(View(this), LinearLayout.LayoutParams(0, 1, 1f))
        bottomRow.addView(copyBtn, LinearLayout.LayoutParams(LinearLayout.LayoutParams.WRAP_CONTENT, dp(48)))
        bottomRow.addView(backspaceBtn, LinearLayout.LayoutParams(dp(56), dp(48)))

        val pasteBtn = Button(this).apply {
            text = "Paste"
            isAllCaps = false
            setOnClickListener { pasteLatest() }
            setOnLongClickListener {
                showHistory()
                true
            }
        }
        bottomRow.addView(pasteBtn, 2, LinearLayout.LayoutParams(LinearLayout.LayoutParams.WRAP_CONTENT, dp(48)))

        root.addView(bottomRow)

        val history = LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
            setPadding(dp(16), dp(8), dp(16), dp(16))
            visibility = View.GONE
        }
        voicePanel = root
        historyPanel = history
        val strip = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) AutofillStrip(this) else null
        autofillStrip = strip
        return LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) strip?.let { addView(it.view) }
            addView(root)
            addView(history, LinearLayout.LayoutParams(LinearLayout.LayoutParams.MATCH_PARENT, dp(300)))
        }
    }

    @RequiresApi(Build.VERSION_CODES.R)
    override fun onCreateInlineSuggestionsRequest(uiExtras: Bundle): InlineSuggestionsRequest? =
        if (store.autofillSuggestions) AutofillStrip.request(this) else null

    @RequiresApi(Build.VERSION_CODES.R)
    override fun onInlineSuggestionsResponse(response: InlineSuggestionsResponse): Boolean {
        val strip = autofillStrip ?: return false
        strip.show(response.inlineSuggestions)
        return true
    }

    private fun pasteLatest() {
        // Live text is still being replaced in the field while dictating.
        if (isListening || isFinalizing || refuseWhileLocked()) return
        val text = store.clipboardHistory.textToPaste() ?: primaryClipText()
        if (text.isNullOrEmpty()) statusView?.text = "Nothing to paste" else paste(text)
    }

    /**
     * The keyboard also opens over the lock screen, for example in a notification reply.
     * Earlier dictations and copied text must not be readable there.
     */
    private fun refuseWhileLocked(): Boolean {
        val locked = getSystemService<KeyguardManager>()?.isKeyguardLocked ?: false
        if (locked) {
            showVoicePanel()
            statusView?.text = "Unlock your phone to paste"
        }
        return locked
    }

    private fun paste(text: String) {
        if (refuseWhileLocked()) return
        currentInputConnection?.commitText(text, 1)
        showVoicePanel()
    }

    private fun showVoicePanel() {
        historyPanel?.visibility = View.GONE
        historyPanel?.removeAllViews()
        voicePanel?.visibility = View.VISIBLE
    }

    private fun showHistory() {
        if (isListening || isFinalizing || refuseWhileLocked()) return
        val panel = historyPanel ?: return
        val density = resources.displayMetrics.density
        fun dp(v: Int) = (v * density).toInt()
        fun textButton(label: String, onClick: (Button) -> Unit) = Button(this).apply {
            text = label
            isAllCaps = false
            setOnClickListener { onClick(this) }
        }
        val items = store.clipboardHistory.items

        panel.removeAllViews()
        panel.addView(LinearLayout(this).apply {
            addView(textButton("Back") { showVoicePanel() })
            addView(View(context), LinearLayout.LayoutParams(0, 1, 1f))
            if (items.isNotEmpty()) {
                // The second tap confirms.
                addView(textButton("Clear all") { button ->
                    if (button.text == "Delete all?") {
                        store.clipboardHistory.clear()
                        showHistory()
                    } else {
                        button.text = "Delete all?"
                    }
                })
            }
        })
        val list = LinearLayout(this).apply { orientation = LinearLayout.VERTICAL }
        if (items.isEmpty()) {
            list.addView(TextView(this).apply {
                text = if (store.clipboardHistoryEnabled) {
                    "Nothing here yet. Your dictations and copied text stay on this device for ${lifetimeText(store.clipboardLifetimeMs)}."
                } else {
                    "Clipboard history is off. Turn it on in the Oakenkey app."
                }
                textAlignment = View.TEXT_ALIGNMENT_CENTER
                setPadding(dp(16), dp(40), dp(16), dp(16))
            })
        }
        for (item in items) {
            list.addView(LinearLayout(this).apply {
                addView(TextView(context).apply {
                    text = item.text
                    contentDescription = (if (item.fromDictation) "Dictation: " else "Copied: ") + item.text
                    maxLines = 2
                    ellipsize = android.text.TextUtils.TruncateAt.END
                    minHeight = dp(48)
                    gravity = android.view.Gravity.CENTER_VERTICAL
                    setOnClickListener { paste(item.text) }
                }, LinearLayout.LayoutParams(0, LinearLayout.LayoutParams.WRAP_CONTENT, 1f))
                addView(textButton(if (item.pinned) "Unpin" else "Pin") {
                    store.clipboardHistory.togglePin(item)
                    showHistory()
                })
                addView(textButton("Delete") {
                    store.clipboardHistory.delete(item)
                    showHistory()
                })
            })
        }
        panel.addView(ScrollView(this).apply { addView(list) })
        voicePanel?.visibility = View.GONE
        panel.visibility = View.VISIBLE
    }

    private fun primaryClipText(): String? =
        getSystemService<ClipboardManager>()?.primaryClip?.takeIf { it.itemCount > 0 }?.getItemAt(0)?.text?.toString()

    private fun rememberCopiedText() {
        val clip = getSystemService<ClipboardManager>()?.primaryClip ?: return
        // Password managers mark what they copy as sensitive. Never keep that.
        val sensitive = clip.description.extras?.getBoolean(SENSITIVE_CLIP) ?: false
        if (sensitive) {
            store.clipboardHistory.supersede()
        } else {
            primaryClipText()?.let { store.clipboardHistory.record(it, fromDictation = false) }
        }
    }

    private fun startDictation() {
        isListening = true
        isFinalizing = false
        lastInserted = ""
        dictationIsPrivate = isPrivateField(currentInputEditorInfo)
        dictationField = currentField
        micBtn?.text = "Listening… (Release or Tap to Stop)"
        statusView?.text = "Listening…"
        val context = currentInputConnection?.getTextBeforeCursor(400, 0)?.toString().orEmpty()
        engine.start(
            scope = scope,
            onPartial = { partial ->
                if (partial.isNotEmpty()) statusView?.post { statusView?.text = partial }
            },
            onCommit = { text ->
                statusView?.post {
                    isListening = false
                    isFinalizing = false
                    val inserted = text.isNotEmpty() && replaceTranscript(text)
                    micBtn?.text = "Hold to Speak"
                    statusView?.text = if (inserted) "Inserted" else "Hold mic to speak"
                }
            },
            onError = { err ->
                statusView?.post {
                    isListening = false
                    isFinalizing = false
                    micBtn?.text = "Hold to Speak"
                    statusView?.text = err
                }
            },
            context = context,
        )
    }

    private fun stopDictation() {
        isListening = false
        isFinalizing = true
        micBtn?.text = "Hold to Speak"
        statusView?.text = "Transcribing…"
        engine.stop()
    }

    private fun replaceTranscript(text: String): Boolean {
        // Never type a password into whatever field came next.
        val moved = dictationField != currentField || !isPrivateField(currentInputEditorInfo)
        if (dictationIsPrivate && moved) return false
        val connection = currentInputConnection ?: return false
        if (lastInserted.isNotEmpty()) {
            connection.deleteSurroundingText(lastInserted.length, 0)
        }
        val before = connection.getTextBeforeCursor(1, 0)?.toString().orEmpty()
        val prefix = if (before.isNotEmpty() && !before.last().isWhitespace()) " " else ""
        val inserted = prefix + text
        connection.commitText(inserted, 1)
        lastInserted = inserted
        lastInsertedIsPrivate = dictationIsPrivate || isPrivateField(currentInputEditorInfo)
        if (lastInsertedIsPrivate) return true
        store.clipboardHistory.record(text, fromDictation = true)
        if (store.autoCopyToClipboard) copyToClipboard(text)
        return true
    }

    /** Password fields, and fields such as private browsing that ask keyboards not to learn. */
    private fun isPrivateField(info: EditorInfo?): Boolean {
        info ?: return false
        if (info.imeOptions and EditorInfo.IME_FLAG_NO_PERSONALIZED_LEARNING != 0) return true
        val variation = info.inputType and InputType.TYPE_MASK_VARIATION
        return when (info.inputType and InputType.TYPE_MASK_CLASS) {
            InputType.TYPE_CLASS_TEXT -> variation == InputType.TYPE_TEXT_VARIATION_PASSWORD ||
                variation == InputType.TYPE_TEXT_VARIATION_WEB_PASSWORD ||
                variation == InputType.TYPE_TEXT_VARIATION_VISIBLE_PASSWORD
            InputType.TYPE_CLASS_NUMBER -> variation == InputType.TYPE_NUMBER_VARIATION_PASSWORD
            else -> false
        }
    }

    private fun switchBackToNativeKeyboard() {
        val switched = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
            switchToPreviousInputMethod()
        } else {
            false
        }
        if (!switched) {
            getSystemService<InputMethodManager>()?.showInputMethodPicker()
        }
    }

    private fun copyToClipboard(text: String, sensitive: Boolean = false) {
        val clip = ClipData.newPlainText("Oakenkey Transcript", text)
        if (sensitive) {
            clip.description.extras = PersistableBundle().apply { putBoolean(SENSITIVE_CLIP, true) }
        }
        getSystemService<ClipboardManager>()?.setPrimaryClip(clip)
    }

    override fun onStartInput(attribute: EditorInfo?, restarting: Boolean) {
        super.onStartInput(attribute, restarting)
        // Browsers can report a move between two fields on a page as a restart.
        val identity = attribute?.run {
            listOf(packageName, fieldId, fieldName, inputType, imeOptions, hintText?.toString(), label?.toString())
        }.orEmpty()
        if (!restarting || identity != currentFieldIdentity) currentField += 1
        currentFieldIdentity = identity
    }

    override fun onStartInputView(info: EditorInfo?, restarting: Boolean) {
        super.onStartInputView(info, restarting)
        store.clipboardHistory.removeExpired()
        if (getSystemService<KeyguardManager>()?.isKeyguardLocked == true) showVoicePanel()
    }

    override fun onFinishInputView(finishingInput: Boolean) {
        if (isListening || isFinalizing) stopDictation()
        showVoicePanel()
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) autofillStrip?.show(emptyList())
        super.onFinishInputView(finishingInput)
    }

    override fun onDestroy() {
        getSystemService<ClipboardManager>()?.removePrimaryClipChangedListener(onClipChanged)
        engine.release()
        scope.cancel()
        super.onDestroy()
    }

    private companion object {
        /** ClipDescription.EXTRA_IS_SENSITIVE, which is only defined from API 33. */
        const val SENSITIVE_CLIP = "android.content.extra.IS_SENSITIVE"
    }
}
