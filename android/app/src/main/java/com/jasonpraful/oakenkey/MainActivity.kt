package com.jasonpraful.oakenkey

import android.Manifest
import android.content.Intent
import android.os.Build
import android.os.Bundle
import android.provider.Settings
import android.view.inputmethod.InputMethodManager
import androidx.activity.ComponentActivity
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.compose.setContent
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.isSystemInDarkTheme
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.verticalScroll
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.unit.dp
import androidx.core.content.getSystemService
import com.jasonpraful.oakenkey.model.LifetimeUnit
import com.jasonpraful.oakenkey.model.ModelStore
import com.jasonpraful.oakenkey.model.lifetimeText
import kotlinx.coroutines.launch

class MainActivity : ComponentActivity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        val store = ModelStore(this)
        store.clipboardHistory.removeExpired()
        setContent {
            val dark = isSystemInDarkTheme()
            val scheme = when {
                Build.VERSION.SDK_INT >= Build.VERSION_CODES.S && dark -> dynamicDarkColorScheme(this)
                Build.VERSION.SDK_INT >= Build.VERSION_CODES.S && !dark -> dynamicLightColorScheme(this)
                dark -> darkColorScheme()
                else -> lightColorScheme()
            }
            MaterialTheme(colorScheme = scheme) {
                OakenkeyAndroidApp(store)
            }
        }
    }
}

@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun OakenkeyAndroidApp(store: ModelStore) {
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    var tab by remember { mutableIntStateOf(0) }
    var query by remember { mutableStateOf("") }
    var scratchpad by remember { mutableStateOf("") }
    var autoCopy by remember { mutableStateOf(store.autoCopyToClipboard) }
    var cleanupTranscripts by remember { mutableStateOf(store.cleanupTranscripts) }
    var formatLists by remember { mutableStateOf(store.formatLists) }
    var autofill by remember { mutableStateOf(store.autofillSuggestions) }
    var clipboardHistory by remember { mutableStateOf(store.clipboardHistoryEnabled) }
    var clipboardLifetime by remember { mutableLongStateOf(store.clipboardLifetimeMs) }
    var editLifetime by remember { mutableStateOf(false) }
    var confirmDownloadAll by remember { mutableStateOf(false) }
    var showLicenses by remember { mutableStateOf(false) }
    val downloaded by store.downloadedIDs.collectAsState()
    val downloading by store.downloading.collectAsState()
    val remainingPacks = store.allPacks.filter { it.id !in downloaded }
    val remainingDownloadMB = remainingPacks.sumOf { it.sizeMB }

    val micLauncher = rememberLauncherForActivityResult(
        ActivityResultContracts.RequestPermission()
    ) {}

    if (editLifetime) {
        LifetimeDialog(
            current = clipboardLifetime,
            onDismiss = { editLifetime = false },
            onSave = {
                clipboardLifetime = it
                store.clipboardLifetimeMs = it
                store.clipboardHistory.removeExpired()
                editLifetime = false
            },
        )
    }

    Scaffold(
        topBar = {
            TopAppBar(
                title = { Text(if (tab == 0) "Oakenkey" else "Languages") },
                actions = {
                    if (tab == 1 && remainingPacks.isNotEmpty()) {
                        TextButton(onClick = { confirmDownloadAll = true }) {
                            Text("Download All")
                        }
                    }
                }
            )
        },
        bottomBar = {
            NavigationBar {
                NavigationBarItem(
                    selected = tab == 0,
                    onClick = { tab = 0 },
                    icon = { Icon(Icons.Default.Keyboard, contentDescription = null) },
                    label = { Text("Keyboard") },
                )
                NavigationBarItem(
                    selected = tab == 1,
                    onClick = { tab = 1 },
                    icon = { Icon(Icons.Default.Language, contentDescription = null) },
                    label = { Text("Languages") },
                )
            }
        }
    ) { padding ->
        if (confirmDownloadAll) {
            AlertDialog(
                onDismissRequest = { confirmDownloadAll = false },
                title = { Text("Download all remaining language packs?") },
                text = {
                    Text("This downloads ${remainingPacks.size} packs, about ${"%.0f".format(remainingDownloadMB)} MB total, from Hugging Face and stores them on this device.")
                },
                confirmButton = {
                    TextButton(onClick = {
                        confirmDownloadAll = false
                        scope.launch {
                            remainingPacks.forEach { store.downloadPack(it) }
                        }
                    }) {
                        Text("Download ${"%.0f".format(remainingDownloadMB)} MB")
                    }
                },
                dismissButton = {
                    TextButton(onClick = { confirmDownloadAll = false }) {
                        Text("Cancel")
                    }
                },
            )
        }
        if (showLicenses) {
            LicensesDialog(onDismiss = { showLicenses = false })
        }
        if (tab == 0) {
            Column(
                modifier = Modifier
                    .padding(padding)
                    .verticalScroll(rememberScrollState())
                    .padding(16.dp)
                    .fillMaxWidth(),
                verticalArrangement = Arrangement.spacedBy(12.dp),
            ) {
                ListItem(
                    headlineContent = { Text("Microphone Permission") },
                    supportingContent = { Text("Required for free unlimited on-device dictation") },
                    trailingContent = {
                        FilledTonalButton(onClick = {
                            micLauncher.launch(Manifest.permission.RECORD_AUDIO)
                        }) { Text("Allow") }
                    }
                )
                ListItem(
                    headlineContent = { Text("Enable Oakenkey Keyboard") },
                    supportingContent = { Text("Turn on Oakenkey Voice in Android Input Settings") },
                    trailingContent = {
                        FilledTonalButton(onClick = {
                            context.startActivity(Intent(Settings.ACTION_INPUT_METHOD_SETTINGS))
                        }) { Text("Settings") }
                    }
                )
                ListItem(
                    headlineContent = { Text("Switch Keyboard") },
                    trailingContent = {
                        OutlinedButton(onClick = {
                            context.getSystemService<InputMethodManager>()?.showInputMethodPicker()
                        }) { Text("Choose") }
                    }
                )
                ListItem(
                    headlineContent = { Text("Open Source Licenses") },
                    supportingContent = { Text(affiliationNotice) },
                    trailingContent = {
                        OutlinedButton(onClick = { showLicenses = true }) { Text("View") }
                    }
                )
                ListItem(
                    headlineContent = { Text("Also Copy to Clipboard") },
                    trailingContent = {
                        Switch(
                            checked = autoCopy,
                            onCheckedChange = {
                                autoCopy = it
                                store.autoCopyToClipboard = it
                            }
                        )
                    }
                )
                ListItem(
                    headlineContent = { Text("Clean Up Transcript") },
                    supportingContent = { Text("Optional on-device cleanup after dictation") },
                    trailingContent = {
                        Switch(
                            checked = cleanupTranscripts,
                            onCheckedChange = {
                                cleanupTranscripts = it
                                store.cleanupTranscripts = it
                            }
                        )
                    }
                )
                ListItem(
                    headlineContent = { Text("Format Spoken Lists") },
                    supportingContent = { Text("“One, buy milk, two, call the bank” becomes a numbered list") },
                    trailingContent = {
                        Switch(
                            checked = formatLists,
                            onCheckedChange = {
                                formatLists = it
                                store.formatLists = it
                            }
                        )
                    }
                )
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
                    ListItem(
                        headlineContent = { Text("Autofill Suggestions") },
                        supportingContent = { Text("Shows logins and details from your password manager above the keyboard. Choose the password manager in Android settings. Oakenkey cannot read what it offers.") },
                        trailingContent = {
                            Switch(
                                checked = autofill,
                                onCheckedChange = {
                                    autofill = it
                                    store.autofillSuggestions = it
                                }
                            )
                        }
                    )
                }
                ListItem(
                    headlineContent = { Text("Clipboard History") },
                    supportingContent = { Text("Touch and hold Paste to see it. Kept only on this device. Pinned items stay until you delete them. Turning this off deletes it.") },
                    trailingContent = {
                        Switch(
                            checked = clipboardHistory,
                            onCheckedChange = {
                                clipboardHistory = it
                                store.clipboardHistoryEnabled = it
                                if (!it) store.clipboardHistory.clear()
                            }
                        )
                    }
                )
                if (clipboardHistory) {
                    ListItem(
                        headlineContent = { Text("Delete Clipboard History After") },
                        supportingContent = { Text(lifetimeText(clipboardLifetime)) },
                        trailingContent = {
                            OutlinedButton(onClick = { editLifetime = true }) { Text("Change") }
                        }
                    )
                }
                OutlinedTextField(
                    value = scratchpad,
                    onValueChange = { scratchpad = it },
                    label = { Text("Test dictation here") },
                    modifier = Modifier.fillMaxWidth().heightIn(min = 120.dp),
                )
            }
        } else {
            Column(modifier = Modifier.padding(padding).fillMaxSize()) {
                OutlinedTextField(
                    value = query,
                    onValueChange = { query = it },
                    placeholder = { Text("Search 75 languages") },
                    leadingIcon = { Icon(Icons.Default.Search, contentDescription = null) },
                    singleLine = true,
                    modifier = Modifier.fillMaxWidth().padding(horizontal = 16.dp, vertical = 8.dp),
                )
                val filtered = remember(query, store.allPacks) {
                    val q = query.trim().lowercase()
                    if (q.isEmpty()) store.allPacks
                    else store.allPacks.filter {
                        it.name.lowercase().contains(q) || it.langs.any { l -> l.lowercase().contains(q) }
                    }
                }
                LazyColumn(modifier = Modifier.fillMaxSize()) {
                    items(filtered, key = { it.id }) { pack ->
                        val isDone = pack.id in downloaded
                        val progress = downloading[pack.id]
                        ListItem(
                            headlineContent = { Text(pack.name) },
                            supportingContent = { Text("${pack.langs.joinToString(", ")} · ${pack.sizeMB} MB") },
                            trailingContent = {
                                when {
                                    progress != null -> CircularProgressIndicator(
                                        progress = { progress },
                                        modifier = Modifier.size(24.dp),
                                        strokeWidth = 2.5.dp,
                                    )
                                    isDone -> IconButton(onClick = { store.deletePack(pack) }) {
                                        Icon(Icons.Default.CheckCircle, contentDescription = "Downloaded")
                                    }
                                    else -> IconButton(onClick = {
                                        scope.launch { store.downloadPack(pack) }
                                    }) {
                                        Icon(Icons.Default.Download, contentDescription = "Download")
                                    }
                                }
                            }
                        )
                        HorizontalDivider()
                    }
                }
            }
        }
    }
}

/** Saved only on request, because a shorter time deletes items at once. */
@Composable
private fun LifetimeDialog(current: Long, onDismiss: () -> Unit, onSave: (Long) -> Unit) {
    var unit by remember { mutableStateOf(LifetimeUnit.of(current)) }
    var count by remember { mutableStateOf((current / unit.ms).toString()) }
    val valid = count.toIntOrNull()?.takeIf { it in 1..unit.largest }
    AlertDialog(
        onDismissRequest = onDismiss,
        title = { Text("Delete after") },
        text = {
            Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                OutlinedTextField(
                    value = count,
                    onValueChange = { text -> count = text.filter(Char::isDigit).take(2) },
                    label = { Text("Number of ${unit.name.lowercase()}") },
                    supportingText = { Text("1 to ${unit.largest}") },
                    isError = valid == null,
                    singleLine = true,
                    keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Number),
                )
                LifetimeUnit.entries.forEach { option ->
                    Row(verticalAlignment = Alignment.CenterVertically) {
                        RadioButton(selected = option == unit, onClick = { unit = option })
                        Text(option.name)
                    }
                }
            }
        },
        confirmButton = {
            TextButton(enabled = valid != null, onClick = { valid?.let { onSave(it * unit.ms) } }) { Text("Save") }
        },
        dismissButton = { TextButton(onClick = onDismiss) { Text("Cancel") } },
    )
}
