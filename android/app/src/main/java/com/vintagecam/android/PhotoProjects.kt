package com.vintagecam.android

import android.content.Context
import android.net.Uri
import org.json.JSONObject
import java.io.File
import java.util.UUID

data class PhotoProject(val id: String, val name: String, val created: Long)

/** Explicitly saved, private project copies. Deleting a project never deletes a Photos item. */
class PhotoProjects(private val context: Context) {
    private val root = File(context.filesDir, "photo-projects")
    private val codec = LocalSession(context)
    private fun folder(id: String): File = File(root, UUID.fromString(id).toString())
    private fun record(id: String) = JSONObject(File(folder(id), "project.json").readText())
    private fun write(id: String, json: JSONObject) {
        val target = File(folder(id), "project.json")
        val temporary = File(folder(id), "project.tmp")
        temporary.writeText(json.toString())
        check(temporary.renameTo(target)) { "No se pudo guardar el proyecto." }
    }
    @Synchronized fun save(uri: Uri, recipe: EditRecipe) {
        val id = UUID.randomUUID().toString()
        val directory = folder(id)
        check(directory.mkdirs())
        try {
            val stream = context.contentResolver.openInputStream(uri) ?: error("No se pudo abrir la foto.")
            stream.use { input -> File(directory, "original.image").outputStream().use { input.copyTo(it) } }
            val now = System.currentTimeMillis()
            write(id, JSONObject().put("id", id).put("name", "Foto ${java.text.DateFormat.getDateTimeInstance().format(java.util.Date(now))}")
                .put("created", now).put("recipe", codec.encode(recipe)))
        } catch (e: Exception) { directory.deleteRecursively(); throw e }
    }
    @Synchronized fun list(): List<PhotoProject> = root.listFiles().orEmpty().mapNotNull { dir ->
        runCatching {
            val json = record(dir.name)
            PhotoProject(json.getString("id"), json.getString("name"), json.getLong("created"))
        }.getOrNull()
    }.sortedByDescending { it.created }

    @Synchronized fun open(id: String): Pair<Uri, EditRecipe> =
        Uri.fromFile(File(folder(id), "original.image")) to codec.decode(record(id).getJSONObject("recipe"))

    @Synchronized fun rename(id: String, name: String) {
        require(name.isNotBlank())
        write(id, record(id).put("name", name.take(80)))
    }
    @Synchronized fun delete(id: String) { check(folder(id).deleteRecursively()) }
}
