package com.vintagecam.android

import com.vintagecam.android.filters.color.ColorTools
import com.vintagecam.android.filters.presets.ImportedPreset
import com.vintagecam.android.filters.profiles.FilmCatalog

import android.content.Context
import android.net.Uri
import android.util.AtomicFile
import org.json.JSONObject
import java.io.File
import java.util.UUID

/** One private, recoverable session. Only app-owned copies are removed. */
class LocalSession(private val context: Context) {
    private val directory = File(context.filesDir, "editing-session")
    private val index get() = AtomicFile(File(directory, "current.json"))
    private fun image(id: String) = File(directory, "$id.image")

    internal fun encode(recipe: EditRecipe): JSONObject = JSONObject()
        .put("style", recipe.style.id).put("intensity", recipe.intensity.toDouble())
        .put("grain", recipe.grain.toDouble()).put("exposure", recipe.exposure.toDouble())
        .put("crop", recipe.crop.name).put("preset", recipe.preset?.json()).put("colorTools", recipe.colorTools.json())

    internal fun decode(json: JSONObject): EditRecipe = EditRecipe(
        style = FilmCatalog.styles.find { it.id == json.optString("style") } ?: FilmCatalog.original,
        intensity = json.optDouble("intensity", 1.0).toFloat().coerceIn(0f, 1f),
        grain = json.optDouble("grain", 1.0).toFloat().coerceIn(0f, 2f),
        exposure = json.optDouble("exposure", 0.0).toFloat().coerceIn(-2f, 2f),
        crop = CropRatio.entries.find { it.name == json.optString("crop") } ?: CropRatio.ORIGINAL,
        preset = json.optJSONObject("preset")?.let { ImportedPreset.fromJson(it) },
        colorTools = json.optJSONObject("colorTools")?.let(ColorTools::fromJson) ?: ColorTools()
    )

    private fun record(): JSONObject = JSONObject(index.openRead().bufferedReader().use { it.readText() })
    private fun write(record: JSONObject) {
        val file = index
        val stream = file.startWrite()
        try {
            stream.write(record.toString().toByteArray(Charsets.UTF_8))
            file.finishWrite(stream)
        } catch (e: Exception) {
            file.failWrite(stream)
            throw e
        }
    }

    @Synchronized fun available(): Boolean = try {
        image(record().getString("id")).isFile
    } catch (_: Exception) { false }

    fun begin(uri: Uri, recipe: EditRecipe, checkCancelled: () -> Unit = {}): String {
        directory.mkdirs()
        check(directory.isDirectory)
        val id = UUID.randomUUID().toString()
        val target = image(id)
        try {
            val input = context.contentResolver.openInputStream(uri) ?: error("No se pudo copiar la foto.")
            input.use { source ->
                target.outputStream().use { destination ->
                    val buffer = ByteArray(64 * 1024)
                    while (true) {
                        checkCancelled()
                        val count = source.read(buffer)
                        if (count < 0) break
                        destination.write(buffer, 0, count)
                    }
                }
            }
            synchronized(this) {
                checkCancelled()
                val previous = try { record().getString("id") } catch (_: Exception) { null }
                write(JSONObject().put("id", id).put("recipe", encode(recipe)))
                if (previous != null && previous != id) image(previous).delete()
            }
        } catch (e: Exception) {
            target.delete()
            throw e
        }
        return id
    }

    @Synchronized fun update(id: String, recipe: EditRecipe) {
        val current = record()
        if (current.getString("id") == id) write(current.put("recipe", encode(recipe)))
    }

    data class Restored(val id: String, val uri: Uri, val recipe: EditRecipe)
    @Synchronized fun restore(): Restored {
        val current = record()
        val id = current.getString("id")
        check(image(id).isFile)
        return Restored(id, Uri.fromFile(image(id)), decode(current.getJSONObject("recipe")))
    }

    @Synchronized fun clear() {
        val id = try { record().getString("id") } catch (_: Exception) { null }
        if (id != null && image(id).exists()) check(image(id).delete()) { "No se pudo eliminar la copia local." }
        index.delete()
        check(!File(directory, "current.json").exists()) { "No se pudo eliminar la sesión." }
    }
}
