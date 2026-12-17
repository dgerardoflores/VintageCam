package com.vintagecam.android

import android.app.Application
import android.graphics.Bitmap
import android.net.Uri
import androidx.lifecycle.AndroidViewModel
import androidx.lifecycle.viewModelScope
import kotlinx.coroutines.*
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.update
import kotlin.math.abs

enum class CropRatio(val label: String, val value: Float?) {
    ORIGINAL("Original", null), SQUARE("1:1", 1f), PORTRAIT("4:5", 4f/5f), STORY("9:16", 9f/16f);

    fun crop(bitmap: Bitmap): Bitmap {
        val ratio = value ?: return bitmap
        val w = bitmap.width
        val h = bitmap.height
        val cw = if (w.toFloat()/h > ratio) (h*ratio).toInt().coerceAtLeast(1) else w
        val ch = if (w.toFloat()/h > ratio) h else (w/ratio).toInt().coerceAtLeast(1)
        return Bitmap.createBitmap(bitmap, (w-cw)/2, (h-ch)/2, cw, ch)
    }
}

data class EditRecipe(
    val style: FilmStyle = FilmCatalog.original,
    val intensity: Float = 1f,
    val grain: Float = 1f,
    val exposure: Float = 0f,
    val crop: CropRatio = CropRatio.ORIGINAL,
    val preset: ImportedPreset? = null
)

data class EditorState(
    val uri: Uri? = null,
    val source: Bitmap? = null,
    val preview: Bitmap? = null,
    val recipe: EditRecipe = EditRecipe(),
    val loading: Boolean = false,
    val rendering: Boolean = false,
    val saving: Boolean = false,
    val savedUri: Uri? = null,
    val message: String? = null,
    val presets: List<ImportedPreset> = emptyList()
)

class EditorViewModel(app: Application) : AndroidViewModel(app) {
    private val repository = PhotoRepository(app)
    private val renderer = FilmRenderer(app)
    private val preferences = app.getSharedPreferences("presets", 0)
    private fun readPresets(): List<ImportedPreset> = try {
        val array = org.json.JSONArray(preferences.getString("items", "[]"))
        (0 until array.length()).map { ImportedPreset.fromJson(array.getJSONObject(it)) }
    } catch (_: Exception) { emptyList() }
    private val mutable = MutableStateFlow(EditorState(presets = readPresets()))
    val state = mutable.asStateFlow()
    private var loadJob: Job? = null
    private var renderJob: Job? = null
    private var saveJob: Job? = null

    fun open(uri: Uri) {
        loadJob?.cancel()
        renderJob?.cancel()
        mutable.update { it.copy(loading = true, message = null) }
        loadJob = viewModelScope.launch {
            try {
                val source = repository.decode(uri, preview = true)
                ensureActive()
                mutable.value = EditorState(uri = uri, source = source, preview = source, presets = mutable.value.presets)
                schedule()
            } catch (e: CancellationException) { throw e }
            catch (e: Exception) { mutable.update { it.copy(loading = false, message = e.message ?: "No se pudo abrir la foto.") } }
        }
    }

    fun edit(change: (EditRecipe) -> EditRecipe) {
        mutable.update { it.copy(recipe = change(it.recipe), savedUri = null) }
        schedule()
    }

    private fun schedule() {
        renderJob?.cancel()
        val snapshot = mutable.value
        val source = snapshot.source ?: return
        mutable.update { it.copy(rendering = true) }
        renderJob = viewModelScope.launch {
            try {
                delay(45)
                val image = withContext(Dispatchers.Default) {
                    val context = currentCoroutineContext()
                    val r = snapshot.recipe
                    renderer.render(r.crop.crop(source), r.style, r.intensity, r.grain, r.exposure, r.preset) { context.ensureActive() }
                }
                ensureActive()
                mutable.update { it.copy(preview = image, rendering = false) }
            } catch (e: CancellationException) { throw e }
            catch (e: Exception) { mutable.update { it.copy(rendering = false, message = e.message ?: "No se pudo aplicar el filtro.") } }
        }
    }

    fun save(optimized: Boolean) {
        val snapshot = mutable.value
        val uri = snapshot.uri ?: return
        if (saveJob?.isActive == true) return
        mutable.update { it.copy(saving = true, message = null) }
        saveJob = viewModelScope.launch {
            try {
                val source = repository.decode(uri, preview = false, optimized = optimized)
                val result = withContext(Dispatchers.Default) {
                    val context = currentCoroutineContext()
                    val r = snapshot.recipe
                    renderer.render(r.crop.crop(source), r.style, r.intensity, r.grain, r.exposure, r.preset) { context.ensureActive() }
                }
                val saved = repository.save(result)
                mutable.update { it.copy(saving = false, savedUri = saved, message = "Copia guardada en Fotos.") }
            } catch (e: CancellationException) { throw e }
            catch (e: Exception) { mutable.update { it.copy(saving = false, message = e.message ?: "No se pudo guardar.") } }
        }
    }

    fun importPreset(uri: Uri) {
        viewModelScope.launch {
            try {
                val preset = withContext(Dispatchers.IO) { ImportedPreset.read(getApplication(), uri) }
                val updated = mutable.value.presets + preset
                val array = org.json.JSONArray()
                updated.forEach { array.put(it.json()) }
                preferences.edit().putString("items", array.toString()).apply()
                mutable.update { it.copy(presets = updated, message = if (preset.unsupported)
                    "Preset importado parcialmente. Algunos ajustes no son compatibles." else "Preset importado.") }
                edit { it.copy(style = FilmCatalog.styles.first { s -> s.id == "unfiltered" }, preset = preset) }
            } catch (e: Exception) {
                mutable.update { it.copy(message = e.message ?: "No se pudo importar el preset.") }
            }
        }
    }

    fun clearMessage() { mutable.update { it.copy(message = null) } }

    fun close() {
        loadJob?.cancel()
        renderJob?.cancel()
        mutable.value = EditorState(presets = mutable.value.presets)
    }
}
