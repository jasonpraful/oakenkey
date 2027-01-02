package com.jasonpraful.oakenkey.ime

import android.annotation.SuppressLint
import android.content.Context
import android.os.Build
import android.os.Bundle
import android.util.Size
import android.view.Gravity
import android.view.View
import android.view.ViewGroup.LayoutParams.WRAP_CONTENT
import android.view.inputmethod.InlineSuggestion
import android.view.inputmethod.InlineSuggestionsRequest
import android.widget.HorizontalScrollView
import android.widget.LinearLayout
import android.widget.inline.InlinePresentationSpec
import androidx.annotation.RequiresApi
import androidx.autofill.inline.UiVersions
import androidx.autofill.inline.v1.InlineSuggestionUi

/**
 * A row of suggestions from the user's autofill service. Android draws each one in a
 * view this keyboard cannot look into, and fills the fields itself after a tap.
 */
@RequiresApi(Build.VERSION_CODES.R)
internal class AutofillStrip(private val context: Context) {
    private val row = LinearLayout(context).apply {
        gravity = Gravity.CENTER_VERTICAL
        val side = context.dp(8)
        setPadding(side, 0, side, 0)
    }
    val view: View = HorizontalScrollView(context).apply {
        isHorizontalScrollBarEnabled = false
        visibility = View.GONE
        addView(row, WRAP_CONTENT, context.dp(HEIGHT + 8))
    }

    /** Suggestions arrive one by one. Only the latest answer may add them. */
    private var answer = 0

    fun show(suggestions: List<InlineSuggestion>) {
        answer += 1
        val current = answer
        row.removeAllViews()
        view.visibility = View.GONE
        view.scrollTo(0, 0)
        // Each takes a fixed place, so the service's order holds whichever is ready first.
        val places = suggestions.map { LinearLayout(context).also(row::addView) }
        suggestions.forEachIndexed { index, suggestion ->
            suggestion.inflate(context, Size(WRAP_CONTENT, context.dp(HEIGHT)), context.mainExecutor) { chip ->
                if (chip == null || current != answer) return@inflate
                places[index].addView(chip)
                places[index].setPadding(0, 0, context.dp(6), 0)
                view.visibility = View.VISIBLE
            }
        }
    }

    companion object {
        private const val HEIGHT = 40
        private const val MAX_SUGGESTIONS = 6

        // The library marks its whole builder as restricted, though keyboards are meant to use it.
        @SuppressLint("RestrictedApi")
        fun request(context: Context): InlineSuggestionsRequest {
            val style: Bundle = UiVersions.newStylesBuilder()
                .addStyle(InlineSuggestionUi.newStyleBuilder().build())
                .build()
            val spec = InlinePresentationSpec.Builder(
                Size(context.dp(64), context.dp(HEIGHT)),
                Size(context.dp(280), context.dp(HEIGHT)),
            ).setStyle(style).build()
            return InlineSuggestionsRequest.Builder(listOf(spec))
                .setMaxSuggestionCount(MAX_SUGGESTIONS)
                .build()
        }

        private fun Context.dp(value: Int) = (value * resources.displayMetrics.density).toInt()
    }
}
