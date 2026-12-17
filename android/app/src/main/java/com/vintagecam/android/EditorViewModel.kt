package com.vintagecam.android

import com.vintagecam.android.filters.analysis.QualityReview
import com.vintagecam.android.filters.analysis.SceneAnalysis
import com.vintagecam.android.filters.analysis.SceneProfile
import com.vintagecam.android.filters.color.ColorMatch
import com.vintagecam.android.filters.color.ColorTools
import com.vintagecam.android.filters.presets.ImportedPreset
import com.vintagecam.android.filters.profiles.FilmCatalog
import com.vintagecam.android.filters.profiles.FilmStyle
import com.vintagecam.android.filters.rendering.FilmRenderer

import androidx.core.graphics.scale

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
    val preset: ImportedPreset? = null,
    val colorTools: ColorTools = ColorTools()
)

data class EditorState(
    val uri: Uri? = null,
    val source: Bitmap? = null,
    val preview: Bitmap? = null,
    val recipe: EditRecipe = EditRecipe(),
    val sessionAvailable: Boolean = false,
    val scene: SceneProfile = SceneProfile(),
    val adaptive: Boolean = true,
    val canUndo: Boolean = false,
    val canRedo: Boolean = false,
    val loading: Boolean = false,
    val rendering: Boolean = false,
    val reviewedIntensity: Float? = null,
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
    private val sessions = LocalSession(app)
    private var sessionId: String? = null
    private var sessionJob: Job? = null
    private val mutable = MutableStateFlow(EditorState(presets = readPresets(), sessionAvailable = sessions.available()))
    val state = mutable.asStateFlow()
    private val history = RecipeHistory<EditRecipe>()
    private var loadJob: Job? = null
    private var renderJob: Job? = null
    private var saveJob: Job? = null

    fun open(uri: Uri) { open(uri, null) }
    fun openCapture(uri: Uri, recipe: EditRecipe) { open(uri, null, recipe) }
    fun openProject(uri: Uri, recipe: EditRecipe) { open(uri, null, recipe) }

    private fun open(uri: Uri, restored: LocalSession.Restored?, captureRecipe: EditRecipe? = null) {
        if (saveJob?.isActive == true) return
        loadJob?.cancel()
        renderJob?.cancel()
        mutable.update { it.copy(loading = true, message = null) }
        loadJob = viewModelScope.launch {
            try {
                val source = repository.decode(uri, preview = true)
                ensureActive()
                val scene = withContext(Dispatchers.Default) {
                    val small = source.scale(64, 64, true)
                    val pixels = IntArray(64*64)
                    small.getPixels(pixels, 0, 64, 0, 0, 64, 64)
                    SceneAnalysis.analyze(pixels).copy(faces = SceneAnalysis.faces(source))
                }
                ensureActive()
                history.clear()
                sessionJob?.cancel()
                sessionId = null
                val initial = restored?.recipe ?: captureRecipe ?: EditRecipe()
                mutable.value = EditorState(uri = uri, source = source, preview = source, scene = scene,
                    recipe = initial, presets = mutable.value.presets, sessionAvailable = sessions.available())
                schedule()
                try {
                    val id = restored?.id ?: withContext(Dispatchers.IO) {
                        val context = currentCoroutineContext()
                        sessions.begin(uri, initial) { context.ensureActive() }
                    }
                    ensureActive()
                    sessionId = id
                    mutable.update { it.copy(sessionAvailable = true) }
                    if (mutable.value.recipe != initial) persist(mutable.value.recipe)
                } catch (e: CancellationException) { throw e }
                catch (_: Exception) { /* Editing remains available without a local copy. */ }
            } catch (e: CancellationException) { throw e }
            catch (e: Exception) { mutable.update { it.copy(loading = false, message = e.message ?: "No se pudo abrir la foto.") } }
        }
    }

    fun edit(coalesce: Boolean = false, change: (EditRecipe) -> EditRecipe) {
        val previous = mutable.value.recipe
        val next = change(previous)
        if (previous == next) return
        history.record(previous, next, android.os.SystemClock.elapsedRealtime(), coalesce)
        applyRecipe(next)
    }

    private fun applyRecipe(recipe: EditRecipe) {
        mutable.update { it.copy(recipe = recipe, savedUri = null, canUndo = history.canUndo, canRedo = history.canRedo) }
        schedule()
        persist(recipe)
    }

    private fun persist(recipe: EditRecipe) {
        val id = sessionId ?: return
        sessionJob?.cancel()
        sessionJob = viewModelScope.launch(Dispatchers.IO) {
            delay(350)
            try { sessions.update(id, recipe) } catch (_: Exception) { }
        }
    }

    fun resumeSession() {
        viewModelScope.launch {
            try {
                val restored = withContext(Dispatchers.IO) { sessions.restore() }
                open(restored.uri, restored)
            } catch (e: CancellationException) { throw e }
            catch (_: Exception) { mutable.update { it.copy(message = "No se pudo recuperar la sesión.") } }
        }
    }

    fun clearSession() {
        viewModelScope.launch(Dispatchers.IO) {
            try {
                sessionJob?.cancel()
                sessions.clear()
                mutable.update { it.copy(sessionAvailable = false) }
            } catch (_: Exception) { mutable.update { it.copy(message = "No se pudo eliminar la sesión.") } }
        }
    }

    fun matchReference(uri: Uri) {
        val source = mutable.value.source ?: return
        viewModelScope.launch {
            try {
                val match = withContext(Dispatchers.IO) {
                    val reference = repository.decode(uri, preview = true)
                    try { ColorMatch.estimate(source, reference) } finally { reference.recycle() }
                }
                if (mutable.value.source === source) {
                    edit { it.copy(colorTools = it.colorTools.copy(match = match)) }
                }
            } catch (e: CancellationException) { throw e }
            catch (e: Exception) { mutable.update { it.copy(message = e.message ?: "No se pudo comparar la referencia.") } }
        }
    }

    fun setAdaptive(enabled: Boolean) {
        mutable.update { it.copy(adaptive = enabled, savedUri = null) }
        schedule()
    }

    fun undo() { history.undo(mutable.value.recipe)?.let(::applyRecipe) }
    fun redo() { history.redo(mutable.value.recipe)?.let(::applyRecipe) }

    private fun schedule() {
        renderJob?.cancel()
        val snapshot = mutable.value
        val source = snapshot.source ?: return
        mutable.update { it.copy(rendering = true, reviewedIntensity = null) }
        renderJob = viewModelScope.launch {
            try {
                delay(45)
                val reviewed = withContext(Dispatchers.Default) {
                    val context = currentCoroutineContext()
                    val r = snapshot.recipe
                    val original = r.crop.crop(source)
                    var result = original
                    var effective = r.intensity
                    for (factor in listOf(1f, 0.85f, 0.70f)) {
                        effective = r.intensity * factor
                        result = renderer.render(original, r.style, effective, r.grain, r.exposure, r.preset,
                            if (snapshot.adaptive) SceneAnalysis.cropFaces(snapshot.scene, source.width, source.height, r.crop.value) else null, r.colorTools) { context.ensureActive() }
                        if (QualityReview.problems(original, result).isEmpty()) break
                        if (result !== original) result.recycle()
                        result = original
                    }
                    if (result === original) {
                        effective = 0f
                        result = renderer.render(original, r.style, 0f, r.grain, r.exposure, r.preset,
                            if (snapshot.adaptive) SceneAnalysis.cropFaces(snapshot.scene, source.width, source.height, r.crop.value) else null, r.colorTools) { context.ensureActive() }
                    }
                    Pair(result, effective)
                }
                ensureActive()
                mutable.update { it.copy(preview = reviewed.first, reviewedIntensity = reviewed.second, rendering = false) }
            } catch (e: CancellationException) { throw e }
            catch (e: Exception) { mutable.update { it.copy(rendering = false, message = e.message ?: "No se pudo aplicar el filtro.") } }
        }
    }

    fun save(optimized: Boolean, preserveMetadata: Boolean = false, includeLocation: Boolean = false) {
        val snapshot = mutable.value
        val uri = snapshot.uri ?: return
        if (saveJob?.isActive == true) return
        if (snapshot.rendering || snapshot.reviewedIntensity == null) {
            mutable.update { it.copy(message = "Espera a que termine la revisión de la vista previa.") }; return
        }
        mutable.update { it.copy(saving = true, message = null) }
        saveJob = viewModelScope.launch {
            try {
                val source = repository.decode(uri, preview = false, optimized = optimized)
                val result = withContext(Dispatchers.Default) {
                    val context = currentCoroutineContext()
                    val r = snapshot.recipe
                    renderer.render(r.crop.crop(source), r.style, snapshot.reviewedIntensity ?: r.intensity, r.grain, r.exposure, r.preset, if (snapshot.adaptive) SceneAnalysis.cropFaces(snapshot.scene, source.width, source.height, r.crop.value) else null, r.colorTools) { context.ensureActive() }
                }
                val saved = repository.save(result, uri, preserveMetadata, includeLocation)
                mutable.update { current ->
                    if (current.uri == uri) current.copy(saving = false, savedUri = saved, message = "Copia guardada en Fotos.") else current
                }
            } catch (e: CancellationException) { throw e }
            catch (e: Exception) {
                mutable.update { current ->
                    if (current.uri == uri) current.copy(saving = false, message = e.message ?: "No se pudo guardar.") else current
                }
            }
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
            } catch (e: CancellationException) {
                throw e
            } catch (e: Exception) {
                mutable.update { it.copy(message = e.message ?: "No se pudo importar el preset.") }
            }
        }
    }

    fun clearMessage() { mutable.update { it.copy(message = null) } }

    fun close() {
        if (saveJob?.isActive == true) return
        history.clear()
        loadJob?.cancel()
        renderJob?.cancel()
        sessionId = null
        mutable.value = EditorState(presets = mutable.value.presets, sessionAvailable = sessions.available())
    }
}
