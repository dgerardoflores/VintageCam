package com.vintagecam.android

import android.net.Uri
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import android.widget.MediaController
import android.widget.VideoView
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.unit.dp
import androidx.compose.ui.viewinterop.AndroidView
import com.vintagecam.android.filters.profiles.FilmCatalog
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import java.io.File

@androidx.annotation.OptIn(androidx.media3.common.util.UnstableApi::class)
@Composable
fun VideoExportDialog(uri: Uri, initial: EditRecipe, projectId: String? = null, onClose: () -> Unit) {
    val context = LocalContext.current
    val store = remember(context) { VideoProjects(context.applicationContext) }
    val scope = rememberCoroutineScope()
    var project by remember(uri, projectId) { mutableStateOf<VideoProject?>(null) }
    var edits by remember(uri, projectId) { mutableStateOf(VideoEdits(recipe = initial)) }
    var busy by remember { mutableStateOf(false) }
    var message by remember { mutableStateOf<String?>(null) }
    var closing by remember { mutableStateOf(false) }
    var loadFailed by remember(uri, projectId) { mutableStateOf(false) }
    val musicPicker = rememberLauncherForActivityResult(ActivityResultContracts.OpenDocument()) { selected ->
        val id = project?.id
        if (selected != null && id != null) {
            busy = true
            scope.launch {
                try {
                    project = withContext(Dispatchers.IO) { store.setMusic(id, selected) }
                    edits = edits.copy(audioMode = VideoAudioMode.BOTH)
                    message = null
                } catch (e: CancellationException) { throw e }
                catch (e: Exception) { message = e.message ?: "No se pudo importar la música." }
                finally { busy = false }
            }
        }
    }
    LaunchedEffect(uri, projectId) {
        try {
            val loaded = withContext(Dispatchers.IO) {
                if (projectId != null) store.open(projectId)
                else store.create(uri, VideoEdits(recipe = initial)).also {
                    if (uri.scheme == "file" && uri.path?.let { path ->
                        File(path).parentFile == context.cacheDir && File(path).name.startsWith("vc_capture_")
                    } == true) File(uri.path!!).delete()
                }
            }
            project = loaded
            edits = loaded.edits
        } catch (e: CancellationException) { throw e }
        catch (e: Exception) { loadFailed = true; message = e.message ?: "No se pudo abrir el proyecto." }
    }
    LaunchedEffect(project?.id, edits) {
        val id = project?.id ?: return@LaunchedEffect
        delay(400)
        try { withContext(Dispatchers.IO) { store.update(id, edits) } }
        catch (e: CancellationException) { throw e }
        catch (e: Exception) { message = "No se pudieron guardar los cambios." }
    }
    fun close() {
        if (busy || closing) return
        val id = project?.id
        if (id == null) { onClose(); return }
        closing = true
        val snapshot = edits
        scope.launch {
            try {
                withContext(Dispatchers.IO) { store.update(id, snapshot) }
                onClose()
            } catch (e: CancellationException) { throw e }
            catch (e: Exception) { closing = false; message = "No se pudieron guardar los cambios." }
        }
    }
    AlertDialog(onDismissRequest = { close() }, title = { Text("Editar video") },
        text = {
            Column(Modifier.heightIn(max = 500.dp).verticalScroll(rememberScrollState()),
                verticalArrangement = Arrangement.spacedBy(8.dp)) {
                if (project == null && !loadFailed) CircularProgressIndicator()
                project?.let { p ->
                    key(p.id) {
                        AndroidView(factory = { ctx ->
                            VideoView(ctx).apply {
                                val controller = MediaController(ctx)
                                controller.setAnchorView(this)
                                setMediaController(controller)
                                setVideoURI(p.original)
                                setOnPreparedListener { seekTo(1) }
                            }
                        }, modifier = Modifier.fillMaxWidth().height(180.dp))
                    }
                    Text("Vista previa del original")
                    Text("Inicio")
                    Slider(edits.start, { edits = edits.copy(start = it.coerceAtMost(edits.end - 0.01f)).validated() },
                        valueRange = 0f..0.99f)
                    Text("Final")
                    Slider(edits.end, { edits = edits.copy(end = it.coerceAtLeast(edits.start + 0.01f)).validated() },
                        valueRange = 0.01f..1f)
                    Text("Velocidad")
                    Row(Modifier.horizontalScroll(rememberScrollState())) {
                        listOf(0.5f, 1f, 1.5f, 2f).forEach { speed ->
                            FilterChip(edits.speed == speed, { edits = edits.copy(speed = speed) }, label = { Text("${speed}×") })
                        }
                    }
                    Text("Filtro")
                    Row(Modifier.horizontalScroll(rememberScrollState())) {
                        FilmCatalog.styles.forEach { style ->
                            FilterChip(edits.recipe.style == style && edits.recipe.preset == null,
                                { edits = edits.copy(recipe = edits.recipe.copy(style = style, preset = null)) },
                                label = { Text(style.name) })
                        }
                    }
                    Text("Intensidad")
                    Slider(edits.recipe.intensity, { edits = edits.copy(recipe = edits.recipe.copy(intensity = it)) })
                    Text("Exposición")
                    Slider(edits.recipe.exposure, { edits = edits.copy(recipe = edits.recipe.copy(exposure = it)) }, valueRange = -2f..2f)
                    Text("Audio")
                    Row(Modifier.horizontalScroll(rememberScrollState())) {
                        listOf(VideoAudioMode.MICROPHONE to "Micrófono", VideoAudioMode.MUSIC to "Música",
                            VideoAudioMode.BOTH to "Ambos").forEach { (mode, label) ->
                            FilterChip(edits.audioMode == mode, { edits = edits.copy(audioMode = mode) },
                                enabled = mode == VideoAudioMode.MICROPHONE || p.music != null,
                                label = { Text(label) })
                        }
                    }
                    TextButton(enabled = !busy, onClick = { musicPicker.launch(arrayOf("audio/*")) }) {
                        Text(if (p.music == null) "Añadir música local" else "Cambiar música")
                    }
                    if (p.music != null) TextButton(enabled = !busy, onClick = {
                        busy = true
                        scope.launch {
                            try {
                                project = withContext(Dispatchers.IO) { store.setMusic(p.id, null) }
                                edits = edits.copy(audioMode = VideoAudioMode.MICROPHONE)
                            } catch (e: CancellationException) { throw e }
                            catch (e: Exception) { message = "No se pudo quitar la música." }
                            finally { busy = false }
                        }
                    }) { Text("Quitar música") }
                    if (edits.audioMode != VideoAudioMode.MUSIC) {
                        Text("Volumen del micrófono")
                        Slider(edits.volume, { edits = edits.copy(volume = it) })
                    }
                    if (edits.audioMode != VideoAudioMode.MICROPHONE) {
                        Text("Volumen de música")
                        Slider(edits.musicVolume, { edits = edits.copy(musicVolume = it) })
                    }
                    Text("Formato")
                    Row(Modifier.horizontalScroll(rememberScrollState())) {
                        CropRatio.entries.forEach { ratio ->
                            FilterChip(edits.format == ratio, { edits = edits.copy(format = ratio) }, label = { Text(ratio.label) })
                        }
                    }
                    Text("El filtro y la mezcla se aplican al exportar.")
                }
                message?.let { Text(it) }
                if (busy) CircularProgressIndicator()
            }
        },
        confirmButton = {
            TextButton(enabled = project != null && !busy && !closing, onClick = {
                busy = true
                message = null
                val snapshot = edits
                val p = project!!
                scope.launch {
                    try {
                        withContext(Dispatchers.IO) { store.update(p.id, snapshot) }
                        VideoExporter.export(context, p.original, snapshot, p.music)
                        message = "Video filtrado guardado en Películas."
                    } catch (e: CancellationException) { throw e }
                    catch (e: Exception) { message = e.message ?: "No se pudo exportar el video." }
                    finally { busy = false }
                }
            }) { Text("Guardar video filtrado") }
        },
        dismissButton = { TextButton(enabled = !busy && !closing, onClick = { close() }) { Text("Cerrar") } })
}

@Composable
fun VideoProjectsDialog(onClose: () -> Unit, onOpen: (VideoProject) -> Unit) {
    val context = LocalContext.current
    val store = remember(context) { VideoProjects(context.applicationContext) }
    val scope = rememberCoroutineScope()
    var projects by remember { mutableStateOf<List<VideoProject>?>(null) }
    var deleting by remember { mutableStateOf<VideoProject?>(null) }
    var error by remember { mutableStateOf<String?>(null) }
    LaunchedEffect(Unit) { projects = withContext(Dispatchers.IO) { store.list() } }
    AlertDialog(onDismissRequest = onClose, title = { Text("Proyectos de video") },
        text = {
            Column(Modifier.heightIn(max = 400.dp).verticalScroll(rememberScrollState())) {
                val list = projects
                if (list == null) CircularProgressIndicator()
                else if (list.isEmpty()) Text("Las grabaciones y los videos importados aparecerán aquí.")
                else list.forEach { project ->
                    Text(java.text.DateFormat.getDateTimeInstance().format(java.util.Date(project.created)))
                    Row {
                        TextButton(onClick = { onOpen(project) }) { Text("Abrir") }
                        TextButton(onClick = { deleting = project }) { Text("Eliminar") }
                    }
                }
                error?.let { Text(it) }
            }
        }, confirmButton = { TextButton(onClick = onClose) { Text("Cerrar") } })
    deleting?.let { project ->
        AlertDialog(onDismissRequest = { deleting = null }, title = { Text("Eliminar proyecto") },
            text = { Text("Se eliminará el original local. Las copias de Películas se conservarán.") },
            confirmButton = { TextButton(onClick = {
                deleting = null
                scope.launch {
                    try {
                        withContext(Dispatchers.IO) { store.delete(project.id) }
                        projects = withContext(Dispatchers.IO) { store.list() }
                    } catch (e: CancellationException) { throw e }
                    catch (e: Exception) { error = e.message ?: "No se pudo eliminar." }
                }
            }) { Text("Eliminar") } },
            dismissButton = { TextButton(onClick = { deleting = null }) { Text("Cancelar") } })
    }
}
