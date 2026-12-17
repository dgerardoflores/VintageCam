package com.vintagecam.android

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
    var export by remember { mutableStateOf(false) }
    var tab by remember { mutableStateOf("Filtros") }
    var compare by remember { mutableStateOf(false) }
    val picker = rememberLauncherForActivityResult(ActivityResultContracts.PickVisualMedia()) { uri ->
        if (uri != null) { model.open(uri); tab = "Filtros"; compare = false }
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
        CameraScreen(onClose = { camera = false }, onPhoto = { uri ->
            camera = false; model.open(uri); tab = "Filtros"; compare = false
        })
        return
    }
    Column(Modifier.fillMaxSize().background(Background).statusBarsPadding().navigationBarsPadding()) {
        Row(Modifier.fillMaxWidth().padding(horizontal = 16.dp, vertical = 8.dp),
            verticalAlignment = Alignment.CenterVertically) {
            if (state.source != null) {
                TextButton(onClick = { model.close() }) { Text("‹ Volver") }
            } else Text("VintageCam", style = MaterialTheme.typography.headlineSmall,
                color = Color.White, modifier = Modifier.weight(1f))
            if (state.source != null) {
                Spacer(Modifier.weight(1f))
                Button(onClick = { export = true }, enabled = !state.rendering && !state.saving) {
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
                if (state.loading) CircularProgressIndicator()
            }
        } else {
            Box(Modifier.fillMaxWidth().weight(1f).padding(horizontal = 12.dp)
                .background(SurfaceColor, RoundedCornerShape(18.dp)), contentAlignment = Alignment.Center) {
                val image = if (compare) state.source else state.preview
                image?.let { Image(it.asImageBitmap(), "Vista previa de la foto", Modifier.fillMaxSize(), contentScale = ContentScale.Fit) }
                if (state.rendering || state.loading) CircularProgressIndicator(Modifier.align(Alignment.TopEnd).padding(12.dp))
                TextButton(onClick = { compare = !compare }, modifier = Modifier.align(Alignment.BottomEnd).padding(8.dp)
                    .background(Color.Black.copy(alpha = 0.55f), RoundedCornerShape(24.dp))) {
                    Text(if (compare) "Ver edición" else "Original")
                }
            }
            Row(Modifier.fillMaxWidth().padding(horizontal = 12.dp, vertical = 6.dp),
                horizontalArrangement = Arrangement.SpaceBetween) {
                TextButton(onClick = openPhotos) { Text("Cambiar foto") }
                TextButton(onClick = openCamera) { Text("Cámara") }
            }
            Row(Modifier.fillMaxWidth().padding(horizontal = 12.dp), horizontalArrangement = Arrangement.SpaceEvenly) {
                listOf("Filtros", "Ajustes", "Recorte").forEach { item ->
                    FilterChip(selected = tab == item, onClick = { tab = item }, label = { Text(item) })
                }
            }
            Column(Modifier.fillMaxWidth().height(220.dp).verticalScroll(rememberScrollState()).padding(horizontal = 16.dp, vertical = 8.dp)) {
                when (tab) {
                    "Filtros" -> {
                        Text(state.recipe.preset?.name ?: state.recipe.style.name, color = Color.White, style = MaterialTheme.typography.titleMedium)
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
                            items(FilmCatalog.styles, key = { it.id }) { style ->
                                StyleTile(style, state.source, state.recipe.preset == null && state.recipe.style == style) {
                                    model.edit { it.copy(style = style, preset = null) }; compare = false
                                }
                            }
                        }
                        Text("Intensidad · ${(state.recipe.intensity*100).roundToInt()}%", color = Color.LightGray)
                        Slider(value = state.recipe.intensity, onValueChange = { v -> model.edit { it.copy(intensity = v) } })
                    }
                    "Ajustes" -> {
                        Text("Exposición · ${"%.1f".format(state.recipe.exposure)} EV", color = Color.White)
                        Slider(value = state.recipe.exposure, onValueChange = { v -> model.edit { it.copy(exposure = v) } }, valueRange = -2f..2f)
                        Text("Grano · ${(state.recipe.grain*100).roundToInt()}%", color = Color.White)
                        Slider(value = state.recipe.grain, onValueChange = { v -> model.edit { it.copy(grain = v) } }, valueRange = 0f..2f)
                        TextButton(onClick = { model.edit { it.copy(exposure = 0f, grain = 1f) } }) { Text("Restablecer") }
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
            text = { Text("JPEG en Fotos. La copia optimizada limita la imagen a 8 megapíxeles.") },
            confirmButton = { TextButton(onClick = { export = false; model.save(false) }) { Text("Original") } },
            dismissButton = {
                TextButton(onClick = { export = false; model.save(true) }) { Text("Optimizada") }
            })
    }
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
            val small = android.graphics.Bitmap.createScaledBitmap(input,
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
