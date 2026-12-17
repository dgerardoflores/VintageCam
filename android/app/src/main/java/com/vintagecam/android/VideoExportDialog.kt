package com.vintagecam.android

import com.vintagecam.android.filters.profiles.FilmCatalog
import com.vintagecam.android.filters.profiles.FilmStyle

import android.net.Uri
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.rememberScrollState
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.launch

@androidx.annotation.OptIn(androidx.media3.common.util.UnstableApi::class)
@Composable
fun VideoExportDialog(uri: Uri, initial: FilmStyle, onClose: () -> Unit) {
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    var style by remember { mutableStateOf(initial) }
    var busy by remember { mutableStateOf(false) }
    var message by remember { mutableStateOf<String?>(null) }
    AlertDialog(onDismissRequest = { if (!busy) onClose() }, title = { Text("Exportar video") },
        text = {
            Column {
                Text("Elige el estilo para el video completo. La exportación conserva el audio disponible.")
                if (busy) CircularProgressIndicator()
                else {
                    Text(style.name)
                    Row(Modifier.horizontalScroll(rememberScrollState())) {
                        FilmCatalog.styles.forEach { item ->
                            FilterChip(selected = style == item, onClick = { style = item }, label = { Text(item.name) })
                        }
                    }
                }
                message?.let { Text(it) }
            }
        },
        confirmButton = {
            TextButton(enabled = !busy && message != "Video guardado en Películas.", onClick = {
                busy = true
                scope.launch {
                    try {
                        VideoExporter.export(context, uri, style)
                        message = "Video guardado en Películas."
                    } catch (e: CancellationException) { throw e }
                    catch (e: Exception) { message = e.message ?: "No se pudo exportar el video." }
                    finally { busy = false }
                }
            }) { Text("Exportar") }
        },
        dismissButton = { TextButton(enabled = !busy, onClick = onClose) { Text("Cerrar") } })
}
