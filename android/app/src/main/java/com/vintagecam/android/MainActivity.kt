package com.vintagecam.android

import com.vintagecam.android.ui.filters.ColorToolsPanel

import com.vintagecam.android.filters.color.ColorTools
import com.vintagecam.android.filters.profiles.FilmCatalog
import com.vintagecam.android.filters.profiles.FilmStyle
import com.vintagecam.android.filters.rendering.FilmRenderer

import androidx.core.graphics.scale

import android.Manifest
import android.content.Intent
import android.content.pm.PackageManager
import android.os.Bundle
import androidx.activity.ComponentActivity
import androidx.activity.compose.setContent
import androidx.activity.compose.BackHandler
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.PickVisualMediaRequest
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.verticalScroll
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyRow
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.unit.dp
import androidx.core.content.ContextCompat
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import androidx.lifecycle.viewmodel.compose.viewModel
import kotlinx.coroutines.launch
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import kotlin.math.roundToInt

private val Background = Color(0xff101012)
private val SurfaceColor = Color(0xff202024)
private val Accent = Color(0xffe8bd89)

class MainActivity : ComponentActivity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        setContent {
            MaterialTheme(colorScheme = darkColorScheme(primary = Accent, background = Background,
                surface = SurfaceColor)) {
                VintageApp()
            }
        }
    }
}

@Composable
private fun VintageApp(model: EditorViewModel = viewModel()) {
    val state by model.state.collectAsStateWithLifecycle()
    val context = LocalContext.current
    var camera by remember { mutableStateOf(false) }
    var video by remember { mutableStateOf<android.net.Uri?>(null) }
    var projects by remember { mutableStateOf(false) }
    var videoProjects by remember { mutableStateOf(false) }
    var videoProjectId by remember { mutableStateOf<String?>(null) }
    var projectMessage by remember { mutableStateOf<String?>(null) }
    val projectScope = rememberCoroutineScope()
    val videoPicker = rememberLauncherForActivityResult(ActivityResultContracts.GetContent()) { uri -> videoProjectId = null; video = uri }
    var export by remember { mutableStateOf(false) }
    var preserveMetadata by remember { mutableStateOf(false) }
    var includeLocation by remember { mutableStateOf(false) }
    var tab by remember { mutableStateOf("Filtros") }
    var compare by remember { mutableStateOf(false) }
    val favoriteStore = remember(context) { StyleFavorites(context) }
    var favorites by remember { mutableStateOf(favoriteStore.ids()) }
    var favoritesOnly by remember { mutableStateOf(false) }
    val picker = rememberLauncherForActivityResult(ActivityResultContracts.PickVisualMedia()) { uri ->
        if (uri != null) { model.open(uri); tab = "Filtros"; compare = false }
    }
    val referencePicker = rememberLauncherForActivityResult(ActivityResultContracts.PickVisualMedia()) { uri ->
        if (uri != null) model.matchReference(uri)
    }
    val importPreset = rememberLauncherForActivityResult(ActivityResultContracts.OpenDocument()) { uri ->
        if (uri != null) model.importPreset(uri)
    }
    val permission = rememberLauncherForActivityResult(ActivityResultContracts.RequestPermission()) { granted ->
        if (granted) camera = true
    }
    val openCamera = {
        if (ContextCompat.checkSelfPermission(context, Manifest.permission.CAMERA) == PackageManager.PERMISSION_GRANTED)
            camera = true
        else permission.launch(Manifest.permission.CAMERA)
    }
    val openPhotos = { picker.launch(PickVisualMediaRequest(ActivityResultContracts.PickVisualMedia.ImageOnly)) }
    BackHandler(enabled = camera || state.source != null) {
        if (camera) camera = false else model.close()
    }
    if (camera) {
        CameraScreen(recipe = state.recipe, onClose = { camera = false }, onPhoto = { uri ->
            camera = false; model.openCapture(uri, state.recipe); tab = "Filtros"; compare = false
        }, onVideo = { uri, _ ->
            videoProjectId = null; video = uri; camera = false
        })
        return
    }
    Column(Modifier.fillMaxSize().background(Background).statusBarsPadding().navigationBarsPadding()) {
        Row(Modifier.fillMaxWidth().padding(horizontal = 16.dp, vertical = 8.dp),
            verticalAlignment = Alignment.CenterVertically) {
            if (state.source != null) {
                TextButton(onClick = { model.close() }, enabled = !state.saving) { Text("‹ Volver") }
            } else Text("VintageCam", style = MaterialTheme.typography.headlineSmall,
                color = Color.White, modifier = Modifier.weight(1f))
            if (state.source != null) {
                Spacer(Modifier.weight(1f))
                TextButton(onClick = {
                    val uri = state.uri
                    val recipe = state.recipe
                    if (uri != null) projectScope.launch {
                        try { savePhotoProject(context, uri, recipe); projectMessage = "Proyecto guardado." }
                        catch (e: kotlinx.coroutines.CancellationException) { throw e }
                        catch (e: Exception) { projectMessage = e.message ?: "No se pudo guardar el proyecto." }
                    }
                }) { Text("Proyecto") }
                TextButton(onClick = { export = true }, enabled = !state.saving) { Text("Opciones") }
                Button(onClick = { model.save(false, preserveMetadata, includeLocation) },
                    enabled = !state.rendering && !state.saving) {
                    Text(if (state.saving) "Guardando…" else "Guardar")
                }
            }
        }
        if (state.source == null) {
            Column(Modifier.fillMaxSize().padding(24.dp), verticalArrangement = Arrangement.Center,
                horizontalAlignment = Alignment.CenterHorizontally) {
                Text("Tu cámara de película", style = MaterialTheme.typography.headlineMedium, color = Color.White)
                Spacer(Modifier.height(12.dp))
                Text("Elige una foto o captura una nueva.", color = Color.LightGray)
                Spacer(Modifier.height(28.dp))
                Button(onClick = openPhotos, modifier = Modifier.fillMaxWidth().height(52.dp)) { Text("Abrir fototeca") }
                OutlinedButton(onClick = openCamera, modifier = Modifier.fillMaxWidth().height(52.dp)) { Text("Abrir cámara") }
                OutlinedButton(onClick = { projects = true }, modifier = Modifier.fillMaxWidth().height(52.dp)) { Text("Biblioteca de proyectos") }
                OutlinedButton(onClick = { videoPicker.launch("video/*") }, modifier = Modifier.fillMaxWidth().height(52.dp)) { Text("Importar video") }
                OutlinedButton(onClick = { videoProjects = true }, modifier = Modifier.fillMaxWidth().height(52.dp)) { Text("Proyectos de video") }
                if (state.loading) CircularProgressIndicator()
                if (state.sessionAvailable) {
                    TextButton(onClick = model::resumeSession, enabled = !state.loading) { Text("Recuperar última sesión") }
                    TextButton(onClick = model::clearSession, enabled = !state.loading) { Text("Eliminar sesión guardada") }
                }
            }
        } else {
            Box(Modifier.fillMaxWidth().weight(1f).padding(horizontal = 12.dp)
                .background(SurfaceColor, RoundedCornerShape(18.dp)), contentAlignment = Alignment.Center) {
                val croppedOriginal = remember(state.source, state.recipe.crop) { state.source?.let { state.recipe.crop.crop(it) } }
                val image = if (compare) croppedOriginal else state.preview
                image?.let { Image(it.asImageBitmap(), "Vista previa de la foto", Modifier.fillMaxSize(), contentScale = ContentScale.Fit) }
                if (state.rendering || state.loading) CircularProgressIndicator(Modifier.align(Alignment.TopEnd).padding(12.dp))
                TextButton(onClick = { compare = !compare }, modifier = Modifier.align(Alignment.BottomEnd).padding(8.dp)
                    .background(Color.Black.copy(alpha = 0.55f), RoundedCornerShape(24.dp))) {
                    Text(if (compare) "Ver edición" else "Original")
                }
            }
            Row(Modifier.fillMaxWidth().padding(horizontal = 12.dp, vertical = 6.dp),
                horizontalArrangement = Arrangement.SpaceBetween) {
                TextButton(onClick = openPhotos, enabled = !state.saving) { Text("Cambiar foto") }
                TextButton(onClick = openCamera, enabled = !state.saving) { Text("Cámara") }
                TextButton(onClick = { model.undo() }, enabled = state.canUndo) { Text("Deshacer") }
                TextButton(onClick = { model.redo() }, enabled = state.canRedo) { Text("Rehacer") }
            }
            Row(Modifier.fillMaxWidth().padding(horizontal = 12.dp), horizontalArrangement = Arrangement.SpaceEvenly) {
                listOf("Filtros", "Ajustes", "Recorte").forEach { item ->
                    FilterChip(selected = tab == item, onClick = { tab = item }, label = { Text(item) })
                }
            }
            Column(Modifier.fillMaxWidth().height(220.dp).verticalScroll(rememberScrollState()).padding(horizontal = 16.dp, vertical = 8.dp)) {
                when (tab) {
                    "Filtros" -> {
                        Row(verticalAlignment = Alignment.CenterVertically) {
                            Text("Adaptar a la escena", color = Color.White, modifier = Modifier.weight(1f))
                            Switch(checked = state.adaptive, onCheckedChange = model::setAdaptive)
                        }
                        if (state.adaptive) {
                            Text("Recomendados · ${state.scene.scene}", color = Color.LightGray)
                            Row(Modifier.horizontalScroll(androidx.compose.foundation.rememberScrollState()), horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                                state.scene.recommended.mapNotNull { id -> FilmCatalog.styles.find { it.id == id } }.forEach { style ->
                                    FilterChip(selected = state.recipe.style == style && state.recipe.preset == null,
                                        onClick = { model.edit { it.copy(style = style, preset = null) }; compare = false },
                                        label = { Text(style.name, maxLines = 1) })
                                }
                            }
                        }
                        Row(verticalAlignment = Alignment.CenterVertically) {
                            Text(state.recipe.preset?.name ?: state.recipe.style.name, color = Color.White,
                                style = MaterialTheme.typography.titleMedium, modifier = Modifier.weight(1f))
                            if (state.recipe.preset == null) TextButton(onClick = {
                                favorites = favoriteStore.toggle(state.recipe.style.id)
                            }) { Text(if (state.recipe.style.id in favorites) "♥ Favorito" else "♡ Favorito") }
                        }
                        Row(horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                            FilterChip(!favoritesOnly, { favoritesOnly = false }, label = { Text("Todos") })
                            FilterChip(favoritesOnly, { favoritesOnly = true }, label = { Text("Favoritos") })
                        }
                        if (favoritesOnly && favorites.isEmpty()) Text("Añade filtros a favoritos con el corazón.")
                        LazyRow(horizontalArrangement = Arrangement.spacedBy(8.dp), contentPadding = PaddingValues(vertical = 8.dp)) {
                            item {
                                OutlinedButton(onClick = { importPreset.launch(arrayOf("application/*", "image/*", "text/xml")) },
                                    modifier = Modifier.height(64.dp)) { Text("Importar preset") }
                            }
                            items(state.presets, key = { it.id }) { preset ->
                                FilterChip(selected = state.recipe.preset?.id == preset.id,
                                    onClick = { model.edit { it.copy(style = FilmCatalog.styles.first { s -> s.id == "unfiltered" }, preset = preset) } },
                                    label = { Text(preset.name) })
                            }
                            items(StyleFavorites.ordered().filter { !favoritesOnly || it.id in favorites }, key = { it.id }) { style ->
                                StyleTile(style, state.source, state.recipe.preset == null && state.recipe.style == style) {
                                    model.edit { it.copy(style = style, preset = null) }; compare = false
                                }
                            }
                        }
                        Text("Intensidad · ${(state.recipe.intensity*100).roundToInt()}%", color = Color.LightGray)
                        Slider(value = state.recipe.intensity, onValueChange = { v -> model.edit(coalesce = true) { it.copy(intensity = v) } })
                    }
                    "Ajustes" -> {
                        Text("Exposición · ${"%.1f".format(state.recipe.exposure)} EV", color = Color.White)
                        Slider(value = state.recipe.exposure, onValueChange = { v -> model.edit(coalesce = true) { it.copy(exposure = v) } }, valueRange = -2f..2f)
                        Text("Grano · ${(state.recipe.grain*100).roundToInt()}%", color = Color.White)
                        Slider(value = state.recipe.grain, onValueChange = { v -> model.edit(coalesce = true) { it.copy(grain = v) } }, valueRange = 0f..2f)
                        ColorToolsPanel(state.recipe.colorTools) { tools ->
                            model.edit(coalesce = true) { it.copy(colorTools = tools) }
                        }
                        OutlinedButton(onClick = {
                            referencePicker.launch(PickVisualMediaRequest(ActivityResultContracts.PickVisualMedia.ImageOnly))
                        }) { Text("Igualar color con referencia") }
                        TextButton(onClick = { model.edit { it.copy(colorTools = it.colorTools.copy(match = null)) } },
                            enabled = state.recipe.colorTools.match != null) { Text("Quitar referencia") }
                        TextButton(onClick = { model.edit { it.copy(exposure = 0f, grain = 1f, colorTools = ColorTools()) } }) { Text("Restablecer") }
                    }
                    else -> {
                        Text("Proporción", color = Color.White)
                        Row(horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                            CropRatio.entries.forEach { ratio ->
                                FilterChip(selected = state.recipe.crop == ratio, onClick = { model.edit { it.copy(crop = ratio) } },
                                    label = { Text(ratio.label) })
                            }
                        }
                    }
                }
            }
        }
    }
    if (export) {
        AlertDialog(onDismissRequest = { export = false }, title = { Text("Guardar copia") },
            text = {
                Column {
                    Text("JPEG SDR en Fotos. La copia optimizada limita la imagen a 8 megapíxeles.")
                    Row(verticalAlignment = Alignment.CenterVertically) {
                        Checkbox(checked = preserveMetadata, onCheckedChange = { preserveMetadata = it })
                        Text("Conservar datos de cámara")
                    }
                    Row(verticalAlignment = Alignment.CenterVertically) {
                        Checkbox(checked = includeLocation, onCheckedChange = { includeLocation = it })
                        Text("Incluir ubicación")
                    }
                }
            },
            confirmButton = { TextButton(onClick = { export = false; model.save(false, preserveMetadata, includeLocation) }) { Text("Original") } },
            dismissButton = {
                TextButton(onClick = { export = false; model.save(true, preserveMetadata, includeLocation) }) { Text("Optimizada") }
            })
    }
    if (projects) PhotoProjectsDialog(onClose = { projects = false }) { uri, recipe -> model.openProject(uri, recipe) }
    projectMessage?.let { AlertDialog(onDismissRequest = { projectMessage = null }, text = { Text(it) },
        confirmButton = { TextButton(onClick = { projectMessage = null }) { Text("Aceptar") } }) }
    if (videoProjects) VideoProjectsDialog(onClose = { videoProjects = false }) { project ->
        videoProjectId = project.id
        video = project.original
        videoProjects = false
    }
    video?.let { uri -> VideoExportDialog(uri, state.recipe, videoProjectId) { video = null; videoProjectId = null } }
    state.message?.let { message ->
        AlertDialog(onDismissRequest = { model.clearMessage() }, text = { Text(message) },
            confirmButton = { TextButton(onClick = { model.clearMessage() }) { Text("OK") } },
            dismissButton = {
                state.savedUri?.let { uri ->
                    TextButton(onClick = {
                        val intent = Intent(Intent.ACTION_SEND).setType("image/jpeg")
                            .putExtra(Intent.EXTRA_STREAM, uri).addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
                        context.startActivity(Intent.createChooser(intent, "Compartir foto"))
                        model.clearMessage()
                    }) { Text("Compartir") }
                }
            })
    }
}

@Composable
private fun StyleTile(style: FilmStyle, source: android.graphics.Bitmap?, selected: Boolean, onClick: () -> Unit) {
    val context = LocalContext.current
    val thumb by produceState<android.graphics.Bitmap?>(null, style.id, source) {
        val input = source ?: return@produceState
        value = withContext(Dispatchers.Default) {
            val scale = minOf(1f, 140f / maxOf(input.width, input.height))
            val small = input.scale(
                maxOf(1, (input.width*scale).toInt()), maxOf(1, (input.height*scale).toInt()), true)
            FilmRenderer(context).render(small, style, 1f, 0f)
        }
    }
    Column(Modifier.width(92.dp).clickable(onClick = onClick)) {
        Box(Modifier.size(92.dp, 60.dp).border(if (selected) 2.dp else 0.dp, Accent, RoundedCornerShape(8.dp))) {
            thumb?.let { Image(it.asImageBitmap(), null, Modifier.fillMaxSize(), contentScale = ContentScale.Crop) }
        }
        Text(style.name, color = if (selected) Accent else Color.LightGray,
            style = MaterialTheme.typography.labelSmall, maxLines = 1)
    }
}
