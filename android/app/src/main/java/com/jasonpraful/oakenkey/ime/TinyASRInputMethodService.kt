package com.jasonpraful.oakenkey.ime

import android.content.ClipData
import android.content.ClipboardManager
import android.inputmethodservice.InputMethodService
import android.os.Build
import android.view.MotionEvent
import android.view.View
import android.view.inputmethod.InputMethodManager
import android.widget.Button
import android.widget.ImageButton
import android.widget.LinearLayout
import android.widget.TextView
import androidx.core.content.getSystemService
import com.jasonpraful.oakenkey.engine.TinyASREngine
import com.jasonpraful.oakenkey.model.ModelStore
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
    private var statusView: TextView? = null
    private var micBtn: Button? = null

    override fun onCreate() {
        super.onCreate()
        store = ModelStore(this)
        engine = TinyASREngine(this, store)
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
                    copyToClipboard(lastInserted)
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

        root.addView(bottomRow)
        return root
    }

    private fun startDictation() {
        isListening = true
        isFinalizing = false
        lastInserted = ""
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
                    if (text.isNotEmpty()) replaceTranscript(text)
                    micBtn?.text = "Hold to Speak"
                    statusView?.text = if (text.isNotEmpty()) "Inserted" else "Hold mic to speak"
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

    private fun replaceTranscript(text: String) {
        val connection = currentInputConnection ?: return
        if (lastInserted.isNotEmpty()) {
            connection.deleteSurroundingText(lastInserted.length, 0)
        }
        val before = connection.getTextBeforeCursor(1, 0)?.toString().orEmpty()
        val prefix = if (before.isNotEmpty() && !before.last().isWhitespace()) " " else ""
        val inserted = prefix + text
        connection.commitText(inserted, 1)
        lastInserted = inserted
        if (store.autoCopyToClipboard) copyToClipboard(text)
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

    private fun copyToClipboard(text: String) {
        getSystemService<ClipboardManager>()?.setPrimaryClip(
            ClipData.newPlainText("Oakenkey Transcript", text)
        )
    }

    override fun onFinishInputView(finishingInput: Boolean) {
        if (isListening || isFinalizing) stopDictation()
        super.onFinishInputView(finishingInput)
    }

    override fun onDestroy() {
        engine.release()
        scope.cancel()
        super.onDestroy()
    }
}
