package com.jasonpraful.oakenkey

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.remember
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.unit.dp

const val affiliationNotice =
    "This is an independent keyboard. Speech recognition uses TinyASR models. It is not affiliated with, endorsed by, or an official product of Telegram."

@Composable
fun LicensesDialog(onDismiss: () -> Unit) {
    val context = LocalContext.current
    val notice = remember { readAsset(context, "licenses/NOTICE.txt") }
    val apache = remember { readAsset(context, "licenses/LICENSE-Apache-2.0.txt") }
    val silero = remember { readAsset(context, "licenses/LICENSE-Silero-MIT.txt") }

    AlertDialog(
        onDismissRequest = onDismiss,
        title = { Text("Open Source Licenses") },
        text = {
            Column(
                modifier = Modifier
                    .fillMaxWidth()
                    .heightIn(max = 420.dp)
                    .verticalScroll(rememberScrollState()),
                verticalArrangement = Arrangement.spacedBy(12.dp),
            ) {
                Text(affiliationNotice)
                Text(notice)
                Text("Apache License 2.0")
                Text(apache, fontFamily = FontFamily.Monospace)
                Text("Silero VAD is licensed under the MIT License.")
                Text(silero, fontFamily = FontFamily.Monospace)
            }
        },
        confirmButton = {
            TextButton(onClick = onDismiss) { Text("Close") }
        },
    )
}

private fun readAsset(context: android.content.Context, path: String): String {
    return runCatching {
        context.assets.open(path).bufferedReader().use { it.readText() }
    }.getOrElse { "License text is unavailable in this build." }
}
